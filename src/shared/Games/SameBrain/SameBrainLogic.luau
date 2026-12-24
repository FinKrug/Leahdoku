--!strict
-- Same Brain rules. Pure Luau (no Roblox APIs), shared by the client screen and the tests.
--
--   promptsForDay(dayKey, pool, seedFn?) -> { string }   the day's 5 prompts (same for both)
--   cleanAnswer(text) -> string                          trimmed, one line, <= 32 characters
--   normalize(text) -> string                            the comparison key
--   isMatch(a, b) -> boolean                             "same brain?" for two answers
--   score(a, b, aVetoes, bVetoes) -> Score               points, matches and sync for a round
--
-- Prompt rotation: the pool is cut into "cycles" of floor(N / 5) days. Within a cycle every
-- prompt is used at most once. The positions of a cycle are grouped into blocks of 10 days;
-- only the order inside a block changes from cycle to cycle, so a prompt always comes back in
-- the same 10-day window of its cycle. With 200 prompts (40-day cycles) that means a prompt
-- never repeats within 31 days, and the pick for any day is computed directly (no history).

local SameBrainLogic = {}

SameBrainLogic.PER_DAY = 5
SameBrainLogic.SECONDS = 25 -- per prompt
SameBrainLogic.MAX_CHARS = 32
SameBrainLogic.MATCH_POINTS = 3
SameBrainLogic.BONUS_POINTS = 1
SameBrainLogic.HIDDEN = "(hidden)" -- what the server sends when an answer can't be filtered

local BLOCK_DAYS = 10
local EPOCH_KEY = "2026-12-01"

----------------------------------------------------------------------------------------------
-- Days and seeds

function SameBrainLogic.isDayKey(v: any): boolean
	return type(v) == "string" and #v == 10 and string.match(v, "^%d%d%d%d%-%d%d%-%d%d$") ~= nil
end

-- Days since 1970-01-01 for "YYYY-MM-DD" (same math as Schema.dayNumber).
function SameBrainLogic.dayNumber(key: string): number
	local y = tonumber(string.sub(key, 1, 4)) :: number
	local m = tonumber(string.sub(key, 6, 7)) :: number
	local d = tonumber(string.sub(key, 9, 10)) :: number
	if m <= 2 then
		y -= 1
	end
	local era = y // 400
	local yoe = y - era * 400
	local mp = (m + 9) % 12
	local doy = (153 * mp + 2) // 5 + d - 1
	local doe = yoe * 365 + yoe // 4 - yoe // 100 + doy
	return era * 146097 + doe - 719468
end

function SameBrainLogic.dayKeyFromNumber(days: number): string
	return os.date("!%Y-%m-%d", days * 86400) :: string
end

export type SeedFn = (gameId: string, dayKey: string) -> number

-- Fallback when Schema.gameDaySeed isn't passed in: FNV-1a of "<gameId>:<dayKey>".
function SameBrainLogic.defaultSeed(gameId: string, dayKey: string): number
	local s = gameId .. ":" .. dayKey
	local h = 2166136261
	for i = 1, #s do
		h = bit32.bxor(h, string.byte(s, i))
		h = (h * 16777619) % 4294967296
	end
	return (h % 2147483646) + 1
end

-- Small deterministic PRNG (xorshift32) so the order doesn't depend on math.random.
local function makeRng(seed: number): (n: number) -> number
	local state = bit32.band(math.floor(seed), 0xFFFFFFFF)
	if state == 0 then
		state = 0x9E3779B9
	end
	return function(n: number): number
		state = bit32.bxor(state, bit32.lshift(state, 13))
		state = bit32.bxor(state, bit32.rshift(state, 17))
		state = bit32.bxor(state, bit32.lshift(state, 5))
		return (state % n) + 1
	end
end

local function shuffleRange(list: { number }, first: number, last: number, seed: number)
	local rand = makeRng(seed)
	for i = last, first + 1, -1 do
		local j = first + rand(i - first + 1) - 1
		list[i], list[j] = list[j], list[i]
	end
end

