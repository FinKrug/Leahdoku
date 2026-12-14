-- Unit tests for the server's pure logic: RateLimit, Handlers and SaveStore (with a fake
-- DataStore from FakeRoblox.luau). Runs in the plain Luau CLI, outside Roblox.
--
-- The game code uses Roblox-style requires, so tools/run_tests.sh copies the files it needs
-- (Schema now also needs Save/GameSaves, Config/Games and every game's save module) into a temp
-- folder and rewrites them into string requires first. Run it with: bash tools/run_tests.sh
-- (The hub's `games` save, handlers and summaries are tested in games_save.test.luau.)
--
-- Prints "SERVER LOGIC PASS" when everything passes; any failure stops with an error.

local Schema = require("./Schema")
local RateLimit = require("./RateLimit")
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

local function validCurrent(): any
	return {
		seed = 42,
		size = 5,
		marks = string.rep(".", 20) .. "xxppx",
		elapsed = 12,
		hearts = 2,
		characters = { "a", "b", "c", "d", "e" },
	}
end

------------------------------------------------------------------------------------------------
-- RateLimit

test("rate limit allows a burst up to the max, then drops", function()
	local t = 0
	local rl = RateLimit.new(20, 1, function()
		return t
	end)
	for i = 1, 20 do
		check(rl:allow("leah"), `call {i} should be allowed`)
	end
	check(not rl:allow("leah"), "21st call in the same instant must be dropped")
	check(rl:allow("finley"), "other keys have their own bucket")
end)

test("rate limit refills over time and never above max", function()
	local t = 0
	local rl = RateLimit.new(20, 1, function()
		return t
	end)
	for _ = 1, 20 do
		rl:allow("p")
	end
	t = 0.5 -- half a second refills 10 tokens
	local allowed = 0
	for _ = 1, 30 do
		if rl:allow("p") then
			allowed += 1
		end
	end
	check(allowed == 10, `expected 10 after 0.5 s, got {allowed}`)
	t = 100 -- a long pause refills to the max only
	allowed = 0
	for _ = 1, 30 do
		if rl:allow("p") then
			allowed += 1
		end
	end
	check(allowed == 20, `expected 20 after a long pause, got {allowed}`)
end)

test("rate limit forget resets a key", function()
	local rl = RateLimit.new(1, 1, function()
		return 0
	end)
	check(rl:allow("p") and not rl:allow("p"), "1 per second")
	rl:forget("p")
	check(rl:allow("p"), "fresh bucket after forget")
end)

------------------------------------------------------------------------------------------------
-- Handlers

local junk: { any } = { nil, 5, "hello", true, false, {}, { 1, 2, 3 }, { seed = "x" }, 0 / 0 }

test("SaveSettings ignores non-tables and sanitizes tables", function()
	local data = Schema.defaults()
	data.settings.sound = false
	for _, payload in { 5, "x", true, false } do
		check(Handlers.SaveSettings(data, payload, 0) == false, "non-table must be ignored")
	end
	check(Handlers.SaveSettings(data, nil, 0) == false, "nil must be ignored")
	check(data.settings.sound == false, "ignored payloads must not reset settings")

	local changed = Handlers.SaveSettings(data, {
		playStyle = "relaxed",
		autoX = "yes",
		lastSize = 99,
		favorite = string.rep("a", 500),
		disabled = { "kuromi", "kuromi", 7, {} },
		extra = "ignored",
	}, 0)
	local s = data.settings :: any
	check(changed, "a table payload marks dirty")
	check(s.playStyle == "relaxed" and s.autoX == false and s.lastSize == 6, "fields sanitized")
	check(s.favorite == "chiikawa" and #s.disabled == 1 and s.extra == nil, "junk dropped")
end)

test("SaveCurrent: false clears, junk is ignored, valid boards are stored", function()
	local data = Schema.defaults()
	for _, payload in junk do
		if payload ~= false then
			check(Handlers.SaveCurrent(data, payload, 0) == false, `junk {payload} ignored`)
		end
	end
	check(data.current == nil, "still no board")

	check(Handlers.SaveCurrent(data, validCurrent(), 0), "valid board accepted")
	local cur = data.current :: any
	check(cur and cur.size == 5 and cur.hearts == 2, "board stored")

	local bad = validCurrent()
	bad.marks = "pppp" -- wrong length
	check(Handlers.SaveCurrent(data, bad, 0) == false, "bad board ignored")
	check(data.current == cur, "bad board keeps the old one")

	check(Handlers.SaveCurrent(data, false, 0) and data.current == nil, "false clears")
	check(Handlers.SaveCurrent(data, false, 0) == false, "clearing nothing is not a change")
end)

test("RecordSolve updates stats and ignores junk", function()
	local data = Schema.defaults()
	data.current = Schema.sanitizeCurrent(validCurrent())
	for _, payload in junk do
		check(Handlers.RecordSolve(data, payload, 1765000000) == false, "junk solve ignored")
	end
	for _, payload in { { seed = 1, size = 99, time = 5 }, { seed = -1, size = 6, time = 5 } } do
		check(Handlers.RecordSolve(data, payload, 1765000000) == false, "out of range ignored")
	end
	check(data.stats.solved == 0 and data.current ~= nil, "nothing applied yet")

	check(Handlers.RecordSolve(data, { seed = 7, size = 6, time = 75 }, 1765000000), "applied")
	check(data.stats.solved == 1 and data.stats.bestTimes["6"] == 75, "stats updated")
	check(data.current == nil and data.recent[1].at == 1765000000, "board cleared, time stamped")
end)

test("MarkWelcomeSeen sets the flag once", function()
	local data = Schema.defaults()
	check(Handlers.MarkWelcomeSeen(data, "anything", 0) and data.seenWelcome, "set")
	check(Handlers.MarkWelcomeSeen(data, nil, 0) == false, "second time is not a change")
end)

test("events table covers Leahdoku's RemoteEvents", function()
	for _, name in { "MarkWelcomeSeen", "RecordSolve", "SaveCurrent", "SaveSettings" } do
		check(Handlers.events[name] ~= nil, "missing " .. name)
	end
end)

test("deepCopy makes an independent copy", function()
	local data = Schema.defaults()
	data.settings.disabled = { "a" }
	local c = Handlers.deepCopy(data)
	c.settings.disabled[1] = "b"
	c.stats.bestTimes["6"] = 1
	check(data.settings.disabled[1] == "a" and data.stats.bestTimes["6"] == nil, "independent")
	check(Handlers.deepCopy(5) == 5 and Handlers.deepCopy(nil) == nil, "non-tables pass through")
end)

------------------------------------------------------------------------------------------------
-- SaveStore (fake DataStore)

-- Must run first: once GetDataStore succeeds, SaveStore keeps the store object.
test("GetDataStore failing is handled", function()
	Fake.reset()
	Fake.storeError = "You must publish this place to the web to access DataStore."
	local data, handle = SaveStore.load(7)
	check(handle == nil and data.version == 1 and #Fake.warnings == 1, "defaults + warning")
end)

test("new player loads defaults, takes the lock, saves, and releases it", function()
	Fake.reset()
	local data, handle = SaveStore.load(1)
	assert(handle, "handle")
	check(data.version == 1 and data.seenWelcome == false, "defaults for a new player")
	check(Fake.records["u_1"].lock.id == handle.lockId, "lock taken on load")
	data.seenWelcome = true
	check(SaveStore.save(handle, data), "save works")
	local rec = Fake.records["u_1"]
	check(rec.seenWelcome == true and rec.savedAt == Fake.now, "record")
	check(rec.lock.id == handle.lockId and rec.lock.at == Fake.now, "lock refreshed")
	check(SaveStore.save(handle, data, true), "final save works")
	check(Fake.records["u_1"].lock == nil, "final save releases the lock")
	local again, handle2 = SaveStore.load(1)
	check(handle2 ~= nil and handle2.lockId ~= handle.lockId, "new handle")
	check(again.seenWelcome == true and (again :: any).savedAt == nil, "round trip clean")
	check((again :: any).lock == nil, "lock not in the data")
end)

test("stored junk is sanitized on load", function()
	Fake.reset()
	Fake.records["u_2"] = { seenWelcome = "yes", settings = { playStyle = 3 }, recent = "x" }
	local data, handle = SaveStore.load(2)
	check(
		handle and data.seenWelcome == false and data.settings.playStyle == "classic",
		"sanitized"
	)
end)

test("save writes sanitized data", function()
	Fake.reset()
	local _, handle = SaveStore.load(3)
	assert(handle, "handle")
	local data: any = Schema.defaults()
	data.settings.playStyle = "hacked"
	data.bogus = true
	check(SaveStore.save(handle, data), "saved")
	check(Fake.records["u_3"].settings.playStyle == "classic", "sanitized before writing")
	check(Fake.records["u_3"].bogus == nil, "unknown fields dropped")
end)

test("load retries transient errors with backoff", function()
	Fake.reset()
	Fake.records["u_4"] = { seenWelcome = true }
	Fake.updateErrors = { "500: Internal error", "429: Too many requests" }
	local data, handle = SaveStore.load(4)
	check(handle and data.seenWelcome == true, "third try succeeds")
	check(Fake.calls.update == 3, `3 UpdateAsync calls, got {Fake.calls.update}`)
	check(Fake.waits[1] == 1 and Fake.waits[2] == 2, "backoff 1 s then 2 s")
end)

test("failed load returns defaults, warns, and never writes", function()
	Fake.reset()
	Fake.records["u_5"] = { seenWelcome = true, stats = { solved = 99 } }
	Fake.updateErrors = { "e1", "e2", "e3" }
	local data, handle = SaveStore.load(5)
	check(handle == nil and data.seenWelcome == false, "defaults with no handle")
	check(#Fake.warnings == 1 and string.find(Fake.warnings[1], "Enable Studio Access"), "warned")
	check(Fake.records["u_5"].stats.solved == 99 and Fake.records["u_5"].lock == nil, "untouched")
end)

test("permanent errors (no API access) don't retry", function()
	Fake.reset()
	Fake.updateErrors = { "502: API Services rejected request with error. HTTP 403 (Forbidden)" }
	local _, handle = SaveStore.load(6)
	check(handle == nil and Fake.calls.update == 1, "one try only")
end)

test("save retries and reports failure", function()
	Fake.reset()
	local _, handle = SaveStore.load(8)
	assert(handle, "handle")
	Fake.updateErrors = { "e1" }
	check(SaveStore.save(handle, Schema.defaults()), "second try succeeds")
	Fake.updateErrors = { "e1", "e2", "e3" }
	check(SaveStore.save(handle, Schema.defaults()) == false, "three failures -> false")
	check(string.find(Fake.warnings[#Fake.warnings], "failed after 3 tries"), "warned")
	check(handle.canWrite, "a failed write doesn't give up the save")
end)

test("budget of 0 waits briefly, then still goes ahead", function()
	Fake.reset()
	Fake.budget = 0
	local _, handle = SaveStore.load(9)
	check(handle and #Fake.waits == 10 and Fake.waits[1] == 0.5, `waited {#Fake.waits} times`)
end)

test("load waits for another server to release the save (switching devices)", function()
	Fake.reset()
	Fake.records["u_10"] = { stats = { solved = 4 }, lock = { id = "server-B", at = Fake.now } }
	Fake.onWait = function()
		if #Fake.waits == 2 then
			-- Server B's final save lands while we wait: newer data, lock released.
			Fake.records["u_10"] = { stats = { solved = 5 } }
		end
	end
	local data, handle = SaveStore.load(10)
	check(handle ~= nil and data.stats.solved == 5, "loaded the newer save after B let go")
	check(Fake.calls.update == 3 and Fake.waits[1] == 2.5, "polled until released")
	check(#Fake.warnings == 0, "no warning")
end)

test("a lock that is never released is taken over after the wait", function()
	Fake.reset()
	Fake.records["u_11"] = { stats = { solved = 2 }, lock = { id = "server-B", at = Fake.now } }
	Fake.onWait = function()
		Fake.records["u_11"].lock.at = Fake.now -- B keeps it fresh but never lets go
	end
	local data, handle = SaveStore.load(11)
	assert(handle, "handle")
	check(data.stats.solved == 2 and Fake.clock >= 25, "took over after ~25 s")
	check(Fake.records["u_11"].lock.id == handle.lockId, "lock is ours now")
	check(string.find(Fake.warnings[1], "took over"), "warned")
end)

test("a stale lock (dead server) is taken right away", function()
	Fake.reset()
	Fake.records["u_12"] = { lock = { id = "server-B", at = Fake.now - 600 } }
	local _, handle = SaveStore.load(12)
	check(handle ~= nil and #Fake.waits == 0, "no waiting")
end)

test("in Studio, a lock left by another Studio test is taken right away", function()
	Fake.reset()
	Fake.studio = true
	Fake.records["u_17"] = { lock = { id = "studio-old", at = Fake.now, studio = true } }
	local _, handle = SaveStore.load(17)
	check(handle ~= nil and #Fake.waits == 0, "no waiting in Studio")
	check(Fake.records["u_17"].lock.studio == true, "marked as a Studio lock")
	-- A live server's lock is still respected in Studio.
	Fake.records["u_18"] = { lock = { id = "live", at = Fake.now } }
	Fake.onWait = function()
		if #Fake.waits == 1 then
			Fake.records["u_18"].lock = nil
		end
	end
	local _, h2 = SaveStore.load(18)
	check(h2 ~= nil and #Fake.waits == 1, "waited for the live server")
end)

test("a server whose save was taken over stops writing", function()
	Fake.reset()
	local data, handle = SaveStore.load(13)
	assert(handle, "handle")
	Fake.records["u_13"] = { stats = { solved = 9 }, lock = { id = "server-B", at = Fake.now } }
	data.stats.solved = 1
	check(SaveStore.save(handle, data) == false and not handle.canWrite, "refused")
	check(Fake.records["u_13"].stats.solved == 9, "B's save untouched")
	check(SaveStore.save(handle, data, true) == false, "even the final save")
	check(Fake.records["u_13"].lock.id == "server-B", "B keeps the lock")
end)

test("a rejoin's new session can't be touched by the old one", function()
	Fake.reset()
	local data, old = SaveStore.load(14)
	assert(old, "old")
	check(SaveStore.save(old, data, true), "old session's final save")
	local _, new = SaveStore.load(14)
	assert(new, "new")
	data.stats.solved = 3
	check(SaveStore.save(old, data) == false, "a late write from the old session is refused")
	check(SaveStore.save(new, Schema.defaults()) and new.canWrite, "the new session saves fine")
end)

test("peek reads a summary without writing, and caches it", function()
	Fake.reset()
	Fake.records["u_15"] = {
		stats = { solved = 7, bestTimes = { ["6"] = 80 }, solvedBySize = { ["6"] = 7 } },
		recent = { { seed = 1, size = 6, time = 80, at = 1765000100 } },
		daily = { ["2026-12-06"] = 140 },
		savedAt = 1765000200,
	}
	local summary, savedAt = SaveStore.peek(15)
	assert(summary, "summary")
	check(summary.solved == 7 and summary.bestTimes["6"] == 80, "stats")
	check(summary.daily["2026-12-06"] == 140 and summary.lastSolveAt == 1765000100, "daily + last")
	check(savedAt == 1765000200 and Fake.calls.update == 0, "read only")
	SaveStore.peek(15)
	check(Fake.calls.get == 1, "cached")
	SaveStore.invalidatePeek(15)
	SaveStore.peek(15)
	check(Fake.calls.get == 2, "invalidated")
	local none = SaveStore.peek(16)
	check(none == nil, "never played -> nil")
end)

------------------------------------------------------------------------------------------------
-- Schema: difficulty, daily results, summaries

test("difficulty setting is sanitized", function()
	check(Schema.sanitizeSettings({}).difficulty == "medium", "default")
	check(Schema.sanitizeSettings({ difficulty = "hard" }).difficulty == "hard", "kept")
	check(Schema.sanitizeSettings({ difficulty = "nightmare" }).difficulty == "medium", "rejected")
end)

test("day keys and day seeds", function()
	check(Schema.isDayKey("2026-12-25") and not Schema.isDayKey("2026-12-5"), "format")
	check(not Schema.isDayKey(20261225) and not Schema.isDayKey("2026-12-25x"), "junk")
	-- 2026-12-26 03:00 UTC is still Dec 25 in US Central time.
	check(Schema.dayKey(1798254000) == "2026-12-25", `got {Schema.dayKey(1798254000)}`)
	local a, b = Schema.daySeed("2026-12-25"), Schema.daySeed("2026-12-26")
	check(a ~= b and a == Schema.daySeed("2026-12-25"), "stable and different per day")
	check(a >= 1 and a <= 2147483646 and a % 1 == 0, "in range")
end)

test("a daily solve records the day's first time only", function()
	local data = Schema.defaults()
	Schema.applySolve(data, { seed = 5, size = 7, time = 200, daily = "2026-12-25" }, 1798254000)
	Schema.applySolve(data, { seed = 5, size = 7, time = 90, daily = "2026-12-25" }, 1798254100)
	check(data.daily["2026-12-25"] == 200, "first time kept")
	check(data.stats.solved == 2 and data.recent[1].daily == "2026-12-25", "still counts")
	Schema.applySolve(data, { seed = 6, size = 7, time = 50, daily = "nope" }, 1798254200)
	check(data.recent[1].daily == nil and data.stats.solved == 3, "bad key ignored, solve counts")
end)

test("daily results are sanitized and trimmed to the newest days", function()
	local raw = { ["2026-12-25"] = 100, bad = 5, ["2026-12-24"] = -1 }
	for d = 1, 80 do
		raw[string.format("2026-10-%02d", math.min(d, 31))] = d
	end
	local clean = Schema.sanitizeDaily(raw)
	local n = 0
	for _ in clean do
		n += 1
	end
	check(clean["2026-12-25"] == 100 and clean.bad == nil and clean["2026-12-24"] == nil, "values")
	check(n <= Schema.MAX_DAILY, "trimmed")
	local current = Schema.sanitizeCurrent({
		seed = 1,
		size = 5,
		marks = string.rep(".", 25),
		daily = "2026-12-25",
	})
	check(current and current.daily == "2026-12-25", "current keeps its day")
end)

test("summaries carry only stats and daily results", function()
	local data = Schema.defaults()
	Schema.applySolve(data, { seed = 5, size = 6, time = 75 }, 1765000000)
	data.current = Schema.sanitizeCurrent({ seed = 1, size = 5, marks = string.rep(".", 25) })
	local summary: any = Schema.summarize(data)
	check(
		summary.solved == 1 and summary.bestTimes["6"] == 75 and summary.lastSolveAt == 1765000000,
		"stats"
	)
	check(summary.current == nil and summary.settings == nil, "nothing private")
	local back = Schema.sanitizeSummary(summary)
	check(back and back.solved == 1 and back.bestTimes["6"] == 75, "round trip")
	check(Schema.sanitizeSummary("x") == nil, "junk -> nil")
end)

test("day numbers and the together streak", function()
	check(Schema.dayNumber("1970-01-01") == 0 and Schema.dayNumber("1970-01-02") == 1, "epoch")
	check(Schema.dayNumber("2024-03-01") - Schema.dayNumber("2024-02-28") == 2, "leap year")
	check(Schema.dayNumber("2027-01-01") - Schema.dayNumber("2026-12-31") == 1, "new year")
	for _, key in { "2026-12-25", "2024-02-29", "2000-03-01", "1999-12-31" } do
		check(Schema.dayKeyFromNumber(Schema.dayNumber(key)) == key, `round trip {key}`)
	end

	local a = { ["2026-12-23"] = 60, ["2026-12-24"] = 70, ["2026-12-25"] = 80 }
	local b = { ["2026-12-23"] = 90, ["2026-12-24"] = 95 }
	local streak, both = Schema.togetherStreak(a, b, "2026-12-25")
	check(streak == 2 and not both, `today pending: counts to yesterday (got {streak})`)
	b["2026-12-25"] = 100
	streak, both = Schema.togetherStreak(a, b, "2026-12-25")
	check(streak == 3 and both, "both done today")
	streak = Schema.togetherStreak(a, b, "2026-12-27")
	check(streak == 0, "a missed day breaks it")
	b["2026-12-23"] = nil
	streak = Schema.togetherStreak(a, b, "2026-12-25")
	check(streak == 2, "a gap stops the count")
	check(Schema.togetherStreak({}, {}, "2026-12-25") == 0, "empty")
end)

test("Leahdoku's dailyRun: unlimited together streak via applySolve", function()
	local base = Schema.dayNumber("2026-12-25")
	local function noonOn(n: number): number -- noon US Central on day number n
		return n * 86400 + 18 * 3600
	end
	local mine, theirs = Schema.defaults(), Schema.defaults()
	local first = base - 149
	for n = first, base do
		local key = Schema.dayKeyFromNumber(n)
		Schema.applySolve(mine, { seed = n, size = 6, time = 80, daily = key }, noonOn(n))
		if n < base then -- partner hasn't solved today's yet
			Handlers.RecordSolve(theirs, { seed = n, size = 6, time = 90, daily = key }, noonOn(n))
		end
	end
	local n = 0
	for _ in mine.daily do
		n += 1
	end
	check(n == Schema.MAX_DAILY, "the map keeps 60 days")
	local run = mine.dailyRun :: any
	check(run and run.start == first and run.last == base, "dailyRun spans all 150 days")
	local summary = Schema.sanitizeSummary(Schema.summarize(theirs)) :: any
	local streak, both = Schema.togetherStreakFor(mine, summary, "2026-12-25")
	check(streak == 149 and not both, `today pending: counts to yesterday (got {streak})`)
	check(Schema.togetherStreak(mine.daily, summary.daily, "2026-12-25") == 59, "old cap")
	Schema.applySolve(theirs, { seed = 1, size = 6, time = 90, daily = "2026-12-25" }, noonOn(base))
	summary = Schema.sanitizeSummary(Schema.summarize(theirs))
	streak, both = Schema.togetherStreakFor(mine, summary, "2026-12-25")
	check(streak == 150 and both, `both today (got {streak})`)
	check(Schema.togetherStreakFor(mine, summary, "2026-12-27") == 0, "a missed day breaks it")
	-- The day's second solve and a non-daily solve change nothing.
	local before = table.clone(run)
	Schema.applySolve(mine, { seed = 2, size = 6, time = 10, daily = "2026-12-25" }, noonOn(base))
	Schema.applySolve(mine, { seed = 3, size = 6, time = 10 }, noonOn(base))
	local after = mine.dailyRun :: any
	check(after.start == before.start and after.last == base, "replays ignored")
	-- Far-future days are no longer recorded (map or run); tomorrow is (clock skew).
	Schema.applySolve(mine, { seed = 4, size = 6, time = 10, daily = "2027-02-01" }, noonOn(base))
	check(mine.daily["2027-02-01"] == nil and (mine.dailyRun :: any).last == base, "far future")
	check(mine.stats.solved == 153, "but the solve still counts")
	Schema.applySolve(mine, { seed = 5, size = 6, time = 10, daily = "2026-12-26" }, noonOn(base))
	check(mine.daily["2026-12-26"] == 10 and (mine.dailyRun :: any).last == base + 1, "tomorrow")
	-- Reload keeps it.
	local again = Schema.sanitize(mine) :: any
	check(again.dailyRun.start == first and again.dailyRun.last == base + 1, "kept on reload")
end)

print(`SERVER LOGIC PASS ({passed} tests)`)
