--!strict
-- Word hive rules and puzzle generator (a Spelling Bee-style game). Pure Luau, no Roblox APIs.
--
-- A puzzle is 7 different letters, one of them the center. A word counts when it has 4+
-- letters, uses only hive letters (any letter can repeat), includes the center letter and is
-- in the counted word list (Words/WordsLists.hiveCore). Rarer real words are accepted as
-- "bonus words": they're kept in her list but score nothing, so ranks stay fair.
--
-- Scoring: a 4-letter word is 1 point, longer words score their length, and a pangram (uses
-- all 7 letters) earns 7 more.
--
-- Generator: every counted word is reduced to a 26-bit letter mask once (cached). Words with
-- exactly 7 different letters give the candidate hives. For a hive and center, the valid words
-- are the words whose mask is one of the 64 subsets of the hive that contain the center, so
-- counting a candidate is 64 table lookups. The seed drives every choice, so the same seed
-- always builds the same hive. S is never a letter (no plural floods): the word lists hold no
-- words with S at all.

local WordsLists = require(script.Parent.Parent.Words.WordsLists)
local WordsRng = require(script.Parent.Parent.Words.WordsRng)

local HiveEngine = {}

HiveEngine.MIN_WORD = 4
HiveEngine.MIN_WORDS = 20
HiveEngine.MAX_WORDS = 60
HiveEngine.MAX_SCORE = 280
HiveEngine.MAX_HINTS = 3
-- Easy hives (her first games): fewer words, mostly everyday ones.
HiveEngine.EASY_MIN_WORDS = 18
HiveEngine.EASY_MAX_WORDS = 42
HiveEngine.EASY_COMMON_RANK = 2500 -- a word is "everyday" if it's among the 2,500 most common
HiveEngine.EASY_COMMON_SHARE = 0.55
HiveEngine.EASY_MIN_SHORT = 8 -- at least this many 4-5 letter words

-- The practice hive: friendly letters, short everyday words, and the pangram PEACEFUL.
HiveEngine.PRACTICE_CENTER = "A"
HiveEngine.PRACTICE_OUTER = { "P", "E", "C", "F", "U", "L" }
HiveEngine.PRACTICE_PANGRAM = "PEACEFUL"

export type Rank = { name: string, fraction: number }

-- Progress ranks. Reaching "Nice" makes a daily count as won; "Queen Leah" is every word.
HiveEngine.RANKS = {
	{ name = "Beginner", fraction = 0 },
	{ name = "Good start", fraction = 0.05 },
	{ name = "Busy bee", fraction = 0.15 },
	{ name = "Nice", fraction = 0.30 },
	{ name = "Great", fraction = 0.45 },
	{ name = "Amazing", fraction = 0.58 },
	{ name = "Genius", fraction = 0.70 },
	{ name = "Queen Leah", fraction = 1 },
} :: { Rank }
HiveEngine.WIN_RANK = 4 -- index of "Nice"
HiveEngine.GENIUS_RANK = 7
HiveEngine.QUEEN_RANK = 8

export type Puzzle = {
	seed: number,
	easy: boolean,
	center: string,
	outer: { string }, -- the 6 other letters, in display order
	letters: string, -- all 7, center first
	words: { string }, -- every counted word, alphabetical
	wordSet: { [string]: boolean },
	pangrams: { string },
	maxScore: number,
}

export type Check = {
	ok: boolean, -- a counted word (bonus words are ok = false, bonus = true)
	reason: string?, -- "short" | "center" | "letters" | "notword" | "found" when not ok
	bonus: boolean,
	points: number,
	pangram: boolean,
	word: string,
}

---------------------------------------------------------------------------------------------
-- Index (built once)

type Index = {
	words: { string },
	rank: { [string]: number }, -- 1 = most common
	byMask: { [number]: { number } },
	pangramMasks: { number },
}

local index: Index? = nil

local A = string.byte("A")

local function letterBit(ch: string): number
	return bit32.lshift(1, string.byte(ch) - A)
end

local function maskOf(word: string): number
	local m = 0
	for i = 1, #word do
		m = bit32.bor(m, bit32.lshift(1, string.byte(word, i) - A))
	end
	return m
end
HiveEngine.maskOf = maskOf

local function bitCount(m: number): number
	local n = 0
	while m ~= 0 do
		m = bit32.band(m, m - 1)
		n += 1
	end
	return n
end