-- Returns the day's prompts and their indexes in `pool`. `seedFn` should be
-- Schema.gameDaySeed (both players must use the same function).
function SameBrainLogic.promptsForDay(
	dayKey: string,
	pool: { string },
	seedFn: SeedFn?
): ({ string }, { number })
	local seedOf: SeedFn = seedFn or SameBrainLogic.defaultSeed
	local n = #pool
	local per = SameBrainLogic.PER_DAY
	if n == 0 then
		return {}, {}
	end
	if n < per * 2 then
		-- Tiny pool (only in tests): take the first prompts in order.
		local out, idx = {}, {}
		for i = 1, math.min(per, n) do
			out[i] = pool[i]
			idx[i] = i
		end
		return out, idx
	end
	local epoch = SameBrainLogic.dayNumber(EPOCH_KEY)
	local cycleDays = n // per
	local offset = SameBrainLogic.dayNumber(dayKey) - epoch
	local cycle = offset // cycleDays
	local dayInCycle = offset - cycle * cycleDays
	local cycleStart = epoch + cycle * cycleDays

	-- The fixed base order of the whole pool.
	local order: { number } = table.create(n)
	for i = 1, n do
		order[i] = i
	end
	shuffleRange(order, 1, n, seedOf("samebrain", EPOCH_KEY))

	-- This day's block, reshuffled for this cycle. The last block also holds the leftover
	-- prompts (n not a multiple of 5), so which ones sit out changes every cycle.
	local block = dayInCycle // BLOCK_DAYS
	local first = block * BLOCK_DAYS * per + 1
	local last = math.min(n, first + BLOCK_DAYS * per - 1)
	if (block + 1) * BLOCK_DAYS >= cycleDays then
		last = n
	end
	local blockKey = SameBrainLogic.dayKeyFromNumber(cycleStart + block * BLOCK_DAYS)
	shuffleRange(order, first, last, seedOf("samebrain", blockKey))

	local out, idx = {}, {}
	local start = first + (dayInCycle - block * BLOCK_DAYS) * per
	for i = 1, per do
		local p = order[start + i - 1]
		idx[i] = p
		out[i] = pool[p]
	end
	return out, idx
end

----------------------------------------------------------------------------------------------
-- Answers

-- Trims, turns line breaks/tabs into spaces, collapses spaces, drops broken UTF-8 and caps the
-- length at `maxChars` characters (default MAX_CHARS; prompts are allowed to be longer).
function SameBrainLogic.cleanAnswer(raw: any, maxChars: number?): string
	local cap = maxChars or SameBrainLogic.MAX_CHARS
	if type(raw) ~= "string" then
		return ""
	end
	local s = string.sub(raw, 1, 512)
	s = string.gsub(s, "[%c]", " ")
	if utf8.len(s) == nil then
		s = string.gsub(s, "[\128-\255]", "")
	end
	s = string.gsub(s, "%s+", " ")
	s = string.match(s, "^%s*(.-)%s*$") or ""
	local count = utf8.len(s) or #s
	if count > cap then
		local cut = utf8.offset(s, cap + 1)
		if cut then
			s = string.sub(s, 1, cut - 1)
		end
		s = string.match(s, "^(.-)%s*$") or s
	end
	return s
end

-- Accented Latin letters -> plain lowercase letters.
local ACCENTS: { [number]: string } = {}
do
	local groups: { [string]: string } = {
		a = "àáâãäåāÀÁÂÃÄÅĀ",
		c = "çÇ",
		e = "èéêëēÈÉÊËĒ",
		i = "ìíîïīÌÍÎÏĪ",
		n = "ñÑ",
		o = "òóôõöøōÒÓÔÕÖØŌ",
		u = "ùúûüūÙÚÛÜŪ",
		y = "ýÿÝ",
	}
	for plain, chars in groups do
		for _, code in utf8.codes(chars) do
			ACCENTS[code] = plain
		end
	end
	ACCENTS[223] = "ss" -- ß
end

-- Real, different words that are one typo apart (never treated as a typo of each other).
local NOT_TYPOS: { [string]: boolean } = {}
local NOT_TYPO_PAIRS: { { string } } = {
	{ "plane", "planet" },
	{ "dessert", "desert" },
	{ "angel", "angle" },
	{ "dairy", "diary" },
	{ "trail", "trial" },
	{ "cloth", "clothe" },
	{ "bread", "beard" },
	{ "pirate", "private" },
	{ "witch", "switch" },
}
for _, pair in NOT_TYPO_PAIRS do
	NOT_TYPOS[pair[1] .. "|" .. pair[2]] = true
	NOT_TYPOS[pair[2] .. "|" .. pair[1]] = true
end

