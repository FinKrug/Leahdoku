-- Unit tests for the games hub foundation: Config/Games, Save/GameSaves, the `games` part of
-- Save/Schema, the new Handlers, and SaveStore round trips with games. Runs in the plain Luau
-- CLI (tools/run_tests.sh copies the files into one folder and rewrites the requires).
--
-- Prints "GAMES SAVE PASS (n tests)" when everything passes; any failure stops with an error.

local Schema = require("./Schema")
local GameSaves = require("./GameSaves")
local Games = require("./Games")
local Characters = require("./Characters")
local Handlers = require("./Handlers")
local Fake = require("./FakeRoblox")
local SaveStore = require("./SaveStore")

local passed = 0
local function test(name: string, fn: () -> ())
	local ok, err = pcall(fn)
	if not ok then
		error(`FAIL {name}: {err}`, 0)
	end
	passed += 1
end

local function check(cond: any, msg: string)
	if not cond then
		error(msg, 2)
	end
end

local function deepEqual(a: any, b: any): boolean
	if type(a) ~= type(b) then
		return false
	end
	if type(a) ~= "table" then
		return a == b or (a ~= a and b ~= b)
	end
	for k, v in a do
		if not deepEqual(v, b[k]) then
			return false
		end
	end
	for k in b do
		if a[k] == nil then
			return false
		end
	end
	return true
end

local function count(t: { [any]: any }): number
	local n = 0
	for _ in t do
		n += 1
	end
	return n
end

local NOW = 1798254000 -- 2026-12-25 (US Central)
local TODAY = Schema.dayKey(NOW)

-- A fake save module, swapped in for "zip" (and others) by the tests that need one.
local fakeZip = {
	sanitizeCurrent = function(raw: any): any?
		if type(raw) ~= "table" or type(raw.cells) ~= "string" or #raw.cells > 100 then
			return nil
		end
		if raw.explode then
			error("boom")
		end
		return { cells = raw.cells, junk = raw.junk, big = raw.big }
	end,
	sanitizeExtra = function(raw: any): any?
		if type(raw) ~= "table" or type(raw.note) ~= "string" then
			return nil
		end
		return { note = string.sub(raw.note, 1, 20), secret = raw.secret }
	end,
	publicExtra = function(extra: any): any?
		return { note = extra.note }
	end,
}

local function withFake(id: string, module: any, fn: () -> ())
	GameSaves._setModule(id, module)
	local ok, err = pcall(fn)
	GameSaves._setModule(id, nil) -- reload the real module next time
	if not ok then
		error(err, 0)
	end
end

------------------------------------------------------------------------------------------------
-- Registry

test("registry lists the seven games in hub order", function()
	local ids = {}
	for _, def in Games.list do
		table.insert(ids, def.id)
	end
	check(
		table.concat(ids, ",") == "leahdoku,samebrain,leahdle,hive,zip,pairs,memory",
		"order: " .. table.concat(ids, ",")
	)
	local screens = {}
	for _, def in Games.list do
		table.insert(screens, def.screen)
	end
	check(
		table.concat(screens, ",") == "Game,SameBrain,Leahdle,Hive,Zip,Pairs,Memory",
		"screens: " .. table.concat(screens, ",")
	)
	check(Games.byId.leahdoku.lobby == "LeahdokuLobby", "Leahdoku has its own lobby")
	check(Games.byId.samebrain.hasUnlimited == false, "Same Brain is daily only")
end)

