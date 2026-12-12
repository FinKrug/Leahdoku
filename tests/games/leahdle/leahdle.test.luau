--!strict
-- Leahdle tests: scoring (every duplicate-letter case), validation, word lists, determinism,
-- hints, grids and the save sanitizers. Run with: bash tools/run_tests.sh

local LeahdleEngine = require("./LeahdleEngine")
local LeahdleSave = require("./LeahdleSave")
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
-- Local stand-in for Schema.gameDaySeed (the real one lives in Schema; same idea).
local function daySeed(key: string): number
	return (fnv("leahdle|" .. key) % 2147483646) + 1
end

---------------------------------------------------------------------------------------------
-- Scoring

local score = LeahdleEngine.score
local cases = {
	-- answer, guess, marks
	{ "HEART", "HEART", "GGGGG" },
	{ "HEART", "PLANE", "BBGBY" },
	{ "HEART", "TEARS", "YGGGB" },
	{ "HEART", "BUMPY", "BBBBB" },
	{ "HEART", "EARTH", "YYYYY" },
	-- two of a letter in the guess, one in the answer: only one lights up
	{ "CRANE", "EERIE", "BBYBG" }, -- green E wins; the other E's are gray
	{ "HEART", "EERIE", "BGYBB" }, -- the green E uses up the only E
	{ "PLANE", "EERIE", "BBBBG" },
	{ "OCEAN", "EERIE", "YBBBB" }, -- leftmost E takes the yellow
	{ "SPEED", "ABIDE", "BBBYY" },
	{ "LEVEL", "EERIE", "YGBBB" }, -- one E green, one E yellow, third E gray
	{ "ROBOT", "FLOOR", "BBYGY" },
	{ "ABBEY", "KEBAB", "BYGYY" },
	{ "ABBEY", "BABES", "YYGGB" },
	{ "ARRAY", "RARER", "YYGBB" },
	-- two in the answer, one in the guess
	{ "SPEED", "CREPT", "BBGYB" },
	{ "GEESE", "THEME", "BBGBG" },
	-- both have two
	{ "SPEED", "EERIE", "YYBBB" },
	{ "SPEED", "SPEED", "GGGGG" },
	{ "ALLOW", "LOLLY", "YYGBB" },
	{ "SKILL", "LILLY", "YYBGB" },
	-- green later in the word still beats an earlier yellow
	{ "STEEL", "LEVEL", "BYBGG" },
	{ "CIGAR", "AROMA", "YYBBB" },
	{ "BELLY", "LLAMA", "YYBBB" },
	{ "TOOTH", "OTTOS", "YYYYB" },
	{ "TOOTH", "TOTEM", "GGYBB" },
}
for _, c in cases do
	eq(score(c[2], c[1]), c[3], `score({c[2]} vs {c[1]})`)
end

