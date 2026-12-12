--!strict
-- Word hive's save blob (see docs/GAMES.md). Pure Luau; never trusts its input. Only checks
-- shapes: the hive is rebuilt from its seed on resume and the screen drops any saved word that
-- isn't in it, and the score is always recomputed from the words (never stored).
--
-- current (the hive in progress):
--   { mode = "daily" | "unlimited" | "extra", day = "YYYY-MM-DD"?, of = "YYYY-MM-DD"?,
--     seed = n, easy = bool, found = { "WORD", ... }, bonus = { "WORD", ... }, hints = 0..3,
--     elapsed = seconds, recorded = bool }
--   recorded: this hive's result is already saved and she kept playing (after Genius).
--   mode "extra" = a daily she kept playing after it was recorded; its day is in `of` (not
--   `day`), so GameLobby treats it as a game to Continue rather than today's daily in progress.
-- extra (game-owned):
--   { parkedDaily = Current?,      a daily (or "extra") hive set aside while she plays unlimited
--                                  (Review fix: was `daily`; old saves are read from there too)
--     done = { day, found }? }     the words she found in her last finished daily (to show it)

local HiveSave = {}

local MAX_FOUND = 150
local MAX_BONUS = 80
local MAX_WORD = 15
local MAX_HINTS = 3
local MAX_ELAPSED = 360000

export type Done = { day: string, found: { string } }
export type Extra = { parkedDaily: Current?, done: Done? }

export type Current = {
	mode: string,
	day: string?,
	of: string?,
	seed: number,
	easy: boolean,
	found: { string },
	bonus: { string },
	hints: number,
	elapsed: number,
	recorded: boolean,
}

local function isDayKey(v: any): boolean
	return type(v) == "string" and #v == 10 and string.match(v, "^%d%d%d%d%-%d%d%-%d%d$") ~= nil
end

local function words(raw: any, cap: number): { string }
	local out: { string } = {}
	if type(raw) ~= "table" then
		return out
	end
	local seen: { [string]: boolean } = {}
	for i = 1, math.min(#raw, cap * 2) do
		local w = raw[i]
		if
			type(w) == "string"
			and #w >= 4
			and #w <= MAX_WORD
			and string.find(w, "[^A-Z]") == nil
			and not seen[w]
		then
			seen[w] = true
			table.insert(out, w)
			if #out >= cap then
				break
			end
		end
	end
	return out
end

function HiveSave.sanitizeCurrent(raw: any): Current?
	if type(raw) ~= "table" then
		return nil
	end
	local mode: string = raw.mode
	if mode ~= "daily" and mode ~= "unlimited" and mode ~= "extra" then
		return nil
	end
	local seed = raw.seed
	if not (type(seed) == "number" and seed % 1 == 0 and seed >= 0 and seed <= 4294967295) then
		return nil
	end
	local day: string? = nil
	local of: string? = nil
	if mode == "daily" then
		if not isDayKey(raw.day) then
			return nil
		end
		day = raw.day
	elseif mode == "extra" then
		if not isDayKey(raw.of) then
			return nil
		end
		of = raw.of
	end
	local rawHints = raw.hints
	local hints: number = if type(rawHints) == "number" and rawHints == rawHints
		then math.clamp(math.floor(rawHints), 0, MAX_HINTS)
		else 0
	local rawElapsed = raw.elapsed
	local elapsed: number = if type(rawElapsed) == "number" and rawElapsed == rawElapsed
		then math.clamp(math.floor(rawElapsed), 0, MAX_ELAPSED)
		else 0
	return {
		mode = mode :: string,
		day = day,
		of = of,
		seed = seed,
		easy = raw.easy == true,
		found = words(raw.found, MAX_FOUND),
		bonus = words(raw.bonus, MAX_BONUS),
		hints = hints,
		elapsed = elapsed,
		recorded = raw.recorded == true or mode == "extra",
	}
end

function HiveSave.sanitizeExtra(raw: any): Extra?
	if type(raw) ~= "table" then
		return nil
	end
	-- Review fix: the parked daily is `parkedDaily` in every game (GameLobby reads it); older
	-- saves kept it in `daily`.
	local rawParked = if raw.parkedDaily ~= nil then raw.parkedDaily else raw.daily
	local parked = HiveSave.sanitizeCurrent(rawParked)
	if parked and parked.mode == "unlimited" then
		parked = nil
	end
	local done: Done? = nil
	local d = raw.done
	if type(d) == "table" and isDayKey(d.day) then
		done = { day = d.day, found = words(d.found, MAX_FOUND) }
	end
	return { parkedDaily = parked, done = done }
end

-- Review fix: the hive to resume. A daily left unfinished on an earlier day comes back as an
-- unlimited hive (same seed and words, no daily tag), so it records as unlimited, never as a
-- late daily. A recorded daily she kept playing ("extra") is already recorded: unchanged.
function HiveSave.forResume(current: Current, today: string): Current
	if current.mode ~= "daily" or current.day == today then
		return current
	end
	local out = table.clone(current)
	out.mode = "unlimited"
	out.day = nil
	return out
end

return HiveSave