local function getIndex(): Index
	local cached = index
	if cached then
		return cached
	end
	local words = WordsLists.hiveCore()
	local rank: { [string]: number } = {}
	local byMask: { [number]: { number } } = {}
	local pangramMasks: { number } = {}
	for i, w in words do
		rank[w] = i
		local m = maskOf(w)
		local list = byMask[m]
		if list == nil then
			list = {}
			byMask[m] = list
			if bitCount(m) == 7 then
				table.insert(pangramMasks, m) -- first-seen order: stable for a given list
			end
		end
		table.insert(list, i)
	end
	local made = { words = words, rank = rank, byMask = byMask, pangramMasks = pangramMasks }
	index = made
	return made
end

-- Builds the index now (e.g. while a screen fades in) so the first puzzle is instant.
function HiveEngine.warm()
	getIndex()
end

---------------------------------------------------------------------------------------------
-- Scoring and ranks

local function isPangramWord(word: string): boolean
	return bitCount(maskOf(word)) == 7
end
HiveEngine.isPangram = isPangramWord

function HiveEngine.wordScore(word: string): number
	local base = if #word <= 4 then 1 else #word
	if isPangramWord(word) then
		base += 7
	end
	return base
end

-- Points needed for rank `i` in a hive worth `maxScore`.
function HiveEngine.rankThreshold(i: number, maxScore: number): number
	local rank = HiveEngine.RANKS[i]
	if not rank then
		return maxScore
	end
	if i == HiveEngine.QUEEN_RANK then
		return maxScore
	end
	local points = math.floor(rank.fraction * maxScore + 0.5)
	if i > 1 then
		points = math.max(points, 1) -- every rank past Beginner needs at least one word
	end
	return math.min(maxScore, points)
end

-- Index of the rank reached with `score` (1 = Beginner).
function HiveEngine.rankFor(score: number, maxScore: number): number
	local best = 1
	for i = 1, #HiveEngine.RANKS do
		if score >= HiveEngine.rankThreshold(i, maxScore) then
			best = i
		end
	end
	return best
end

function HiveEngine.rankName(i: number): string
	local rank = HiveEngine.RANKS[i]
	return if rank then rank.name else HiveEngine.RANKS[1].name
end

function HiveEngine.scoreOf(found: { string }): number
	local total = 0
	for _, w in found do
		total += HiveEngine.wordScore(w)
	end
	return total
end

---------------------------------------------------------------------------------------------
-- Building puzzles

local function lettersOfMask(m: number): { string }
	local out: { string } = {}
	for i = 0, 25 do
		if bit32.band(m, bit32.lshift(1, i)) ~= 0 then
			table.insert(out, string.char(A + i))
		end
	end
	return out
end

-- Word indices valid for hive `hiveMask` with center bit `centerBit`.
local function collect(idx: Index, hiveMask: number, centerBit: number): { number }
	local others: { number } = {}
	for i = 0, 25 do
		local bit = bit32.lshift(1, i)
		if bit ~= centerBit and bit32.band(hiveMask, bit) ~= 0 then
			table.insert(others, bit)
		end
	end
	local out: { number } = {}
	local count = #others
	for combo = 0, bit32.lshift(1, count) - 1 do
		local m = centerBit
		for j = 1, count do
			if bit32.band(combo, bit32.lshift(1, j - 1)) ~= 0 then
				m = bit32.bor(m, others[j])
			end
		end
		local list = idx.byMask[m]
		if list then
			for _, wi in list do
				table.insert(out, wi)
			end
		end
	end
	return out
end

local function makePuzzle(
	idx: Index,
	seed: number,
	easy: boolean,
	center: string,
	outer: { string },
	wordIds: { number }
): Puzzle
	local words: { string } = {}
	local wordSet: { [string]: boolean } = {}
	local pangrams: { string } = {}
	local maxScore = 0
	for _, wi in wordIds do
		local w = idx.words[wi]
		if not wordSet[w] then
			wordSet[w] = true
			table.insert(words, w)
			maxScore += HiveEngine.wordScore(w)
			if isPangramWord(w) then
				table.insert(pangrams, w)
			end
		end
	end
	table.sort(words)
	table.sort(pangrams)
	return {
		seed = seed,
		easy = easy,
		center = center,
		outer = outer,
		letters = center .. table.concat(outer),
		words = words,
		wordSet = wordSet,
		pangrams = pangrams,
		maxScore = maxScore,
	}
end