-- Simple plural stripping for one word (both answers go through the same rules, so it only
-- has to be consistent, not perfect English).
local function singular(w: string): string
	local n = #w
	if n <= 3 then
		return w
	end
	if string.sub(w, -3) == "ies" and n > 4 then
		w = string.sub(w, 1, -4) .. "y"
	elseif
		string.match(w, "[xz]es$")
		or string.match(w, "[cs]hes$")
		or string.sub(w, -4) == "sses"
	then
		w = string.sub(w, 1, -3)
	elseif
		string.sub(w, -1) == "s"
		and not string.match(w, "[siu]s$") -- glass, cactus, tennis
	then
		w = string.sub(w, 1, -2)
	end
	-- cookie / cookies -> cooky, so both spellings land on the same key.
	if #w > 3 and string.sub(w, -2) == "ie" then
		w = string.sub(w, 1, -3) .. "y"
	end
	return w
end

local ARTICLES = { ["a"] = true, ["an"] = true, ["the"] = true }

-- Everything normalize does except synonyms.
local function baseKey(raw: any): string
	local s = SameBrainLogic.cleanAnswer(raw)
	if s == "" then
		return ""
	end
	local parts: { string } = {}
	for _, code in utf8.codes(s) do
		local mapped = ACCENTS[code]
		if mapped then
			table.insert(parts, mapped)
		elseif code < 128 then
			table.insert(parts, string.char(code))
		else
			table.insert(parts, utf8.char(code)) -- other scripts and emoji stay as they are
		end
	end
	s = string.lower(table.concat(parts))
	s = string.gsub(s, "&", " and ")
	s = string.gsub(s, "['`]", "") -- don't -> dont, mcdonald's -> mcdonalds
	s = string.gsub(s, "%-", "") -- spider-man -> spiderman
	s = string.gsub(s, "%p", " ")
	local words: { string } = {}
	for w in string.gmatch(s, "%S+") do
		table.insert(words, w)
	end
	if #words > 1 and ARTICLES[words[1]] then
		table.remove(words, 1)
	end
	for i, w in words do
		words[i] = singular(w)
	end
	return table.concat(words, " ")
end

-- Small list of answers that mean the same thing (whole answers; normalized at load below).
local SYNONYM_PAIRS: { [string]: string } = {
	["french fry"] = "fry",
	["doughnut"] = "donut",
	["tv"] = "television",
	["pop"] = "soda",
	["soda pop"] = "soda",
	["bunny"] = "rabbit",
	["kitty"] = "cat",
	["hamburger"] = "burger",
	["cheeseburger"] = "burger",
	["choc chip"] = "chocolate chip",
	["mac n cheese"] = "mac and cheese",
	["mac cheese"] = "mac and cheese",
	["macaroni and cheese"] = "mac and cheese",
	["xmas"] = "christmas",
	["tshirt"] = "shirt",
	["t shirt"] = "shirt",
}

local SYNONYMS: { [string]: string } = {}
for from, to in SYNONYM_PAIRS do
	local target = baseKey(to)
	local key = baseKey(from)
	SYNONYMS[key] = target
	SYNONYMS[(string.gsub(key, " ", ""))] = target
end

-- The comparison key: lowercase, no accents, no punctuation, single spaces, no leading
-- a/an/the, simple singular words, synonyms applied. Empty for blank or punctuation-only text.
function SameBrainLogic.normalize(raw: any): string
	local key = baseKey(raw)
	return SYNONYMS[key] or SYNONYMS[(string.gsub(key, " ", ""))] or key
end

-- Edit distance is at most 1 for a typo we accept: one inserted or missing letter, or two
-- neighbouring letters swapped, between words of 5+ letters; one wrong letter only for words of
-- 7+ letters (so mouse/moose and horse/house stay different).
local function oneTypo(a: string, b: string): boolean
	local la, lb = #a, #b
	if la < 5 or lb < 5 then
		return false
	end
	if NOT_TYPOS[a .. "|" .. b] then
		return false
	end
	if la == lb then
		local diffs: { number } = {}
		for i = 1, la do
			if string.byte(a, i) ~= string.byte(b, i) then
				table.insert(diffs, i)
				if #diffs > 2 then
					return false
				end
			end
		end
		if #diffs == 1 then
			return la >= 7
		elseif #diffs == 2 then
			local i, j = diffs[1], diffs[2]
			return j == i + 1
				and string.byte(a, i) == string.byte(b, j)
				and string.byte(a, j) == string.byte(b, i)
		end
		return #diffs == 0
	end
	if math.abs(la - lb) ~= 1 then
		return false
	end
	local long, short = a, b
	if lb > la then
		long, short = b, a
	end
	local i, j, skipped = 1, 1, false
	while i <= #long and j <= #short do
		if string.byte(long, i) == string.byte(short, j) then
			i += 1
			j += 1
		elseif skipped then
			return false
		else
			skipped = true
			i += 1
		end
	end
	return true
