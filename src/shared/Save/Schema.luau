--!strict
-- Save data shape, defaults and validation. Pure Luau (no Roblox APIs), shared by server
-- and client. The server runs every payload through these functions before storing it.
--
-- Leahdoku's fields (settings, current, stats, recent, daily) are the original version 1
-- shape. The other hub games live in `games[id]` (see docs/GAMES.md): generic stats and daily
-- results are cleaned here; each game's own blobs (`current`, `extra`) by its save module,
-- through GameSaves.
--
-- Streaks are unlimited: the `daily` maps keep only the newest MAX_DAILY days (for the UI and
-- partner summaries), so each streak also has a tiny stored "run" (`dailyRun`, `games[id].runs`,
-- see "Runs" below) that tracks the current block of consecutive days forever.

local Games = require(script.Parent.Parent.Config.Games)
local GameSaves = require(script.Parent.GameSaves)

local Schema = {}

Schema.VERSION = 1
Schema.MIN_SIZE = 4
Schema.MAX_SIZE = 10
Schema.MAX_RECENT = 50
Schema.MAX_ID_LENGTH = 64
Schema.MAX_DAILY = 60 -- daily results kept (newest days)
Schema.DIFFICULTIES = { "easy", "medium", "hard" }
Schema.MAX_RESULT_TIME = 360000 -- seconds (100 hours)
Schema.MAX_SCORE = 1000000
Schema.MAX_GRID = 64 -- characters in a result's grid string
Schema.MAX_RUN_DAYS = 100000 -- longest run kept (about 270 years: never reached, just a cap)
-- The daily puzzle changes at midnight US Central time (UTC-6; ignores daylight saving).
Schema.DAY_OFFSET_SECONDS = -6 * 3600

export type Settings = {
	playStyle: string,
	autoX: boolean,
	sound: boolean,
	music: boolean, -- background music (added later: old saves get true)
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

-- One finished game of a hub game (any game but Leahdoku).
export type GameResult = {
	time: number, -- whole seconds
	won: boolean, -- false = gave up / failed (e.g. Leahdle out of guesses)
	score: number?, -- points, moves, guesses... (Config/Games scoreLabel)
	grid: string?, -- up to 64 chars of [A-Za-z0-9._-] (e.g. Leahdle colors)
}

export type GameStats = {
	played: number,
	won: number,
	bestTime: number?, -- fastest won game
	bestScore: number?, -- highest score (lowest for lowerScoreIsBetter games, won only)
}

-- A run: the current block of consecutive days (Schema.dayNumber values, start <= last) that
-- counts toward a streak. Unlike the 60-day `daily` maps it never forgets, so streaks are
-- unlimited. Updated whenever a day's FIRST daily result is applied (Schema.extendRun) and
-- repaired from the daily map on every sanitize (so old saves get one too).
export type Run = { start: number, last: number }

-- A hub game's runs. `played`: days with any daily result (the together streak counts a day
-- when both have a result, won or not). `won`: days with a won daily result (my own streak).
-- nil = no such day yet.
export type GameRuns = { played: Run?, won: Run? }

