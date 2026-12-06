--!strict
-- Save data shape, defaults and validation. Pure Luau (no Roblox APIs), shared by server
-- and client. The server runs every payload through these functions before storing it.

local Schema = {}

Schema.VERSION = 1
Schema.MIN_SIZE = 4
Schema.MAX_SIZE = 10
Schema.MAX_RECENT = 50
Schema.MAX_ID_LENGTH = 64
Schema.MAX_DAILY = 60 -- daily results kept (newest days)
Schema.DIFFICULTIES = { "easy", "medium", "hard" }
-- The daily puzzle changes at midnight US Central time (UTC-6; ignores daylight saving).
Schema.DAY_OFFSET_SECONDS = -6 * 3600

export type Settings = {
	playStyle: string,
	autoX: boolean,
	sound: boolean,
	haptics: boolean,
	pieceMode: string,
	favorite: string,
	disabled: { string },
	lastSize: number,
	difficulty: string, -- "easy" | "medium" | "hard": what new puzzles are generated as
}

export type Current = {
	seed: number,
	size: number,
	marks: string,
	elapsed: number,
	hearts: number,
	characters: { string },
	daily: string?, -- day key ("2026-12-25") when this board is that day's daily puzzle
}

export type Solve = { seed: number, size: number, time: number, at: number, daily: string? }

export type Stats = {
	solved: number,
	bestTimes: { [string]: number },
	solvedBySize: { [string]: number },
}

export type Data = {
	version: number,
	seenWelcome: boolean,
	settings: Settings,
	current: Current?,
	stats: Stats,
	recent: { Solve },
	daily: { [string]: number }, -- day key -> solve time in seconds (first solve that day)
}