local function acceptable(idx: Index, wordIds: { number }, easy: boolean): (boolean, number)
	local n = #wordIds
	local lo = if easy then HiveEngine.EASY_MIN_WORDS else HiveEngine.MIN_WORDS
	local hi = if easy then HiveEngine.EASY_MAX_WORDS else HiveEngine.MAX_WORDS
	-- Distance from the wanted range, for the fallback.
	local miss = if n < lo then lo - n elseif n > hi then n - hi else 0
	if miss > 0 then
		return false, miss
	end
	local score = 0
	local common, short = 0, 0
	for _, wi in wordIds do
		local w = idx.words[wi]
		score += HiveEngine.wordScore(w)
		if wi <= HiveEngine.EASY_COMMON_RANK then
			common += 1
		end
		if #w <= 5 then
			short += 1
		end
	end
	if score > HiveEngine.MAX_SCORE then
		return false, (score - HiveEngine.MAX_SCORE) / 10
	end
	if easy then
		if common / n < HiveEngine.EASY_COMMON_SHARE or short < HiveEngine.EASY_MIN_SHORT then
			return false, 1
		end
	end
	return true, 0
end

-- The hive for a seed. Daily: seed = Schema.gameDaySeed("hive", dayKey). `easy` gives a
-- smaller hive of everyday words (her first games). Deterministic.
function HiveEngine.generate(seed: number, easy: boolean?): Puzzle
	local idx = getIndex()
	local isEasy = easy == true
	local rng = WordsRng.new(seed)
	local pangrams = idx.pangramMasks
	local best: { mask: number, center: string, ids: { number }, miss: number }? = nil
	for _ = 1, 300 do
		local m = pangrams[rng:int(1, #pangrams)]
		local letters = lettersOfMask(m)
		local center = letters[rng:int(1, #letters)]
		local ids = collect(idx, m, letterBit(center))
		local ok, miss = acceptable(idx, ids, isEasy)
		if ok then
			best = { mask = m, center = center, ids = ids, miss = 0 }
			break
		end
		if best == nil or miss < best.miss then
			best = { mask = m, center = center, ids = ids, miss = miss }
		end
	end
	local pick = best :: { mask: number, center: string, ids: { number }, miss: number }
	local outer: { string } = {}
	for _, ch in lettersOfMask(pick.mask) do
		if ch ~= pick.center then
			table.insert(outer, ch)
		end
	end
	rng:shuffle(outer)
	return makePuzzle(idx, seed, isEasy, pick.center, outer, pick.ids)
end

-- A hive from given letters (the practice puzzle).
function HiveEngine.fromLetters(center: string, outer: { string }): Puzzle
	local idx = getIndex()
	local c = string.upper(center)
	local m = letterBit(c)
	local list: { string } = {}
	for _, ch in outer do
		local up = string.upper(ch)
		m = bit32.bor(m, letterBit(up))
		table.insert(list, up)
	end
	return makePuzzle(idx, 0, true, c, list, collect(idx, m, letterBit(c)))
end

function HiveEngine.practice(): Puzzle
	return HiveEngine.fromLetters(HiveEngine.PRACTICE_CENTER, HiveEngine.PRACTICE_OUTER)
end

---------------------------------------------------------------------------------------------
-- Playing

function HiveEngine.normalize(word: string): string
	return string.upper((string.gsub(word, "[^%a]", "")))
end

-- Checks a word she entered. `found` is the set of words (counted and bonus) she already has.
function HiveEngine.check(puzzle: Puzzle, found: { [string]: boolean }, raw: string): Check
	local w = HiveEngine.normalize(raw)
	local function fail(reason: string): Check
		return { ok = false, reason = reason, bonus = false, points = 0, pangram = false, word = w }
	end
	if #w < HiveEngine.MIN_WORD then
		return fail("short")
	end
	if not string.find(w, puzzle.center, 1, true) then
		return fail("center")
	end
	local hiveMask = maskOf(puzzle.letters)
	if bit32.band(maskOf(w), bit32.bnot(hiveMask)) ~= 0 then
		return fail("letters")
	end
	if found[w] then
		return fail("found")
	end
	if puzzle.wordSet[w] then
		return {
			ok = true,
			bonus = false,
			points = HiveEngine.wordScore(w),
			pangram = isPangramWord(w),
			word = w,
		}
	end
	if WordsLists.isHiveBonus(w) then
		return { ok = false, bonus = true, points = 0, pangram = false, word = w }
	end
	return fail("notword")
end

-- A word she hasn't found yet, for a hint (the most common one, so hints feel fair).
function HiveEngine.hintWord(puzzle: Puzzle, found: { [string]: boolean }): string?
	local idx = getIndex()
	local best: string? = nil
	local bestRank = math.huge
	for _, w in puzzle.words do
		if not found[w] then
			local r = idx.rank[w] or math.huge
			if r < bestRank then
				best, bestRank = w, r
			end
		end
	end
	return best
end

-- How common a counted word is (1 = most common), or nil.
function HiveEngine.wordRank(word: string): number?
	return getIndex().rank[word]
end

return HiveEngine