end

function SameBrainLogic.levenshtein(a: string, b: string): number
	local la, lb = #a, #b
	if la == 0 then
		return lb
	elseif lb == 0 then
		return la
	end
	local prev: { number } = table.create(lb + 1)
	for j = 0, lb do
		prev[j + 1] = j
	end
	for i = 1, la do
		local cur: { number } = table.create(lb + 1)
		cur[1] = i
		local ca = string.byte(a, i)
		for j = 1, lb do
			local cost = if ca == string.byte(b, j) then 0 else 1
			cur[j + 1] = math.min(prev[j + 1] + 1, cur[j] + 1, prev[j] + cost)
		end
		prev = cur
	end
	return prev[lb + 1]
end

function SameBrainLogic.isHidden(raw: any): boolean
	return raw == SameBrainLogic.HIDDEN
end

-- "Same brain?" Blank, punctuation-only and hidden answers never match.
function SameBrainLogic.isMatch(a: any, b: any): boolean
	if SameBrainLogic.isHidden(a) or SameBrainLogic.isHidden(b) then
		return false
	end
	local ka, kb = SameBrainLogic.normalize(a), SameBrainLogic.normalize(b)
	if ka == "" or kb == "" then
		return false
	end
	if ka == kb then
		return true
	end
	local sa = (string.gsub(ka, " ", ""))
	local sb = (string.gsub(kb, " ", ""))
	if sa == sb then
		return true -- ice cream / icecream
	end
	return oneTypo(sa, sb)
end

-- Counts for points: anything typed (even if the server hid it from the other player).
function SameBrainLogic.isAnswered(raw: any): boolean
	return SameBrainLogic.cleanAnswer(raw) ~= ""
end

----------------------------------------------------------------------------------------------
-- Scoring

export type Score = {
	matches: { boolean }, -- per prompt
	matchCount: number,
	sync: number, -- 0..100, matches / 5
	scoreA: number,
	scoreB: number,
	bonusA: { boolean }, -- A's answer earned the 1-point bonus
	bonusB: { boolean },
	vetoedA: { boolean }, -- A's answer was vetoed by B (and that veto counts)
	vetoedB: { boolean },
}

local function vetoSet(list: any): { [number]: boolean }
	local set: { [number]: boolean } = {}
	if type(list) == "table" then
		for _, v in list do
			if type(v) == "number" and v % 1 == 0 and v >= 1 and v <= SameBrainLogic.PER_DAY then
				set[v] = true
			end
		end
	end
	return set
end

-- a / b: each player's 5 answers. aVetoes: indexes of B's answers that A vetoed;
-- bVetoes: indexes of A's answers that B vetoed. A match is 3 points for each player (a veto
-- can't undo a match); an answered, unmatched answer is 1 point for its owner unless the other
-- player vetoed it.
function SameBrainLogic.score(a: { string }, b: { string }, aVetoes: any, bVetoes: any): Score
	local vetoByA = vetoSet(aVetoes)
	local vetoByB = vetoSet(bVetoes)
	local result: Score = {
		matches = {},
		matchCount = 0,
		sync = 0,
		scoreA = 0,
		scoreB = 0,
		bonusA = {},
		bonusB = {},
		vetoedA = {},
		vetoedB = {},
	}
	for i = 1, SameBrainLogic.PER_DAY do
		local ai, bi = a[i] or "", b[i] or ""
		local match = SameBrainLogic.isMatch(ai, bi)
		result.matches[i] = match
		result.bonusA[i] = false
		result.bonusB[i] = false
		result.vetoedA[i] = false
		result.vetoedB[i] = false
		if match then
			result.matchCount += 1
			result.scoreA += SameBrainLogic.MATCH_POINTS
			result.scoreB += SameBrainLogic.MATCH_POINTS
		else
			if SameBrainLogic.isAnswered(ai) then
				if vetoByB[i] then
					result.vetoedA[i] = true
				else
					result.bonusA[i] = true
					result.scoreA += SameBrainLogic.BONUS_POINTS
				end
			end
			if SameBrainLogic.isAnswered(bi) then
				if vetoByA[i] then
					result.vetoedB[i] = true
				else
					result.bonusB[i] = true
					result.scoreB += SameBrainLogic.BONUS_POINTS
				end
			end
		end
	end
	result.sync = math.floor(result.matchCount / SameBrainLogic.PER_DAY * 100 + 0.5)
	return result
end

return SameBrainLogic
