--!strict
-- Tests for Memory match (src/shared/Games/Memory): deal, rules, save. Run by
-- tools/run_tests.sh with the standalone Luau CLI (not in Roblox).

local MemoryDeal = require("./MemoryDeal")
local MemoryRules = require("./MemoryRules")
local MemorySave = require("./MemorySave")
local Characters = require("./Characters")

local passed, failed = 0, 0

local function check(cond: boolean, msg: string)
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

local function sameList(a: { any }, b: { any }): boolean
	if #a ~= #b then
		return false
	end
	for i = 1, #a do
		if a[i] ~= b[i] then
			return false
		end
	end
	return true
end

local function tally(faces: { string }): { [string]: number }
	local t: { [string]: number } = {}
	for _, f in faces do
		t[f] = (t[f] or 0) + 1
	end
	return t
end

local ALL: { string } = {}
for _, c in Characters.list do
	table.insert(ALL, c.id)
end

-- Two indices with the same face / different faces.
local function findPair(faces: { string }, skip: { [number]: boolean }?): (number, number)
	for a = 1, #faces do
		if not (skip and skip[a]) then
			for b = a + 1, #faces do
				if not (skip and skip[b]) and faces[a] == faces[b] then
					return a, b
				end
			end
		end
	end
	error("no pair")
end

local function findMismatch(faces: { string }): (number, number)
	for b = 2, #faces do
		if faces[b] ~= faces[1] then
			return 1, b
		end
	end
	error("no mismatch")
end

---------------------------------------------------------------------------------------------
-- Deal

