--!strict
-- Tests for Connect the pairs (src/shared/Games/Pairs): the generator (validity, determinism,
-- speed over hundreds of seeds), stickers, the rules engine, hints, and the save sanitizer.
-- Run by tools/run_tests.sh with the standalone Luau CLI (not in Roblox).

local ZipGrid = require("./ZipGrid")
local PairsGenerator = require("./PairsGenerator")
local PairsRules = require("./PairsRules")
local PairsSave = require("./PairsSave")

local passed, failed = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failed += 1
		if failed <= 40 then
			print("FAIL: " .. msg)
		end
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

---------------------------------------------------------------------------------------------
-- Generator

local function checkPuzzle(p: PairsGenerator.Puzzle, label: string): number
	local n = p.size
	local ok, why = PairsRules.validate(p, p.solution)
	check(ok, `{label}: stored solution is valid ({tostring(why)})`)
	eq(#p.pairs, #p.solution, `{label}: one solution line per pair`)
	check(#p.pairs >= 3 and #p.pairs <= PairsGenerator.MAX_PAIRS, `{label}: pair count`)
	local used: { [number]: boolean } = {}
	local cells = 0
	local dull = 0
	for k, line in p.solution do
		check(#line >= PairsGenerator.MIN_LENGTH, `{label}: line {k} has 3+ cells`)
		check(ZipGrid.isSimplePath(n, line), `{label}: line {k} is a simple path`)
		eq(p.pairs[k][1], line[1], `{label}: pair {k} starts the line`)
		eq(p.pairs[k][2], line[#line], `{label}: pair {k} ends the line`)
		eq(p.endpointOf[line[1]], k, `{label}: endpointOf start`)
		eq(p.endpointOf[line[#line]], k, `{label}: endpointOf end`)
		for _, cell in line do
			check(not used[cell], `{label}: no cell in two lines`)
			used[cell] = true
			cells += 1
		end
		if ZipGrid.adjacent(n, line[1], line[#line]) then
			dull += 1
		end
	end
	eq(cells, n * n, `{label}: every cell used`)
	local endpoints = 0
	for _ in p.endpointOf do
		endpoints += 1
	end
	eq(endpoints, #p.pairs * 2, `{label}: two endpoints per pair`)
	return dull
end

local stats: { [string]: { n: number, max: number, sum: number, pairs: number, minLen: number, maxLen: number, dull: number } } =
	{}
local worst = 0
do
	local SEEDS = 300
	for _, diff in { "easy", "medium", "hard" } do
		local range = PairsGenerator.SIZES[diff]
		for size = range[1], range[2] do
			local key = `{diff} {size}x{size}`
			local st = { n = 0, max = 0, sum = 0, pairs = 0, minLen = math.huge, maxLen = 0, dull = 0 }
			stats[key] = st
			for s = 1, SEEDS do
				local seed = s * 15485863 + size
				local t0 = os.clock()
				local p = PairsGenerator.generate(seed, size, diff)
				local dt = os.clock() - t0
				st.n += 1
				st.sum += dt
				st.max = math.max(st.max, dt)
				worst = math.max(worst, dt)
				st.pairs += #p.pairs
				for _, line in p.solution do
					st.minLen = math.min(st.minLen, #line)
					st.maxLen = math.max(st.maxLen, #line)
				end
				eq(p.size, size, `{key} {seed}: size`)
				eq(p.difficulty, diff, `{key} {seed}: difficulty`)
				st.dull += checkPuzzle(p, `{key} {seed}`)
			end
		end
	end
	for _, diff in { "easy", "medium", "hard" } do
		for size = 4, 8 do
			for s = 1, 30 do
				checkPuzzle(PairsGenerator.generate(s * 3 + 1, size, diff), `{diff} any-size {size} {s}`)
			end
		end
	end
	checkPuzzle(PairsGenerator.generate(7, 99, "wild"), "junk size and difficulty")
	eq(PairsGenerator.generate(7, 99, "wild").size, 8, "size clamps to 8")
	eq(PairsGenerator.generate(7, -3, nil).size, 4, "size clamps to 4")
	eq(PairsGenerator.generate(7, 6, nil).difficulty, "medium", "difficulty defaults")
	checkPuzzle(PairsGenerator.generate(0, 5, "easy"), "seed 0")
	checkPuzzle(PairsGenerator.generate(4294967295, 8, "hard"), "max seed")

	-- Harder = fewer, longer lines on the same board.
	local function avgPairs(diff: string): number
		local sum = 0
		for s = 1, 60 do
			sum += #PairsGenerator.generate(s, 7, diff).pairs
		end
		return sum / 60
	end
	local e, m, h = avgPairs("easy"), avgPairs("medium"), avgPairs("hard")
	check(e > m and m > h, `pairs on 7x7: easy {e} > medium {m} > hard {h}`)
end

-- Determinism.
do
	for _, diff in { "easy", "medium", "hard" } do
		for s = 1, 25 do
			local size = PairsGenerator.sizeFor(s, diff)
			local a = PairsGenerator.generate(s, size, diff)
			local b = PairsGenerator.generate(s, size, diff)
			eq(#a.pairs, #b.pairs, `{diff} {s}: same pair count`)
			for k = 1, #a.solution do
				check(sameList(a.solution[k], b.solution[k]), `{diff} {s}: same line {k}`)
			end
		end
	end
	local distinct: { [string]: boolean } = {}
	local count = 0
	for s = 1, 50 do
		local p = PairsGenerator.generate(s, 6, "medium")
		local parts: { string } = {}
		for _, line in p.solution do
			table.insert(parts, ZipGrid.encode(line))
		end
		local key = table.concat(parts, "|")
		if not distinct[key] then
			distinct[key] = true
			count += 1
		end
	end
	check(count >= 48, `different seeds give different puzzles ({count}/50)`)
	for _, diff in { "easy", "medium", "hard" } do
		local range = PairsGenerator.SIZES[diff]
		local seen: { [number]: boolean } = {}
		for s = 1, 200 do
			local size = PairsGenerator.sizeFor(s * 131, diff)
			check(size >= range[1] and size <= range[2], `sizeFor {diff} in range`)
			seen[size] = true
		end
		check(seen[range[1]] == true and seen[range[2]] == true, `sizeFor {diff} uses both sizes`)
	end
end

-- Stickers.
do
	local ids = { "a", "b", "c", "d", "e", "f", "g", "h", "i", "j", "k", "l", "m", "n" }
	local s1 = PairsGenerator.pickStickers(42, ids, 7)
	local s2 = PairsGenerator.pickStickers(42, ids, 7)
	eq(#s1, 7, "one sticker per pair")
	check(sameList(s1, s2), "stickers are deterministic")
	local seen: { [string]: boolean } = {}
	for _, id in s1 do
		check(not seen[id], "no repeated sticker")
		seen[id] = true
		check(table.find(ids, id) ~= nil, "sticker comes from the enabled list")
	end
	local other = PairsGenerator.pickStickers(43, ids, 7)
	check(not sameList(s1, other), "another seed picks differently")
	eq(#PairsGenerator.pickStickers(1, { "a", "b" }, 5), 2, "short list: only that many stickers")
	eq(#PairsGenerator.pickStickers(1, { "a", "a", "b" }, 5), 2, "duplicates in the list ignored")
	eq(#PairsGenerator.pickStickers(1, {}, 5), 0, "no characters: dots only")
	eq(#PairsGenerator.pickStickers(1, { 5 :: any, "x" }, 5), 1, "junk ids ignored")
end

-- Practice puzzle.
do
	local p = PairsGenerator.practice()
	checkPuzzle(p, "practice")
	eq(p.size, 4, "practice is 4x4")
	eq(#p.pairs, 3, "practice has 3 pairs")
end

---------------------------------------------------------------------------------------------
-- Rules (practice board: A 1-2-3-4-8, B 5-9-13-14, C 10-6-7-11-12-16-15)

do
	local p = PairsGenerator.practice()
	local s = PairsRules.new(p)
	eq(s:head(), nil, "no head before a press")
	eq(s:press(2).kind, "none", "press on an empty cell does nothing")
	s:release()
	eq(s:pipesPercent(), 0, "0% to start")

	local r = s:press(1)
	eq(r.kind, "start", "press a sticker starts its line")
	check(r.active, "start drags")
	eq(r.pair, 1, "pair 1")
	eq(s:head(), 1, "head is the sticker")
	eq(s:step(2).kind, "extend", "extend")
	eq(s:step(2).kind, "none", "step onto the head does nothing")
	eq(s:step(7).kind, "none", "diagonal never counts")
	eq(s:step(4).kind, "none", "not a neighbor")
	eq(s:step(3).kind, "extend", "extend again")
	eq(s:step(2).kind, "retract", "back up")
	eq(#s.lines[1], 2, "retract shortened the line")
	s:step(3)
	s:step(4)
	r = s:step(8)
	eq(r.kind, "complete", "reaching the twin connects the pair")
	eq(r.completed, 1, "completed pair 1")
	check(s:isComplete(1), "pair 1 is connected")
	eq(s:step(12).kind, "none", "a connected line doesn't keep going")
	check(s:release(), "stroke counted")
	eq(s:connectedCount(), 1, "one pair connected")
	eq(s:pipesPercent(), math.floor(5 * 100 / 16), "pipes percent")

	-- Other stickers block.
	r = s:press(5)
	eq(s:step(6).kind, "extend", "B into the middle")
	r = s:step(10)
	eq(r.kind, "blocked", "can't run through another sticker")
	eq(r.pair, 3, "blocked by pair 3")
	s:release()

	-- Another pair's line blocks: it never breaks, whatever is drawn into it.
	s = PairsRules.new(p)
	s:press(1)
	for _, cell in { 2, 3, 4, 8 } do
		s:step(cell)
	end
	s:release()
	s:press(10)
	s:step(6)
	check(not s:canEnter(6, 2), "canEnter another line")
	r = s:step(2)
	eq(r.kind, "blocked", "C can't cross A")
	eq(r.pair, 1, "blocked by A")
	eq(r.cell, 2, "blocked at A's cell")
	check(not r.changed, "a blocked step changes nothing")
	eq(#s.lines[1], 5, "A keeps its whole line")
	check(s:isComplete(1), "A is still connected")
	eq(s:head(), 6, "C stays where it was")
	eq(s:step(7).kind, "extend", "C can go another way in the same stroke")
	eq(s:step(3).kind, "blocked", "and is blocked there too")
	s:release()
	check(s:isComplete(1), "A survives the stroke")
	check(s:canUndo(), "can undo")
	eq(s:undo().kind, "undo", "undo")
	check(s:isComplete(1), "undo keeps A")
	eq(#s.lines[3], 0, "undo removes C's line")

	-- A line can't break itself either.
	s = PairsRules.new(p)
	s:press(1)
	for _, cell in { 2, 3, 7, 6 } do
		eq(s:step(cell).kind, "extend", `A loops to {cell}`)
	end
	r = s:step(2)
	eq(r.kind, "blocked", "A can't cross itself")
	eq(#s.lines[1], 5, "A keeps its whole line")
	eq(s:step(7).kind, "retract", "backing up still works")
	eq(s:step(2).kind, "retract", "also when the finger cuts a corner")
	eq(#s.lines[1], 2, "backed up to 2")
	s = PairsRules.new(p)
	s:press(1)
	for _, cell in { 2, 3, 4, 8 } do
		s:step(cell)
	end
	s:release()

	-- Pressing a line's middle cuts it there and keeps drawing it; tapping a sticker clears.
	r = s:press(3)
	eq(r.kind, "resume", "press on a line resumes it")
	check(r.active and r.changed, "resume cut the line")
	eq(#s.lines[1], 3, "cut back to the pressed cell")
	s:release()
	r = s:press(8)
	eq(r.kind, "start", "the other sticker restarts the line from there")
	s:release()
	eq(#s.lines[1], 1, "tap on a sticker clears its line")
	eq(s:clear().kind, "clear", "clear")
	eq(s:clear().kind, "none", "clear twice does nothing")
	eq(s:undo().kind, "undo", "undo the clear")

	-- Junk.
	for _, junk in { 0, -1, 17, 2.5, 0 / 0, math.huge } do
		eq(s:press(junk).kind, "none", `press junk {junk}`)
		s:release()
		eq(s:step(junk).kind, "none", `step junk {junk}`)
		check(not s:canEnter(1, junk), `canEnter junk {junk}`)
	end
	eq(s:step(2).kind, "none", "step with no active line")

	-- canEnter.
	s = PairsRules.new(p)
	s:press(1)
	check(s:canEnter(1, 2), "canEnter empty")
	check(not s:canEnter(1, 5), "canEnter other sticker")
	check(not s:canEnter(1, 6), "canEnter not a neighbor")
	s:release()
	check(not s:canEnter(1, 2), "canEnter needs an active line")

	-- Solving with the stored lines; pipes reach 100 only at the end.
	s = PairsRules.new(p)
	for k, line in p.solution do
		s:press(line[1])
		for i = 2, #line do
			r = s:step(line[i])
		end
		eq(r.completed, k, `pair {k} connected`)
		check(r.solved == (k == #p.solution), `solved only with the last pair ({k})`)
		s:release()
	end
	check(s.solved, "solved")
	eq(s:pipesPercent(), 100, "100% when solved")
	eq(s:press(1).kind, "none", "no presses after solving")
	check(not s:canUndo(), "no undo after solving")
	check(PairsRules.validate(p, s.lines), "solved lines validate")

	-- Connected but not full: not solved.
	s = PairsRules.new(p)
	s:press(1)
	for _, cell in { 2, 3, 4, 8 } do
		s:step(cell)
	end
	s:release()
	s:press(5)
	for _, cell in { 9, 13, 14 } do
		s:step(cell)
	end
	s:release()
	s:press(10)
	s:step(11)
	r = s:step(15)
	eq(r.kind, "complete", "short C connects")
	check(not r.solved, "connected but cells empty is not solved")
	check(s:pipesPercent() < 100, "pipes below 100")
	s:release()
end

-- The alternative practice answer also wins (any full solution counts).
do
	local p = PairsGenerator.practice()
	local lines = { { 1, 2, 6, 7, 3, 4, 8 }, { 5, 9, 13, 14 }, { 10, 11, 12, 16, 15 } }
	check(PairsRules.validate(p, lines), "another full solution validates")
	local bad = { { 1, 2, 6, 7, 3, 4, 8 }, { 5, 9, 13, 14 }, { 10, 11, 15 } }
	check(not PairsRules.validate(p, bad), "empty cells don't validate")
	check(not PairsRules.validate(p, {}), "missing lines don't validate")
	local crossing = { { 1, 2, 3, 4, 8 }, { 5, 9, 13, 14 }, { 10, 6, 2, 3, 7, 11, 12, 16, 15 } }
	check(not PairsRules.validate(p, crossing), "crossing lines don't validate")
	local through = { { 1, 5, 6, 2, 3, 4, 8 }, { 5, 9, 13, 14 }, { 10, 11, 12, 16, 15 } }
	check(not PairsRules.validate(p, through), "running through a sticker doesn't validate")
end

---------------------------------------------------------------------------------------------
-- Hints

do
	-- Hints alone solve every puzzle, one pair per hint.
	local all, solved = 0, 0
	for _, diff in { "easy", "medium", "hard" } do
		for s = 1, 15 do
			local size = PairsGenerator.sizeFor(s, diff)
			local p = PairsGenerator.generate(s, size, diff)
			local st = PairsRules.new(p)
			all += 1
			for _ = 1, #p.pairs + 1 do
				local r = st:hint()
				if not r then
					break
				end
				eq(r.kind, "hint", "hint result")
				check(st:isComplete(r.pair :: number), "the hinted pair is connected")
			end
			if st.solved then
				solved += 1
			end
		end
	end
	eq(solved, all, "hints alone solve every puzzle")

	-- A hint cuts lines in its way; undo brings them back.
	local p = PairsGenerator.practice()
	local st = PairsRules.new(p)
	st:press(10)
	for _, cell in { 6, 2, 3, 7, 11, 15 } do
		st:step(cell)
	end
	st:release()
	check(st:isComplete(3), "C connected the wrong way")
	local r = st:hint() :: PairsRules.Result
	eq(r.pair, 1, "hint draws the first unconnected pair")
	check(table.find(r.cut, 3) ~= nil, "hint cut C")
	check(st:isComplete(1), "A drawn by the hint")
	check(sameList(st.lines[1], p.solution[1]), "A follows the stored solution")
	eq(st:undo().kind, "undo", "undo the hint")
	check(st:isComplete(3) and not st:isComplete(1), "undo restores the board")

	-- All connected but not full: the hint fixes a pair that differs from the solution.
	st = PairsRules.new(p)
	for _, line in { { 1, 2, 3, 4, 8 }, { 5, 9, 13, 14 }, { 10, 11, 15 } } do
		st:press(line[1])
		for i = 2, #line do
			st:step(line[i])
		end
		st:release()
	end
	r = st:hint() :: PairsRules.Result
	eq(r.pair, 3, "hint redraws the pair that differs")
	check(st.solved, "and that solves it")
	eq(st:hint(), nil, "no hint once solved")
end

---------------------------------------------------------------------------------------------
-- Saving

do
	local p = PairsGenerator.practice()
	local st = PairsRules.new(p)
	st:press(1)
	for _, cell in { 2, 3 } do
		st:step(cell)
	end
	st:release()
	st:press(14)
	st:step(13)
	st:release()
	local saved = st:serialize()
	eq(#saved, 3, "one string per pair")
	local back = PairsRules.fromSave(p, saved)
	check(sameList(back.lines[1], { 1, 2, 3 }), "line 1 restored")
	check(sameList(back.lines[2], { 14, 13 }), "line 2 restored (from the other sticker)")
	eq(#back.lines[3], 0, "line 3 empty")
	check(not back:canUndo(), "no undo history after restoring")

	local enc = ZipGrid.encode
	local tricky = PairsRules.fromSave(p, {
		enc({ 1, 2, 3, 4, 8, 12 }), -- runs past its twin: stops at 8
		enc({ 5, 6, 2 }), -- runs into line 1: stops before 2
		enc({ 11, 12 }), -- doesn't start on a sticker: dropped
	})
	check(sameList(tricky.lines[1], { 1, 2, 3, 4, 8 }), "stops at the twin")
	check(sameList(tricky.lines[2], { 5, 6 }), "stops before another line")
	eq(#tricky.lines[3], 0, "line not starting on its sticker is dropped")
	local through = PairsRules.fromSave(p, { enc({ 1, 5, 6 }) })
	check(sameList(through.lines[1], { 1 }), "stops before another sticker")
	local diagonal = PairsRules.fromSave(p, { enc({ 1, 6 }) })
	check(sameList(diagonal.lines[1], { 1 }), "stops at a diagonal")
	for _, junk in { nil, 5, "x", { 5, true }, { "!!!" } } do
		local j = PairsRules.fromSave(p, junk)
		eq(j:coveredCount(), 0, `junk save {tostring(junk)}`)
	end

	-- Sanitizer.
	local good = {
		seed = 9,
		size = 6,
		difficulty = "easy",
		lines = { "ABC", "", "H" },
		stickers = { "chiikawa", "usagi" },
		elapsed = 61.9,
		daily = "2026-12-25",
	}
	local c = PairsSave.sanitizeCurrent(good)
	check(c ~= nil, "valid current passes")
	if c then
		eq(c.seed, 9, "seed")
		eq(c.size, 6, "size")
		eq(c.difficulty, "easy", "difficulty")
		check(sameList(c.lines, { "ABC", "", "H" }), "lines kept")
		check(sameList(c.stickers, { "chiikawa", "usagi" }), "stickers kept")
		eq(c.elapsed, 61, "elapsed floored")
		eq(c.daily, "2026-12-25", "daily kept")
	end
	for _, junk in {
		nil,
		1,
		"x",
		{},
		{ seed = -5, size = 6 },
		{ seed = 1, size = 2 },
		{ seed = 1, size = 10 },
		{ seed = 0 / 0, size = 6 },
		{ seed = 1, size = 6.5 },
	} do
		eq(PairsSave.sanitizeCurrent(junk), nil, "junk current rejected")
	end
	local longLines: { any } = {}
	for i = 1, 30 do
		longLines[i] = "A"
	end
	longLines[2] = "A!"
	longLines[3] = 77
	longLines[4] = string.rep("B", 40)
	local longStickers: { any } = {}
	for i = 1, 30 do
		longStickers[i] = "s" .. i
	end
	local d = PairsSave.sanitizeCurrent({
		seed = 1,
		size = 5,
		difficulty = "spicy",
		lines = longLines,
		stickers = longStickers,
		elapsed = -4,
		daily = "soon",
	})
	check(d ~= nil, "messy current kept")
	if d then
		eq(#d.lines, PairsSave.MAX_PAIRS, "lines capped")
		eq(d.lines[2], "", "bad characters dropped")
		eq(d.lines[3], "", "non-string line dropped")
		eq(d.lines[4], "", "too-long line dropped")
		eq(#d.stickers, PairsSave.MAX_PAIRS, "stickers capped")
		eq(d.difficulty, "medium", "bad difficulty → medium")
		eq(d.elapsed, 0, "negative elapsed → 0")
		eq(d.daily, nil, "bad day dropped")
	end
	local e = PairsSave.sanitizeCurrent({
		seed = 1,
		size = 5,
		lines = "ABC",
		stickers = { "ok", 5, "after" },
	})
	check(e ~= nil and #e.lines == 0, "non-table lines → none")
	check(e ~= nil and #e.stickers == 1, "stickers stop at the first bad id")
	local f = PairsSave.sanitizeCurrent({ seed = 1, size = 5, stickers = { string.rep("x", 65) } })
	check(f ~= nil and #f.stickers == 0, "over-long sticker id dropped")
end

---------------------------------------------------------------------------------------------

local keys: { string } = {}
for k in stats do
	table.insert(keys, k)
end
table.sort(keys)
for _, k in keys do
	local st = stats[k]
	print(
		string.format(
			"  pairs %-14s avg %5.2f ms  max %5.2f ms  pairs %4.1f  line length %d-%d  dull %d",
			k,
			st.sum / st.n * 1000,
			st.max * 1000,
			st.pairs / st.n,
			st.minLen,
			st.maxLen,
			st.dull
		)
	)
end
print(string.format("  pairs slowest puzzle: %.2f ms", worst * 1000))
check(worst < 0.1, `every puzzle builds well under 0.2 s (slowest {worst * 1000} ms)`)

-- Review fix: parking today's daily in extra while she plays unlimited, and resuming a daily
-- left from an earlier day as unlimited.
do
	local today, yesterday = "2026-12-26", "2026-12-25"
	local daily = { seed = 11, size = 5, lines = { "" }, stickers = { "usagi" }, elapsed = 20, daily = "2026-12-26" }
	local unl = { seed = 12, size = 5, lines = {}, stickers = {}, elapsed = 5 }
	eq(PairsSave.sanitizeExtra(7), nil, "junk extra rejected")
	local ex = PairsSave.sanitizeExtra({ parkedDaily = "nope", other = 1 }) :: any
	check(ex ~= nil and ex.parkedDaily == nil and ex.other == nil, "junk parked dropped")
	local ex2 = PairsSave.sanitizeExtra({ parkedDaily = unl }) :: any
	check(ex2 ~= nil and ex2.parkedDaily == nil, "an unlimited board is never parked")
	local ex3 = PairsSave.sanitizeExtra({ parkedDaily = daily }) :: any
	check(ex3 ~= nil and ex3.parkedDaily ~= nil and ex3.parkedDaily.daily == today, "parked kept")

	eq(PairsSave.park(nil, unl, today), nil, "nothing to park for unlimited")
	eq(PairsSave.park(nil, nil, today), nil, "nothing to park without a board")
	eq(PairsSave.park(nil, daily, yesterday), nil, "another day's daily isn't parked")
	local parked = PairsSave.park({ keep = "me" }, daily, today) :: any
	check(parked ~= nil and parked.parkedDaily.daily == today, "today's daily parked")
	check(parked ~= nil and parked.keep == "me", "other extra fields preserved")
	check(PairsSave.sanitizeExtra(parked) ~= nil, "parked extra sanitizes")

	local back = PairsSave.parkedFor(parked, today) :: any
	check(back ~= nil and back.seed == daily.seed and back.daily == today, "restored today")
	eq(PairsSave.parkedFor(parked, "2026-12-27"), nil, "a past day's parked daily is dropped")
	eq(PairsSave.parkedFor(nil, today), nil, "no extra, nothing parked")
	local cleared = PairsSave.unpark(parked) :: any
	check(cleared ~= nil and cleared.parkedDaily == nil and cleared.keep == "me", "unparked")
	check(parked.parkedDaily ~= nil, "unpark copies")
	eq(PairsSave.unpark({ keep = 1 }), nil, "unpark with nothing parked")

	local old = PairsSave.sanitizeCurrent(daily) :: any
	local r = PairsSave.forResume(old, "2026-12-27")
	check(r.daily == nil and r.seed == old.seed and r.elapsed == old.elapsed, "past daily -> unlimited")
	check(old.daily == today, "forResume doesn't change its input")
	check(PairsSave.sanitizeCurrent(r) ~= nil, "converted board sanitizes")
	check(PairsSave.forResume(old, today) == old, "today's daily resumes as daily")
end

print(`pairs: {passed} passed, {failed} failed`)
if failed > 0 then
	error("pairs tests failed")
end