-- Property: marks never color more copies of a letter than the answer has, and G exactly
-- where letters match.
do
	local answers = WordsLists.leahdleAnswers()
	local bad = 0
	for i = 1, 4000 do
		local a = answers[(i * 37) % #answers + 1]
		local g = answers[(i * 101 + 7) % #answers + 1]
		local m = score(g, a)
		for j = 1, 5 do
			local isG = string.sub(m, j, j) == "G"
			if isG ~= (string.sub(g, j, j) == string.sub(a, j, j)) then
				bad += 1
			end
		end
		local colored: { [string]: number } = {}
		for j = 1, 5 do
			if string.sub(m, j, j) ~= "B" then
				local ch = string.sub(g, j, j)
				colored[ch] = (colored[ch] or 0) + 1
			end
		end
		for ch, n in colored do
			local _, inAnswer = string.gsub(a, ch, ch)
			if n > inAnswer then
				bad += 1
			end
		end
		-- A gray letter must not appear in the answer more times than it's colored.
		for j = 1, 5 do
			if string.sub(m, j, j) == "B" then
				local ch = string.sub(g, j, j)
				local _, inAnswer = string.gsub(a, ch, ch)
				if (colored[ch] or 0) < inAnswer then
					bad += 1
				end
			end
		end
	end
	eq(bad, 0, "scoring properties over 4000 pairs")
end

---------------------------------------------------------------------------------------------
-- Word lists

local answers = WordsLists.leahdleAnswers()
check(#answers >= 2000, `at least 2000 answers ({#answers})`)
check(#answers <= 3000, `answers stay familiar ({#answers})`)
do
	local seen: { [string]: boolean } = {}
	local okShape, unique, inGuesses = true, true, true
	for _, w in answers do
		if #w ~= 5 or string.find(w, "[^A-Z]") then
			okShape = false
		end
		if seen[w] then
			unique = false
		end
		seen[w] = true
		if not WordsLists.isLeahdleWord(w) then
			inGuesses = false
		end
	end
	check(okShape, "every answer is 5 uppercase letters")
	check(unique, "answers are unique")
	check(inGuesses, "every answer is a valid guess")
end
check(WordsLists.leahdleEasyCount() >= 200, "easy pool exists")
check(WordsLists.leahdleEasyCount() <= #answers, "easy pool within answers")

-- Valid guesses (count them through the data module).
do
	local data = require("./WordsLeahdleData") :: any
	local n, badLen = 0, 0
	for w in string.gmatch(data.guesses, "%a+") do
		n += 1
		if #w ~= 5 then
			badLen += 1
		end
	end
	eq(badLen, 0, "every guess has 5 letters")
	check(n + #answers >= 10000, `valid guesses >= 10000 ({n + #answers})`)
end

-- No banned word anywhere (hashes, so the repo never stores the words).
do
	local bannedSet: { [number]: boolean } = {}
	for _, h in Banned do
		bannedSet[h] = true
	end
	check(#Banned > 100, "banned hash list loaded")
	local hits = {}
	local data = require("./WordsLeahdleData") :: any
	for _, block in { data.answers, data.guesses } do
		for w in string.gmatch(block, "%a+") do
			if bannedSet[fnv(string.lower(w))] then
				table.insert(hits, w)
			end
		end
	end
	check(#hits == 0, "no banned words in Leahdle lists: " .. table.concat(hits, " "))
	-- A few words that must never be answers.
	for _, w in { "DEATH", "BLOOD", "KNIFE", "DYING", "GRIEF", "VOMIT", "WIDOW" } do
		check(not LeahdleEngine.isAnswer(w), "not an answer: " .. w)
	end
end

---------------------------------------------------------------------------------------------
-- Validation

check(LeahdleEngine.isValidGuess("crane"), "crane valid (lowercase)")
check(LeahdleEngine.isValidGuess("HEART"), "HEART valid")
check(LeahdleEngine.isValidGuess(" heart "), "spaces ignored")
check(not LeahdleEngine.isValidGuess("ZZZZZ"), "ZZZZZ invalid")
check(not LeahdleEngine.isValidGuess("HEARTS"), "6 letters invalid")
check(not LeahdleEngine.isValidGuess("HEAR"), "4 letters invalid")
check(not LeahdleEngine.isValidGuess("HE4RT"), "digits invalid")
check(not LeahdleEngine.isValidGuess(""), "empty invalid")

---------------------------------------------------------------------------------------------
-- Daily and unlimited picks

do
	local a1 = LeahdleEngine.dailyAnswer(daySeed("2026-12-25"))
	local a2 = LeahdleEngine.dailyAnswer(daySeed("2026-12-25"))
	eq(a1, a2, "daily answer is deterministic")
	check(LeahdleEngine.isAnswer(a1), "daily answer is an answer")
	local distinct: { [string]: boolean } = {}
	local count = 0
	for d = 1, 365 do
		local key = string.format("2027-%02d-%02d", (d - 1) // 28 + 1, (d - 1) % 28 + 1)
		local w = LeahdleEngine.dailyAnswer(daySeed(key))
		if not distinct[w] then
			distinct[w] = true
			count += 1
		end
	end
	check(count > 320, `daily answers vary over a year ({count} distinct of 365)`)

	eq(LeahdleEngine.randomAnswer(99, false), LeahdleEngine.randomAnswer(99, false), "random det.")
	local easyCount = WordsLists.leahdleEasyCount()
	local easySet: { [string]: boolean } = {}
	for i = 1, easyCount do
		easySet[answers[i]] = true
	end
	local recent: { string } = {}
	for i = 1, easyCount // 2 do
		table.insert(recent, answers[i])
	end
	local recentSet: { [string]: boolean } = {}
	for _, w in recent do
		recentSet[w] = true
	end
	local allEasy, noneRecent = true, true
	for seed = 1, 300 do
		local w = LeahdleEngine.randomAnswer(seed, true, recent)
		if not easySet[w] then
			allEasy = false
		end
		if recentSet[w] then
			noneRecent = false
		end
	end
	check(allEasy, "easy picks come from the easy pool")
	check(noneRecent, "unlimited avoids recent answers")
end

---------------------------------------------------------------------------------------------
-- Playing a game

do
	local g = LeahdleEngine.newGame("heart")
	eq(g.answer, "HEART", "answer uppercased")
	local r = LeahdleEngine.submit(g, "PLA")
	check(not r.ok and r.reason == "short", "short guess rejected")
	r = LeahdleEngine.submit(g, "QQQQQ")
	check(not r.ok and r.reason == "notword", "unknown word rejected")
	eq(#g.guesses, 0, "rejected guesses don't count")
	r = LeahdleEngine.submit(g, "plane")
	check(r.ok and r.marks == "BBGBY" and not r.won, "first guess scored")
	r = LeahdleEngine.submit(g, "TEARS")
	check(r.ok and r.marks == "YGGGB", "second guess scored")
	local keys = LeahdleEngine.keyStates(g)
	eq(keys.A, "G", "key A green")
	eq(keys.E, "G", "key E green (green beats earlier yellow)")
	eq(keys.T, "Y", "key T yellow")
	eq(keys.P, "B", "key P gray")
	eq(keys.Z, nil, "key Z untouched")
	r = LeahdleEngine.submit(g, "HEART")
	check(r.ok and r.won and g.status == "won", "win")
	r = LeahdleEngine.submit(g, "CRANE")
	check(not r.ok and r.reason == "over", "no guesses after a win")
	eq(LeahdleEngine.grid(g), "BBGBY.YGGGB.GGGGG", "grid")

	local lose = LeahdleEngine.newGame("HEART")
	for _, w in { "CRANE", "PLANE", "TEARS", "BUMPY", "FOLKS", "WIDTH" } do
		LeahdleEngine.submit(lose, w)
	end
	eq(lose.status, "lost", "lost after six guesses")
	eq(#lose.guesses, 6, "six guesses kept")
	local grid = LeahdleEngine.grid(lose)
	check(#grid <= 64 and not string.find(grid, "[^%w%._%-]"), "grid fits Schema")

	-- Hints
	local h = LeahdleEngine.newGame("HEART")
	LeahdleEngine.submit(h, "HOUSE") -- H green
	eq(LeahdleEngine.hintPosition(h), 2, "hint skips found spots")
	local pos, letter = LeahdleEngine.useHint(h)
	check(pos == 2 and letter == "E", "hint reveals spot 2 = E")
	eq(LeahdleEngine.hintPosition(h), nil, "only one hint")
	local p2 = LeahdleEngine.useHint(h)
	eq(p2, nil, "second hint refused")
	LeahdleEngine.submit(h, "HEART")
	local hg = LeahdleEngine.grid(h)
	eq(hg, "GBBBY.GGGGG.H", "grid marks the hint")
	local rows, used = LeahdleEngine.parseGrid(hg)
	check(#rows == 2 and rows[2] == "GGGGG" and used, "parseGrid round trip")
	local rows2, used2 = LeahdleEngine.parseGrid("GGXGG.<>.BBBBB.H.H.YYYYY")
	check(#rows2 == 2 and used2, "parseGrid skips junk")
	local rows3 = LeahdleEngine.parseGrid(42)
	eq(#rows3, 0, "parseGrid of junk")

	-- Restore
	local back = LeahdleEngine.restore("HEART", { "PLANE", "ZZZZZ", "TEARS" }, 3)
	eq(#back.guesses, 2, "restore drops invalid guesses")
	eq(back.hint, 3, "restore keeps hint")
	local done = LeahdleEngine.restore("HEART", { "HEART", "CRANE" }, nil)
	check(done.status == "won" and #done.guesses == 1, "restore stops at a win")
end

---------------------------------------------------------------------------------------------
-- Recent list

do
	local text = ""
	for i = 1, 200 do
		text = LeahdleEngine.pushRecent(text, answers[i])
	end
	local list = LeahdleEngine.unpackRecent(text)
	eq(#list, LeahdleEngine.RECENT_LIMIT, "recent list capped")
	eq(list[1], answers[200], "newest first")
	eq(#LeahdleEngine.unpackRecent(nil), 0, "unpack junk")
end

---------------------------------------------------------------------------------------------
-- Save sanitizers

do
	local junk: { any } = {
		nil,
		42,
		"x",
		{},
		{ mode = "daily" },
		{ mode = "daily", answer = "HEART" }, -- daily needs a day
		{ mode = "weird", answer = "HEART" },
		{ mode = "unlimited", answer = "heart" }, -- lowercase rejected
		{ mode = "unlimited", answer = "HEARTS" },
		{ mode = "unlimited", answer = { "H" } },
	}
	for i, j in junk do
		eq(LeahdleSave.sanitizeCurrent(j), nil, "junk current #" .. i)
	end
	local c = LeahdleSave.sanitizeCurrent({
		mode = "daily",
		day = "2026-12-25",
		answer = "HEART",
		guesses = { "PLANE", "TEARS", "bad", "HEART" },
		hint = 9,
		elapsed = -5,
		extra = "dropped",
	}) :: any
	check(c ~= nil, "good current kept")
	if c then
		eq(#c.guesses, 2, "guesses stop at the first bad one")
		eq(c.hint, nil, "bad hint dropped")
		eq(c.elapsed, 0, "elapsed clamped")
		eq(c.extra, nil, "unknown fields dropped")
	end
	local many = {}
	for i = 1, 20 do
		many[i] = "CRANE"
	end
	local c2 = LeahdleSave.sanitizeCurrent({
		mode = "unlimited",
		answer = "HEART",
		guesses = many,
		hint = 2,
		elapsed = 1e12,
	}) :: any
	check(c2 and #c2.guesses == 6 and c2.hint == 2 and c2.elapsed == 360000, "caps applied")
	eq(LeahdleSave.sanitizeExtra(5), nil, "junk extra")
	local e = LeahdleSave.sanitizeExtra({ recent = "CRANEHEARTxx" }) :: any
	eq(e and e.recent, "CRANEHEART", "extra keeps whole words")
	local e2 = LeahdleSave.sanitizeExtra({ recent = string.rep("CRANE", 400) }) :: any
	eq(e2 and #e2.recent, 750, "extra capped at 150 words")
	local e3 = LeahdleSave.sanitizeExtra({ recent = 7 }) :: any
	eq(e3 and e3.recent, "", "extra with junk recent")
	local e4 = LeahdleSave.sanitizeExtra({
		daily = { mode = "daily", day = "2026-12-25", answer = "HEART", guesses = { "PLANE" } },
		done = { day = "2026-12-24", guesses = { "CRANE", "nope", "HEART" } },
	}) :: any
	-- Review fix: the stash is now `parkedDaily`; a legacy `daily` stash is read into it.
	check(e4 and e4.parkedDaily and e4.parkedDaily.guesses[1] == "PLANE", "legacy stash kept")
	check(e4 and e4.daily == nil, "legacy stash key dropped")
	check(e4 and e4.done and #e4.done.guesses == 1, "done guesses cleaned")
	local e5 = LeahdleSave.sanitizeExtra({
		daily = { mode = "unlimited", answer = "HEART" },
		done = { day = "bad", guesses = {} },
	}) :: any
	check(e5 and e5.parkedDaily == nil and e5.done == nil, "bad stash and done dropped")
	local e6 = LeahdleSave.sanitizeExtra({
		recent = "CRANE",
		parkedDaily = { mode = "daily", day = "2026-12-26", answer = "HEART", guesses = {} },
		daily = { mode = "daily", day = "2026-12-25", answer = "HEART", guesses = {} },
	}) :: any
	check(e6 and e6.parkedDaily and e6.parkedDaily.day == "2026-12-26", "parkedDaily wins")
	check(e6 and e6.recent == "CRANE", "parking keeps other extra fields")

	-- Review fix: a daily left from an earlier day resumes as unlimited (no late daily).
	local today = "2026-12-26"
	local cur = LeahdleSave.sanitizeCurrent({
		mode = "daily", day = "2026-12-25", answer = "HEART", guesses = { "CRANE" }, elapsed = 30,
	}) :: any
	local r = LeahdleSave.forResume(cur, today)
	check(r.mode == "unlimited" and r.day == nil, "past daily resumes as unlimited")
	check(r.answer == "HEART" and r.guesses[1] == "CRANE" and r.elapsed == 30, "board kept")
	check(cur.mode == "daily" and cur.day == "2026-12-25", "forResume doesn't change its input")
	local back = LeahdleSave.sanitizeCurrent(r) :: any
	check(back and back.mode == "unlimited", "converted game still sanitizes")
	local todays = LeahdleSave.sanitizeCurrent({
		mode = "daily", day = today, answer = "HEART", guesses = {},
	}) :: any
	check(LeahdleSave.forResume(todays, today) == todays, "today's daily unchanged")
	local unl = LeahdleSave.sanitizeCurrent({ mode = "unlimited", answer = "HEART" }) :: any
	check(LeahdleSave.forResume(unl, today) == unl, "unlimited unchanged")
end

print(`leahdle: {passed} passed, {failed} failed`)
if failed > 0 then
	error("leahdle tests failed")
end
