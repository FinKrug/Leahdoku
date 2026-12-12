--!strict
-- Word hive tests: generator over hundreds of seeds (word counts, center letter, pangrams,
-- determinism, speed), word checks, scoring, ranks, hints, word lists and the save sanitizer.
-- Run with: bash tools/run_tests.sh

local HiveEngine = require("./HiveEngine")
local HiveSave = require("./HiveSave")
local WordsLists = require("./WordsLists")
local Banned = require("./LeahdleBannedHashes")

local passed, failed = 0, 0
local function check(ok: boolean, what: string)
	if ok then
		passed += 1
	else
		failed += 1
		print("FAIL " .. what)
	end
end
local function eq(got: any, want: any, what: string)
	check(got == want, `{what}: got {tostring(got)}, want {tostring(want)}`)
end

local function fnv(s: string): number
	local h = 2166136261
	for i = 1, #s do
		h = bit32.bxor(h, string.byte(s, i))
		h = (h * 16777619) % 4294967296
	end
	return h
end
-- Local stand-in for Schema.gameDaySeed.
local function daySeed(key: string): number
	return (fnv("hive|" .. key) % 2147483646) + 1
end

local t0 = os.clock()
HiveEngine.warm()
local warmMs = (os.clock() - t0) * 1000
check(warmMs < 150, `index builds quickly ({math.floor(warmMs)} ms)`)

---------------------------------------------------------------------------------------------
-- Word lists

