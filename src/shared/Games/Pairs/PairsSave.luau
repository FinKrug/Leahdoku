--!strict
-- Connect the pairs' save blob (data.games.pairs.current): the board in progress, so leaving
-- and coming back (or switching devices) resumes. Pure Luau, never trusts its input.
--
-- current = {
--   seed = 123, size = 6, difficulty = "medium",  -- rebuilds the exact puzzle
--   lines = { "ABH", "", ... },                   -- one ZipGrid-encoded line per pair (<= 12)
--   stickers = { "chiikawa", ... },               -- character id per pair (<= 12), so the
--                                                 -- stickers stay put if she toggles characters
--   elapsed = 42,                                 -- seconds played
--   daily = "2026-12-25" | nil,                   -- set when this is that day's daily
-- }
-- Lines are only checked for shape here; PairsRules.fromSave drops anything that breaks the
-- rules for the rebuilt puzzle.

local ZipGrid = require(script.Parent.Parent.Zip.ZipGrid)

export type Current = {
	seed: number,
	size: number,
	difficulty: string,
	lines: { string },
	stickers: { string },
	elapsed: number,
	daily: string?,
}

local PairsSave = {}

PairsSave.MIN_SIZE = 4
PairsSave.MAX_SIZE = 8
PairsSave.MAX_PAIRS = 12
PairsSave.MAX_ID_LENGTH = 64

local DIFFICULTIES = { easy = true, medium = true, hard = true }

local function isInt(v: any, lo: number, hi: number): boolean
	return type(v) == "number" and v == v and v % 1 == 0 and v >= lo and v <= hi
end

local function isDayKey(v: any): boolean
	return type(v) == "string" and #v == 10 and string.match(v, "^%d%d%d%d%-%d%d%-%d%d$") ~= nil
end

function PairsSave.sanitizeCurrent(raw: any): Current?
	if type(raw) ~= "table" then
		return nil
	end
	if not isInt(raw.seed, 0, 4294967295) then
		return nil
	end
	if not isInt(raw.size, PairsSave.MIN_SIZE, PairsSave.MAX_SIZE) then
		return nil
	end
	local size: number = raw.size
	local lines: { string } = {}
	if type(raw.lines) == "table" then
		for i = 1, PairsSave.MAX_PAIRS do
			local line = raw.lines[i]
			if line == nil then
				break
			end
			lines[i] = if ZipGrid.decode(line, size) then line else ""
		end
	end
	local stickers: { string } = {}
	if type(raw.stickers) == "table" then
		for i = 1, PairsSave.MAX_PAIRS do
			local id = raw.stickers[i]
			if type(id) ~= "string" or #id == 0 or #id > PairsSave.MAX_ID_LENGTH then
				break
			end
			stickers[i] = id
		end
	end
	local elapsed = if type(raw.elapsed) == "number" and raw.elapsed == raw.elapsed
		then math.clamp(math.floor(raw.elapsed), 0, 360000)
		else 0
	return {
		seed = raw.seed,
		size = size,
		difficulty = if DIFFICULTIES[raw.difficulty] then raw.difficulty else "medium",
		lines = lines,
		stickers = stickers,
		elapsed = elapsed,
		daily = if isDayKey(raw.daily) then raw.daily else nil,
	}
end

-- Review fix: a daily set aside while she plays unlimited, so starting Unlimited never loses
-- today's board. extra = { parkedDaily = Current? } (a Connect the pairs daily board, `daily` = its day).
-- Opening the Daily restores it (if it's today's) and clears it; recording the daily clears it;
-- a parked daily from a past day is dropped.
export type Extra = { parkedDaily: Current? }

function PairsSave.sanitizeExtra(raw: any): Extra?
	if type(raw) ~= "table" then
		return nil
	end
	local parked = PairsSave.sanitizeCurrent(raw.parkedDaily)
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
function PairsSave.park(extra: any, current: any, today: string): Extra?
	local cur = PairsSave.sanitizeCurrent(current)
	if not cur or cur.daily ~= today then
		return nil
	end
	local out = copyExtra(extra)
	out.parkedDaily = cur
	return out :: any
end

-- Review fix: today's parked daily, or nil (a parked daily from another day doesn't count).
function PairsSave.parkedFor(extra: any, today: string): Current?
	if type(extra) ~= "table" then
		return nil
	end
	local parked = PairsSave.sanitizeCurrent(extra.parkedDaily)
	if parked and parked.daily == today then
		return parked
	end
	return nil
end

-- Review fix: `extra` (a copy) without its parked daily; nil when nothing was parked.
function PairsSave.unpark(extra: any): Extra?
	if type(extra) ~= "table" or extra.parkedDaily == nil then
		return nil
	end
	local out = copyExtra(extra)
	out.parkedDaily = nil
	return out :: any
end

-- Review fix: the board to resume. A daily left unfinished on an earlier day comes back as an
-- unlimited board (no daily tag), so it records as unlimited and never as a late daily.
function PairsSave.forResume(current: Current, today: string): Current
	if current.daily == nil or current.daily == today then
		return current
	end
	local out = table.clone(current)
	out.daily = nil
	return out
end

return PairsSave
