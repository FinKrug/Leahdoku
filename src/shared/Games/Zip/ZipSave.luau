--!strict
-- Zip's save blob (data.games.zip.current): the board in progress, so leaving and coming back
-- (or switching devices) resumes. Pure Luau, never trusts its input.
--
-- current = {
--   seed = 123, size = 6, difficulty = "medium",   -- rebuilds the exact puzzle
--   path = "ABCI...",                              -- her path, ZipGrid.encode (<= 64 chars)
--   elapsed = 42,                                  -- seconds played
--   daily = "2026-12-25" | nil,                    -- set when this is that day's daily
-- }
-- The path is only checked for shape here; ZipRules.fromSave drops any part that breaks the
-- rules for the rebuilt puzzle.

local ZipGrid = require(script.Parent.ZipGrid)

export type Current = {
	seed: number,
	size: number,
	difficulty: string,
	path: string,
	elapsed: number,
	daily: string?,
}

local ZipSave = {}

ZipSave.MIN_SIZE = 4
ZipSave.MAX_SIZE = 8

local DIFFICULTIES = { easy = true, medium = true, hard = true }

local function isInt(v: any, lo: number, hi: number): boolean
	return type(v) == "number" and v == v and v % 1 == 0 and v >= lo and v <= hi
end

local function isDayKey(v: any): boolean
	return type(v) == "string" and #v == 10 and string.match(v, "^%d%d%d%d%-%d%d%-%d%d$") ~= nil
end

function ZipSave.sanitizeCurrent(raw: any): Current?
	if type(raw) ~= "table" then
		return nil
	end
	if not isInt(raw.seed, 0, 4294967295) then
		return nil
	end
	if not isInt(raw.size, ZipSave.MIN_SIZE, ZipSave.MAX_SIZE) then
		return nil
	end
	local size: number = raw.size
	local path = if ZipGrid.decode(raw.path, size) then raw.path :: string else ""
	local elapsed = if type(raw.elapsed) == "number" and raw.elapsed == raw.elapsed
		then math.clamp(math.floor(raw.elapsed), 0, 360000)
		else 0
	return {
		seed = raw.seed,
		size = size,
		difficulty = if DIFFICULTIES[raw.difficulty] then raw.difficulty else "medium",
		path = path,
		elapsed = elapsed,
		daily = if isDayKey(raw.daily) then raw.daily else nil,
	}
end

-- Review fix: a daily set aside while she plays unlimited, so starting Unlimited never loses
-- today's board. extra = { parkedDaily = Current? } (a Zip daily board, `daily` = its day).
-- Opening the Daily restores it (if it's today's) and clears it; recording the daily clears it;
-- a parked daily from a past day is dropped.
export type Extra = { parkedDaily: Current? }

function ZipSave.sanitizeExtra(raw: any): Extra?
	if type(raw) ~= "table" then
		return nil
	end
	local parked = ZipSave.sanitizeCurrent(raw.parkedDaily)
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
function ZipSave.park(extra: any, current: any, today: string): Extra?
	local cur = ZipSave.sanitizeCurrent(current)
	if not cur or cur.daily ~= today then
		return nil
	end
	local out = copyExtra(extra)
	out.parkedDaily = cur
	return out :: any
end

-- Review fix: today's parked daily, or nil (a parked daily from another day doesn't count).
function ZipSave.parkedFor(extra: any, today: string): Current?
	if type(extra) ~= "table" then
		return nil
	end
	local parked = ZipSave.sanitizeCurrent(extra.parkedDaily)
	if parked and parked.daily == today then
		return parked
	end
	return nil
end

-- Review fix: `extra` (a copy) without its parked daily; nil when nothing was parked.
function ZipSave.unpark(extra: any): Extra?
	if type(extra) ~= "table" or extra.parkedDaily == nil then
		return nil
	end
	local out = copyExtra(extra)
	out.parkedDaily = nil
	return out :: any
end

-- Review fix: the board to resume. A daily left unfinished on an earlier day comes back as an
-- unlimited board (no daily tag), so it records as unlimited and never as a late daily.
function ZipSave.forResume(current: Current, today: string): Current
	if current.daily == nil or current.daily == today then
		return current
	end
	local out = table.clone(current)
	out.daily = nil
	return out
end

return ZipSave