do
	-- Determinism and "every sticker exactly twice" across many seeds and every size.
	local t0 = os.clock()
	local deals = 0
	for _, difficulty in MemoryDeal.DIFFICULTIES do
		local pairs = MemoryDeal.pairsFor(difficulty)
		for seed = 0, 400 do
			local s = seed * 7919 + 13
			local a = MemoryDeal.unlimited(s, difficulty, ALL, ALL)
			local b = MemoryDeal.unlimited(s, difficulty, ALL, ALL)
			deals += 2
			check(sameList(a, b), `deal is deterministic ({difficulty}, seed {s})`)
			eq(#a, pairs * 2, `card count ({difficulty}, seed {s})`)
			local distinctCount = 0
			local allTwice = true
			for _, n in tally(a) do
				distinctCount += 1
				if n ~= 2 then
					allTwice = false
				end
			end
			check(allTwice, `every sticker exactly twice ({difficulty}, seed {s})`)
			eq(distinctCount, pairs, `distinct stickers ({difficulty}, seed {s})`)
		end
	end
	local perDeal = (os.clock() - t0) / deals
	check(perDeal < 0.002, `deal is fast ({string.format("%.3f", perDeal * 1000)} ms)`)

	-- Different seeds give different boards (almost always).
	local differs = 0
	for seed = 1, 50 do
		local a = MemoryDeal.daily(seed, ALL)
		local b = MemoryDeal.daily(seed + 1, ALL)
		if not sameList(a, b) then
			differs += 1
		end
	end
	check(differs >= 49, `consecutive seeds give different deals ({differs}/50)`)

	-- Small seeds (day seeds can be anything) still pick varied stickers.
	local firstPicks: { [string]: boolean } = {}
	local firstCount = 0
	for seed = 1, 40 do
		local pick = MemoryDeal.pickStickers(seed, 8, ALL)[1]
		if not firstPicks[pick] then
			firstPicks[pick] = true
			firstCount += 1
		end
	end
	check(firstCount >= 8, `small seeds pick varied stickers ({firstCount} distinct)`)

	-- Daily uses the full list and ignores her toggles; unlimited uses her toggles.
	local spec = function(mode: string, enabled: { string }): any
		return { mode = mode, seed = 987654, difficulty = "hard", enabled = enabled, all = ALL }
	end
	local onlyHamsters: { string } = {}
	for _, c in Characters.list do
		if c.group == "Hamsters" then
			table.insert(onlyHamsters, c.id)
		end
	end
	local dailyAll = MemoryDeal.build(spec("daily", ALL))
	local dailyHam = MemoryDeal.build(spec("daily", onlyHamsters))
	local dailyOne = MemoryDeal.build(spec("daily", { "usagi" }))
	check(sameList(dailyAll, dailyHam), "daily ignores enabled characters (hamsters only)")
	check(sameList(dailyAll, dailyOne), "daily ignores enabled characters (one character)")
	eq(#dailyAll, MemoryDeal.pairsFor(MemoryDeal.DAILY_DIFFICULTY) * 2, "daily card count")
	check(sameList(dailyAll, MemoryDeal.daily(987654, ALL)), "build daily == daily")

	local unlimitedHam = MemoryDeal.build(spec("unlimited", onlyHamsters))
	local onlyHam = true
	local hamSet: { [string]: boolean } = {}
	for _, id in onlyHamsters do
		hamSet[id] = true
	end
	for _, f in unlimitedHam do
		if not hamSet[f] then
			onlyHam = false
		end
	end
	check(onlyHam, "unlimited uses only enabled characters when there are enough")
	eq(#unlimitedHam, 24, "unlimited hard card count")

	-- Too few enabled: top up from the full list, still distinct pairs.
	local few = MemoryDeal.unlimited(55, "hard", { "usagi", "leah" }, ALL)
	local t = tally(few)
	eq(t.usagi, 2, "enabled sticker used when topping up (usagi)")
	eq(t.leah, 2, "enabled sticker used when topping up (leah)")
	local twice = true
	for _, n in t do
		if n ~= 2 then
			twice = false
		end
	end
	check(twice, "topped-up deal still has every sticker exactly twice")

	-- Fewer stickers than pairs overall: stickers repeat in even counts, deal still valid.
	local tiny = MemoryDeal.deal(3, 8, { "a", "b", "c" })
	eq(#tiny, 16, "tiny pool card count")
	local even = true
	for _, n in tally(tiny) do
		if n % 2 ~= 0 then
			even = false
		end
	end
	check(even, "tiny pool: every face an even number of times")
	local empty = MemoryDeal.deal(3, 6, {}, nil)
	eq(#empty, 12, "empty pool still deals")
	local junk = MemoryDeal.deal(3, 6, { 1, true, "", "ok", "ok" } :: any, nil)
	eq(tally(junk).ok, 12, "junk ids are skipped, duplicates collapse")

	-- Pair counts are clamped.
	eq(#MemoryDeal.deal(1, 99, ALL), MemoryDeal.MAX_PAIRS * 2, "pairs clamp high")
	eq(#MemoryDeal.deal(1, 0, ALL), MemoryDeal.MIN_PAIRS * 2, "pairs clamp low")
	eq(#MemoryDeal.build(spec("practice", ALL)), MemoryDeal.PRACTICE_PAIRS * 2, "practice size")
end

---------------------------------------------------------------------------------------------
-- Layout

do
	-- Portrait phone (360 x 520 board area): every size fits with cards >= 44 px.
	for _, difficulty in MemoryDeal.DIFFICULTIES do
		local count = MemoryDeal.pairsFor(difficulty) * 2
		local l = MemoryDeal.layout(count, 340, 480, 8, 0.8)
		check(l.cols * l.rows >= count, `layout holds every card ({difficulty})`)
		check(l.cardW >= 44 and l.cardH >= 44, `phone cards >= 44 px ({difficulty}: {l.cardW})`)
		check(l.cols * l.rows == count, `phone grid has no ragged row ({difficulty})`)
		check(
			l.cols * l.cardW + (l.cols - 1) * 8 <= 340 + 1e-6
				and l.rows * l.cardH + (l.rows - 1) * 8 <= 480 + 1e-6,
			`layout fits the area ({difficulty})`
		)
	end
	local portrait = MemoryDeal.layout(24, 340, 480, 8, 0.8)
	check(portrait.rows > portrait.cols, "portrait area gets a tall grid")
	local wide = MemoryDeal.layout(24, 900, 420, 8, 0.8)
	check(wide.cols > wide.rows, "wide area gets a wide grid")
	local square = MemoryDeal.layout(16, 1000, 600, 12, 0.8, 150)
	check(square.cols == 4 and square.rows == 4, "16 cards on a wide screen stay 4x4")
	local tight = MemoryDeal.layout(24, 300, 380, 8, 0.8)
	check(tight.cardW >= 44, `24 cards on a small phone stay >= 44 px ({tight.cardW})`)
	local practice = MemoryDeal.layout(6, 340, 480, 8, 0.8)
	eq(practice.cols * practice.rows, 6, "practice grid is full")
	local capped = MemoryDeal.layout(6, 2000, 2000, 8, 0.8, 120)
	eq(capped.cardW, 120, "card width cap")
	local max = MemoryDeal.layout(30, 340, 520, 8, 0.8)
	eq(max.cols * max.rows, 30, "max size grid exact")
end

---------------------------------------------------------------------------------------------
-- Rules

do
	local faces = { "a", "b", "a", "c", "b", "c" }
	local s = MemoryRules.new(faces)
	eq(MemoryRules.pairCount(s), 3, "pair count")

	local r = MemoryRules.flip(s, 1)
	eq(r.kind, "flip", "first flip")
	check(MemoryRules.isFaceUp(s, 1), "card 1 face up")
	eq(s.moves, 0, "a single flip is not a move")
	eq(MemoryRules.flip(s, 1).reason, "faceUp", "can't flip a face-up card")
	eq(MemoryRules.flip(s, 0).reason, "range", "index 0 is out of range")
	eq(MemoryRules.flip(s, 7).reason, "range", "index 7 is out of range")
	eq(MemoryRules.flip(s, 1.5).reason, "range", "fractional index is out of range")

	r = MemoryRules.flip(s, 2)
	eq(r.kind, "mismatch", "a + b mismatch")
	eq(s.moves, 1, "second flip counts a move")
	check(r.pair ~= nil and r.pair[1] == 1 and r.pair[2] == 2, "mismatch pair indices")
	check(MemoryRules.hasPending(s), "mismatch waits face up")
	eq(MemoryRules.flip(s, 2).reason, "faceUp", "can't flip a waiting mismatched card")

	-- Third flip resolves the previous pair first.
	r = MemoryRules.flip(s, 3)
	eq(r.kind, "flip", "third flip starts a new pair")
	check(r.hidden ~= nil and r.hidden[1] == 1 and r.hidden[2] == 2, "third flip hides old pair")
	check(not MemoryRules.isFaceUp(s, 1) and not MemoryRules.isFaceUp(s, 2), "old pair face down")
	check(MemoryRules.isFaceUp(s, 3), "card 3 face up")

	r = MemoryRules.flip(s, 1)
	eq(r.kind, "match", "a + a match")
	eq(s.moves, 2, "moves after match")
	check(s.matched[1] and s.matched[3], "matched cards stay")
	check(not MemoryRules.hasPending(s), "no pending after a match")
	eq(MemoryRules.flip(s, 3).reason, "matched", "can't flip a matched card")
	eq(MemoryRules.pairsFound(s), 1, "pairs found")

	-- resolve() on its own.
	MemoryRules.flip(s, 2)
	MemoryRules.flip(s, 4)
	local hidden = MemoryRules.resolve(s)
	check(hidden ~= nil and hidden[1] == 2 and hidden[2] == 4, "resolve returns the pair")
	check(MemoryRules.resolve(s) == nil, "resolve with nothing pending")
	eq(#s.up, 0, "nothing face up after resolve")
	eq(s.moves, 3, "moves after second mismatch")

	-- Resolving with one card up does nothing.
	MemoryRules.flip(s, 2)
	check(MemoryRules.resolve(s) == nil, "resolve with one card up")
	eq(#s.up, 1, "single card stays up")
	eq(MemoryRules.flip(s, 5).kind, "match", "b + b match")
	MemoryRules.flip(s, 4)
	r = MemoryRules.flip(s, 6)
	eq(r.kind, "win", "last pair wins")
	check(s.won, "won flag")
	eq(s.moves, 5, "final move count")
	eq(MemoryRules.flip(s, 1).reason, "won", "no flips after winning")
	eq(MemoryRules.matchedString(s), "mmmmmm", "all matched string")

	-- Perfect play on a real deal: moves == pairs.
	for seed = 1, 50 do
		local deal = MemoryDeal.unlimited(seed, "hard", ALL, ALL)
		local st = MemoryRules.new(deal)
		local done: { [number]: boolean } = {}
		local last: any = nil
		for _ = 1, 12 do
			local a, b = findPair(deal, done)
			done[a] = true
			done[b] = true
			MemoryRules.flip(st, a)
			last = MemoryRules.flip(st, b)
		end
		local won = last and last.kind == "win" and st.moves == 12
		check(won, `perfect play wins in 12 (seed {seed})`)
	end

	-- Hint: peeks a face-down unmatched pair and costs moves.
	local h = MemoryRules.new({ "a", "b", "a", "b" })
	MemoryRules.flip(h, 1)
	local peek = MemoryRules.hint(h)
	check(peek ~= nil and peek[1] == 2 and peek[2] == 4, "hint prefers face-down pair")
	eq(h.moves, MemoryRules.HINT_COST, "hint cost")
	eq(h.hints, 1, "hint count")
	MemoryRules.flip(h, 3) -- match a
	peek = MemoryRules.hint(h)
	check(peek ~= nil and peek[1] == 2 and peek[2] == 4, "hint on the last pair")
	MemoryRules.flip(h, 2)
	MemoryRules.flip(h, 4)
	check(h.won, "won after hints")
	check(MemoryRules.hint(h) == nil, "no hint after winning")
	local hintMoves = h.moves
	eq(hintMoves, 2 + 2 * MemoryRules.HINT_COST, "moves include hint costs")

	-- Hint when the only unmatched pair has one card up: still returns it.
	local h2 = MemoryRules.new({ "a", "a" })
	MemoryRules.flip(h2, 2)
	peek = MemoryRules.hint(h2)
	check(peek ~= nil and peek[1] == 1 and peek[2] == 2, "hint falls back to a half-up pair")

	-- A mismatch then flipping one of the waiting cards' twins.
	local m = MemoryRules.new({ "a", "b", "b", "a" })
	local x, y = findMismatch(m.faces)
	MemoryRules.flip(m, x)
	MemoryRules.flip(m, y)
	r = MemoryRules.flip(m, 4) -- twin of card 1, but card 1 was hidden by this flip
	eq(r.kind, "flip", "flip after mismatch is a first flip")
	check(not MemoryRules.isFaceUp(m, 1), "waiting card hidden before new flip")
end

---------------------------------------------------------------------------------------------
-- Serialize / resume

do
	local deal = MemoryDeal.unlimited(4242, "medium", ALL, ALL)
	local s = MemoryRules.new(deal)
	local a, b = findPair(deal)
	MemoryRules.flip(s, a)
	MemoryRules.flip(s, b)
	local skip = { [a] = true, [b] = true }
	local c, d = findPair(deal, skip)
	MemoryRules.flip(s, c)
	MemoryRules.flip(s, d)
	-- leave one card face up (it isn't saved)
	for i = 1, #deal do
		if not s.matched[i] then
			MemoryRules.flip(s, i)
			break
		end
	end

	local saved = MemoryRules.serialize(s)
	local current = {
		seed = 4242,
		pairs = 8,
		faces = deal,
		matched = saved.matched,
		moves = saved.moves,
		hints = saved.hints,
		elapsed = 63.7,
		mode = "unlimited",
		difficulty = "medium",
	}
	local clean = MemorySave.sanitizeCurrent(current)
	check(clean ~= nil, "valid current survives sanitize")
	if clean then
		eq(clean.elapsed, 63, "elapsed floored")
		eq(clean.matched, saved.matched, "matched string kept")
		local back = MemoryRules.restore(clean.faces, clean)
		check(sameList(back.faces, deal), "faces restored")
		eq(back.moves, s.moves, "moves restored")
		eq(back.matchedCards, s.matchedCards, "matched count restored")
		eq(#back.up, 0, "face-up cards are not restored")
		for i = 1, #deal do
			check(back.matched[i] == s.matched[i], `matched[{i}] restored`)
		end
		eq(MemoryRules.matchedString(back), MemoryRules.matchedString(s), "round trip string")
		-- The restored board can be finished.
		local done: { [number]: boolean } = {}
		for i = 1, #deal do
			if back.matched[i] then
				done[i] = true
			end
		end
		local last: any = nil
		while not back.won do
			local p, q = findPair(deal, done)
			done[p] = true
			done[q] = true
			MemoryRules.flip(back, p)
			last = MemoryRules.flip(back, q)
		end
		eq(last and last.kind, "win", "restored board can be won")
	end

	-- restore drops a matched card whose twin isn't matched.
	local broken = MemoryRules.restore({ "a", "b", "a", "b" }, { matched = "m.mm", moves = 3 })
	eq(MemoryRules.matchedString(broken), "m.m.", "unpaired match dropped on restore")
	local none = MemoryRules.restore({ "a", "a" }, nil)
	eq(none.matchedCards, 0, "restore with no save")
	local all = MemoryRules.restore({ "a", "a" }, { matched = "mm" })
	check(all.won, "fully matched restore is won")
end

---------------------------------------------------------------------------------------------
-- Save sanitizer with junk

do
	local faces = { "usagi", "chiikawa", "usagi", "chiikawa" }
	local good = {
		seed = 7,
		pairs = 2,
		faces = faces,
		matched = "....",
		moves = 4,
		hints = 1,
		elapsed = 10,
		mode = "daily",
		difficulty = "medium",
		daily = "2026-12-25",
	}
	local function with(patch: { [string]: any }): any
		local t = table.clone(good)
		for k, v in patch do
			t[k] = v
		end
		return t
	end
	local function without(key: string): any
		local t = table.clone(good)
		t[key] = nil
		return t
	end

	local ok = MemorySave.sanitizeCurrent(good)
	check(ok ~= nil, "good blob passes")
	if ok then
		eq(ok.daily, "2026-12-25", "daily kept")
		eq(ok.mode, "daily", "mode kept")
		check(ok.faces ~= faces, "faces copied")
	end

	for _, junk in { nil, 1, "x", true, {}, { 1, 2, 3 } } do
		check(MemorySave.sanitizeCurrent(junk) == nil, `junk {tostring(junk)} -> nil`)
	end
	check(MemorySave.sanitizeCurrent(without("seed")) == nil, "missing seed")
	check(MemorySave.sanitizeCurrent(with({ seed = -1 })) == nil, "negative seed")
	check(MemorySave.sanitizeCurrent(with({ seed = 1.5 })) == nil, "fractional seed")
	check(MemorySave.sanitizeCurrent(with({ seed = 0 / 0 })) == nil, "NaN seed")
	check(MemorySave.sanitizeCurrent(with({ seed = 2 ^ 40 })) == nil, "huge seed")
	check(MemorySave.sanitizeCurrent(with({ pairs = 1 })) == nil, "too few pairs")
	check(MemorySave.sanitizeCurrent(with({ pairs = 16 })) == nil, "too many pairs")
	check(MemorySave.sanitizeCurrent(with({ pairs = "2" })) == nil, "string pairs")
	check(MemorySave.sanitizeCurrent(with({ pairs = 3 })) == nil, "pairs vs faces mismatch")
	check(MemorySave.sanitizeCurrent(without("faces")) == nil, "missing faces")
	check(MemorySave.sanitizeCurrent(with({ faces = "usagi" })) == nil, "faces not a table")
	check(
		MemorySave.sanitizeCurrent(with({ faces = { "usagi", "usagi", "chiikawa", "x" } })) == nil,
		"odd face counts"
	)
	check(
		MemorySave.sanitizeCurrent(with({ faces = { "usagi", "usagi", "a b", "a b" } })) == nil,
		"bad face id characters"
	)
	check(
		MemorySave.sanitizeCurrent(with({ faces = { "usagi", "usagi", 5, 5 } })) == nil,
		"number face ids"
	)
	check(
		MemorySave.sanitizeCurrent(with({
			faces = { "usagi", "usagi", string.rep("z", 65), string.rep("z", 65) },
		})) == nil,
		"over-long face ids"
	)
	check(
		MemorySave.sanitizeCurrent(with({ faces = { "a", "a", "b", "b", "c", "c" } })) == nil,
		"extra faces"
	)
	local junkKeys = { "usagi", "chiikawa", "usagi", "chiikawa" } :: any
	junkKeys.evil = "x"
	check(MemorySave.sanitizeCurrent(with({ faces = junkKeys })) ~= nil, "non-index keys ignored")

	local m = MemorySave.sanitizeCurrent(with({ matched = "mmm" }))
	eq(m and m.matched, "....", "wrong-length matched reset")
	m = MemorySave.sanitizeCurrent(with({ matched = "x..." }))
	eq(m and m.matched, "....", "bad matched chars reset")
	m = MemorySave.sanitizeCurrent(with({ matched = "m..." }))
	eq(m and m.matched, "....", "unpaired matched reset")
	m = MemorySave.sanitizeCurrent(with({ matched = "m.m." }))
	eq(m and m.matched, "m.m.", "paired matched kept")
	m = MemorySave.sanitizeCurrent(with({ matched = 5 }))
	eq(m and m.matched, "....", "non-string matched reset")
	check(MemorySave.sanitizeCurrent(with({ matched = "mmmm" })) == nil, "finished board -> nil")

	m = MemorySave.sanitizeCurrent(with({ moves = -5, hints = 1e9, elapsed = math.huge }))
	eq(m and m.moves, 0, "negative moves clamped")
	eq(m and m.hints, 1000, "huge hints clamped")
	eq(m and m.elapsed, 0, "infinite elapsed -> 0")
	m = MemorySave.sanitizeCurrent(with({ moves = "lots", elapsed = 999999 }))
	eq(m and m.moves, 0, "string moves -> 0")
	eq(m and m.elapsed, 360000, "elapsed capped")

	m = MemorySave.sanitizeCurrent(with({ mode = "hacker" }))
	eq(m and m.mode, "unlimited", "unknown mode -> unlimited")
	eq(m and m.daily, nil, "daily dropped when not daily mode")
	m = MemorySave.sanitizeCurrent(with({ daily = "tomorrow" }))
	eq(m and m.mode, "unlimited", "daily mode with bad day key -> unlimited")
	eq(m and m.daily, nil, "bad day key dropped")
	m = MemorySave.sanitizeCurrent(with({ difficulty = "nightmare" }))
	eq(m and m.difficulty, "medium", "unknown difficulty -> medium")

	-- A deliberately deep / cyclic table doesn't break anything.
	local cyc: any = with({})
	cyc.self = cyc
	check(MemorySave.sanitizeCurrent(cyc) ~= nil, "extra cyclic key ignored")
	-- Output is small.
	local big = MemorySave.sanitizeCurrent({
		seed = 1,
		pairs = 15,
		faces = MemoryDeal.deal(1, 15, ALL),
		matched = string.rep(".", 30),
		mode = "unlimited",
	})
	check(big ~= nil, "max-size board passes")
end

-- Review fix: parking today's daily in extra while she plays unlimited, and resuming a daily
-- left from an earlier day as unlimited.
do
	local today, yesterday = "2026-12-26", "2026-12-25"
	local daily = { seed = 11, pairs = 2, faces = { "usagi", "chiikawa", "usagi", "chiikawa" }, matched = "....", moves = 3, elapsed = 20, mode = "daily", daily = "2026-12-26" }
	local unl = { seed = 12, pairs = 2, faces = { "usagi", "chiikawa", "usagi", "chiikawa" }, matched = "....", moves = 1, mode = "unlimited" }
	eq(MemorySave.sanitizeExtra(7), nil, "junk extra rejected")
	local ex = MemorySave.sanitizeExtra({ parkedDaily = "nope", other = 1 }) :: any
	check(ex ~= nil and ex.parkedDaily == nil and ex.other == nil, "junk parked dropped")
	local ex2 = MemorySave.sanitizeExtra({ parkedDaily = unl }) :: any
	check(ex2 ~= nil and ex2.parkedDaily == nil, "an unlimited board is never parked")
	local ex3 = MemorySave.sanitizeExtra({ parkedDaily = daily }) :: any
	check(ex3 ~= nil and ex3.parkedDaily ~= nil and ex3.parkedDaily.daily == today, "parked kept")

	eq(MemorySave.park(nil, unl, today), nil, "nothing to park for unlimited")
	eq(MemorySave.park(nil, nil, today), nil, "nothing to park without a board")
	eq(MemorySave.park(nil, daily, yesterday), nil, "another day's daily isn't parked")
	local parked = MemorySave.park({ keep = "me" }, daily, today) :: any
	check(parked ~= nil and parked.parkedDaily.daily == today, "today's daily parked")
	check(parked ~= nil and parked.keep == "me", "other extra fields preserved")
	check(MemorySave.sanitizeExtra(parked) ~= nil, "parked extra sanitizes")

	local back = MemorySave.parkedFor(parked, today) :: any
	check(back ~= nil and back.seed == daily.seed and back.daily == today, "restored today")
	eq(MemorySave.parkedFor(parked, "2026-12-27"), nil, "a past day's parked daily is dropped")
	eq(MemorySave.parkedFor(nil, today), nil, "no extra, nothing parked")
	local cleared = MemorySave.unpark(parked) :: any
	check(cleared ~= nil and cleared.parkedDaily == nil and cleared.keep == "me", "unparked")
	check(parked.parkedDaily ~= nil, "unpark copies")
	eq(MemorySave.unpark({ keep = 1 }), nil, "unpark with nothing parked")

	local old = MemorySave.sanitizeCurrent(daily) :: any
	local r = MemorySave.forResume(old, "2026-12-27")
	check(r.daily == nil and r.seed == old.seed and r.elapsed == old.elapsed, "past daily -> unlimited")
	check(old.daily == today, "forResume doesn't change its input")
	check(r.mode == "unlimited", "past daily mode -> unlimited")
	check(MemorySave.sanitizeCurrent(r) ~= nil, "converted board sanitizes")
	check(MemorySave.forResume(old, today) == old, "today's daily resumes as daily")
end

print(`memory: {passed} passed, {failed} failed`)
if failed > 0 then
	error(`{failed} memory test(s) failed`)
end
