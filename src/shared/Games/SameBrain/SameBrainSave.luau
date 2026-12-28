--!strict
-- Same Brain save data. Pure Luau (no Roblox APIs). Never trusts its input: every function
-- turns whatever arrives into a small, valid shape (or nil).
--
-- current (the round in progress, for resume):
--   { day = "2026-12-25", index = 1..11, answers = { string }, startedAt = unix, time = seconds }
--   `index` is the prompt being answered (one past the last = all answered, not yet submitted); `answers` holds
--   the index - 1 answers given so far. `startedAt` is when the current prompt's 25 s began
--   (0 = not shown yet). `time` is the seconds used on earlier prompts.
--
-- extra (kept in the player's own save, newest MAX_ROUNDS days):
--   { rounds = { [day] = { answers = { string x10 }, vetoes = { int }, submittedAt = unix,
--                          prompts = { string x10 }? } } }
--   `vetoes` are indexes (1..10) of the PARTNER's answers this player vetoed for that day.
--
-- public (what the partner may see; only fully submitted rounds, newest PUBLIC_ROUNDS):
--   { rounds = { [day] = { answers, vetoes, submittedAt, prompts?, matched? } } }
--   `matched` is added by the server (SameBrainServer) once both have played that day: the
--   prompts (1..10) where both answers mean the same thing. It's never stored in a save.

local SameBrainLogic = require(script.Parent.SameBrainLogic)

local SameBrainSave = {}

SameBrainSave.MAX_ROUNDS = 30
SameBrainSave.PUBLIC_ROUNDS = 8 -- today + the 7 days of history
SameBrainSave.MAX_PROMPT_CHARS = 60
SameBrainSave.MAX_BYTES = 12000 -- text kept in one rounds table (GameSaves' blob cap is 16000)
local MAX_SCAN = 400 -- keys looked at in one table before giving up on the rest
local MAX_TIME = 4102444800

export type Round = {
	answers: { string },
	vetoes: { number },
	submittedAt: number,
	prompts: { string }?,
	matched: { number }?, -- only in a partner's public view
}
export type Extra = { rounds: { [string]: Round } }
export type Current = {
	day: string,
	index: number,
	answers: { string },
	startedAt: number,
	time: number,
}

local function isInt(v: any, lo: number, hi: number): boolean
	return type(v) == "number" and v == v and v % 1 == 0 and v >= lo and v <= hi
end

local function cleanAnswers(raw: any, count: number): { string }
	local out: { string } = {}
	for i = 1, count do
		local v = if type(raw) == "table" then raw[i] else nil
		out[i] = SameBrainLogic.cleanAnswer(v)
	end
	return out
end

-- A sorted list of prompt indexes (1..count) without repeats: vetoes, matches.
local function cleanIndexes(raw: any, count: number): { number }
	local out: { number } = {}
	if type(raw) ~= "table" then
		return out
	end
	local seen: { [number]: boolean } = {}
	local scanned = 0
	for _, v in raw do
		scanned += 1
		if scanned > MAX_SCAN then
			break
		end
		if isInt(v, 1, count) and not seen[v] then
			seen[v] = true
			table.insert(out, v)
		end
	end
	table.sort(out)
	return out
end

local function cleanPrompts(raw: any, count: number): { string }?
	if type(raw) ~= "table" then
		return nil
	end
	local out: { string } = {}
	for i = 1, count do
		local p = raw[i]
		if type(p) ~= "string" then
			return nil
		end
		-- One character over the limit is kept so a prompt that's too long is refused below,
		-- not quietly cut.
		p = SameBrainLogic.cleanAnswer(p, SameBrainSave.MAX_PROMPT_CHARS + 1)
		local n = utf8.len(p) or #p
		if p == "" or n > SameBrainSave.MAX_PROMPT_CHARS then
			return nil
		end
		out[i] = p
	end
	return out
end

-- One round with `count` prompts (SameBrainLogic.countFor its day), or nil if unusable.
function SameBrainSave.sanitizeRound(raw: any, count: number): Round?
	if type(raw) ~= "table" or type(raw.answers) ~= "table" then
		return nil
	end
	return {
		answers = cleanAnswers(raw.answers, count),
		vetoes = cleanIndexes(raw.vetoes, count),
		submittedAt = if isInt(raw.submittedAt, 0, MAX_TIME) then raw.submittedAt else 0,
		prompts = cleanPrompts(raw.prompts, count),
	}
end

-- Valid rounds from a table keyed by day, newest `limit` days. `submittedOnly` keeps only
-- rounds with a submit time.
local function cleanRounds(raw: any, limit: number, submittedOnly: boolean): { [string]: Round }
	local out: { [string]: Round } = {}
	if type(raw) ~= "table" then
		return out
	end
	local keys: { string } = {}
	local cleaned: { [string]: Round } = {}
	local scanned = 0
	for k, v in raw do
		scanned += 1
		if scanned > MAX_SCAN then
			break
		end
		if SameBrainLogic.isDayKey(k) then
			local round = SameBrainSave.sanitizeRound(v, SameBrainLogic.countFor(k))
			if round and (not submittedOnly or round.submittedAt > 0) then
				cleaned[k] = round
				table.insert(keys, k)
			end
		end
	end
	table.sort(keys, function(a: string, b: string)
		return a > b
	end)
	-- Also stop at MAX_BYTES of text (newest rounds first). Answers are capped at 32 characters,
	-- but an emoji is 4 bytes, and GameSaves refuses a whole blob over ~16 KB of text: without
	-- this, a month of emoji answers made every later saveGameExtra fail, silently losing the
	-- new round (and the partner never seeing it). Dropping the oldest rounds is harmless.
	local bytes = 0
	for i = 1, math.min(#keys, limit) do
		local round = cleaned[keys[i]]
		local size = 64 -- the day key, field names and some slack
		for _, text in round.answers do
			size += #text
		end
		local prompts = round.prompts
		if prompts then
			for _, text in prompts do
				size += #text
			end
		end
		bytes += size
		if bytes > SameBrainSave.MAX_BYTES then
			break
		end
		out[keys[i]] = round
	end
	return out
end

-- Required by the contract: the round in progress, or nil if unusable.
function SameBrainSave.sanitizeCurrent(raw: any): Current?
	if type(raw) ~= "table" or not SameBrainLogic.isDayKey(raw.day) then
		return nil
	end
	if not isInt(raw.index, 1, SameBrainLogic.countFor(raw.day) + 1) then
		return nil
	end
	local index: number = raw.index
	return {
		day = raw.day,
		index = index,
		answers = cleanAnswers(raw.answers, index - 1),
		startedAt = if isInt(raw.startedAt, 0, MAX_TIME) then raw.startedAt else 0,
		time = if isInt(raw.time, 0, 3600) then raw.time else 0,
	}
end

function SameBrainSave.sanitizeExtra(raw: any): Extra?
	if type(raw) ~= "table" then
		return nil
	end
	return { rounds = cleanRounds(raw.rounds, SameBrainSave.MAX_ROUNDS, false) }
end

-- The partner's view: only rounds this player fully submitted, newest PUBLIC_ROUNDS days.
function SameBrainSave.publicExtra(extra: any): Extra?
	if type(extra) ~= "table" then
		return nil
	end
	return { rounds = cleanRounds(extra.rounds, SameBrainSave.PUBLIC_ROUNDS, true) }
end

-- Cleans a partner's public blob that came over the network (answers may be "(hidden)").
function SameBrainSave.sanitizePublic(raw: any): Extra
	if type(raw) ~= "table" then
		return { rounds = {} }
	end
	local rounds = cleanRounds(raw.rounds, SameBrainSave.PUBLIC_ROUNDS, true)
	for day, round in rounds do
		local matched = raw.rounds[day].matched
		if type(matched) == "table" then
			round.matched = cleanIndexes(matched, SameBrainLogic.countFor(day))
		end
	end
	return { rounds = rounds }
end

-- A copy of `extra` (any shape) with `round` stored for `day`, trimmed to MAX_ROUNDS.
function SameBrainSave.withRound(extra: any, day: string, round: any): Extra
	local base = SameBrainSave.sanitizeExtra(extra) or { rounds = {} }
	if SameBrainLogic.isDayKey(day) then
		base.rounds[day] = SameBrainSave.sanitizeRound(round, SameBrainLogic.countFor(day))
			or base.rounds[day]
	end
	return { rounds = cleanRounds(base.rounds, SameBrainSave.MAX_ROUNDS, false) }
end

-- A copy of `extra` with that day's vetoes replaced (no-op if the day has no round).
function SameBrainSave.withVetoes(extra: any, day: string, vetoes: any): Extra
	local base = SameBrainSave.sanitizeExtra(extra) or { rounds = {} }
	local round = base.rounds[day]
	if round then
		round.vetoes = cleanIndexes(vetoes, SameBrainLogic.countFor(day))
	end
	return base
end

return SameBrainSave
