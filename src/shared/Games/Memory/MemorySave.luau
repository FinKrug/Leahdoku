--!strict
-- Memory match save blob (data.games.memory.current). Pure Luau, never trusts its input: the
-- server and client both run every incoming blob through sanitizeCurrent.
--
-- Current = {
--   seed = 123,                 -- the deal's seed (daily: Schema.gameDaySeed("memory", day))
--   pairs = 8,                  -- 2..15
--   faces = { "usagi", ... },   -- sticker id per card (2 * pairs), each face an even number of
--                               -- times; saved so a resumed board never changes under her
--   matched = "..mm....",       -- "m" per matched card, "." otherwise (face-up cards aren't saved)
--   moves = 12, hints = 0, elapsed = 42,
--   mode = "daily" | "unlimited",
--   difficulty = "easy" | "medium" | "hard",
--   daily = "2026-12-25"?,      -- set when this is that day's daily board
-- }
-- A finished board (everything matched) is not "in progress", so it sanitizes to nil.

local MemorySave = {}

MemorySave.MIN_PAIRS = 2
MemorySave.MAX_PAIRS = 15
MemorySave.MAX_ID_LENGTH = 64

export type Current = {
	seed: number,
	pairs: number,
	faces: { string },
	matched: string,
	moves: number,
	hints: number,
	elapsed: number,
	mode: string,
	difficulty: string,
	daily: string?,
}

local MODES = { daily = true, unlimited = true }
local DIFFICULTIES = { easy = true, medium = true, hard = true }

local function isInt(v: any, lo: number, hi: number): boolean
	return type(v) == "number" and v == v and v % 1 == 0 and v >= lo and v <= hi
end

local function clampInt(v: any, lo: number, hi: number, default: number): number
	if type(v) ~= "number" or v ~= v or v == math.huge or v == -math.huge then
		return default
	end
	return math.clamp(math.floor(v), lo, hi)
end

local function isDayKey(v: any): boolean
	return type(v) == "string" and #v == 10 and string.match(v, "^%d%d%d%d%-%d%d%-%d%d$") ~= nil
end

local function isFaceId(v: any): boolean
	return type(v) == "string"
		and #v > 0
		and #v <= MemorySave.MAX_ID_LENGTH
		and string.find(v, "^[%w_%-]+$") ~= nil
end

function MemorySave.sanitizeCurrent(raw: any): Current?
	if type(raw) ~= "table" then
		return nil
	end
	if not isInt(raw.seed, 0, 4294967295) then
		return nil
	end
	if not isInt(raw.pairs, MemorySave.MIN_PAIRS, MemorySave.MAX_PAIRS) then
		return nil
	end
	local pairs: number = raw.pairs
	local count = pairs * 2

	-- Faces: exactly `count` valid ids (read by index only, so junk keys are ignored), and
	-- every face an even number of times so the cards can pair up.
	local rawFaces = raw.faces
	if type(rawFaces) ~= "table" then
		return nil
	end
	local faces: { string } = {}
	local tally: { [string]: number } = {}
	for i = 1, count do
		local id = rawFaces[i]
		if not isFaceId(id) then
			return nil
		end
		faces[i] = id
		tally[id] = (tally[id] or 0) + 1
	end
	if rawFaces[count + 1] ~= nil then
		return nil
	end
	for _, n in tally do
		if n % 2 ~= 0 then
			return nil
		end
	end

	-- Matched marks: one per card; matched cards of each face must pair up too.
	local matched = raw.matched
	if type(matched) ~= "string" or #matched ~= count or string.find(matched, "[^%.m]") then
		matched = string.rep(".", count)
	end
	local matchedTally: { [string]: number } = {}
	local matchedCount = 0
	for i = 1, count do
		if string.sub(matched, i, i) == "m" then
			matchedTally[faces[i]] = (matchedTally[faces[i]] or 0) + 1
			matchedCount += 1
		end
	end
	for _, n in matchedTally do
		if n % 2 ~= 0 then
			matched = string.rep(".", count) -- can't tell which pairs were real: start clean
			matchedCount = 0
			break
		end
	end
	if matchedCount >= count then
		return nil -- finished: nothing to resume
	end

	local mode = if MODES[raw.mode] then raw.mode else "unlimited"
	local daily = if mode == "daily" and isDayKey(raw.daily) then raw.daily else nil
	if mode == "daily" and not daily then
		mode = "unlimited"
	end

	return {
		seed = raw.seed,
		pairs = pairs,
		faces = faces,
		matched = matched,
		moves = clampInt(raw.moves, 0, 100000, 0),
		hints = clampInt(raw.hints, 0, 1000, 0),
		elapsed = clampInt(raw.elapsed, 0, 360000, 0),
		mode = mode,
		difficulty = if DIFFICULTIES[raw.difficulty] then raw.difficulty else "medium",
		daily = daily,
	}
end

-- Review fix: a daily set aside while she plays unlimited, so starting Unlimited never loses
-- today's board. extra = { parkedDaily = Current? } (a Memory match daily board, `daily` = its day).
-- Opening the Daily restores it (if it's today's) and clears it; recording the daily clears it;
-- a parked daily from a past day is dropped.
export type Extra = { parkedDaily: Current? }

function MemorySave.sanitizeExtra(raw: any): Extra?
	if type(raw) ~= "table" then
		return nil
	end
	local parked = MemorySave.sanitizeCurrent(raw.parkedDaily)
	return { parkedDaily = if parked and parked.daily then parked else nil }
end

local function copyExtra(extra: any): { [string]: any }
	local out: { [string]: any } = {}
	if type(extra) == "table" then
		for k, v in extra do
			out[k] = v
		end
	end
	return out
end

-- Review fix: `extra` (a copy, other fields kept) with `current` parked, when `current` is
-- today's daily; nil when there is nothing to park.
function MemorySave.park(extra: any, current: any, today: string): Extra?
	local cur = MemorySave.sanitizeCurrent(current)
	if not cur or cur.daily ~= today then
		return nil
	end
	local out = copyExtra(extra)
	out.parkedDaily = cur
	return out :: any
end

-- Review fix: today's parked daily, or nil (a parked daily from another day doesn't count).
function MemorySave.parkedFor(extra: any, today: string): Current?
	if type(extra) ~= "table" then
		return nil
	end
	local parked = MemorySave.sanitizeCurrent(extra.parkedDaily)
	if parked and parked.daily == today then
		return parked
	end
	return nil
end

-- Review fix: `extra` (a copy) without its parked daily; nil when nothing was parked.
function MemorySave.unpark(extra: any): Extra?
	if type(extra) ~= "table" or extra.parkedDaily == nil then
		return nil
	end
	local out = copyExtra(extra)
	out.parkedDaily = nil
	return out :: any
end

-- Review fix: the board to resume. A daily left unfinished on an earlier day comes back as an
-- unlimited board (no daily tag), so it records as unlimited and never as a late daily.
function MemorySave.forResume(current: Current, today: string): Current
	if current.daily == nil or current.daily == today then
		return current
	end
	local out = table.clone(current)
	out.daily = nil
	out.mode = "unlimited"
	return out
end

return MemorySave
