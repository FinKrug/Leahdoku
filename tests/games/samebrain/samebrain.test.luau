--!strict
-- Tests for Same Brain (src/shared/Games/SameBrain): prompt rotation, answer matching, scoring,
-- save sanitizing and the public view. Run by tools/run_tests.sh with the standalone Luau CLI.

local Logic = require("./SameBrainLogic")
local Prompts = require("./SameBrainPrompts")
local Save = require("./SameBrainSave")
local Schema = require("./Schema")

local passed, failed = 0, 0

local function check(cond: any, msg: string)
	if cond then
		passed += 1
	else
		failed += 1
		print("FAIL: " .. msg)
	end
end

local function eq(a: any, b: any, msg: string)
	check(a == b, `{msg} (expected {tostring(b)}, got {tostring(a)})`)
end

local seedFn = Schema.gameDaySeed

------------------------------------------------------------------------------------------------
-- Prompt pool

do
	local all = Prompts.all()
	check(#Prompts.general >= 195, `pool has ~200 general prompts (has {#Prompts.general})`)
	check(#Prompts.playful >= 200, `~200 playful prompts too (has {#Prompts.playful})`)
	for _, p in Prompts.playful do
		table.insert(all, p)
	end
	local seen: { [string]: boolean } = {}
	local seenKey: { [string]: string } = {}
	for _, p in all do
		check(type(p) == "string" and #p > 0, "prompt is a non-empty string")
		check(not seen[p], "duplicate prompt: " .. p)
		seen[p] = true
		local n = utf8.len(p) or 999
		check(n <= Save.MAX_PROMPT_CHARS, "prompt too long: " .. p)
		local stray = string.find(p, "^%s") or string.find(p, "%s$") or string.find(p, "%s%s")
		check(not stray, "prompt has stray spaces: " .. p)
		-- Near-duplicates ("A fruit" vs "a fruit!") are duplicates too.
		local key = Logic.normalize(p)
		check(seenKey[key] == nil, `near-duplicate prompts: "{p}" / "{seenKey[key]}"`)
		seenKey[key] = p
	end
	-- Special days: a full round each, none of them used anywhere else.
	for day, list in Prompts.special do
		check(Logic.isDayKey(day), "special day key: " .. day)
		eq(#list, Logic.countFor(day), "special day has a full round: " .. day)
		for _, p in list do
			local n = utf8.len(p) or 999
			check(n <= Save.MAX_PROMPT_CHARS, "special prompt too long: " .. p)
			local key = Logic.normalize(p)
			check(seenKey[key] == nil, `special prompt repeats another: "{p}"`)
			seenKey[key] = p
		end
	end
	check(Prompts.special["2026-12-25"] ~= nil, "Christmas 2026 has its own round")
	eq(#Prompts.personal, 0, "personal prompts ship empty (examples are commented out)")
	check(#Prompts.practice == 2, "practice has 2 prompts")
	for _, item in Prompts.practice do
		check(#item.answers >= 1, "practice prompt has sample answers")
	end
end

------------------------------------------------------------------------------------------------
-- Daily prompt selection

local function promptsFor(day: string, pool: { string }?): ({ string }, { number })
	return Logic.promptsForDay(day, pool or Prompts.all(), seedFn)
end

do
	local a1 = promptsFor("2026-12-25")
	local a2 = promptsFor("2026-12-25")
	eq(#a1, 5, "five prompts a day")
	for i = 1, 5 do
		eq(a1[i], a2[i], "same day, same prompts")
	end
	local b = promptsFor("2026-12-26")
	local same = 0
	for i = 1, 5 do
		if a1[i] == b[i] then
			same += 1
		end
	end
	check(same < 5, "next day has different prompts")
	-- default seed is deterministic too
	local d1 = Logic.promptsForDay("2027-03-01", Prompts.all())
	local d2 = Logic.promptsForDay("2027-03-01", Prompts.all())
	eq(table.concat(d1, "|"), table.concat(d2, "|"), "default seed deterministic")
end

-- Whole rounds: 5 prompts up to Dec 28, 2026, then 10 (every other one playful).
do
	local function roundFor(day: string): { string }
		return Logic.roundPrompts(day, Prompts.all(), Prompts.playful, seedFn)
	end
	eq(Logic.countFor("2026-12-28"), 5, "old rounds have 5")
	eq(Logic.countFor("2026-12-29"), 10, "new rounds have 10")
	eq(Logic.countFor("2027-01-01"), 10, "and stay at 10")
	local old = roundFor("2026-12-28")
	eq(table.concat(old, "|"), table.concat((promptsFor("2026-12-28")), "|"), "Dec 28 unchanged")
	for d = Logic.dayNumber("2026-12-29"), Logic.dayNumber("2027-06-30") do
		local key = Logic.dayKeyFromNumber(d)
		local list = roundFor(key)
		eq(#list, 10, "ten prompts on " .. key)
		local seen: { [string]: boolean } = {}
		for i, p in list do
			check(not seen[p], `"{p}" twice on {key}`)
			seen[p] = true
			check((table.find(Prompts.playful, p) ~= nil) == (i % 2 == 0), "pools take turns")
		end
	end
end

-- No repeats within the window, across many days (several cycle boundaries), for a few pool
-- sizes (personal prompts change the size).
local function checkWindow(pool: { string }, label: string, window: number)
	local start = Logic.dayNumber("2026-11-01")
	local lastSeen: { [number]: number } = {}
	local worst = math.huge
	local used: { [number]: boolean } = {}
	for d = start, start + 400 do
		local key = Logic.dayKeyFromNumber(d)
		local list, idx = Logic.promptsForDay(key, pool, seedFn)
		local today: { [number]: boolean } = {}
		check(#list == 5, `{label}: five prompts on {key}`)
		for i, p in idx do
			check(pool[p] == list[i], `{label}: index matches prompt`)
			check(not today[p], `{label}: no repeat within {key}`)
			today[p] = true
			used[p] = true
			local prev = lastSeen[p]
			if prev then
				worst = math.min(worst, d - prev)
			end
			lastSeen[p] = d
		end
	end
	check(worst >= window, `{label}: closest repeat is {worst} days apart (want >= {window})`)
	local count = 0
	for _ in used do
		count += 1
	end
	eq(count, #pool, `{label}: every prompt gets used`)
end

do
	local all = Prompts.all()
	checkWindow(all, "shipped pool", 30)
	checkWindow(Prompts.playful, "playful pool", 30)
	local bigger = table.clone(all)
	for i = 1, 4 do
		table.insert(bigger, "Personal prompt " .. i)
	end
	checkWindow(bigger, "pool + 4 personal", 30)
	local odd = table.clone(all)
	for i = 1, 13 do
		table.insert(odd, "Personal prompt " .. i)
	end
	checkWindow(odd, "pool + 13 personal", 30)
	-- Dates long before the epoch work too.
	local old = promptsFor("2020-02-29")
	eq(#old, 5, "dates before the epoch work")
	-- Time budget: building a day's prompts is cheap.
	local t0 = os.clock()
	for d = 1, 200 do
		promptsFor(Logic.dayKeyFromNumber(20000 + d))
	end
	local per = (os.clock() - t0) / 200 * 1000
	check(per < 5, `promptsForDay takes {per} ms (want < 5)`)
	-- Tiny pools don't crash.
	eq(#Logic.promptsForDay("2026-12-25", { "a", "b", "c" }), 3, "tiny pool")
	eq(#Logic.promptsForDay("2026-12-25", {}), 0, "empty pool")
end

------------------------------------------------------------------------------------------------
-- cleanAnswer / normalize

do
	eq(Logic.cleanAnswer("  Banana  "), "Banana", "trim")
	eq(Logic.cleanAnswer("ice\ncream\t cone"), "ice cream cone", "control chars to spaces")
	eq(Logic.cleanAnswer(nil), "", "nil")
	eq(Logic.cleanAnswer(42), "", "number")
	eq(Logic.cleanAnswer(string.rep("a", 100)), string.rep("a", 32), "cap 32")
	local long = string.rep("é", 40)
	eq(utf8.len(Logic.cleanAnswer(long)), 32, "cap counts characters, not bytes")
	check(utf8.len(Logic.cleanAnswer("ab\255\254cd")) ~= nil, "broken UTF-8 is cleaned")
	local capped = "ab ab ab ab ab ab ab ab ab ab ab"
	eq(Logic.cleanAnswer(string.rep("ab ", 20)), capped, "no trailing space after cap")

	eq(Logic.normalize("The Little Mermaid"), "little mermaid", "drop 'the'")
	eq(Logic.normalize("An apple"), "apple", "drop 'an'")
	eq(Logic.normalize("a"), "a", "lone article stays")
	eq(Logic.normalize("Pokémon"), "pokemon", "accents")
	eq(Logic.normalize("CRÈME BRÛLÉE"), "creme brulee", "uppercase accents")
	eq(Logic.normalize("Spider-Man!!"), "spiderman", "punctuation")
	eq(Logic.normalize("McDonald's"), "mcdonald", "apostrophe + plural-ish s")
	eq(Logic.normalize("   lots   of   space  "), "lot of space", "collapse spaces")
	eq(Logic.normalize("Strawberries"), "strawberry", "ies -> y")
	eq(Logic.normalize("boxes"), "box", "xes")
	eq(Logic.normalize("peaches"), "peach", "ches")
	eq(Logic.normalize("glasses"), "glass", "sses")
	eq(Logic.normalize("glass"), "glass", "ss stays")
	eq(Logic.normalize("cactus"), "cactus", "us stays")
	eq(Logic.normalize("tennis"), "tennis", "is stays")
	eq(Logic.normalize("horses"), "horse", "ses -> se")
	eq(Logic.normalize("cookies"), Logic.normalize("cookie"), "cookie(s)")
	eq(Logic.normalize("!!!"), "", "punctuation only")
	eq(Logic.normalize(""), "", "empty")
	eq(Logic.normalize("Mac & Cheese"), "mac and cheese", "& -> and + synonym")
	eq(Logic.normalize("French Fries"), Logic.normalize("fries"), "synonym french fries")
	eq(Logic.normalize("Xmas"), Logic.normalize("Christmas"), "synonym xmas")
	eq(Logic.normalize("ちいかわ"), "ちいかわ", "other scripts kept")
end

------------------------------------------------------------------------------------------------
-- Matching

local yes = {
	{ "banana", "Banana" },
	{ "  APPLE!! ", "apple" },
	{ "Pokémon", "pokemon" },
	{ "The Little Mermaid", "little mermaid" },
	{ "Strawberries", "strawberry" },
	{ "ice cream", "icecream" },
	{ "Spider-Man", "spiderman" },
	{ "Spider Man", "spiderman" },
	{ "bananna", "banana" }, -- extra letter
	{ "banan", "banana" }, -- missing letter (5+ letters)
	{ "pizzza", "pizza" },
	{ "chikawa", "chiikawa" },
	{ "hachiware", "hachiwre" },
	{ "giraffe", "girafe" },
	{ "elephnat", "elephant" }, -- swapped letters
	{ "watermelon", "watermelin" }, -- one wrong letter (7+ letters)
	{ "pinapple", "pineapple" },
	{ "a dog", "dogs" },
	{ "Doughnut", "donut" },
	{ "hot dog", "Hotdog" },
	{ "Cookies", "cookie" },
	{ "Movies", "movie" },
	{ "potatoes", "potato" },
	{ "octopuses", "octopus" },
	{ "Usagi", "usagi!" },
	{ "Mac and cheese", "mac n cheese" },
	{ "TV", "television" },
	{ "Pikachu", "pikachu " },
	{ "café", "cafe" },
	{ "Bunny", "rabbit" },
	{ "PIZZA", "pizza" },
	{ "Reese\u{2019}s", "reeses" }, -- the iPhone keyboard's curly apostrophe
	{ "Pizza \u{1F355}", "pizza" },
	{ "\u{2764}\u{FE0F}", "\u{2764}" }, -- an emoji on its own still counts
	{ "Coke", "Coca-Cola" },
	{ "hot cocoa", "Hot Chocolate" },
	{ "NYC", "New York" },
	{ "PB&J", "peanut butter and jelly" },
	{ "M&M\u{2019}s", "m&ms" },
	{ "7", "Seven" },
	{ "Refrigerator", "fridge" },
	{ "4th of July", "Fourth of July" },
}

local no = {
	{ "cat", "car" },
	{ "cat", "bat" },
	{ "car", "cars " .. "x" },
	{ "mouse", "moose" },
	{ "horse", "house" },
	{ "bear", "beer" },
	{ "bear", "beard" },
	{ "pear", "pearl" },
	{ "plane", "planet" },
	{ "dessert", "desert" },
	{ "angel", "angle" },
	{ "dairy", "diary" },
	{ "lemon", "melon" },
	{ "kitten", "mitten" },
	{ "carrot", "parrot" },
	{ "", "" },
	{ "", "banana" },
	{ "!!!", "???" },
	{ "(hidden)", "(hidden)" },
	{ "(hidden)", "hidden" },
	{ "red", "rod" },
	{ "pie", "pig" },
	{ "apple", "maple" },
	{ "dog", "god" },
	{ "star", "stars and moons" },
	{ "blue", "blueberry" },
	{ "sun", "sunflower" },
	{ "####", "####" },
	{ "Coke", "Pepsi" },
	{ "\u{1F355}", "\u{1F354}" },
	{ "north dakota", "south dakota" },
	{ "blueberry", "blackberry" },
	{ "dog", "puppy" },
}

for _, pair in yes do
	check(Logic.isMatch(pair[1], pair[2]), `should match: "{pair[1]}" / "{pair[2]}"`)
	check(Logic.isMatch(pair[2], pair[1]), `should match (reversed): "{pair[2]}" / "{pair[1]}"`)
end
for _, pair in no do
	check(not Logic.isMatch(pair[1], pair[2]), `should NOT match: "{pair[1]}" / "{pair[2]}"`)
	check(not Logic.isMatch(pair[2], pair[1]), `should NOT match (rev): "{pair[2]}" / "{pair[1]}"`)
end
check(not Logic.isMatch(nil, nil), "nil never matches")

-- Words the prompt already says don't matter; the rest still does.
local FLAVOR = "An ice cream flavor"
check(Logic.isMatch("Strawberry ice cream", "strawberry", FLAVOR), "prompt words are optional")
check(Logic.isMatch("chocolate cake", "Chocolate", "A kind of cake"), "cake is optional")
check(not Logic.isMatch("strawberry ice cream", "vanilla ice cream", FLAVOR), "flavors differ")
check(not Logic.isMatch("ice cream", "vanilla", FLAVOR), "only prompt words: compared whole")
check(not Logic.isMatch("strawberry ice cream", "strawberry"), "no prompt, no shortcut")
check(not Logic.isMatch("hot dog", "dog", "Something hot"), "hot stays")
check(not Logic.isMatch("", "", FLAVOR), "blanks never match with a prompt")

-- Every name is in one synonym group only, and each group agrees with itself.
do
	local home: { [string]: number } = {}
	for g, group in Logic.SYNONYM_GROUPS do
		check(#group >= 2, `group {g} has names`)
		for _, name in group do
			check(home[name] == nil, `"{name}" is in one group only`)
			home[name] = g
			check(Logic.isMatch(name, group[1]), `"{name}" matches "{group[1]}"`)
		end
	end
	for a, ga in home do
		for b, gb in home do
			if ga ~= gb and Logic.normalize(a) == Logic.normalize(b) then
				check(false, `"{a}" and "{b}" are in different groups but compare equal`)
			end
		end
	end
end
check(not Logic.isMatch(5, 5), "numbers never match")

eq(Logic.levenshtein("kitten", "sitting"), 3, "levenshtein classic")
eq(Logic.levenshtein("", "abc"), 3, "levenshtein empty")
eq(Logic.levenshtein("same", "same"), 0, "levenshtein same")

------------------------------------------------------------------------------------------------
-- Scoring

do
	local a = { "Banana", "Seashell", "", "Pikachu", "red" }
	local b = { "banana", "Sand", "Pizza", "", "Rose" }
	local s = Logic.score(a, b, {}, {})
	eq(s.matchCount, 1, "one match")
	eq(s.sync, 20, "sync 20%")
	check(s.matches[1] and not s.matches[2], "match flags")
	-- A: match 3 + seashell 1 + pikachu 1 + red 1 = 6. B: match 3 + sand 1 + pizza 1 + rose 1 = 6
	eq(s.scoreA, 6, "A score, no vetoes")
	eq(s.scoreB, 6, "B score, no vetoes")
	check(s.bonusA[2] and not s.bonusA[3] and s.bonusA[4], "A bonus flags (blank gets none)")

	-- A vetoes B's #2 (Sand) and #3 (Pizza); B vetoes A's #5 (red).
	local v = Logic.score(a, b, { 2, 3 }, { 5 })
	eq(v.scoreA, 5, "A loses the vetoed red")
	eq(v.scoreB, 4, "B loses sand and pizza")
	check(v.vetoedB[2] and v.vetoedB[3] and not v.vetoedB[5], "vetoedB flags")
	check(v.vetoedA[5] and not v.bonusA[5], "vetoedA flags")
	-- Vetoing a match does nothing; vetoing a blank does nothing.
	local m = Logic.score(a, b, { 1, 4 }, { 1, 3 })
	eq(m.scoreA, 6, "veto can't undo a match (A)")
	eq(m.scoreB, 6, "veto can't undo a match (B)")
	check(not m.vetoedB[4] and not m.vetoedA[3], "veto on a blank is ignored")
	-- Junk veto lists are ignored safely.
	local j = Logic.score(a, b, { 0, 9, "x", 2.5, -1 } :: any, "nope" :: any)
	eq(j.scoreA, 6, "junk vetoes ignored (A)")
	eq(j.scoreB, 6, "junk vetoes ignored (B)")
	-- Ten prompts: the sync counts all of them, and indexes past 5 work.
	local ta, tb = {}, {}
	for i = 1, 10 do
		ta[i] = "word" .. string.rep("q", i)
		tb[i] = if i <= 3 then ta[i] else "other" .. string.rep("z", i)
	end
	local ten = Logic.score(ta, tb, { 9 }, {}, { matched = { 10 } })
	eq(ten.matchCount, 4, "ten: 3 rules + 1 judged")
	eq(ten.sync, 40, "ten: 40%")
	check(ten.vetoedB[9] and not ten.vetoedB[8], "ten: veto on #9")
	eq(ten.scoreA, 18, "ten: 4 x 3 + 6 x 1")
	-- Perfect sync and a full skip.
	local same1 = { "a1", "b2", "c3", "d4", "e5" }
	local same2 = { "A1", "B2", "C3", "D4", "E5" }
	local p = Logic.score(same1, same2, {}, {})
	eq(p.sync, 100, "perfect sync")
	eq(p.scoreA, 15, "perfect score")
	local z = Logic.score({}, {}, {}, {})
	eq(z.sync, 0, "empty rounds")
	eq(z.scoreA + z.scoreB, 0, "empty rounds score 0")
	-- Hidden (filtered) answers still earn their owner's bonus but never match.
	local h = Logic.score({ "banana", "", "", "", "" }, { "(hidden)", "", "", "", "" }, {}, {})
	eq(h.matchCount, 0, "hidden never matches")
	eq(h.scoreB, 1, "hidden answer keeps its bonus")
	-- The server's verdicts count as matches (and junk in them is ignored).
	local j2 = Logic.score(a, b, { 2 }, {}, { matched = { 2, 9 } })
	eq(j2.matchCount, 2, "judged match counts")
	check(j2.matches[2] and not j2.vetoedB[2], "a judged match can't be vetoed")
	eq(j2.scoreA, 8, "judged match is 3 points")
	-- Scores are symmetric: swapping players swaps the scores.
	local r = Logic.score(b, a, { 5 }, { 2, 3 })
	eq(r.scoreA, v.scoreB, "symmetric A")
	eq(r.scoreB, v.scoreA, "symmetric B")
end

------------------------------------------------------------------------------------------------
-- Save: sanitizeCurrent

do
	check(Save.sanitizeCurrent(nil) == nil, "current nil")
	check(Save.sanitizeCurrent({ day = "nope", index = 1 }) == nil, "bad day")
	check(Save.sanitizeCurrent({ day = "2026-12-25", index = 0 }) == nil, "index 0")
	check(Save.sanitizeCurrent({ day = "2026-12-25", index = 7 }) == nil, "index 7")
	local c = Save.sanitizeCurrent({
		day = "2026-12-25",
		index = 3,
		answers = { " Banana ", string.rep("x", 99), "extra", "more" },
		startedAt = 1766640000,
		time = 31,
		evil = string.rep("z", 1e5),
	}) :: any
	check(c ~= nil, "valid current")
	eq(#c.answers, 2, "answers trimmed to index - 1")
	eq(c.answers[1], "Banana", "answer cleaned")
	eq(#c.answers[2], 32, "answer capped")
	eq(c.startedAt, 1766640000, "startedAt kept")
	eq(c.time, 31, "time kept")
	eq(c.evil, nil, "unknown fields dropped")
	local d = Save.sanitizeCurrent({
		day = "2026-12-25",
		index = 6,
		answers = {},
		startedAt = -5,
		time = 1e9,
	}) :: any
	eq(#d.answers, 5, "index 6 has 5 answers (blank-filled)")
	eq(d.startedAt, 0, "bad startedAt -> 0")
	eq(d.time, 0, "bad time -> 0")
end

------------------------------------------------------------------------------------------------
-- Save: sanitizeExtra / publicExtra

local function countKeys(t: any): number
	local n = 0
	for _ in t do
		n += 1
	end
	return n
end

do
	check(Save.sanitizeExtra(nil) == nil, "extra nil")
	check(Save.sanitizeExtra("junk") == nil, "extra string")
	local e = Save.sanitizeExtra({ rounds = "nope" }) :: any
	eq(countKeys(e.rounds), 0, "rounds junk -> empty")

	-- Junk everywhere.
	local junk = {
		rounds = {
			["2026-12-25"] = {
				answers = { "Banana", 5, { "x" }, string.rep("long", 50), "\0\1ok\n" },
				vetoes = { 1, 1, 2, 9, 0, -3, 2.5, "3", 5, 4, 3, 2, 1 },
				submittedAt = 1766700000,
				prompts = { "A", "B", "C", "D", "E" },
				hacker = true,
			},
			["2026-12-24"] = { answers = "nope" },
			["not a day"] = { answers = { "a" } },
			[5] = { answers = { "a" } },
			["2026-12-23"] = { answers = {}, vetoes = "x", submittedAt = "yesterday" },
			["2026-12-22"] = { answers = { "a", "b", "c", "d", "e" }, prompts = { "x" } },
		},
		other = string.rep("y", 1e4),
	}
	local s = Save.sanitizeExtra(junk) :: any
	eq(countKeys(s), 1, "only `rounds` survives")
	eq(countKeys(s.rounds), 3, "3 valid rounds")
	local r = s.rounds["2026-12-25"]
	eq(#r.answers, 5, "5 answers")
	eq(r.answers[1], "Banana", "answer 1")
	eq(r.answers[2], "", "number -> blank")
	eq(r.answers[3], "", "table -> blank")
	eq(#r.answers[4], 32, "long capped")
	eq(r.answers[5], "ok", "control chars stripped")
	eq(table.concat(r.vetoes, ","), "1,2,3,4,5", "vetoes unique, valid, sorted")
	eq(r.hacker, nil, "unknown round field dropped")
	eq(#r.prompts, 5, "prompts kept")
	local r23 = s.rounds["2026-12-23"]
	eq(r23.submittedAt, 0, "bad submittedAt -> 0")
	eq(#r23.vetoes, 0, "bad vetoes -> empty")
	eq(s.rounds["2026-12-22"].prompts, nil, "short prompts list dropped")

	-- Oversized: 500 rounds -> newest 30.
	local big = { rounds = {} :: any }
	for d = 1, 500 do
		big.rounds[Logic.dayKeyFromNumber(20000 + d)] = {
			answers = { "a", "b", "c", "d", "e" },
			submittedAt = 1700000000 + d,
		}
	end
	local b = Save.sanitizeExtra(big) :: any
	local n = countKeys(b.rounds)
	check(n <= 30 and n > 0, `oversized extra trimmed to <= 30 rounds (got {n})`)

	-- Round trip: the shape survives sanitizing twice.
	local twice = Save.sanitizeExtra(Save.sanitizeExtra(junk)) :: any
	eq(twice.rounds["2026-12-25"].answers[1], "Banana", "idempotent")

	-- Newest 30 by day key.
	local trim = { rounds = {} :: any }
	for d = 1, 40 do
		trim.rounds[Logic.dayKeyFromNumber(20000 + d)] = { answers = {}, submittedAt = 1 }
	end
	local t = Save.sanitizeExtra(trim) :: any
	eq(countKeys(t.rounds), 30, "keeps exactly 30")
	check(t.rounds[Logic.dayKeyFromNumber(20040)] ~= nil, "keeps newest")
	check(t.rounds[Logic.dayKeyFromNumber(20010)] == nil, "drops oldest")
end

do
	-- A ten-prompt day keeps ten answers; a five-prompt day keeps five.
	local both = { rounds = {} :: any }
	for _, day in { "2026-12-28", "2026-12-29" } do
		local answers, prompts = {}, {}
		for i = 1, 10 do
			answers[i], prompts[i] = "a" .. i, "P" .. i
		end
		both.rounds[day] = {
			answers = answers,
			prompts = prompts,
			vetoes = { 10, 2 },
			submittedAt = 5,
		}
	end
	local clean = Save.sanitizeExtra(both) :: any
	eq(#clean.rounds["2026-12-28"].answers, 5, "five on Dec 28")
	eq(#clean.rounds["2026-12-29"].answers, 10, "ten on Dec 29")
	eq(#clean.rounds["2026-12-29"].prompts, 10, "ten prompts kept")
	eq(table.concat(clean.rounds["2026-12-29"].vetoes, ","), "2,10", "veto on #10 kept")
	check(Save.sanitizeCurrent({ day = "2026-12-29", index = 11 }) ~= nil, "index 11 of ten")
	check(Save.sanitizeCurrent({ day = "2026-12-29", index = 12 }) == nil, "index 12 is junk")
	-- A round played on an old version of the game (5 answers) still opens.
	local short = Save.withRound(nil, "2026-12-29", { answers = { "a", "b" }, submittedAt = 5 })
	eq(#short.rounds["2026-12-29"].answers, 10, "missing answers count as skipped")

	-- A month of full rounds fits in the save.
	local month = { rounds = {} :: any }
	for d = 1, 30 do
		local answers = {}
		for i = 1, 10 do
			answers[i] = "strawberry cake"
		end
		local key = Logic.dayKeyFromNumber(Logic.dayNumber("2026-12-29") + d)
		month.rounds[key] = {
			answers = answers,
			prompts = Logic.roundPrompts(key, Prompts.all(), Prompts.playful, seedFn),
			submittedAt = 5,
		}
	end
	local kept = countKeys((Save.sanitizeExtra(month) :: any).rounds)
	check(kept >= 14, `at least two weeks of rounds kept (got {kept})`)

	-- publicExtra: only submitted rounds, newest 8.
	local extra = {
		rounds = {
			["2026-12-25"] = { answers = { "a", "b", "c", "d", "e" }, submittedAt = 0 },
			["2026-12-24"] = {
				answers = { "Banana", "", "", "", "" },
				vetoes = { 2 },
				submittedAt = 1766600000,
			},
		},
	}
	local p = Save.publicExtra(extra) :: any
	eq(p.rounds["2026-12-25"], nil, "unsubmitted round never public")
	check(p.rounds["2026-12-24"] ~= nil, "submitted round public")
	eq(p.rounds["2026-12-24"].answers[1], "Banana", "public answers")
	eq(p.rounds["2026-12-24"].vetoes[1], 2, "public vetoes")
	check(Save.publicExtra(nil) == nil, "publicExtra nil")
	check(Save.publicExtra(42) == nil, "publicExtra number")

	local many = { rounds = {} :: any }
	for d = 1, 20 do
		many.rounds[Logic.dayKeyFromNumber(20000 + d)] = { answers = {}, submittedAt = 5 }
	end
	many.rounds[Logic.dayKeyFromNumber(20030)] = { answers = { "secret" }, submittedAt = 0 }
	local pm = Save.publicExtra(many) :: any
	eq(countKeys(pm.rounds), Save.PUBLIC_ROUNDS, "public keeps newest 8")
	eq(pm.rounds[Logic.dayKeyFromNumber(20030)], nil, "newest unsubmitted still hidden")
	check(pm.rounds[Logic.dayKeyFromNumber(20020)] ~= nil, "newest submitted shown")

	-- In-progress state never leaks: current isn't part of extra at all.
	local sp = Save.sanitizePublic({
		rounds = { ["2026-12-25"] = { answers = { "x" }, submittedAt = 0 } },
	})
	eq(countKeys(sp.rounds), 0, "sanitizePublic drops unsubmitted too")
	eq(countKeys(Save.sanitizePublic("junk").rounds), 0, "sanitizePublic junk")
	local hid = Save.sanitizePublic({
		rounds = { ["2026-12-25"] = { answers = { "(hidden)" }, submittedAt = 9 } },
	})
	eq(hid.rounds["2026-12-25"].answers[1], "(hidden)", "hidden answers pass through")

	-- `matched` arrives cleaned, and is never kept in a save or passed on.
	local judged = {
		rounds = { ["2026-12-25"] = { answers = { "x" }, submittedAt = 9, matched = { 3, 1, 3, 9, "x" } } },
	}
	local view = Save.sanitizePublic(judged)
	eq(table.concat(view.rounds["2026-12-25"].matched or {}, ","), "1,3", "matched cleaned")
	eq((Save.sanitizeExtra(judged) :: any).rounds["2026-12-25"].matched, nil, "not in a save")
	eq((Save.publicExtra(judged) :: any).rounds["2026-12-25"].matched, nil, "not from a save")
	eq(hid.rounds["2026-12-25"].matched, nil, "absent stays absent")
end

do
	-- withRound / withVetoes
	local e = Save.withRound(nil, "2026-12-25", {
		answers = { "Banana", "", "", "", "" },
		submittedAt = 1766700000,
	})
	eq(e.rounds["2026-12-25"].answers[1], "Banana", "withRound adds")
	local e2 = Save.withVetoes(e, "2026-12-25", { 3, 3, 1, 99 })
	eq(table.concat(e2.rounds["2026-12-25"].vetoes, ","), "1,3", "withVetoes cleans")
	eq(#e.rounds["2026-12-25"].vetoes, 0, "withVetoes copies (original unchanged)")
	local e3 = Save.withVetoes(e2, "2026-12-01", { 1 })
	eq(e3.rounds["2026-12-01"], nil, "withVetoes ignores missing day")
	local e4 = Save.withRound(e3, "bad", { answers = {} })
	eq(countKeys(e4.rounds), 1, "withRound ignores bad day")
end

do
	-- Through the foundation's Schema (stored save -> partner summary), when available.
	if Schema.sanitize and Schema.summarize then
		local raw = {
			games = {
				samebrain = {
					extra = {
						rounds = {
							["2026-12-25"] = { answers = { "Banana" }, submittedAt = 0 },
							["2026-12-24"] = { answers = { "Apple" }, submittedAt = 1766600000 },
						},
					},
				},
			},
		}
		local data = Schema.sanitize(raw) :: any
		local g = data.games and data.games.samebrain
		check(g ~= nil and g.extra ~= nil, "Schema keeps samebrain extra")
		if g and g.extra then
			check(g.extra.rounds["2026-12-25"] ~= nil, "Schema keeps unsubmitted round in own save")
		end
		local summary = Schema.summarize(data) :: any
		local pub = summary.games and summary.games.samebrain and summary.games.samebrain.public
		check(pub ~= nil, "summary has samebrain public")
		if pub then
			eq(pub.rounds["2026-12-25"], nil, "summary never shows unsubmitted round")
			eq(pub.rounds["2026-12-24"].answers[1], "Apple", "summary shows submitted round")
		end
	end
end

print(`samebrain: {passed} passed, {failed} failed`)
if failed > 0 then
	error("samebrain tests failed")
end