-- What one player can see of the other (built by the server from the other's save).
export type Summary = {
	solved: number,
	bestTimes: { [string]: number },
	solvedBySize: { [string]: number },
	daily: { [string]: number },
	lastSolveAt: number,
}

local PLAY_STYLES = { classic = true, relaxed = true }
local PIECE_MODES = { mixPieces = true, mixBoards = true, favorite = true }
local DIFFICULTY_SET = { easy = true, medium = true, hard = true }

local function isInt(v: any, lo: number, hi: number): boolean
	return type(v) == "number" and v == v and v % 1 == 0 and v >= lo and v <= hi
end

local function shortString(v: any): boolean
	return type(v) == "string" and #v > 0 and #v <= Schema.MAX_ID_LENGTH
end

-- "YYYY-MM-DD"
function Schema.isDayKey(v: any): boolean
	return type(v) == "string" and #v == 10 and string.match(v, "^%d%d%d%d%-%d%d%-%d%d$") ~= nil
end

-- The day key for a unix time (the daily puzzle's "today").
function Schema.dayKey(now: number): string
	return os.date("!%Y-%m-%d", math.floor(now) + Schema.DAY_OFFSET_SECONDS) :: string
end

-- Days since 1970-01-01 for a day key (civil calendar math, no time zones involved).
function Schema.dayNumber(key: string): number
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

-- The day key for a day number (inverse of dayNumber).
function Schema.dayKeyFromNumber(days: number): string
	return os.date("!%Y-%m-%d", days * 86400) :: string
end

-- Together streak: how many days in a row BOTH players solved the daily puzzle, counting back
-- from today. If today isn't finished by both yet, the streak still counts up to yesterday
-- (it only breaks once a whole day is missed). Returns (streak, bothDoneToday).
function Schema.togetherStreak(
	mine: { [string]: number },
	theirs: { [string]: number },
	today: string
): (number, boolean)
	local day = Schema.dayNumber(today)
	local bothToday = mine[today] ~= nil and theirs[today] ~= nil
	if not bothToday then
		day -= 1
	end
	local streak = 0
	for _ = 1, Schema.MAX_DAILY do
		local key = Schema.dayKeyFromNumber(day)
		if mine[key] == nil or theirs[key] == nil then
			break
		end
		streak += 1
		day -= 1
	end
	return streak, bothToday
end

-- A stable seed for a day key, so both players get the same daily puzzle (FNV-1a hash).
function Schema.daySeed(key: string): number
	local h = 2166136261
	for i = 1, #key do
		h = bit32.bxor(h, string.byte(key, i))
		h = (h * 16777619) % 4294967296
	end
	return (h % 2147483646) + 1
end

function Schema.defaultSettings(): Settings
	return {
		playStyle = "classic",
		autoX = false,
		sound = true,
		haptics = true,
		pieceMode = "mixPieces",
		favorite = "chiikawa",
		disabled = {},
		lastSize = 6,
		difficulty = "medium",
	}
end

function Schema.defaults(): Data
	return {
		version = Schema.VERSION,
		seenWelcome = false,
		settings = Schema.defaultSettings(),
		current = nil,
		stats = { solved = 0, bestTimes = {}, solvedBySize = {} },
		recent = {},
		daily = {},
	}
end

function Schema.sanitizeSettings(raw: any): Settings
	local s = Schema.defaultSettings()
	if type(raw) ~= "table" then
		return s
	end
	if PLAY_STYLES[raw.playStyle] then
		s.playStyle = raw.playStyle
	end
	if type(raw.autoX) == "boolean" then
		s.autoX = raw.autoX
	end
	if type(raw.sound) == "boolean" then
		s.sound = raw.sound
	end
	if type(raw.haptics) == "boolean" then
		s.haptics = raw.haptics
	end
	if PIECE_MODES[raw.pieceMode] then
		s.pieceMode = raw.pieceMode
	end
	if shortString(raw.favorite) then
		s.favorite = raw.favorite
	end
	if type(raw.disabled) == "table" then
		local seen: { [string]: boolean } = {}
		for _, id in raw.disabled do
			if shortString(id) and not seen[id] and #s.disabled < 200 then
				seen[id] = true
				table.insert(s.disabled, id)
			end
		end
	end
	if isInt(raw.lastSize, Schema.MIN_SIZE, Schema.MAX_SIZE) then
		s.lastSize = raw.lastSize
	end
	if DIFFICULTY_SET[raw.difficulty] then
		s.difficulty = raw.difficulty
	end
	return s
end

-- Returns nil when the board is unusable (bad size, wrong marks length, ...).
function Schema.sanitizeCurrent(raw: any): Current?
	if type(raw) ~= "table" then
		return nil
	end
	if not isInt(raw.size, Schema.MIN_SIZE, Schema.MAX_SIZE) then
		return nil
	end
	if not isInt(raw.seed, 0, 4294967295) then
		return nil
	end
	local size: number = raw.size
	local marks = raw.marks
	if type(marks) ~= "string" or #marks ~= size * size or string.find(marks, "[^%.xp]") then
		return nil
	end
	local elapsed = if type(raw.elapsed) == "number" and raw.elapsed == raw.elapsed
		then math.clamp(math.floor(raw.elapsed), 0, 360000)
		else 0
	local hearts = if isInt(raw.hearts, 0, 10) then raw.hearts else 3
	local characters: { string } = {}
	if type(raw.characters) == "table" then
		for i = 1, size do
			local id = raw.characters[i]
			characters[i] = if shortString(id) then id else "chiikawa"
		end
	else
		for i = 1, size do
			characters[i] = "chiikawa"
		end
	end
	return {
		seed = raw.seed,
		size = size,
		marks = marks,
		elapsed = elapsed,
		hearts = hearts,
		characters = characters,
		daily = if Schema.isDayKey(raw.daily) then raw.daily else nil,
	}
end

local function sanitizeSolve(raw: any): Solve?
	if type(raw) ~= "table" then
		return nil
	end
	if
		not isInt(raw.size, Schema.MIN_SIZE, Schema.MAX_SIZE) or not isInt(raw.seed, 0, 4294967295)
	then
		return nil
	end
	if not isInt(raw.time, 0, 360000) then
		return nil
	end
	local at = if isInt(raw.at, 0, 4102444800) then raw.at else 0
	local daily = if Schema.isDayKey(raw.daily) then raw.daily else nil
	return { seed = raw.seed, size = raw.size, time = raw.time, at = at, daily = daily }
end

-- Cleans a whole save (from DataStore, or the client's local copy).
function Schema.sanitize(raw: any): Data
	local data = Schema.defaults()
	if type(raw) ~= "table" then
		return data
	end
	data.seenWelcome = raw.seenWelcome == true
	data.settings = Schema.sanitizeSettings(raw.settings)
	data.current = Schema.sanitizeCurrent(raw.current)
	if type(raw.stats) == "table" then
		local st = raw.stats
		data.stats.solved = if isInt(st.solved, 0, 1e9) then st.solved else 0
		for _, key in { "bestTimes", "solvedBySize" } do
			local src = st[key]
			if type(src) == "table" then
				for size = Schema.MIN_SIZE, Schema.MAX_SIZE do
					local v = src[tostring(size)]
					if isInt(v, 0, 1e9) then
						(data.stats :: any)[key][tostring(size)] = v
					end
				end
			end
		end
	end
	if type(raw.recent) == "table" then
		for _, r in raw.recent do
			local s = sanitizeSolve(r)
			if s and #data.recent < Schema.MAX_RECENT then
				table.insert(data.recent, s)
			end
		end
	end
	data.daily = Schema.sanitizeDaily(raw.daily)
	return data
end

-- Keeps valid day keys with valid times, newest Schema.MAX_DAILY days only.
function Schema.sanitizeDaily(raw: any): { [string]: number }
	local out: { [string]: number } = {}
	if type(raw) ~= "table" then
		return out
	end
	local keys: { string } = {}
	for k, v in raw do
		if Schema.isDayKey(k) and isInt(v, 0, 360000) then
			table.insert(keys, k)
		end
		if #keys > 1000 then
			break
		end
	end
	table.sort(keys, function(a: string, b: string)
		return a > b
	end)
	for i = 1, math.min(#keys, Schema.MAX_DAILY) do
		out[keys[i]] = raw[keys[i]]
	end
	return out
end

-- What the other player gets to see. `lastSolveAt` is 0 when nothing has been solved.
function Schema.summarize(data: Data): Summary
	local last = data.recent[1]
	return {
		solved = data.stats.solved,
		bestTimes = table.clone(data.stats.bestTimes),
		solvedBySize = table.clone(data.stats.solvedBySize),
		daily = table.clone(data.daily),
		lastSolveAt = if last then last.at else 0,
	}
end

-- Cleans a summary that came over the network.
function Schema.sanitizeSummary(raw: any): Summary?
	if type(raw) ~= "table" then
		return nil
	end
	local data = Schema.sanitize({ stats = raw, daily = raw.daily })
	return {
		solved = data.stats.solved,
		bestTimes = data.stats.bestTimes,
		solvedBySize = data.stats.solvedBySize,
		daily = data.daily,
		lastSolveAt = if isInt(raw.lastSolveAt, 0, 4102444800) then raw.lastSolveAt else 0,
	}
end

-- Applies a finished puzzle to the save: stats, recent list, daily result, clears the board.
-- `now` is a unix timestamp. Returns true if it was a new best time for that size.
function Schema.applySolve(data: Data, raw: any, now: number): boolean
	local solve = sanitizeSolve({
		seed = raw and raw.seed,
		size = raw and raw.size,
		time = raw and raw.time,
		at = now,
		daily = raw and raw.daily,
	})
	if not solve then
		return false
	end
	-- The first solve of a day's daily puzzle is that day's result.
	if solve.daily and data.daily[solve.daily] == nil then
		data.daily[solve.daily] = solve.time
		data.daily = Schema.sanitizeDaily(data.daily)
	end
	local key = tostring(solve.size)
	data.stats.solved += 1
	data.stats.solvedBySize[key] = (data.stats.solvedBySize[key] or 0) + 1
	local best = data.stats.bestTimes[key]
	local isBest = best == nil or solve.time < best
	if isBest then
		data.stats.bestTimes[key] = solve.time
	end
	table.insert(data.recent, 1, solve)
	while #data.recent > Schema.MAX_RECENT do
		table.remove(data.recent)
	end
	data.current = nil
	return isBest
end

return Schema