do
	local core = WordsLists.hiveCore()
	check(#core > 5000, `counted list is broad ({#core})`)
	local bad, dup = 0, 0
	local seen: { [string]: boolean } = {}
	for _, w in core do
		if
			#w < 4
			or string.find(w, "[^A-Z]")
			or string.find(w, "S")
			or bit32.band(HiveEngine.maskOf(w), 0) ~= 0
		then
			bad += 1
		end
		if seen[w] then
			dup += 1
		end
		seen[w] = true
	end
	eq(bad, 0, "counted words: 4+ letters, A-Z, no S")
	eq(dup, 0, "counted words unique")
	local bannedSet: { [number]: boolean } = {}
	for _, h in Banned do
		bannedSet[h] = true
	end
	local hits: { string } = {}
	for _, w in core do
		if bannedSet[fnv(string.lower(w))] then
			table.insert(hits, w)
		end
	end
	local bonus = WordsLists.hiveBonusWords()
	check(#bonus > 1000, "bonus list loaded")
	local overlap = 0
	for _, w in bonus do
		if bannedSet[fnv(string.lower(w))] then
			table.insert(hits, w)
		end
		if seen[w] then
			overlap += 1
		end
	end
	check(#hits == 0, "no banned words in Hive lists: " .. table.concat(hits, " "))
	eq(overlap, 0, "bonus words never duplicate counted words")
	for _, w in { "HELL", "KILL", "DEAD", "GORE", "POOP", "HATE" } do
		check(not seen[w], "not a counted word: " .. w)
	end
end

---------------------------------------------------------------------------------------------
-- Generator over many seeds

local function validate(p: HiveEngine.Puzzle, label: string): boolean
	local ok = true
	local function need(cond: boolean, what: string)
		if not cond then
			ok = false
			print(`FAIL {label}: {what}`)
		end
	end
	need(#p.letters == 7, "7 letters")
	local letterSet: { [string]: boolean } = {}
	for i = 1, #p.letters do
		letterSet[string.sub(p.letters, i, i)] = true
	end
	local distinct = 0
	for _ in letterSet do
		distinct += 1
	end
	need(distinct == 7, "letters distinct")
	need(not letterSet.S, "no S")
	need(#p.outer == 6, "6 outer letters")
	need(string.sub(p.letters, 1, 1) == p.center, "center first")
	need(#p.pangrams >= 1, "has a pangram")
	local total = 0
	for _, w in p.words do
		need(string.find(w, p.center, 1, true) ~= nil, "center in " .. w)
		need(#w >= 4, "length of " .. w)
		for i = 1, #w do
			need(letterSet[string.sub(w, i, i)] == true, "letters of " .. w)
		end
		total += HiveEngine.wordScore(w)
	end
	need(total == p.maxScore, "maxScore adds up")
	for _, w in p.pangrams do
		need(p.wordSet[w] == true and HiveEngine.isPangram(w), "pangram " .. w)
	end
	for i = 2, #p.words do
		need(p.words[i - 1] < p.words[i], "words sorted and unique")
	end
	return ok
end

do
	local worst, total, n = 0, 0, 0
	local inRange, outOfRange = 0, 0
	local minW, maxW, maxScore = math.huge, 0, 0
	local allValid = true
	for i = 1, 400 do
		local seed = i * 104729 + 17
		local s = os.clock()
		local p = HiveEngine.generate(seed)
		local dt = os.clock() - s
		worst = math.max(worst, dt)
		total += dt
		n += 1
		if not validate(p, "seed " .. seed) then
			allValid = false
		end
		if #p.words >= HiveEngine.MIN_WORDS and #p.words <= HiveEngine.MAX_WORDS then
			inRange += 1
		else
			outOfRange += 1
		end
		minW = math.min(minW, #p.words)
		maxW = math.max(maxW, #p.words)
		maxScore = math.max(maxScore, p.maxScore)
	end
	check(allValid, "every generated hive is valid")
	eq(outOfRange, 0, `word counts in {HiveEngine.MIN_WORDS}-{HiveEngine.MAX_WORDS}`)
	check(maxScore <= HiveEngine.MAX_SCORE, `max score reasonable ({maxScore})`)
	check(worst < 0.030, `worst generate < 30 ms ({math.floor(worst * 1000 * 10) / 10} ms)`)
	print(
		`hive: 400 hives, {minW}-{maxW} words, avg {math.floor(total / n * 1e5) / 100} ms,`
			.. ` worst {math.floor(worst * 1e5) / 100} ms`
	)

	-- Easy hives
	local easyOk, easyWorst = true, 0
	for i = 1, 200 do
		local seed = i * 7919 + 3
		local s = os.clock()
		local p = HiveEngine.generate(seed, true)
		easyWorst = math.max(easyWorst, os.clock() - s)
		if not validate(p, "easy seed " .. seed) then
			easyOk = false
		end
		if #p.words < HiveEngine.EASY_MIN_WORDS or #p.words > HiveEngine.EASY_MAX_WORDS then
			easyOk = false
			print(`FAIL easy seed {seed}: {#p.words} words`)
		end
		check(p.easy, "easy flag")
	end
	check(easyOk, "easy hives valid and small")
	check(easyWorst < 0.030, `easy generate < 30 ms ({math.floor(easyWorst * 1e5) / 100} ms)`)

	-- Determinism
	local a = HiveEngine.generate(daySeed("2026-12-25"))
	local b = HiveEngine.generate(daySeed("2026-12-25"))
	check(a.letters == b.letters and #a.words == #b.words, "same seed, same hive")
	check(table.concat(a.words, ",") == table.concat(b.words, ","), "same seed, same words")
	local c = HiveEngine.generate(daySeed("2026-12-26"))
	check(a.letters ~= c.letters, "next day differs")
	local distinct: { [string]: boolean } = {}
	local count = 0
	for d = 1, 120 do
		local p = HiveEngine.generate(daySeed(string.format("2027-%03d", d)))
		local key = p.letters
		if not distinct[key] then
			distinct[key] = true
			count += 1
		end
	end
	check(count >= 115, `daily hives vary ({count}/120)`)
end

---------------------------------------------------------------------------------------------
-- Practice hive

do
	local p = HiveEngine.practice()
	check(validate(p, "practice"), "practice hive valid")
	check(p.wordSet[HiveEngine.PRACTICE_PANGRAM] == true, "practice pangram is a word")
	check(#p.words >= 12 and #p.words <= 30, `practice size ({#p.words})`)
	for _, w in { "PALE", "PLACE", "APPLE" } do
		check(p.wordSet[w] == true, "practice has " .. w)
	end
end

---------------------------------------------------------------------------------------------
-- Checking words and scoring

do
	local p = HiveEngine.practice() -- center A; P E C F U L
	local found: { [string]: boolean } = {}
	local r = HiveEngine.check(p, found, "pal")
	eq(r.reason, "short", "too short")
	r = HiveEngine.check(p, found, "PEEL")
	eq(r.reason, "center", "missing center")
	r = HiveEngine.check(p, found, "PLATE")
	eq(r.reason, "letters", "letter outside the hive")
	r = HiveEngine.check(p, found, "PAPLE")
	eq(r.reason, "notword", "not a word")
	r = HiveEngine.check(p, found, "pale")
	check(r.ok and r.points == 1 and not r.pangram and r.word == "PALE", "4 letters = 1 point")
	found.PALE = true
	r = HiveEngine.check(p, found, "PALE")
	eq(r.reason, "found", "already found")
	r = HiveEngine.check(p, found, "PLACE")
	check(r.ok and r.points == 5, "5 letters = 5 points")
	r = HiveEngine.check(p, found, "PEACEFUL")
	check(r.ok and r.pangram and r.points == 15, "pangram = 8 + 7")
	-- A bonus word: real, uses the letters, but not counted.
	local bonusWord: string? = nil
	for _, w in WordsLists.hiveBonusWords() do
		local ok = string.find(w, "A", 1, true) ~= nil
		for i = 1, #w do
			if not string.find("APECFUL", string.sub(w, i, i), 1, true) then
				ok = false
				break
			end
		end
		if ok then
			bonusWord = w
			break
		end
	end
	if bonusWord then
		r = HiveEngine.check(p, found, bonusWord)
		check(not r.ok and r.bonus and r.points == 0, "bonus word accepted, no points: " .. bonusWord)
	end

	eq(HiveEngine.wordScore("PALE"), 1, "score 4")
	eq(HiveEngine.wordScore("PALACE"), 6, "score 6")
	eq(HiveEngine.scoreOf({ "PALE", "PALACE", "PEACEFUL" }), 1 + 6 + 15, "scoreOf")

	-- Hints: the most common unfound word, never one she has.
	local all: { [string]: boolean } = {}
	local hinted: { [string]: boolean } = {}
	for _ = 1, #p.words do
		local w = HiveEngine.hintWord(p, all)
		check(w ~= nil and not all[w] and p.wordSet[w :: string] == true, "hint is an unfound word")
		if w then
			check(not hinted[w], "hint not repeated")
			hinted[w] = true
			all[w] = true
		end
	end
	eq(HiveEngine.hintWord(p, all), nil, "no hint when everything is found")
end

---------------------------------------------------------------------------------------------
-- Ranks

do
	local max = 200
	eq(HiveEngine.rankFor(0, max), 1, "0 points = Beginner")
	eq(HiveEngine.rankName(1), "Beginner", "rank 1 name")
	eq(HiveEngine.rankName(HiveEngine.WIN_RANK), "Nice", "win rank is Nice")
	eq(HiveEngine.rankName(HiveEngine.GENIUS_RANK), "Genius", "genius rank")
	eq(HiveEngine.rankName(HiveEngine.QUEEN_RANK), "Queen Leah", "top rank")
	eq(HiveEngine.rankThreshold(HiveEngine.WIN_RANK, max), 60, "Nice at 30%")
	eq(HiveEngine.rankFor(59, max), HiveEngine.WIN_RANK - 1, "just below Nice")
	eq(HiveEngine.rankFor(60, max), HiveEngine.WIN_RANK, "Nice reached")
	eq(HiveEngine.rankFor(199, max), HiveEngine.GENIUS_RANK, "199 = Genius")
	eq(HiveEngine.rankFor(200, max), HiveEngine.QUEEN_RANK, "all points = Queen Leah")
	local last = -1
	local increasing = true
	for i = 1, #HiveEngine.RANKS do
		local t = HiveEngine.rankThreshold(i, 137)
		if t < last then
			increasing = false
		end
		last = t
	end
	check(increasing, "thresholds never decrease")
	eq(HiveEngine.rankThreshold(HiveEngine.QUEEN_RANK, 137), 137, "queen = max")
	-- Tiny hives still order ranks sensibly.
	eq(HiveEngine.rankFor(0, 3), 1, "tiny hive start")
	eq(HiveEngine.rankFor(3, 3), HiveEngine.QUEEN_RANK, "tiny hive done")
end

---------------------------------------------------------------------------------------------
-- Save sanitizer

do
	local junk: { any } = {
		nil,
		1,
		"hive",
		{},
		{ mode = "daily", seed = 5 }, -- daily needs a day
		{ mode = "unlimited" }, -- needs a seed
		{ mode = "unlimited", seed = -1 },
		{ mode = "unlimited", seed = 1.5 },
		{ mode = "unlimited", seed = "5" },
		{ mode = "zzz", seed = 5 },
		{ mode = "daily", seed = 5, day = "2026-1-1" },
	}
	for i, j in junk do
		eq(HiveSave.sanitizeCurrent(j), nil, "junk current #" .. i)
	end
	local c = HiveSave.sanitizeCurrent({
		mode = "daily",
		day = "2026-12-25",
		seed = 12345,
		easy = "yes",
		found = { "PALE", "pale", "PAL", "PALE", 7, "PLACE", string.rep("A", 40) },
		bonus = "nope",
		hints = 99,
		elapsed = 0 / 0,
		recorded = 1,
		score = 9999,
	}) :: any
	check(c ~= nil, "good current kept")
	if c then
		eq(#c.found, 2, "found keeps valid unique words")
		eq(c.found[2], "PLACE", "found order kept")
		eq(#c.bonus, 0, "junk bonus")
		eq(c.hints, 3, "hints capped")
		eq(c.elapsed, 0, "NaN elapsed")
		eq(c.easy, false, "easy must be true")
		eq(c.recorded, false, "recorded must be true")
		eq(c.score, nil, "score never stored")
	end
	local many = {}
	for i = 1, 500 do
		many[i] = "WORD" .. string.char(65 + i % 26) .. string.char(65 + (i // 26) % 26)
	end
	local c2 = HiveSave.sanitizeCurrent({ mode = "unlimited", seed = 1, found = many }) :: any
	check(c2 and #c2.found == 150, "found capped")
	local x = HiveSave.sanitizeCurrent({ mode = "extra", of = "2026-12-25", seed = 3 }) :: any
	check(x and x.of == "2026-12-25" and x.day == nil and x.recorded, "extra mode keeps its day in of")
	eq(HiveSave.sanitizeCurrent({ mode = "extra", day = "2026-12-25", seed = 3 }), nil, "extra needs of")
	eq(HiveSave.sanitizeExtra("x"), nil, "junk extra")
	local e = HiveSave.sanitizeExtra({
		daily = { mode = "daily", day = "2026-12-25", seed = 9, found = { "PALE" } },
		done = { day = "2026-12-24", found = { "PLACE", "x", 5 } },
	}) :: any
	-- Review fix: the stash is now `parkedDaily`; a legacy `daily` stash is read into it.
	check(e and e.parkedDaily and e.parkedDaily.found[1] == "PALE", "legacy stash kept")
	check(e and e.daily == nil, "legacy stash key dropped")
	check(e and e.done and #e.done.found == 1, "done words cleaned")
	local e2 = HiveSave.sanitizeExtra({
		daily = { mode = "unlimited", seed = 9 },
		done = { day = 5, found = {} },
	}) :: any
	check(e2 and e2.parkedDaily == nil and e2.done == nil, "bad stash and done dropped")
	local e3 = HiveSave.sanitizeExtra({
		parkedDaily = { mode = "extra", of = "2026-12-25", seed = 9 },
	}) :: any
	check(e3 and e3.parkedDaily and e3.parkedDaily.of == "2026-12-25", "parked extra hive kept")

	-- Review fix: a daily left from an earlier day resumes as unlimited (no late daily).
	local today = "2026-12-26"
	local cur = HiveSave.sanitizeCurrent({
		mode = "daily", day = "2026-12-25", seed = 9, found = { "PALE" }, elapsed = 40,
	}) :: any
	local r = HiveSave.forResume(cur, today)
	check(r.mode == "unlimited" and r.day == nil, "past daily resumes as unlimited")
	check(r.seed == 9 and r.found[1] == "PALE" and r.elapsed == 40, "hive kept")
	check(cur.mode == "daily", "forResume doesn't change its input")
	local back = HiveSave.sanitizeCurrent(r) :: any
	check(back and back.mode == "unlimited" and not back.recorded, "converted hive sanitizes")
	local todays = HiveSave.sanitizeCurrent({ mode = "daily", day = today, seed = 9 }) :: any
	check(HiveSave.forResume(todays, today) == todays, "today's daily unchanged")
	local ext = HiveSave.sanitizeCurrent({ mode = "extra", of = "2026-12-20", seed = 9 }) :: any
	check(HiveSave.forResume(ext, today) == ext, "recorded extra hive unchanged")
end

print(`hive: {passed} passed, {failed} failed`)
if failed > 0 then
	error("hive tests failed")
end