export type GameSave = {
	stats: GameStats,
	daily: { [string]: GameResult }, -- day key -> first result that day, newest 60 days
	runs: GameRuns, -- unlimited streak runs (see Run)
	current: any?, -- the game in progress (the game's <Name>Save.sanitizeCurrent)
	extra: any?, -- game-owned state (the game's <Name>Save.sanitizeExtra)
	seenHelp: boolean, -- how-to-play shown once
}

-- What the other player sees of one hub game.
export type GameSummary = {
	stats: GameStats,
	daily: { [string]: GameResult },
	runs: GameRuns,
	public: any?, -- the game's <Name>Save.publicExtra(extra)
}

export type Data = {
	version: number,
	seenWelcome: boolean,
	settings: Settings,
	current: Current?,
	stats: Stats,
	recent: { Solve },
	daily: { [string]: number }, -- day key -> solve time in seconds (first solve that day)
	dailyRun: Run?, -- Leahdoku's run: consecutive days with a daily solve (unlimited streak)
	games: { [string]: GameSave }, -- every hub game except Leahdoku (Games.saveIds)
}

-- What one player can see of the other (built by the server from the other's save).
export type Summary = {
	solved: number,
	bestTimes: { [string]: number },
	solvedBySize: { [string]: number },
	daily: { [string]: number },
	dailyRun: Run?,
	lastSolveAt: number,
	games: { [string]: GameSummary },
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
-- Counts only what the maps keep (at most MAX_DAILY days): screens use togetherStreakFor
-- (unlimited, from dailyRun); this stays as its fallback for data without runs.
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

-- FNV-1a hash of a string, as a seed in 1..2147483646.
local function hashSeed(text: string): number
	local h = 2166136261
	for i = 1, #text do
		h = bit32.bxor(h, string.byte(text, i))
		h = (h * 16777619) % 4294967296
	end
	return (h % 2147483646) + 1
end

-- A stable seed for a day key, so both players get the same daily puzzle (FNV-1a hash).
function Schema.daySeed(key: string): number
	return hashSeed(key)
end

-- The daily seed for a hub game: the same for both players, different for every game and day.
-- (Leahdoku keeps daySeed.)
function Schema.gameDaySeed(gameId: string, key: string): number
	return hashSeed(gameId .. "|" .. key)
end

-- My streak in one hub game: days in a row with a won daily result, counting back from today.
-- If today has no result yet, it counts up to yesterday (it only breaks once a day is missed
-- or lost). Returns (streak, doneToday).
-- Map-based, so at most MAX_DAILY days: screens use gameStreakFor (unlimited, from the runs).
function Schema.gameStreak(daily: { [string]: GameResult }, today: string): (number, boolean)
	local day = Schema.dayNumber(today)
	local todays = daily[today]
	if todays == nil then
		day -= 1
	elseif not todays.won then
		return 0, true
	end
	local streak = 0
	for _ = 1, Schema.MAX_DAILY do
		local result = daily[Schema.dayKeyFromNumber(day)]
		if result == nil or not result.won then
			break
		end
		streak += 1
		day -= 1
	end
	return streak, todays ~= nil
end

-- Together streak for one hub game: days in a row BOTH players have a daily result (won or
-- not). Like togetherStreak, today still pending counts up to yesterday.
-- Returns (streak, bothDoneToday).
-- Map-based, so at most MAX_DAILY days: screens use togetherGameStreakFor (unlimited, runs).
function Schema.togetherGameStreak(
	mine: { [string]: GameResult },
	theirs: { [string]: GameResult },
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

------------------------------------------------------------------------------------------------
-- Runs: unlimited streaks
--
-- The map-based streak functions above can only count what the `daily` maps keep (60 days).
-- A Run (type above) stores the current block of consecutive days as two day numbers instead,
-- so a streak keeps growing forever. The maps stay as they are; runs sit next to them:
--   data.dailyRun            Leahdoku: days with a daily solve
--   games[id].runs.played    days with any daily result
--   games[id].runs.won       days with a won daily result
-- The *For functions below (gameStreakFor, togetherGameStreakFor, togetherStreakFor) take whole
-- saves / summaries and use the runs, falling back to the map-based functions for data from an
-- older version that has no runs (sanitize also rebuilds missing runs from the maps).

-- Sane range for a run's day numbers: 2000-01-01 .. 2200-01-01.
Schema.MIN_RUN_DAY = Schema.dayNumber("2000-01-01")
Schema.MAX_RUN_DAY = Schema.dayNumber("2200-01-01")

-- The day number of a real calendar day key in the sane range, or nil. (isDayKey only checks
-- the pattern, so "2026-13-45" passes it; this doesn't.)
local function runDay(key: any): number?
	if not Schema.isDayKey(key) then
		return nil
	end
	local n = Schema.dayNumber(key)
	if n < Schema.MIN_RUN_DAY or n > Schema.MAX_RUN_DAY or Schema.dayKeyFromNumber(n) ~= key then
		return nil
	end
	return n
end

local function covers(run: Run?, day: number): boolean
	return run ~= nil and run.start <= day and day <= run.last
end

-- Cleans a stored run: whole numbers in the sane range, start <= last, at most MAX_RUN_DAYS
-- long (a longer one keeps its newest days). Anything else (junk, strings, NaN...) is nil.
function Schema.sanitizeRun(raw: any): Run?
	if type(raw) ~= "table" then
		return nil
	end
	local start, last = raw.start, raw.last
	if
		not isInt(start, Schema.MIN_RUN_DAY, Schema.MAX_RUN_DAY)
		or not isInt(last, Schema.MIN_RUN_DAY, Schema.MAX_RUN_DAY)
		or start > last
	then
		return nil
	end
	return { start = math.max(start, last - Schema.MAX_RUN_DAYS + 1), last = last }
end

-- The run after day `day` (a day number) gets its FIRST counting result. Returns a new table
-- when it changes (the old one is never modified):
--   no run, or a gap after it (day > last + 1)  -> a new run of just that day
--   the next day (day == last + 1)              -> last = day
--   the day before it (day == start - 1)        -> start = day (a late result fills it in)
--   a day already inside, or an older day with a gap after it -> unchanged
function Schema.extendRun(run: Run?, day: number): Run?
	if not isInt(day, Schema.MIN_RUN_DAY, Schema.MAX_RUN_DAY) then
		return run
	end
	if run == nil or day > run.last + 1 then
		return { start = day, last = day }
	elseif day == run.last + 1 then
		return { start = math.max(run.start, day - Schema.MAX_RUN_DAYS + 1), last = day }
	elseif day == run.start - 1 and run.last - day < Schema.MAX_RUN_DAYS then
		return { start = day, last = run.last }
	end
	return run
end

-- Day numbers in a daily map: the days that count (`counts(result)`, or every day), and the
-- oldest day the map holds at all (the edge of what it remembers).
local function mapDays(
	map: { [string]: any },
	counts: ((any) -> boolean)?
): ({ [number]: boolean }, number?)
	local days: { [number]: boolean } = {}
	local oldest: number? = nil
	for key, value in map do
		local n = runDay(key)
		if n then
			if oldest == nil or n < (oldest :: number) then
				oldest = n
			end
			if counts == nil or counts(value) then
				days[n] = true
			end
		end
	end
	return days, oldest
end

local function isWon(result: any): boolean
	return result.won == true
end

-- Makes a (sanitized) stored run agree with what the daily map proves. The map always keeps
-- the newest days and the run is updated with every newest day, so:
--   * the run ends on the map's newest counting day (a stored run that ends anywhere else is
--     out of date or corrupt), and starts where that day's consecutive block starts;
--   * only when that block reaches the oldest day the map remembers can the run go back
--     further than the map: then the stored start is kept (that's how a streak passes 60 days),
--     if the stored run reaches into or right up to the block.
-- No counting day in the map: the stored run is kept only if it ended before the map's oldest
-- day (its days were trimmed away), else it's dropped. A missing stored run (an old save, or a
-- summary from an older server) is rebuilt from the map, which counts at most 60 days.
local function repairRun(stored: Run?, days: { [number]: boolean }, oldest: number?): Run?
	local newest: number? = nil
	for day in days do
		if newest == nil or day > (newest :: number) then
			newest = day
		end
	end
	if newest == nil then
		if stored and oldest and stored.last >= oldest then
			return nil
		end
		return stored
	end
	local last: number = newest :: number
	local start = last
	while days[start - 1] do
		start -= 1
	end
	if stored and start == oldest and stored.start < start and stored.last >= start - 1 then
		start = math.max(stored.start, last - Schema.MAX_RUN_DAYS + 1)
	end
	return { start = start, last = last }
end

-- Leahdoku's run, cleaned and checked against its (sanitized) daily map.
function Schema.sanitizeDailyRun(raw: any, daily: { [string]: number }): Run?
	local days, oldest = mapDays(daily, nil)
	return repairRun(Schema.sanitizeRun(raw), days, oldest)
end

-- A hub game's runs, cleaned and checked against its (sanitized) daily map.
function Schema.sanitizeGameRuns(raw: any, daily: { [string]: GameResult }): GameRuns
	local src = if type(raw) == "table" then raw else {}
	local played, oldest = mapDays(daily, nil)
	local won = mapDays(daily, isWon)
	return {
		played = repairRun(Schema.sanitizeRun(src.played), played, oldest),
		won = repairRun(Schema.sanitizeRun(src.won), won, oldest),
	}
end

local function copyRun(run: Run?): Run?
	return if run then { start = run.start, last = run.last } else nil
end

-- My streak from one run: its length if it reaches today or yesterday (today not done yet
-- doesn't break it), else 0. Returns (streak, hasToday). A day after today (a result recorded
-- with a clock running ahead) isn't counted yet.
function Schema.ownStreak(run: Run?, today: string): (number, boolean)
	if run == nil then
		return 0, false
	end
	local t = Schema.dayNumber(today)
	local last = math.min(run.last, t)
	if last < t - 1 or run.start > last then
		return 0, false
	end
	return last - run.start + 1, last == t
end

-- Together streak from two runs: days in a row both runs cover, counting back from today if
-- both have today, else from yesterday. Returns (streak, bothToday), like togetherStreak.
function Schema.togetherRunStreak(mine: Run?, theirs: Run?, today: string): (number, boolean)
	if mine == nil or theirs == nil then
		return 0, false
	end
	local t = Schema.dayNumber(today)
	local bothToday = covers(mine, t) and covers(theirs, t)
	local e = if bothToday then t else t - 1
	if mine.last < e or theirs.last < e or mine.start > e or theirs.start > e then
		return 0, bothToday
	end
	return e - math.max(mine.start, theirs.start) + 1, bothToday
end

-- True when a game save / summary has no usable runs although its map has results: data from
-- a version before runs existed (unsanitized), so the map-based functions are used instead.
local function gameRunsMissing(g: GameSave | GameSummary): boolean
	local runs = (g :: any).runs
	return type(runs) ~= "table" or (runs.played == nil and next(g.daily) ~= nil)
end

-- My streak in one hub game (unlimited): days in a row with a won daily result, counting back
-- from today (or yesterday while today has no result). Today's first result being a loss
-- breaks it at once. Takes the whole game save (or summary). Returns (streak, doneToday),
-- like gameStreak.
function Schema.gameStreakFor(g: GameSave | GameSummary, today: string): (number, boolean)
	if gameRunsMissing(g) then
		return Schema.gameStreak(g.daily, today)
	end
	local t = Schema.dayNumber(today)
	local played, won = g.runs.played, g.runs.won
	if covers(played, t) and not covers(won, t) then
		return 0, true -- today's (first) result was a loss
	end
	local streak = Schema.ownStreak(won, today)
	return streak, covers(played, t) or covers(won, t)
end

-- Together streak for one hub game (unlimited): days in a row both have a daily result, won
-- or not. Takes my game save and their game summary. Returns (streak, bothDoneToday), like
-- togetherGameStreak (which it falls back to when either side has no runs).
function Schema.togetherGameStreakFor(
	mine: GameSave | GameSummary,
	theirs: GameSave | GameSummary,
	today: string
): (number, boolean)
	if gameRunsMissing(mine) or gameRunsMissing(theirs) then
		return Schema.togetherGameStreak(mine.daily, theirs.daily, today)
	end
	return Schema.togetherRunStreak(mine.runs.played, theirs.runs.played, today)
end

-- Leahdoku's together streak (unlimited): days in a row both solved the daily. Takes my save
-- and their summary. Returns (streak, bothDoneToday), like togetherStreak (which it falls back
-- to when either side has solves but no dailyRun).
function Schema.togetherStreakFor(
	mine: Data | Summary,
	theirs: Data | Summary,
	today: string
): (number, boolean)
	local function missing(side: Data | Summary): boolean
		return side.dailyRun == nil and next(side.daily) ~= nil
	end
	if missing(mine) or missing(theirs) then
		return Schema.togetherStreak(mine.daily, theirs.daily, today)
	end
	return Schema.togetherRunStreak(mine.dailyRun, theirs.dailyRun, today)
end

function Schema.defaultSettings(): Settings
	return {
		playStyle = "classic",
		autoX = false,
		sound = true,
		music = true,
		haptics = true,
		pieceMode = "mixPieces",
		favorite = "chiikawa",
		disabled = {},
		lastSize = 6,
		difficulty = "medium",
	}
end

function Schema.defaultGameSave(): GameSave
	return {
		stats = { played = 0, won = 0, bestTime = nil, bestScore = nil },
		daily = {},
		runs = { played = nil, won = nil },
		current = nil,
		extra = nil,
		seenHelp = false,
	}
end

local function defaultGames(): { [string]: GameSave }
	local games: { [string]: GameSave } = {}
	for _, id in Games.saveIds do
		games[id] = Schema.defaultGameSave()
	end
	return games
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
		dailyRun = nil,
		games = defaultGames(),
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
	if type(raw.music) == "boolean" then
		s.music = raw.music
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

------------------------------------------------------------------------------------------------
-- Hub games

-- A whole number from any number (floored and clamped), or nil for anything else / NaN.
local function wholeNumber(v: any, lo: number, hi: number): number?
	if type(v) ~= "number" or v ~= v then
		return nil
	end
	return math.clamp(math.floor(v), lo, hi)
end

-- Cleans one game result. Returns nil when it can't be used (`won` must be a boolean; a missing
-- time counts as 0). Fields other than time / won / score / grid are dropped.
function Schema.sanitizeGameResult(raw: any): GameResult?
	if type(raw) ~= "table" or type(raw.won) ~= "boolean" then
		return nil
	end
	local time: number? = if raw.time == nil
		then 0
		else wholeNumber(raw.time, 0, Schema.MAX_RESULT_TIME)
	if time == nil then
		return nil
	end
	local grid = raw.grid
	if
		type(grid) ~= "string"
		or #grid == 0
		or #grid > Schema.MAX_GRID
		or string.find(grid, "[^%w%._%-]")
	then
		grid = nil
	end
	return {
		time = time,
		won = raw.won,
		score = wholeNumber(raw.score, 0, Schema.MAX_SCORE),
		grid = grid,
	}
end

local function sanitizeGameStats(raw: any): GameStats
	local stats: GameStats = { played = 0, won = 0, bestTime = nil, bestScore = nil }
	if type(raw) ~= "table" then
		return stats
	end
	stats.played = if isInt(raw.played, 0, 1e9) then raw.played else 0
	stats.won = if isInt(raw.won, 0, 1e9) then raw.won else 0
	stats.bestTime = if isInt(raw.bestTime, 0, Schema.MAX_RESULT_TIME) then raw.bestTime else nil
	stats.bestScore = if isInt(raw.bestScore, 0, Schema.MAX_SCORE) then raw.bestScore else nil
	return stats
end

-- Keeps valid day keys with valid results, newest Schema.MAX_DAILY days only.
function Schema.sanitizeGameDaily(raw: any): { [string]: GameResult }
	local out: { [string]: GameResult } = {}
	if type(raw) ~= "table" then
		return out
	end
	local keys: { string } = {}
	local clean: { [string]: GameResult } = {}
	for k, v in raw do
		if Schema.isDayKey(k) then
			local result = Schema.sanitizeGameResult(v)
			if result then
				clean[k] = result
				table.insert(keys, k)
			end
		end
		if #keys > 1000 then
			break
		end
	end
	table.sort(keys, function(a: string, b: string)
		return a > b
	end)
	for i = 1, math.min(#keys, Schema.MAX_DAILY) do
		out[keys[i]] = clean[keys[i]]
	end
	return out
end

-- Cleans one stored game save. The game's own blobs go through its save module (a stored blob
-- is kept as plain data if that module can't load; see GameSaves.restore).
function Schema.sanitizeGameSave(id: string, raw: any): GameSave
	local g = Schema.defaultGameSave()
	if type(raw) ~= "table" then
		return g
	end
	g.stats = sanitizeGameStats(raw.stats)
	g.daily = Schema.sanitizeGameDaily(raw.daily)
	g.runs = Schema.sanitizeGameRuns(raw.runs, g.daily) -- rebuilt from `daily` if missing
	g.current = GameSaves.restore("current", id, raw.current)
	g.extra = GameSaves.restore("extra", id, raw.extra)
	g.seenHelp = raw.seenHelp == true
	return g
end

-- Every registered hub game gets an entry; unknown ids are dropped.
function Schema.sanitizeGames(raw: any): { [string]: GameSave }
	local games: { [string]: GameSave } = {}
	local src = if type(raw) == "table" then raw else {}
	for _, id in Games.saveIds do
		games[id] = Schema.sanitizeGameSave(id, src[id])
	end
	return games
end

-- Applies a finished hub game: stats (played +1, won +1 if won, best time if won and faster,
-- best score if better), the day's result if `raw.daily` is a day key that has none yet (and is
-- no more than a day ahead of `now`, so a wrong clock can't plant far-future days), and clears
-- the game in progress. `raw` = { daily = day key?, time, won, score?, grid? }.
-- The day's first result also extends the game's runs (played; won too if won), so streaks
-- are unlimited. Server (Handlers) and client (DataClient) both call this, so both agree.
-- Returns (applied, isBest). isBest is about the score for scored games, else the time.
function Schema.applyGameResult(data: Data, gameId: any, raw: any, now: number): (boolean, boolean)
	if not Games.usesGameSave(gameId) then
		return false, false
	end
	local result = Schema.sanitizeGameResult(raw)
	if result == nil then
		return false, false
	end
	local def = Games.byId[gameId]
	local g = data.games[gameId]
	if g == nil then
		g = Schema.defaultGameSave()
		data.games[gameId] = g
	end
	local stats = g.stats
	stats.played = math.min(stats.played + 1, 1e9)
	if result.won then
		stats.won = math.min(stats.won + 1, 1e9)
	end

	local timeBest = false
	if result.won and (stats.bestTime == nil or result.time < (stats.bestTime :: number)) then
		stats.bestTime = result.time
		timeBest = true
	end
	local scoreBest = false
	local score = result.score
	if score ~= nil then
		local best = stats.bestScore
		if def.lowerScoreIsBetter then
			scoreBest = result.won and (best == nil or score < best)
		else
			scoreBest = best == nil or score > best
		end
		if scoreBest then
			stats.bestScore = score
		end
	end

	local day = raw.daily
	if
		Schema.isDayKey(day)
		and g.daily[day] == nil
		and Schema.dayNumber(day) <= Schema.dayNumber(Schema.dayKey(now)) + 1
	then
		g.daily[day] = result
		g.daily = Schema.sanitizeGameDaily(g.daily)
		-- Runs (unlimited streaks): only a result the map kept (not one older than the newest
		-- MAX_DAILY days) counts, so "first result of the day" holds for runs too.
		local n = runDay(day)
		if n and g.daily[day] ~= nil then
			if g.runs == nil then
				g.runs = {} :: GameRuns
			end
			g.runs.played = Schema.extendRun(g.runs.played, n)
			if result.won then
				g.runs.won = Schema.extendRun(g.runs.won, n)
			end
		end
	end
	g.current = nil
	local isBest = if def.scoreLabel and score ~= nil then scoreBest else timeBest
	return true, isBest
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
	data.dailyRun = Schema.sanitizeDailyRun(raw.dailyRun, data.daily) -- rebuilt if missing
	data.games = Schema.sanitizeGames(raw.games)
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
-- Hub games share their stats, daily results, runs and the game's publicExtra(extra), never
-- `current` or `extra` themselves. Leahdoku's dailyRun is shared too (together streaks).
function Schema.summarize(data: Data): Summary
	local last = data.recent[1]
	local games: { [string]: GameSummary } = {}
	for _, id in Games.saveIds do
		local g = data.games[id] or Schema.defaultGameSave()
		local daily: { [string]: GameResult } = {}
		for key, result in g.daily do
			daily[key] = table.clone(result)
		end
		local runs: GameRuns = g.runs or ({} :: GameRuns) -- (always set once sanitized)
		games[id] = {
			stats = table.clone(g.stats),
			daily = daily,
			runs = { played = copyRun(runs.played), won = copyRun(runs.won) },
			public = GameSaves.publicExtra(id, g.extra),
		}
	end
	return {
		solved = data.stats.solved,
		bestTimes = table.clone(data.stats.bestTimes),
		solvedBySize = table.clone(data.stats.solvedBySize),
		daily = table.clone(data.daily),
		dailyRun = copyRun(data.dailyRun),
		lastSolveAt = if last then last.at else 0,
		games = games,
	}
end

-- Cleans a summary that came over the network. Runs are checked against the summary's daily
-- maps like a save's; a summary from an older server without runs gets them rebuilt from the
-- maps (so its streaks count what the maps hold, as before).
function Schema.sanitizeSummary(raw: any): Summary?
	if type(raw) ~= "table" then
		return nil
	end
	local data = Schema.sanitize({ stats = raw, daily = raw.daily, dailyRun = raw.dailyRun })
	local games: { [string]: GameSummary } = {}
	local rawGames = if type(raw.games) == "table" then raw.games else {}
	for _, id in Games.saveIds do
		local g = rawGames[id]
		if type(g) ~= "table" then
			g = {}
		end
		local daily = Schema.sanitizeGameDaily(g.daily)
		games[id] = {
			stats = sanitizeGameStats(g.stats),
			daily = daily,
			runs = Schema.sanitizeGameRuns(g.runs, daily),
			public = GameSaves.sanitizePublic(id, g.public),
		}
	end
	return {
		solved = data.stats.solved,
		bestTimes = data.stats.bestTimes,
		solvedBySize = data.stats.solvedBySize,
		daily = data.daily,
		dailyRun = data.dailyRun,
		lastSolveAt = if isInt(raw.lastSolveAt, 0, 4102444800) then raw.lastSolveAt else 0,
		games = games,
	}
end

-- Applies a finished puzzle to the save: stats, recent list, daily result (and dailyRun),
-- clears the board. `now` is a unix timestamp. Returns true if it was a new best time for that
-- size. Server (Handlers.RecordSolve) and client (DataClient) both call this.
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
	-- The first solve of a day's daily puzzle is that day's result. Like hub games, a day more
	-- than one day ahead of `now` is not recorded (a wrong clock can't plant far-future days,
	-- which would also reset dailyRun); the solve itself still counts.
	local day = solve.daily
	if
		day
		and data.daily[day] == nil
		and Schema.dayNumber(day) <= Schema.dayNumber(Schema.dayKey(now)) + 1
	then
		data.daily[day] = solve.time
		data.daily = Schema.sanitizeDaily(data.daily)
		-- dailyRun (unlimited streak): only a day the map kept counts (see applyGameResult).
		local n = runDay(day)
		if n and data.daily[day] ~= nil then
			data.dailyRun = Schema.extendRun(data.dailyRun, n)
		end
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
