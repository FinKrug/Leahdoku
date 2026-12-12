--!strict
-- Leahdle's save blobs (see docs/GAMES.md). Pure Luau; never trusts its input. Only checks
-- shapes, so it never needs the word lists (the screen re-checks words when it resumes).
--
-- current (the game in progress):
--   { mode = "daily" | "unlimited", day = "YYYY-MM-DD"?, answer = "HEART",
--     guesses = { "CRANE", ... } (0-6), hint = 1..5?, elapsed = seconds }
-- extra (game-owned):
--   { recent = "CRANESLATE...",  recent unlimited answers, newest first, so they don't repeat
--     parkedDaily = Current?,    a daily in progress, set aside while she plays unlimited
--                                (Review fix: was `daily`; old saves are read from there too)
--     done = { day, guesses }? } her last finished daily's guesses, to show the board again

local LeahdleSave = {}

local MAX_GUESSES = 6
local MAX_RECENT = 150
local MAX_ELAPSED = 360000

export type Current = {
	mode: string,
	day: string?,
	answer: string,
	guesses: { string },
	hint: number?,
	elapsed: number,
}

export type Done = { day: string, guesses: { string } }
export type Extra = { recent: string, parkedDaily: Current?, done: Done? }

local function isWord(v: any): boolean
	return type(v) == "string" and #v == 5 and string.find(v, "[^A-Z]") == nil
end

local function isDayKey(v: any): boolean
	return type(v) == "string" and #v == 10 and string.match(v, "^%d%d%d%d%-%d%d%-%d%d$") ~= nil
end

function LeahdleSave.sanitizeCurrent(raw: any): Current?
	if type(raw) ~= "table" then
		return nil
	end
	local mode: string = raw.mode
	if mode ~= "daily" and mode ~= "unlimited" then
		return nil
	end
	if not isWord(raw.answer) then
		return nil
	end
	local day: string? = nil
	if mode == "daily" then
		if not isDayKey(raw.day) then
			return nil
		end
		day = raw.day
	end
	local guesses: { string } = {}
	if type(raw.guesses) == "table" then
		for i = 1, MAX_GUESSES do
			local g = raw.guesses[i]
			if not isWord(g) then
				break
			end
			table.insert(guesses, g)
		end
	end
	local rawHint = raw.hint
	local hint: number? = nil
	if type(rawHint) == "number" and rawHint % 1 == 0 and rawHint >= 1 and rawHint <= 5 then
		hint = rawHint
	end
	local rawElapsed = raw.elapsed
	local elapsed: number = if type(rawElapsed) == "number" and rawElapsed == rawElapsed
		then math.clamp(math.floor(rawElapsed), 0, MAX_ELAPSED)
		else 0
	return {
		mode = mode :: string,
		day = day,
		answer = raw.answer :: string,
		guesses = guesses,
		hint = hint,
		elapsed = elapsed,
	}
end

local function sanitizeDone(raw: any): Done?
	if type(raw) ~= "table" or not isDayKey(raw.day) or type(raw.guesses) ~= "table" then
		return nil
	end
	local guesses: { string } = {}
	for i = 1, MAX_GUESSES do
		local g = raw.guesses[i]
		if not isWord(g) then
			break
		end
		table.insert(guesses, g)
	end
	return { day = raw.day, guesses = guesses }
end

function LeahdleSave.sanitizeExtra(raw: any): Extra?
	if type(raw) ~= "table" then
		return nil
	end
	-- Keep whole 5-letter words only, newest first, capped.
	local words: { string } = {}
	local recent = raw.recent
	if type(recent) == "string" then
		for i = 1, #recent - 4, 5 do
			local w = string.sub(recent, i, i + 4)
			if not isWord(w) then
				break
			end
			table.insert(words, w)
			if #words >= MAX_RECENT then
				break
			end
		end
	end
	-- Review fix: the parked daily is `parkedDaily` in every game (GameLobby reads it); older
	-- saves kept it in `daily`.
	local rawParked = if raw.parkedDaily ~= nil then raw.parkedDaily else raw.daily
	local parked = LeahdleSave.sanitizeCurrent(rawParked)
	if parked and parked.mode ~= "daily" then
		parked = nil
	end
	return { recent = table.concat(words), parkedDaily = parked, done = sanitizeDone(raw.done) }
end

-- Review fix: the game to resume. A daily left unfinished on an earlier day comes back as an
-- unlimited game (same word, no daily tag), so it records as unlimited, never as a late daily.
function LeahdleSave.forResume(current: Current, today: string): Current
	if current.mode ~= "daily" or current.day == today then
		return current
	end
	local out = table.clone(current)
	out.mode = "unlimited"
	out.day = nil
	return out
end

return LeahdleSave