test("every game has a name, blurb, real icon, accent and three how-to cards", function()
	local seen = {}
	for _, def in Games.list do
		check(not seen[def.id], "duplicate id " .. def.id)
		seen[def.id] = true
		check(Games.byId[def.id] == def, "byId " .. def.id)
		check(#def.name > 0 and #def.blurb > 0 and #def.blurb <= 48, "name/blurb " .. def.id)
		check(Characters.byId[def.icon] ~= nil, `icon {def.icon} must be a character id`)
		check(def.accent >= 1 and def.accent <= 10 and def.accent % 1 == 0, "accent " .. def.id)
		check(#def.howTo == 3, "three cards for " .. def.id)
		for _, card in def.howTo do
			check(#card.title > 0 and #card.body > 0 and #card.body < 200, "card " .. def.id)
		end
		check(type(def.hasUnlimited) == "boolean" and type(def.hasPractice) == "boolean", "flags")
		check(type(def.hasHint) == "boolean", "hint flag " .. def.id)
	end
end)

test("saveIds are every game but Leahdoku, each with a save-module loader", function()
	check(table.concat(Games.saveIds, ",") == "samebrain,leahdle,hive,zip,pairs,memory", "ids")
	check(table.concat(GameSaves.loaderIds(), ",") == "hive,leahdle,memory,pairs,samebrain,zip", "loaders")
	check(Games.usesGameSave("zip") and not Games.usesGameSave("leahdoku"), "usesGameSave")
	check(not Games.usesGameSave("nope") and not Games.usesGameSave(5), "unknown ids")
	for _, id in Games.saveIds do
		check(GameSaves.available(id), `save module for {id} loads (stub or real)`)
	end
end)

test("result lines", function()
	check(Games.formatTime(102) == "1:42" and Games.formatTime(3723) == "1:02:03", "times")
	local zip, hive, memory = Games.byId.zip, Games.byId.hive, Games.byId.memory
	check(Games.describeResult(zip, { time = 102, won = true }) == "1:42", "zip")
	check(Games.describeResult(hive, { time = 0, won = true, score = 42 }) == "42 points", "hive")
	check(Games.describeResult(hive, { time = 9, won = true, score = 1 }) == "1 point", "singular")
	check(
		Games.describeResult(memory, { time = 102, won = true, score = 18 }) == "1:42 · 18 moves",
		"memory shows both"
	)
	check(Games.describeResult(hive, { time = 5, won = true }) == "0:05", "no score -> time")

	-- Review fix: plurals ("1 guesse" / "4 guesss" before).
	local leahdle = Games.byId.leahdle
	local function line(def: any, r: any, want: string)
		local got = Games.describeResult(def, r)
		check(got == want, `describeResult: got "{got}", want "{want}"`)
	end
	line(leahdle, { time = 0, won = true, score = 1 }, "1 guess")
	line(leahdle, { time = 0, won = true, score = 4 }, "4 guesses")
	line(leahdle, { time = 75, won = true, score = 4 }, "1:15 · 4 guesses")
	line(leahdle, { time = 75, won = true, score = 1 }, "1:15 · 1 guess")
	line(memory, { time = 30, won = true, score = 1 }, "0:30 · 1 move")
	line(memory, { time = 0, won = true, score = 0 }, "0 moves")
	line(hive, { time = 0, won = true, score = 0 }, "0 points")
	line(hive, { time = 0, won = true, score = 2 }, "2 points")
	-- Singular or plural labels both work.
	for label, want in { guess = "3 guesses", guesses = "3 guesses", move = "3 moves",
		moves = "3 moves", point = "3 points", points = "3 points" } do
		check(Games.countText(3, label) == want, `countText(3, {label})`)
	end
	check(Games.countText(1, "guess") == "1 guess", "countText(1, guess)")
	check(Games.countText(1, "points") == "1 point", "countText(1, points)")
end)

------------------------------------------------------------------------------------------------
-- Old saves

local function oldSave(): any
	return {
		version = 1,
		seenWelcome = true,
		settings = {
			playStyle = "relaxed",
			autoX = true,
			sound = false,
			haptics = true,
			pieceMode = "favorite",
			favorite = "usagi",
			disabled = { "sticker_01", "hamster_batman" },
			lastSize = 8,
			difficulty = "hard",
		},
		current = {
			seed = 99,
			size = 5,
			marks = string.rep(".", 20) .. "xxppx",
			elapsed = 42,
			hearts = 2,
			characters = { "a", "b", "c", "d", "e" },
			daily = "2026-12-24",
		},
		stats = { solved = 12, bestTimes = { ["6"] = 75, ["8"] = 300 }, solvedBySize = { ["6"] = 9, ["8"] = 3 } },
		recent = {
			{ seed = 1, size = 6, time = 75, at = 1765000000, daily = "2026-12-06" },
			{ seed = 2, size = 8, time = 300, at = 1764000000 },
		},
		daily = { ["2026-12-06"] = 140, ["2026-12-24"] = 99 },
	}
end

local OLD_FIELDS = { "version", "seenWelcome", "settings", "current", "stats", "recent", "daily" }

-- Old saves load with every field identical, except that settings gain `music` (added later,
-- on by default).
local function sameField(field: string, got: any, old: any): boolean
	if field == "settings" and old.music == nil then
		old = table.clone(old)
		old.music = true
	end
	return deepEqual(got, old)
end

test("a save from before the hub loads with every existing field identical", function()
	local raw = oldSave()
	local data: any = Schema.sanitize(raw)
	for _, field in OLD_FIELDS do
		check(sameField(field, data[field], raw[field]), `field {field} changed`)
	end
	check(type(data.games) == "table", "games added")
	for _, id in Games.saveIds do
		check(deepEqual(data.games[id], Schema.defaultGameSave()), `defaults for {id}`)
	end
	check(count(data.games) == #Games.saveIds, "one entry per hub game")
	-- And again: sanitizing a sanitized save changes nothing.
	check(deepEqual(Schema.sanitize(data), data), "sanitize is stable")
end)

test("the music setting is on by default, keeps off, and ignores junk", function()
	check(Schema.defaults().settings.music == true, "on by default")
	local raw = oldSave()
	check(Schema.sanitize(raw).settings.music == true, "old saves get music on")
	raw.settings.music = false
	check(Schema.sanitize(raw).settings.music == false, "off is kept")
	raw.settings.music = "loud"
	check(Schema.sanitize(raw).settings.music == true, "junk becomes the default")
end)

test("an old save survives a SaveStore load / save / load round trip", function()
	Fake.reset()
	local raw = oldSave()
	Fake.records["u_101"] = raw
	local data: any, handle = SaveStore.load(101)
	assert(handle, "handle")
	for _, field in OLD_FIELDS do
		check(sameField(field, data[field], raw[field]), `loaded field {field} changed`)
	end
	check(SaveStore.save(handle, data, true), "saved")
	local stored = Fake.records["u_101"]
	check(type(stored.games) == "table" and stored.games.zip ~= nil, "games stored")
	local again: any = SaveStore.load(101)
	for _, field in OLD_FIELDS do
		check(sameField(field, again[field], raw[field]), `reloaded field {field} changed`)
	end
end)

test("unknown game ids and Leahdoku's id are dropped from games", function()
	local data: any = Schema.sanitize({
		games = {
			zip = { seenHelp = true },
			leahdoku = { seenHelp = true },
			tetris = { stats = { played = 4 } },
			[5] = {},
		},
	})
	check(data.games.zip.seenHelp == true, "known id kept")
	check(data.games.leahdoku == nil and data.games.tetris == nil and data.games[5] == nil, "dropped")
	check(count(data.games) == #Games.saveIds, "exactly the registry ids")
	check(deepEqual(Schema.sanitize({ games = "junk" }).games, Schema.defaults().games), "junk")
end)

test("stored game saves are sanitized", function()
	local g: any = Schema.sanitizeGameSave("hive", {
		stats = { played = 5, won = "3", bestTime = -1, bestScore = 1e9 },
		daily = {
			[TODAY] = { time = 61.9, won = true, score = 7.5, grid = "GYB..", extra = "x" },
			["2026-12-24"] = { time = 10 }, -- no won
			bad = { time = 1, won = true },
		},
		seenHelp = "yes",
	})
	check(g.stats.played == 5 and g.stats.won == 0, "ints only")
	check(g.stats.bestTime == nil and g.stats.bestScore == nil, "out of range dropped")
	local r = g.daily[TODAY]
	check(r and r.time == 61 and r.score == 7 and r.grid == "GYB.." and r.extra == nil, "result")
	check(g.daily["2026-12-24"] == nil and g.daily.bad == nil, "bad results dropped")
	check(g.seenHelp == false, "seenHelp must be true")
end)

------------------------------------------------------------------------------------------------
-- Results

test("results are sanitized", function()
	check(Schema.sanitizeGameResult(nil) == nil and Schema.sanitizeGameResult(5) == nil, "junk")
	check(Schema.sanitizeGameResult({ time = 5 }) == nil, "won is required")
	check(Schema.sanitizeGameResult({ time = "5", won = true }) == nil, "time must be a number")
	check(Schema.sanitizeGameResult({ time = 0 / 0, won = true }) == nil, "NaN time")
	local r: any = Schema.sanitizeGameResult({ won = false })
	check(r and r.time == 0 and r.won == false, "missing time is 0")
	r = Schema.sanitizeGameResult({ time = 1e12, won = true, score = -5, grid = "bad grid!" })
	check(r.time == Schema.MAX_RESULT_TIME and r.score == 0 and r.grid == nil, "clamped")
	r = Schema.sanitizeGameResult({ time = math.huge, won = true, score = 0 / 0 })
	check(r.time == Schema.MAX_RESULT_TIME and r.score == nil, "inf and NaN")
	r = Schema.sanitizeGameResult({ time = 3, won = true, grid = string.rep("G", 65) })
	check(r.grid == nil, "grid too long")
	r = Schema.sanitizeGameResult({ time = 3, won = true, grid = "Gy_b.-9" })
	check(r.grid == "Gy_b.-9", "grid chars")
end)

test("recording results: stats, best time, first daily only, clears current", function()
	local data = Schema.defaults()
	data.games.zip.current = { cells = "x" }
	local applied, best = Schema.applyGameResult(data, "zip", { time = 100, won = true, daily = TODAY }, NOW)
	check(applied and best, "first win is a best")
	local g = data.games.zip
	check(g.stats.played == 1 and g.stats.won == 1 and g.stats.bestTime == 100, "stats")
	check(g.daily[TODAY].time == 100 and g.current == nil, "daily + current cleared")

	applied, best = Schema.applyGameResult(data, "zip", { time = 50, won = true, daily = TODAY }, NOW)
	check(applied and best and g.stats.bestTime == 50, "faster is a best")
	check(g.daily[TODAY].time == 100, "the day's first result stays")
	check(g.stats.played == 2 and g.stats.won == 2, "still counts")

	applied, best = Schema.applyGameResult(data, "zip", { time = 10, won = false }, NOW)
	check(applied and not best and g.stats.bestTime == 50, "a loss is never a best time")
	check(g.stats.played == 3 and g.stats.won == 2, "loss counted as played")

	applied, best = Schema.applyGameResult(data, "zip", { time = 70, won = true }, NOW)
	check(applied and not best, "slower is not a best")
end)

test("best scores: higher for points, lower (and won) for moves", function()
	local data = Schema.defaults()
	local _, best = Schema.applyGameResult(data, "hive", { time = 0, won = true, score = 30 }, NOW)
	check(best and data.games.hive.stats.bestScore == 30, "first score")
	_, best = Schema.applyGameResult(data, "hive", { time = 0, won = true, score = 20 }, NOW)
	check(not best and data.games.hive.stats.bestScore == 30, "lower points is not a best")
	_, best = Schema.applyGameResult(data, "hive", { time = 999, won = false, score = 45 }, NOW)
	check(best and data.games.hive.stats.bestScore == 45, "points count even unfinished")

	_, best = Schema.applyGameResult(data, "memory", { time = 90, won = true, score = 20 }, NOW)
	check(best and data.games.memory.stats.bestScore == 20, "first moves")
	_, best = Schema.applyGameResult(data, "memory", { time = 60, won = true, score = 24 }, NOW)
	check(not best and data.games.memory.stats.bestScore == 20, "more moves is not a best")
	check(data.games.memory.stats.bestTime == 60, "but the time still improves")
	_, best = Schema.applyGameResult(data, "memory", { time = 60, won = false, score = 2 }, NOW)
	check(not best and data.games.memory.stats.bestScore == 20, "an unfinished game can't win")
	_, best = Schema.applyGameResult(data, "memory", { time = 99, won = true, score = 16 }, NOW)
	check(best and data.games.memory.stats.bestScore == 16, "fewer moves is a best")
end)

test("recording rejects junk, unknown games and Leahdoku", function()
	local data = Schema.defaults()
	local before = Schema.sanitize(data)
	for _, id in { "leahdoku", "tetris", 5, nil :: any, {} } do
		check(not Schema.applyGameResult(data, id, { time = 5, won = true }, NOW), "id rejected")
	end
	for _, raw in { 5, "x", {}, { time = 5 }, { won = "yes" }, { time = {}, won = true } } do
		check(not Schema.applyGameResult(data, "zip", raw, NOW), "junk result rejected")
	end
	check(deepEqual(data, before), "nothing changed")
end)

test("daily results: bad and far-future keys are ignored, newest 60 days kept", function()
	local data = Schema.defaults()
	local g = data.games.pairs
	Schema.applyGameResult(data, "pairs", { time = 5, won = true, daily = "2027-01-05" }, NOW)
	check(g.daily["2027-01-05"] == nil and g.stats.played == 1, "future day ignored, still counted")
	Schema.applyGameResult(data, "pairs", { time = 5, won = true, daily = "2026-12-26" }, NOW)
	check(data.games.pairs.daily["2026-12-26"] ~= nil, "tomorrow is allowed (clock skew)")
	Schema.applyGameResult(data, "pairs", { time = 5, won = true, daily = "yesterday" }, NOW)
	check(g.stats.played == 3, "bad key: counted, no daily")
	local day = Schema.dayNumber(TODAY)
	for i = 1, 80 do
		Schema.applyGameResult(data, "pairs", {
			time = i,
			won = true,
			daily = Schema.dayKeyFromNumber(day - i),
		}, NOW)
	end
	local daily = data.games.pairs.daily
	check(count(daily) == Schema.MAX_DAILY, `kept {count(daily)}`)
	check(daily["2026-12-26"] ~= nil and daily[Schema.dayKeyFromNumber(day - 59)] ~= nil, "newest")
	check(daily[Schema.dayKeyFromNumber(day - 60)] == nil, "oldest dropped")
	check(count(Schema.sanitize(data).games.pairs.daily) == Schema.MAX_DAILY, "stable on reload")
end)

------------------------------------------------------------------------------------------------
-- Streaks and seeds

local function results(days: { [string]: boolean }): { [string]: any }
	local out = {}
	for key, won in days do
		out[key] = { time = 10, won = won }
	end
	return out
end

test("game streak: gaps, losses, and today not done yet", function()
	local daily = results({ ["2026-12-22"] = true, ["2026-12-23"] = true, ["2026-12-24"] = true })
	local streak, done = Schema.gameStreak(daily, "2026-12-25")
	check(streak == 3 and not done, `today pending counts to yesterday (got {streak})`)
	daily["2026-12-25"] = { time = 5, won = true }
	streak, done = Schema.gameStreak(daily, "2026-12-25")
	check(streak == 4 and done, "won today")
	daily["2026-12-25"] = { time = 5, won = false }
	streak, done = Schema.gameStreak(daily, "2026-12-25")
	check(streak == 0 and done, "lost today breaks it")
	daily["2026-12-25"] = nil
	daily["2026-12-23"] = { time = 5, won = false }
	check(Schema.gameStreak(daily, "2026-12-25") == 1, "a lost day stops the count")
	daily["2026-12-23"] = nil
	check(Schema.gameStreak(daily, "2026-12-25") == 1, "a gap stops the count")
	check(Schema.gameStreak(daily, "2026-12-27") == 0, "a missed day breaks it")
	check(Schema.gameStreak({}, "2026-12-25") == 0, "empty")
	-- Across a month and year boundary.
	local wrap = results({ ["2026-12-31"] = true, ["2027-01-01"] = true })
	check(Schema.gameStreak(wrap, "2027-01-02") == 2, "new year")
end)

test("together game streak counts days both played, won or not", function()
	local mine = results({ ["2026-12-23"] = true, ["2026-12-24"] = false, ["2026-12-25"] = true })
	local theirs = results({ ["2026-12-23"] = false, ["2026-12-24"] = true })
	local streak, both = Schema.togetherGameStreak(mine, theirs, "2026-12-25")
	check(streak == 2 and not both, `pending today (got {streak})`)
	theirs["2026-12-25"] = { time = 1, won = false }
	streak, both = Schema.togetherGameStreak(mine, theirs, "2026-12-25")
	check(streak == 3 and both, "both today")
	theirs["2026-12-24"] = nil
	check(Schema.togetherGameStreak(mine, theirs, "2026-12-25") == 1, "a gap stops it")
	check(Schema.togetherGameStreak(mine, theirs, "2026-12-28") == 0, "missed days break it")
	check(Schema.togetherGameStreak({}, {}, "2026-12-25") == 0, "empty")
end)

test("game day seeds are stable, in range, and differ by game and day", function()
	local seen = {}
	for _, def in Games.list do
		local a = Schema.gameDaySeed(def.id, "2026-12-25")
		check(a == Schema.gameDaySeed(def.id, "2026-12-25"), "deterministic")
		check(a >= 1 and a <= 2147483646 and a % 1 == 0, "range")
		check(a ~= Schema.gameDaySeed(def.id, "2026-12-26"), "differs by day")
		check(not seen[a], "differs by game")
		seen[a] = true
	end
	check(Schema.gameDaySeed("zip", "2026-12-25") ~= Schema.daySeed("2026-12-25"), "not Leahdoku's")
	check(Schema.daySeed("2026-12-25") == Schema.daySeed("2026-12-25"), "daySeed unchanged")
end)

------------------------------------------------------------------------------------------------
-- Handlers

local junk: { any } = {
	nil,
	5,
	"hello",
	true,
	false,
	{},
	{ 1, 2, 3 },
	{ game = "nope", current = { cells = "x" } },
	{ game = "leahdoku", current = { cells = "x" }, extra = { note = "x" }, time = 1, won = true },
	{ game = 5 },
	{ game = {}, time = 1, won = true },
	{ game = "zip" },
	{ game = "zip", current = 5, extra = "x", time = "1", won = "yes" },
	{ game = "zip", current = { cells = 7 }, extra = { note = 3 } },
	{ game = "zip", current = { cells = string.rep("x", 500) } },
	{ game = "zip", time = 0 / 0, won = true },
}

test("every new handler ignores junk payloads", function()
	withFake("zip", fakeZip, function()
		local data = Schema.defaults()
		local before = Schema.sanitize(data)
		for _, name in { "SaveGameCurrent", "RecordGameResult", "SaveGameExtra" } do
			local handler = Handlers.events[name]
			for i = 1, #junk + 1 do -- +1 so the leading nil is tried too
				local payload = junk[i]
				check(handler(data, payload, NOW) == false, `{name} junk #{i} must be ignored`)
			end
		end
		for i = 1, #junk + 1 do
			local payload = junk[i]
			local ok = type(payload) == "table" and payload.game == "zip"
			if not ok then
				check(Handlers.MarkGameHelpSeen(data, payload, NOW) == false, `help junk #{i}`)
			end
		end
		check(deepEqual(data, before), "nothing changed")
	end)
end)

test("SaveGameCurrent stores, clears, and keeps the old board on bad input", function()
	withFake("zip", fakeZip, function()
		local data = Schema.defaults()
		check(Handlers.SaveGameCurrent(data, { game = "zip", current = { cells = "ab" } }, 0), "ok")
		local cur = data.games.zip.current
		check(cur and cur.cells == "ab", "stored")
		check(not Handlers.SaveGameCurrent(data, { game = "zip", current = { cells = 1 } }, 0), "bad")
		check(data.games.zip.current == cur, "bad input keeps the old board")
		check(
			not Handlers.SaveGameCurrent(data, { game = "zip", current = { cells = "a", explode = true } }, 0),
			"a sanitizer error is ignored"
		)
		check(data.games.zip.current == cur, "still the old board")
		check(Handlers.SaveGameCurrent(data, { game = "zip", current = false }, 0), "false clears")
		check(data.games.zip.current == nil, "cleared")
		check(not Handlers.SaveGameCurrent(data, { game = "zip", current = false }, 0), "no change")
		check(data.games.hive.current == nil, "other games untouched")
	end)
end)

test("game blobs are stored as plain data within limits", function()
	withFake("zip", fakeZip, function()
		local data = Schema.defaults()
		Handlers.SaveGameCurrent(data, {
			game = "zip",
			current = { cells = "ab", junk = { fn = print, n = 0 / 0, ok = 1, [2] = "two" } },
		}, 0)
		local cur: any = data.games.zip.current
		check(cur.junk.fn == nil and cur.junk.n == nil and cur.junk.ok == 1, "only plain values")
		check(cur.junk["2"] == "two", "mixed tables become string-keyed")
		local big = {}
		for i = 1, 5000 do
			big[i] = i
		end
		check(
			not Handlers.SaveGameCurrent(data, { game = "zip", current = { cells = "c", big = big } }, 0),
			"a huge blob is refused"
		)
		check(data.games.zip.current == cur, "old board kept")
	end)
	local cyclic: any = { a = 1 }
	cyclic.self = cyclic
	check(GameSaves.plain(cyclic) == nil, "cycles hit the depth limit")
	check(GameSaves.plain({ s = "\255\254" }) == nil, "invalid UTF-8 refused")
	check(deepEqual(GameSaves.plain({ 1, 2, { x = true } }), { 1, 2, { x = true } }), "arrays kept")
	check(deepEqual(GameSaves.plain({ 1, 0 / 0, 3 }), { 1, false, 3 }), "array holes filled")
end)

test("SaveGameExtra uses the game's sanitizeExtra, or stores nothing", function()
	withFake("zip", fakeZip, function()
		local data = Schema.defaults()
		check(Handlers.SaveGameExtra(data, { game = "zip", extra = { note = "hi", secret = 7 } }, 0), "ok")
		check(data.games.zip.extra.note == "hi", "stored")
		check(Handlers.SaveGameExtra(data, { game = "zip", extra = false }, 0), "false clears")
		check(data.games.zip.extra == nil, "cleared")
	end)
	withFake("pairs", { sanitizeCurrent = function()
		return nil
	end }, function()
		local data = Schema.defaults()
		check(not Handlers.SaveGameExtra(data, { game = "pairs", extra = { note = "x" } }, 0), "none")
		check(data.games.pairs.extra == nil, "nothing stored without sanitizeExtra")
	end)
end)

test("MarkGameHelpSeen sets the flag once per game", function()
	local data = Schema.defaults()
	check(Handlers.MarkGameHelpSeen(data, { game = "memory" }, 0), "set")
	check(data.games.memory.seenHelp and not data.games.zip.seenHelp, "only that game")
	check(not Handlers.MarkGameHelpSeen(data, { game = "memory" }, 0), "second time no change")
	check(not Handlers.MarkGameHelpSeen(data, { game = "leahdoku" }, 0), "not for Leahdoku")
end)

test("RecordGameResult applies a result and reports a change", function()
	local data = Schema.defaults()
	local ok = Handlers.RecordGameResult(data, {
		game = "leahdle",
		daily = TODAY,
		time = 95,
		won = true,
		score = 4,
		grid = "GGYB.",
	}, NOW)
	check(ok and data.games.leahdle.stats.played == 1, "applied")
	check(data.games.leahdle.daily[TODAY].grid == "GGYB.", "grid kept")
end)

test("events table covers every RemoteEvent", function()
	local names = {}
	for name in Handlers.events do
		table.insert(names, name)
	end
	table.sort(names)
	check(
		table.concat(names, ",")
			== "MarkGameHelpSeen,MarkWelcomeSeen,RecordGameResult,RecordSolve,SaveCurrent,"
				.. "SaveGameCurrent,SaveGameExtra,SaveSettings",
		"got " .. table.concat(names, ",")
	)
end)

------------------------------------------------------------------------------------------------
-- Broken or missing game modules

test("a module that can't load keeps stored blobs and refuses new ones", function()
	withFake("zip", false, function()
		local stored = { cells = "abc", nested = { 1, 2 } }
		local data: any = Schema.sanitize({ games = { zip = { current = stored, extra = { a = 1 } } } })
		check(deepEqual(data.games.zip.current, stored), "stored board kept as plain data")
		check(deepEqual(data.games.zip.extra, { a = 1 }), "stored extra kept")
		check(not Handlers.SaveGameCurrent(data, { game = "zip", current = { cells = "x" } }, 0), "no")
		check(deepEqual(data.games.zip.current, stored), "unchanged")
		check(Schema.summarize(data).games.zip.public == nil, "nothing public")
	end)
end)

------------------------------------------------------------------------------------------------
-- Summaries

test("summaries carry each game's stats, daily and public, never current or extra", function()
	withFake("zip", fakeZip, function()
		local data = Schema.defaults()
		Schema.applyGameResult(data, "zip", { time = 80, won = true, daily = TODAY }, NOW)
		data.games.zip.current = { cells = "zz" }
		data.games.zip.extra = { note = "hello", secret = "shh" }
		local summary: any = Schema.summarize(data)
		local z = summary.games.zip
		check(z.stats.played == 1 and z.daily[TODAY].time == 80, "stats + daily")
		check(z.public.note == "hello" and z.public.secret == nil, "publicExtra only")
		check(z.current == nil and z.extra == nil, "nothing private")
		check(count(summary.games) == #Games.saveIds, "every game")
		z.daily[TODAY].time = 1
		check(data.games.zip.daily[TODAY].time == 80, "summary is a copy")

		local back: any = Schema.sanitizeSummary(summary)
		check(back.games.zip.stats.played == 1 and back.games.zip.daily[TODAY].time == 1, "trip")
		check(back.games.zip.public.note == "hello", "public survives (plain copy)")
		check(back.solved == 0 and back.lastSolveAt == 0, "Leahdoku part intact")
	end)
end)

test("a network summary is cleaned: junk, unknown ids, unsafe public", function()
	local back: any = Schema.sanitizeSummary({
		solved = 3,
		daily = { [TODAY] = 90 },
		games = {
			zip = { stats = { played = "x" }, daily = { [TODAY] = { won = true, time = 5 } } },
			hive = "junk",
			tetris = { stats = { played = 1 } },
			pairs = { public = { f = print, s = "ok" } },
		},
	})
	check(back.solved == 3 and back.daily[TODAY] == 90, "Leahdoku fields")
	check(back.games.zip.stats.played == 0 and back.games.zip.daily[TODAY].time == 5, "zip")
	check(back.games.hive.stats.played == 0, "junk game -> defaults")
	check(back.games.tetris == nil, "unknown id dropped")
	check(back.games.pairs.public.s == "ok" and back.games.pairs.public.f == nil, "plain public")
	local old: any = Schema.sanitizeSummary({ solved = 1 })
	check(old and count(old.games) == #Games.saveIds, "a summary without games gets defaults")
	withFake("pairs", {
		sanitizeCurrent = function()
			return nil
		end,
		sanitizePublic = function(raw: any)
			return { only = raw.s }
		end,
	}, function()
		local s: any = Schema.sanitizeSummary({ games = { pairs = { public = { s = "a", b = 1 } } } })
		check(deepEqual(s.games.pairs.public, { only = "a" }), "game's sanitizePublic wins")
	end)
end)

test("SaveStore peek includes games", function()
	withFake("zip", fakeZip, function()
		Fake.reset()
		Fake.records["u_102"] = {
			games = {
				zip = {
					stats = { played = 2, won = 2, bestTime = 40 },
					daily = { [TODAY] = { time = 40, won = true } },
					extra = { note = "hey" },
				},
			},
		}
		local summary: any = SaveStore.peek(102)
		check(summary and summary.games.zip.stats.bestTime == 40, "stats")
		check(summary.games.zip.daily[TODAY].won == true, "daily")
		check(summary.games.zip.public.note == "hey", "public")
	end)
end)

------------------------------------------------------------------------------------------------
-- Review regressions (save safety)

test("a game whose sanitize THROWS on a stored blob keeps it instead of wiping it", function()
	local throwing = {
		sanitizeCurrent = function(raw: any): any?
			if type(raw) == "table" and raw.explode then
				error("bug in the game")
			end
			return if type(raw) == "table" then { cells = raw.cells } else nil
		end,
		sanitizeExtra = function(raw: any): any?
			if type(raw) == "table" and raw.explode then
				error("bug in the game")
			end
			return nil -- deliberately unusable
		end,
	}
	withFake("zip", throwing, function()
		local stored = { cells = "abc", explode = true, nested = { 1, 2 } }
		local data: any = Schema.sanitize({
			games = { zip = { current = stored, extra = { explode = true, rounds = { "a" } } } },
		})
		check(deepEqual(data.games.zip.current, stored), "stored board kept as plain data")
		check(deepEqual(data.games.zip.extra, { explode = true, rounds = { "a" } }), "extra kept")
		-- A blob the game deliberately rejects (returns nil) is still dropped.
		local d2: any = Schema.sanitize({ games = { zip = { extra = { note = 1 } } } })
		check(d2.games.zip.extra == nil, "a rejected (not thrown) blob is dropped")
		-- New blobs that make the game throw are still refused by the handlers.
		local before = data.games.zip.current
		check(not Handlers.SaveGameCurrent(data, { game = "zip", current = stored }, 0), "refused")
		check(data.games.zip.current == before, "old board kept")
	end)
end)

test("Same Brain: a month of emoji answers still saves (oldest rounds dropped)", function()
	local emoji = string.rep("\240\159\152\128", 32) -- 32 emoji = 128 bytes
	local prompt = string.rep("p", 38)
	local rounds = {}
	local newest = ""
	for d = 1, 30 do
		local key = Schema.dayKeyFromNumber(Schema.dayNumber(TODAY) - 30 + d)
		newest = key
		rounds[key] = {
			answers = { emoji, emoji, emoji, emoji, emoji },
			vetoes = { 1 },
			submittedAt = NOW,
			prompts = { prompt, prompt, prompt, prompt, prompt },
		}
	end
	local extra: any = GameSaves.sanitizeExtra("samebrain", { rounds = rounds })
	check(extra ~= nil, "the extra is not refused as a whole")
	check(extra.rounds[newest] ~= nil, "today's round is kept")
	check(extra.rounds[newest].answers[1] == emoji, "answers intact")
	local data: any = Schema.defaults()
	check(Handlers.SaveGameExtra(data, { game = "samebrain", extra = { rounds = rounds } }, 0), "ok")
	-- Ordinary answers: all 30 rounds still fit.
	for _, r in rounds do
		r.answers = { "apple", "banana", "cherry", "grape", string.rep("x", 32) }
	end
	local plain: any = GameSaves.sanitizeExtra("samebrain", { rounds = rounds })
	check(count(plain.rounds) == 30, "30 ordinary rounds kept, got " .. count(plain.rounds))
end)

test("only a day's first result is announced as that day's", function()
	local data: any = Schema.defaults()
	local payload = { game = "zip", daily = TODAY, time = 80, won = true }
	check(not Handlers.hasDailyResult(data, payload), "nothing yet")
	Handlers.RecordGameResult(data, payload, NOW)
	check(Handlers.hasDailyResult(data, payload), "first result counted")
	-- Main: before = true, so a replay is not "today's".
	check(Handlers.hasDailyResult(data, { game = "zip", daily = TODAY, time = 5, won = true }), "")
	check(not Handlers.hasDailyResult(data, { game = "zip", time = 5, won = true }), "no day")
	check(not Handlers.hasDailyResult(data, { game = "tetris", daily = TODAY }), "unknown game")
	check(not Handlers.hasDailyResult(data, "junk"), "junk")
	local future = Schema.dayKeyFromNumber(Schema.dayNumber(TODAY) + 5)
	local fp = { game = "zip", daily = future, time = 5, won = true }
	Handlers.RecordGameResult(data, fp, NOW)
	check(not Handlers.hasDailyResult(data, fp), "a refused far-future day isn't announced")
end)

-- A rough JSON size (what the DataStore stores) of a value.
local function jsonSize(v: any): number
	local t = type(v)
	if t == "string" then
		return #v + 2
	elseif t == "number" then
		return #string.format("%.17g", v)
	elseif t == "boolean" then
		return if v then 4 else 5
	elseif t ~= "table" then
		return 4
	end
	local n = 2
	for k, x in v do
		n += jsonSize(x) + 1
		if type(k) == "string" then
			n += #k + 3
		end
	end
	return n
end

test("worst-case save (every game full) stays far below the 4 MB DataStore limit", function()
	local id64 = string.rep("c", 61)
	local raw: any = {
		seenWelcome = true,
		settings = { disabled = {} },
		recent = {},
		daily = {},
		games = {},
		stats = { solved = 1e9, bestTimes = {}, solvedBySize = {} },
	}
	for i = 1, 200 do
		raw.settings.disabled[i] = id64 .. string.format("%03d", i)
	end
	for i = 1, 50 do
		raw.recent[i] = { seed = 4294967295, size = 10, time = 359999, at = 4102444800, daily = TODAY }
	end
	local base = Schema.dayNumber(TODAY)
	for d = 1, 70 do
		raw.daily[Schema.dayKeyFromNumber(base - d)] = 359999
	end
	local words, bonus = {}, {}
	for i = 1, 150 do
		words[i] = string.rep(string.char(65 + i % 26), 11) .. string.char(65 + i // 26) .. "QQQ"
	end
	for i = 1, 80 do
		bonus[i] = string.rep(string.char(65 + i % 26), 11) .. string.char(66 + i // 26) .. "ZZZ"
	end
	local hive = {
		mode = "daily",
		day = TODAY,
		seed = 1,
		found = words,
		bonus = bonus,
		hints = 3,
		elapsed = 359999,
	}
	local faces = {}
	for i = 1, 30 do
		faces[i] = string.rep("f", 62) .. string.format("%02d", (i + 1) // 2)
	end
	local ans, prompt = string.rep("\240\159\152\128", 32), string.rep("p", 60)
	local rounds = {}
	for d = 1, 40 do
		rounds[Schema.dayKeyFromNumber(base - d)] = {
			answers = { ans, ans, ans, ans, ans },
			vetoes = { 1, 2, 3, 4, 5 },
			submittedAt = 4102444800,
			prompts = { prompt, prompt, prompt, prompt, prompt },
		}
	end
	local g6 = { "CRANE", "CRANE", "CRANE", "CRANE", "CRANE", "CRANE" }
	local leahdle = { mode = "daily", day = TODAY, answer = "HEART", guesses = g6, hint = 5 }
	local blobs: any = {
		leahdle = {
			current = leahdle,
			extra = {
				recent = string.rep("HEART", 400),
				daily = leahdle,
				done = { day = TODAY, guesses = g6 },
			},
		},
		hive = { current = hive, extra = { daily = hive, done = { day = TODAY, found = words } } },
		memory = {
			current = { seed = 1, pairs = 15, faces = faces, moves = 100000, elapsed = 359999 },
		},
		samebrain = {
			current = { day = TODAY, index = 6, answers = { ans, ans, ans, ans, ans } },
			extra = { rounds = rounds },
		},
	}
	for _, id in Games.saveIds do
		local daily = {}
		for d = 1, 70 do
			daily[Schema.dayKeyFromNumber(base - d)] =
				{ time = 359999, won = true, score = 999999, grid = string.rep("G", 64) }
		end
		raw.games[id] = {
			stats = { played = 999999999, won = 999999999, bestTime = 359999, bestScore = 999999 },
			daily = daily,
			current = blobs[id] and blobs[id].current,
			extra = blobs[id] and blobs[id].extra,
			seenHelp = true,
		}
	end
	local data: any = Schema.sanitize(raw)
	check(data.games.samebrain.extra ~= nil and data.games.hive.extra ~= nil, "blobs kept")
	local size = jsonSize(data)
	check(size < 128 * 1024, `worst case is {size} bytes`)
	-- The GetPartner summary is smaller still.
	check(jsonSize(Schema.summarize(data)) < size, "summary smaller")
end)

------------------------------------------------------------------------------------------------
-- Runs: unlimited streaks (the daily maps keep 60 days; runs keep the current streak forever)

local BASE = Schema.dayNumber(TODAY)

local function dayKeyOf(n: number): string
	return Schema.dayKeyFromNumber(n)
end

-- A unix time at noon US Central on day number n (so Schema.dayKey(nowOn(n)) == dayKeyOf(n)).
local function nowOn(n: number): number
	return n * 86400 + 18 * 3600
end

-- Plays `id`'s daily on day n (as the server would on that day) and returns the game save.
local function playOn(data: any, id: string, n: number, won: boolean?): any
	local result = { time = 30, won = if won == nil then true else won, daily = dayKeyOf(n) }
	Schema.applyGameResult(data, id, result, nowOn(n))
	return data.games[id]
end

local function run(start: number, last: number): any
	return { start = start, last = last }
end

test("runs: a 200-day streak counts 200 although the map keeps 60", function()
	local mine, theirs = Schema.defaults(), Schema.defaults()
	local first = BASE - 199
	for n = first, BASE do
		playOn(mine, "zip", n)
		playOn(theirs, "zip", n, n % 7 == 0) -- partner loses some days: still "played"
	end
	local g = mine.games.zip
	check(count(g.daily) == Schema.MAX_DAILY, `map keeps {count(g.daily)}`)
	check(deepEqual(g.runs.played, run(first, BASE)), "played run")
	check(deepEqual(g.runs.won, run(first, BASE)), "won run")
	local streak, done = Schema.gameStreakFor(g, TODAY)
	check(streak == 200 and done, `own streak (got {streak})`)
	check(Schema.gameStreak(g.daily, TODAY) == 60, "the old map-based count stops at 60")
	-- Tomorrow, not played yet: still 200.
	streak, done = Schema.gameStreakFor(g, dayKeyOf(BASE + 1))
	check(streak == 200 and not done, "today pending keeps yesterday's streak")
	-- Survives sanitize (reload) and a summary round trip.
	local reloaded: any = Schema.sanitize(mine)
	check(deepEqual(reloaded.games.zip.runs, g.runs), "reload keeps the run")
	check(Schema.gameStreakFor(reloaded.games.zip, TODAY) == 200, "reloaded streak")
	local summary: any = Schema.sanitizeSummary(Schema.summarize(theirs))
	local together, both = Schema.togetherGameStreakFor(g, summary.games.zip, TODAY)
	check(together == 200 and both, `together (got {together})`)
	check(Schema.togetherGameStreak(g.daily, summary.games.zip.daily, TODAY) == 60, "old cap")
	-- Partner's own (won) streak is broken by their losses.
	local theirOwn = Schema.gameStreakFor(summary.games.zip, TODAY)
	check(theirOwn < 7, `partner's own streak broken by a loss (got {theirOwn})`)
end)

test("runs: the server handler and the client's local apply build identical runs", function()
	local server, client = Schema.defaults(), Schema.defaults()
	local days = { BASE - 3, BASE - 2, BASE - 1, BASE - 5, BASE - 4, BASE, BASE + 1 }
	for i, n in days do
		local payload = { game = "leahdle", daily = dayKeyOf(n), time = 20, won = i ~= 3 }
		Handlers.RecordGameResult(server, payload, nowOn(BASE))
		Schema.applyGameResult(client, "leahdle", table.clone(payload), nowOn(BASE) + 5)
	end
	check(deepEqual(server.games.leahdle.runs, client.games.leahdle.runs), "same runs")
	check(deepEqual(server.games.leahdle.daily, client.games.leahdle.daily), "same daily")
	-- BASE - 5 arrived out of order with a gap after it (BASE - 4 came later): not counted...
	check(deepEqual(server.games.leahdle.runs.played, run(BASE - 4, BASE + 1)), "played")
	check(deepEqual(server.games.leahdle.runs.won, run(BASE, BASE + 1)), "won after the loss")
	-- ...until the next sanitize (load) merges what the map proves.
	local reloaded: any = Schema.sanitize(server)
	check(deepEqual(reloaded.games.leahdle.runs.played, run(BASE - 5, BASE + 1)), "map merged")
	local sv, cl = Schema.defaults(), Schema.defaults()
	Handlers.RecordSolve(sv, { seed = 1, size = 6, time = 50, daily = TODAY }, NOW)
	Schema.applySolve(cl, { seed = 1, size = 6, time = 50, daily = TODAY }, NOW + 5)
	check(deepEqual(sv.dailyRun, cl.dailyRun) and sv.dailyRun ~= nil, "same dailyRun")
end)

test("runs: a missed day resets, today pending keeps yesterday's streak", function()
	local data = Schema.defaults()
	for n = BASE - 10, BASE - 6 do
		playOn(data, "pairs", n)
	end
	local g = data.games.pairs
	check(Schema.gameStreakFor(g, dayKeyOf(BASE - 6)) == 5, "5 in a row")
	check(Schema.gameStreakFor(g, dayKeyOf(BASE - 5)) == 5, "next day, not played yet: still 5")
	check(Schema.gameStreakFor(g, dayKeyOf(BASE - 4)) == 0, "a whole day missed: 0")
	playOn(data, "pairs", BASE - 4) -- BASE - 5 was missed
	check(deepEqual(g.runs.played, run(BASE - 4, BASE - 4)), "a new run starts")
	check(deepEqual(g.runs.won, run(BASE - 4, BASE - 4)), "won run too")
	local streak, done = Schema.gameStreakFor(g, dayKeyOf(BASE - 4))
	check(streak == 1 and done, "fresh streak of 1")
	-- ownStreak directly.
	local s, has = Schema.ownStreak(run(BASE - 9, BASE - 1), TODAY)
	check(s == 9 and not has, "pending today")
	s, has = Schema.ownStreak(run(BASE - 9, BASE), TODAY)
	check(s == 10 and has, "done today")
	check(Schema.ownStreak(run(BASE - 9, BASE - 2), TODAY) == 0, "missed yesterday")
	check(Schema.ownStreak(nil, TODAY) == 0, "no run")
	s, has = Schema.ownStreak(run(BASE + 1, BASE + 1), TODAY)
	check(s == 0 and not has, "only tomorrow (clock ahead): not counted yet")
	s, has = Schema.ownStreak(run(BASE - 2, BASE + 1), TODAY)
	check(s == 3 and has, "tomorrow isn't counted yet, today is")
end)

test("runs: a lost day breaks my (won) streak but not our together (played) streak", function()
	local mine, theirs = Schema.defaults(), Schema.defaults()
	for n = BASE - 5, BASE - 1 do
		playOn(mine, "leahdle", n)
		playOn(theirs, "leahdle", n)
	end
	playOn(theirs, "leahdle", BASE)
	playOn(mine, "leahdle", BASE, false) -- out of guesses today
	local g = mine.games.leahdle
	local streak, done = Schema.gameStreakFor(g, TODAY)
	check(streak == 0 and done, `lost today: 0 (got {streak})`)
	check(Schema.gameStreak(g.daily, TODAY) == 0, "agrees with the map-based count")
	local summary: any = Schema.sanitizeSummary(Schema.summarize(theirs))
	local together, both = Schema.togetherGameStreakFor(g, summary.games.leahdle, TODAY)
	check(together == 6 and both, `together keeps going (got {together})`)
	-- Tomorrow: I win, partner hasn't played yet.
	playOn(mine, "leahdle", BASE + 1)
	local tomorrow = dayKeyOf(BASE + 1)
	check(Schema.gameStreakFor(g, tomorrow) == 1, "my streak restarts at 1")
	together, both = Schema.togetherGameStreakFor(g, summary.games.leahdle, tomorrow)
	check(together == 6 and not both, "together pending for tomorrow")
	-- A lost day in the middle splits the won run.
	local d2 = Schema.defaults()
	for n = BASE - 4, BASE do
		playOn(d2, "hive", n, n ~= BASE - 2)
	end
	check(deepEqual(d2.games.hive.runs.won, run(BASE - 1, BASE)), "won run after the loss")
	check(deepEqual(d2.games.hive.runs.played, run(BASE - 4, BASE)), "played run whole")
end)

test("runs: extendRun backfills start - 1, ignores older disconnected days", function()
	local b = BASE - 50
	check(deepEqual(Schema.extendRun(nil, b), run(b, b)), "first day")
	local r = run(b, b + 5)
	check(deepEqual(Schema.extendRun(r, b + 6), run(b, b + 6)), "next day")
	check(deepEqual(Schema.extendRun(r, b - 1), run(b - 1, b + 5)), "the day before: backfill")
	check(Schema.extendRun(r, b + 2) == r, "a day inside: unchanged (same table)")
	check(Schema.extendRun(r, b - 3) == r, "an older disconnected day: unchanged")
	check(deepEqual(Schema.extendRun(r, b + 8), run(b + 8, b + 8)), "a gap: a new run")
	check(deepEqual(r, run(b, b + 5)), "the old run is never modified")
	for _, junk in { 0 / 0, 1.5, -1, 1e12, math.huge } do
		check(Schema.extendRun(r, junk :: any) == r, `junk day {junk} ignored`)
	end
	-- Through applyGameResult: a late result for the day before the run fills it in.
	local data = Schema.defaults()
	playOn(data, "memory", BASE - 1)
	playOn(data, "memory", BASE)
	local late = { time = 9, won = true, daily = dayKeyOf(BASE - 2) }
	Schema.applyGameResult(data, "memory", late, NOW)
	check(deepEqual(data.games.memory.runs.played, run(BASE - 2, BASE)), "backfilled")
	local older = { time = 9, won = true, daily = dayKeyOf(BASE - 6) }
	Schema.applyGameResult(data, "memory", older, NOW)
	check(deepEqual(data.games.memory.runs.played, run(BASE - 2, BASE)), "older day ignored")
	check(data.games.memory.daily[dayKeyOf(BASE - 6)] ~= nil, "but it's in the map")
	-- The day's second result changes nothing (first result only): a win after a loss.
	local d3 = Schema.defaults()
	playOn(d3, "zip", BASE, false)
	playOn(d3, "zip", BASE, true)
	check(d3.games.zip.runs.won == nil, "a replay's win doesn't count for the day")
	-- Far-future days are refused (map and runs); tomorrow is allowed (clock skew).
	Schema.applyGameResult(d3, "zip", { time = 9, won = true, daily = dayKeyOf(BASE + 9) }, NOW)
	check(deepEqual(d3.games.zip.runs.played, run(BASE, BASE)), "far future ignored")
	Schema.applyGameResult(d3, "zip", { time = 9, won = true, daily = dayKeyOf(BASE + 1) }, NOW)
	check(deepEqual(d3.games.zip.runs.played, run(BASE, BASE + 1)), "tomorrow counts")
	-- Not-real calendar days never touch runs.
	Schema.applyGameResult(d3, "zip", { time = 9, won = true, daily = "2026-12-45" }, NOW)
	check(deepEqual(d3.games.zip.runs.played, run(BASE, BASE + 1)), "fake day ignored")
end)

test("runs: an old save with only daily maps gets runs rebuilt from them", function()
	local raw = oldSave()
	raw.daily = {}
	for n = BASE - 70, BASE - 1 do -- 70 days in a row: the map keeps the newest 60
		raw.daily[dayKeyOf(n)] = 100
	end
	local hiveDaily = {}
	for n = BASE - 5, BASE - 1 do
		hiveDaily[dayKeyOf(n)] = { time = 10, won = n ~= BASE - 4 }
	end
	hiveDaily[dayKeyOf(BASE - 8)] = { time = 10, won = true } -- an older, separate block
	raw.games = { hive = { stats = { played = 6, won = 5 }, daily = hiveDaily, seenHelp = true } }
	local data: any = Schema.sanitize(raw)
	check(deepEqual(data.dailyRun, run(BASE - 60, BASE - 1)), "Leahdoku: the map's 60 days")
	local runs = data.games.hive.runs
	check(deepEqual(runs.played, run(BASE - 5, BASE - 1)), "played: the latest block")
	check(deepEqual(runs.won, run(BASE - 3, BASE - 1)), "won: the latest won block")
	check(deepEqual(data.games.zip.runs, {}), "no results: no runs")
	check(Schema.gameStreakFor(data.games.hive, TODAY) == 3, "streak from the migrated run")
	check(deepEqual(Schema.sanitize(data), data), "sanitize is stable")
	-- Every existing field of the game is untouched.
	check(data.games.hive.stats.played == 6 and data.games.hive.seenHelp == true, "fields")
	check(deepEqual(data.games.hive.daily, Schema.sanitizeGameDaily(hiveDaily)), "daily same")
	-- From here on, the run grows past 60.
	for n = BASE, BASE + 30 do
		Schema.applySolve(data, { seed = 1, size = 6, time = 99, daily = dayKeyOf(n) }, nowOn(n))
	end
	check(deepEqual(data.dailyRun, run(BASE - 60, BASE + 30)), "91 days and counting")
	check(deepEqual(Schema.sanitize(data).dailyRun, data.dailyRun), "kept on reload")
end)

test("runs: corrupt runs are repaired from the daily map", function()
	local daily = {}
	for n = BASE - 4, BASE do
		daily[dayKeyOf(n)] = { time = 10, won = true }
	end
	local want = { played = run(BASE - 4, BASE), won = run(BASE - 4, BASE) }
	local junks: { any } = {
		"junk",
		5,
		{ played = "x", won = 5 },
		{ played = { start = BASE, last = BASE - 3 } }, -- start > last
		{ played = { start = 1e12, last = 1e12 }, won = { start = -5, last = 3 } },
		{ played = { start = "1", last = "2" }, won = { start = BASE, last = "z" } },
		{ played = { start = 0 / 0, last = BASE }, won = { start = math.huge, last = math.huge } },
		{ played = { start = BASE - 1.5, last = BASE } },
		{ played = { start = BASE - 2, last = BASE + 40 } }, -- ends after the map's newest day
		{ played = { start = BASE - 2, last = BASE - 1 } }, -- ends before it (out of date)
		{ won = { start = BASE - 300, last = BASE - 200 } }, -- unrelated old block
	}
	for i, junk in junks do
		local g: any = Schema.sanitizeGameSave("zip", { daily = daily, runs = junk })
		check(deepEqual(g.runs, want), `junk runs #{i} repaired`)
	end
	-- Only when the map's block reaches the oldest day it remembers may the run go further back
	-- than the map (that's how a streak passes 60 days).
	local full = {}
	for n = BASE - 59, BASE do
		full[dayKeyOf(n)] = { time = 10, won = true }
	end
	local g: any
	g = Schema.sanitizeGameSave("zip", {
		daily = full,
		runs = { played = run(BASE - 499, BASE), won = run(BASE - 99, BASE - 1) },
	})
	check(deepEqual(g.runs.played, run(BASE - 499, BASE)), "long run kept")
	check(deepEqual(g.runs.won, run(BASE - 99, BASE)), "out-of-date run extended by the map")
	-- A day the map shows as lost (or missing) before the block: the run can't reach past it.
	local withLoss = table.clone(daily)
	withLoss[dayKeyOf(BASE - 5)] = { time = 10, won = false }
	g = Schema.sanitizeGameSave("zip", {
		daily = withLoss,
		runs = { played = run(BASE - 5, BASE), won = run(BASE - 900, BASE) },
	})
	check(deepEqual(g.runs.won, run(BASE - 4, BASE)), "won run stops at the lost day")
	check(deepEqual(g.runs.played, run(BASE - 5, BASE)), "played run includes it")
	-- No won day in the map at all: a stored won run inside the map's days is wrong.
	local lost = { [TODAY] = { time = 1, won = false } }
	g = Schema.sanitizeGameSave("zip", { daily = lost, runs = { won = run(BASE, BASE) } })
	check(g.runs.won == nil and deepEqual(g.runs.played, run(BASE, BASE)), "won dropped")
	-- sanitizeRun: ranges and the length cap.
	check(Schema.sanitizeRun({ start = BASE, last = BASE }) ~= nil, "valid")
	check(Schema.sanitizeRun({ start = Schema.MIN_RUN_DAY - 1, last = BASE }) == nil, "too old")
	check(Schema.sanitizeRun({ start = BASE, last = Schema.MAX_RUN_DAY + 1 }) == nil, "too new")
	check(Schema.sanitizeRun({ start = BASE }) == nil, "missing last")
	local widest = { start = Schema.MIN_RUN_DAY, last = Schema.MAX_RUN_DAY }
	local capped: any = Schema.sanitizeRun(widest)
	check(capped.last - capped.start + 1 <= Schema.MAX_RUN_DAYS, "length capped")
	-- Leahdoku's dailyRun too.
	local data: any = Schema.sanitize({ daily = { [TODAY] = 50 }, dailyRun = { start = "x" } })
	check(deepEqual(data.dailyRun, run(BASE, BASE)), "dailyRun repaired")
	data = Schema.sanitize({ daily = {}, dailyRun = run(BASE - 9, BASE) })
	check(deepEqual(data.dailyRun, run(BASE - 9, BASE)), "an empty map can't disprove a run")
end)

test("runs: together streak with offset runs, a missing player, today pending", function()
	local T = TODAY
	local s, both = Schema.togetherRunStreak(run(BASE - 9, BASE), run(BASE - 4, BASE), T)
	check(s == 5 and both, "both today: from the later start")
	s, both = Schema.togetherRunStreak(run(BASE - 9, BASE), run(BASE - 4, BASE - 1), T)
	check(s == 4 and not both, "partner pending today: counts to yesterday")
	s, both = Schema.togetherRunStreak(run(BASE - 9, BASE - 1), run(BASE - 4, BASE - 1), T)
	check(s == 4 and not both, "both pending")
	check(Schema.togetherRunStreak(run(BASE - 9, BASE), run(BASE - 4, BASE - 2), T) == 0, "gap")
	check(Schema.togetherRunStreak(run(BASE, BASE), run(BASE - 9, BASE - 1), T) == 0, "mine new")
	check(Schema.togetherRunStreak(run(BASE - 3, BASE), nil, T) == 0, "partner never played")
	check(Schema.togetherRunStreak(nil, nil, T) == 0, "nobody")
	-- Whole saves: partner has never played this game.
	local mine = Schema.defaults()
	playOn(mine, "zip", BASE)
	local empty: any = Schema.sanitizeSummary({})
	check(Schema.togetherGameStreakFor(mine.games.zip, empty.games.zip, TODAY) == 0, "no partner")
end)

test("runs: summaries from an older server (no runs) fall back to the daily maps", function()
	local mine = Schema.defaults()
	for n = BASE - 7, BASE do
		playOn(mine, "zip", n)
		Schema.applySolve(mine, { seed = 1, size = 6, time = 60, daily = dayKeyOf(n) }, nowOn(n))
	end
	local zipDaily, leahDaily = {}, {}
	for n = BASE - 4, BASE - 1 do
		zipDaily[dayKeyOf(n)] = { time = 3, won = false }
		leahDaily[dayKeyOf(n)] = 70
	end
	local oldRaw = { solved = 4, daily = leahDaily, games = { zip = { daily = zipDaily } } }
	-- Sanitized: runs rebuilt from the maps, same answer as the map-based functions.
	local old: any = Schema.sanitizeSummary(oldRaw)
	check(deepEqual(old.games.zip.runs.played, run(BASE - 4, BASE - 1)), "rebuilt played run")
	check(old.games.zip.runs.won == nil, "no wins")
	check(deepEqual(old.dailyRun, run(BASE - 4, BASE - 1)), "rebuilt dailyRun")
	local s, both = Schema.togetherGameStreakFor(mine.games.zip, old.games.zip, TODAY)
	local ms, mb = Schema.togetherGameStreak(mine.games.zip.daily, old.games.zip.daily, TODAY)
	check(s == 4 and not both and s == ms and both == mb, `game: same as the map (got {s})`)
	s = Schema.togetherStreakFor(mine, old, TODAY)
	check(s == 4 and s == Schema.togetherStreak(mine.daily, old.daily, TODAY), "Leahdoku")
	-- Unsanitized (no runs at all): the *For functions use the map-based ones.
	local rawGame: any = { stats = {}, daily = zipDaily }
	s = Schema.togetherGameStreakFor(mine.games.zip, rawGame, TODAY)
	check(s == 4, "raw game summary falls back")
	check(Schema.gameStreakFor(rawGame, TODAY) == 0, "own streak falls back (all lost)")
	check(Schema.togetherStreakFor(mine, { daily = leahDaily } :: any, TODAY) == 4, "raw Leahdoku")
end)

test("runs: summaries carry runs and dailyRun, cleaned on arrival", function()
	local data = Schema.defaults()
	for n = BASE - 2, BASE do
		playOn(data, "hive", n, n ~= BASE - 1)
		Schema.applySolve(data, { seed = 1, size = 6, time = 60, daily = dayKeyOf(n) }, nowOn(n))
	end
	local summary: any = Schema.summarize(data)
	check(deepEqual(summary.games.hive.runs, data.games.hive.runs), "runs shared")
	check(summary.games.hive.runs.played ~= data.games.hive.runs.played, "a copy")
	check(deepEqual(summary.dailyRun, data.dailyRun) and summary.dailyRun ~= data.dailyRun, "dr")
	check(deepEqual(summary.games.zip.runs, {}), "a game never played: empty runs")
	local back: any = Schema.sanitizeSummary(summary)
	check(deepEqual(back.games.hive.runs, data.games.hive.runs), "runs round trip")
	check(deepEqual(back.dailyRun, run(BASE - 2, BASE)), "dailyRun round trip")
	-- Junk runs on arrival are repaired from the summary's own maps.
	summary.games.hive.runs = { played = { start = "x" }, won = run(BASE - 500, BASE + 50) }
	summary.dailyRun = { start = BASE, last = BASE - 10 }
	back = Schema.sanitizeSummary(summary)
	check(deepEqual(back.games.hive.runs, data.games.hive.runs), "junk runs repaired")
	check(deepEqual(back.dailyRun, run(BASE - 2, BASE)), "junk dailyRun repaired")
	-- Through the SaveStore peek (a stored save -> summary).
	Fake.reset()
	Fake.records["u_103"] = Schema.sanitize(data)
	local peek: any = SaveStore.peek(103)
	check(peek and deepEqual(peek.games.hive.runs, data.games.hive.runs), "peek carries runs")
	check(deepEqual(peek.dailyRun, data.dailyRun), "peek carries dailyRun")
end)

test("runs: old saves (no runs) still load with every existing field identical", function()
	local raw = oldSave()
	raw.games = {
		zip = {
			stats = { played = 3, won = 2, bestTime = 50 },
			daily = {
				["2026-12-23"] = { time = 50, won = true },
				["2026-12-24"] = { time = 70, won = false },
			},
			seenHelp = true,
		},
	}
	local data: any = Schema.sanitize(raw)
	for _, field in OLD_FIELDS do
		check(sameField(field, data[field], raw[field]), `field {field} changed`)
	end
	local z = data.games.zip
	check(deepEqual(z.stats, { played = 3, won = 2, bestTime = 50 }), "stats identical")
	check(deepEqual(z.daily, raw.games.zip.daily), "daily identical")
	check(z.seenHelp == true and z.current == nil and z.extra == nil, "other fields")
	local dec24 = Schema.dayNumber("2026-12-24")
	check(deepEqual(data.dailyRun, run(dec24, dec24)), "dailyRun from the old map")
	check(deepEqual(z.runs.played, run(BASE - 2, BASE - 1)), "played run added")
	check(deepEqual(z.runs.won, run(BASE - 2, BASE - 2)), "won run added")
	-- And through a SaveStore load / save / load.
	Fake.reset()
	Fake.records["u_104"] = oldSave()
	local loaded: any, handle = SaveStore.load(104)
	assert(handle, "handle")
	check(SaveStore.save(handle, loaded, true), "saved")
	local again: any = SaveStore.load(104)
	for _, field in OLD_FIELDS do
		check(sameField(field, again[field], oldSave()[field]), `reloaded field {field} changed`)
	end
	check(deepEqual(again.dailyRun, loaded.dailyRun), "dailyRun stored")
end)

print(`GAMES SAVE PASS ({passed} tests)`)
