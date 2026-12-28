--!strict
-- Tests for Zip (src/shared/Games/Zip): grid helpers, Hamiltonian paths, the generator (validity,
-- determinism, speed over hundreds of seeds), the rules engine, hints, and the save sanitizer.
-- Run by tools/run_tests.sh with the standalone Luau CLI (not in Roblox).

local ZipGrid = require("./ZipGrid")
local ZipRng = require("./ZipRng")
local ZipPath = require("./ZipPath")
local ZipGenerator = require("./ZipGenerator")
local ZipRules = require("./ZipRules")
local ZipSave = require("./ZipSave")
local Schema = require("./Schema")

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
-- Grid helpers

do
	local n = 5
	eq(ZipGrid.index(n, 2, 3), 8, "index")
	local r, c = ZipGrid.rc(n, 8)
	check(r == 2 and c == 3, "rc")
	check(ZipGrid.adjacent(n, 1, 2), "adjacent horizontal")
	check(ZipGrid.adjacent(n, 1, 6), "adjacent vertical")
	check(not ZipGrid.adjacent(n, 1, 7), "diagonal is not adjacent")
	check(not ZipGrid.adjacent(n, 5, 6), "row wrap is not adjacent")
	eq(#ZipGrid.neighbors(n)[1], 2, "corner has 2 neighbors")
	eq(#ZipGrid.neighbors(n)[7], 4, "middle has 4 neighbors")
	eq(ZipGrid.edgeKey(3, 9), ZipGrid.edgeKey(9, 3), "edge key is unordered")
	check(not ZipGrid.isCell(n, 0) and not ZipGrid.isCell(n, 26), "isCell range")
	check(not ZipGrid.isCell(n, 1.5) and not ZipGrid.isCell(n, 0 / 0), "isCell junk")
	check(not ZipGrid.isCell(n, "3" :: any), "isCell string")

	local open = function(_a: number, _b: number): boolean
		return true
	end
	check(sameList(ZipGrid.route(n, 1, 4, open) :: any, { 2, 3, 4 }), "route straight right")
	check(sameList(ZipGrid.route(n, 21, 1, open) :: any, { 16, 11, 6, 1 }), "route straight up")
	check(ZipGrid.route(n, 1, 7, open) == nil, "diagonal with both corners open is ambiguous")
	local onlyRight = function(a: number, b: number): boolean
		return not (a == 1 and b == 6)
	end
	check(sameList(ZipGrid.route(n, 1, 7, onlyRight) :: any, { 2, 7 }), "diagonal one corner")
	check(ZipGrid.route(n, 1, 8, open) == nil, "knight jump is ambiguous")
	check(sameList(ZipGrid.route(n, 3, 3, open) :: any, {}), "route to self")

	local cells = { 1, 2, 3, 8, 64, 33 }
	local text = ZipGrid.encode(cells)
	eq(#text, 6, "encode length")
	check(sameList(ZipGrid.decode(text, 8) :: any, cells), "encode/decode round trip")
	check(ZipGrid.decode(text, 5) == nil, "decode rejects cells off the board")
	check(ZipGrid.decode("AA", 5) == nil, "decode rejects repeats")
	check(ZipGrid.decode("A!", 5) == nil, "decode rejects bad characters")
	check(ZipGrid.decode(42, 5) == nil, "decode rejects non-strings")
	check(ZipGrid.decode(string.rep("A", 30), 5) == nil, "decode rejects too long")
	check(sameList(ZipGrid.decode("", 5) :: any, {}), "decode empty")
	check(ZipGrid.isSimplePath(3, { 1, 2, 3, 6 }), "simple path")
	check(not ZipGrid.isSimplePath(3, { 1, 2, 5, 4, 1 }), "revisit is not simple")
	check(not ZipGrid.isSimplePath(3, { 1, 5 }), "diagonal step is not simple")
end

---------------------------------------------------------------------------------------------
-- Hamiltonian paths

do
	for n = 4, 8 do
		for s = 1, 40 do
			local p = ZipPath.hamiltonian(n, ZipRng.new(s * 31 + n))
			check(#p == n * n and ZipGrid.isSimplePath(n, p), `hamiltonian {n}x{n} seed {s}`)
		end
		local snake = ZipPath.snake(n)
		check(#snake == n * n and ZipGrid.isSimplePath(n, snake), `snake {n}`)
	end
	local a = ZipPath.hamiltonian(7, ZipRng.new(99))
	local b = ZipPath.hamiltonian(7, ZipRng.new(99))
	check(sameList(a, b), "hamiltonian is deterministic")
end

---------------------------------------------------------------------------------------------
-- Generator

local function checkPuzzle(p: ZipGenerator.Puzzle, label: string)
	local n = p.size
	local total = n * n
	local ok, why = ZipRules.validate(p, p.solution)
	check(ok, `{label}: stored solution is valid ({tostring(why)})`)
	eq(#p.solution, total, `{label}: solution covers every cell`)
	check(#p.checkpoints >= 3, `{label}: at least 3 numbers`)
	eq(p.checkpoints[1], p.solution[1], `{label}: 1 is the first cell`)
	eq(p.checkpoints[#p.checkpoints], p.solution[total], `{label}: last number is the last cell`)
	local count = 0
	for cell, k in p.numbers do
		count += 1
		check(p.checkpoints[k] == cell, `{label}: numbers and checkpoints agree`)
	end
	eq(count, #p.checkpoints, `{label}: one number per checkpoint`)
	local storedEdges: { [number]: boolean } = {}
	for i = 2, total do
		storedEdges[ZipGrid.edgeKey(p.solution[i - 1], p.solution[i])] = true
	end
	local wallCount = 0
	for _, w in p.walls do
		wallCount += 1
		check(w[1] < w[2] and ZipGrid.adjacent(n, w[1], w[2]), `{label}: wall between neighbors`)
		check(not storedEdges[ZipGrid.edgeKey(w[1], w[2])], `{label}: wall off the solution`)
		check(p.wallSet[ZipGrid.edgeKey(w[1], w[2])] == true, `{label}: wall in wallSet`)
	end
	local setCount = 0
	for _ in p.wallSet do
		setCount += 1
	end
	eq(setCount, wallCount, `{label}: wallSet matches walls`)
	if p.difficulty == "hard" then
		check(wallCount >= 2, `{label}: hard has walls`)
	else
		eq(wallCount, 0, `{label}: only hard has walls`)
	end
end

local stats: { [string]: { n: number, max: number, sum: number, unique: number, nums: number, walls: number } } =
	{}
local worst = 0
do
	local SEEDS = 150
	for _, diff in { "easy", "medium", "hard" } do
		local range = ZipGenerator.SIZES[diff]
		for size = range[1], range[2] do
			local key = `{diff} {size}x{size}`
			local st = { n = 0, max = 0, sum = 0, unique = 0, nums = 0, walls = 0 }
			stats[key] = st
			for s = 1, SEEDS do
				local seed = s * 104729 + size
				local t0 = os.clock()
				local p = ZipGenerator.generate(seed, size, diff)
				local dt = os.clock() - t0
				st.n += 1
				st.sum += dt
				st.max = math.max(st.max, dt)
				worst = math.max(worst, dt)
				st.nums += #p.checkpoints
				st.walls += #p.walls
				if p.unique then
					st.unique += 1
				end
				eq(p.size, size, `{key} seed {seed}: size`)
				eq(p.difficulty, diff, `{key} seed {seed}: difficulty`)
				checkPuzzle(p, `{key} seed {seed}`)
			end
		end
	end
	-- Every size works with every difficulty (sizes outside the usual ranges too).
	for _, diff in { "easy", "medium", "hard" } do
		for size = 4, 8 do
			for s = 1, 25 do
				checkPuzzle(ZipGenerator.generate(s * 7 + 3, size, diff), `{diff} any-size {size} {s}`)
			end
		end
	end
	-- Junk arguments still build something valid.
	checkPuzzle(ZipGenerator.generate(5, 99, "wild"), "junk size and difficulty")
	eq(ZipGenerator.generate(5, 99, "wild").size, 8, "size clamps to 8")
	eq(ZipGenerator.generate(5, 1, nil).size, 4, "size clamps to 4")
	eq(ZipGenerator.generate(5, 6, nil).difficulty, "medium", "difficulty defaults to medium")
	checkPuzzle(ZipGenerator.generate(0, 6, "easy"), "seed 0")
	checkPuzzle(ZipGenerator.generate(4294967295, 7, "hard"), "max seed")

	-- Puzzles marked unique really are (checked with a big budget on the smaller sizes).
	for s = 1, 30 do
		local p = ZipGenerator.generate(s * 13, if s % 2 == 0 then 5 else 6, "easy")
		if p.unique then
			local r = ZipGenerator.findOther(p.size, p.checkpoints, p.numbers, p.wallSet, p.solution, 2e6)
			eq(r.status, "unique", `unique puzzle {s} has no other solution`)
		end
	end
end

-- Determinism.
do
	for _, diff in { "easy", "medium", "hard" } do
		for s = 1, 20 do
			local size = ZipGenerator.sizeFor(s, diff)
			local a = ZipGenerator.generate(s, size, diff)
			local b = ZipGenerator.generate(s, size, diff)
			check(sameList(a.solution, b.solution), `{diff} {s}: same solution`)
			check(sameList(a.checkpoints, b.checkpoints), `{diff} {s}: same numbers`)
			eq(#a.walls, #b.walls, `{diff} {s}: same wall count`)
			for i, w in a.walls do
				check(w[1] == b.walls[i][1] and w[2] == b.walls[i][2], `{diff} {s}: same walls`)
			end
			eq(a.unique, b.unique, `{diff} {s}: same uniqueness`)
		end
	end
	local distinct: { [string]: boolean } = {}
	local count = 0
	for s = 1, 50 do
		local key = ZipGrid.encode(ZipGenerator.generate(s, 6, "medium").solution)
		if not distinct[key] then
			distinct[key] = true
			count += 1
		end
	end
	check(count >= 48, `different seeds give different puzzles ({count}/50)`)
	-- sizeFor stays in range and is deterministic.
	for _, diff in { "easy", "medium", "hard" } do
		local range = ZipGenerator.SIZES[diff]
		local seen: { [number]: boolean } = {}
		for s = 1, 200 do
			local size = ZipGenerator.sizeFor(s * 977, diff)
			check(size >= range[1] and size <= range[2], `sizeFor {diff} in range`)
			seen[size] = true
			eq(ZipGenerator.sizeFor(s * 977, diff), size, "sizeFor deterministic")
		end
		check(seen[range[1]] == true and seen[range[2]] == true, `sizeFor {diff} uses both sizes`)
	end
	-- Daily seeds (Schema.gameDaySeed) differ by game and day, and are stable.
	eq(Schema.gameDaySeed("zip", "2026-12-25"), Schema.gameDaySeed("zip", "2026-12-25"), "day seed")
	check(Schema.gameDaySeed("zip", "2026-12-25") ~= Schema.gameDaySeed("pairs", "2026-12-25"), "per game")
	check(Schema.gameDaySeed("zip", "2026-12-25") ~= Schema.gameDaySeed("zip", "2026-12-26"), "per day")
	local daily = Schema.gameDaySeed("zip", "2026-12-25")
	checkPuzzle(ZipGenerator.generate(daily, ZipGenerator.sizeFor(daily, "medium"), "medium"), "daily")
end

---------------------------------------------------------------------------------------------
-- Practice puzzle

do
	local p = ZipGenerator.practice()
	checkPuzzle(p, "practice")
	eq(p.size, 4, "practice is 4x4")
	eq(#p.checkpoints, 5, "practice has 5 numbers")
	local r = ZipGenerator.findOther(4, p.checkpoints, p.numbers, p.wallSet, p.solution, 1e6)
	eq(r.status, "unique", "practice has exactly one answer")
end

---------------------------------------------------------------------------------------------
-- Rules

do
	-- Practice: 1 at cell 1, 2 at 4, 3 at 5, 4 at 16, 5 at 13 (snake path).
	local p = ZipGenerator.practice()
	local s = ZipRules.new(p)
	eq(s:head(), nil, "empty path has no head")
	local r = s:press(6)
	eq(r.kind, "needStart", "must start on 1")
	eq(r.cell, 1, "needStart points at 1")
	check(not r.active, "needStart doesn't drag")
	s:release()
	check(not s:canUndo(), "nothing to undo yet")

	r = s:press(1)
	eq(r.kind, "start", "press 1 starts")
	check(r.active and r.changed, "start drags")
	eq(s:step(2).kind, "extend", "step right")
	eq(s:step(2).kind, "none", "step onto the head does nothing")
	eq(s:step(6).kind, "extend", "step down")
	eq(s:step(5).kind, "order", "can't reach 3 before 2")
	eq(s:covered(), 3, "blocked step changed nothing")
	eq(s:step(11).kind, "none", "diagonal never counts")
	eq(s:step(2).kind, "retract", "back over the previous cell retracts")
	eq(s:covered(), 2, "retract removed the end")
	eq(s:step(1).kind, "retract", "back to the start")
	eq(s:covered(), 1, "only 1 left")
	check(s:release(), "stroke changed the path")
	check(s:canUndo(), "can undo the stroke")
	eq(s:undo().kind, "undo", "undo")
	eq(s:covered(), 0, "undo restores the empty path")

	-- Running into its own line blocks; it never cuts the line.
	s = ZipRules.new(p)
	s:press(1)
	for _, cell in { 2, 3, 7, 6 } do
		eq(s:step(cell).kind, "extend", `loop to {cell}`)
	end
	r = s:step(2)
	eq(r.kind, "self", "the line can't cross itself")
	eq(r.cell, 2, "blocked at its own cell")
	check(not r.changed and s:covered() == 5, "nothing was cut")
	eq(s:head(), 6, "the end stays put")
	eq(s:step(1).kind, "none", "wandering over far parts of the line does nothing")
	eq(s:covered(), 5, "still whole")
	eq(s:step(10).kind, "extend", "it can go another way in the same stroke")
	eq(s:step(6).kind, "retract", "backing up still works")
	eq(s:step(3).kind, "retract", "also when the finger cuts a corner")
	eq(s:covered(), 3, "back to the cell before the corner")
	s = ZipRules.new(p)

	-- Junk input.
	for _, junk in { 0, -1, 17, 1.5, 0 / 0, math.huge } do
		eq(s:press(junk).kind, "none", `press junk {junk}`)
		eq(s:step(junk).kind, "none", `step junk {junk}`)
		check(not s:canEnter(1, junk), `canEnter junk {junk}`)
	end
	s:release()

	-- Draw the solution, checking reached numbers on the way.
	r = s:press(1)
	local reached = { [4] = 2, [5] = 3, [16] = 4, [13] = 5 }
	for i = 2, #p.solution do
		local cell = p.solution[i]
		r = s:step(cell)
		eq(r.kind, "extend", `solution step {i}`)
		eq(r.reached, reached[cell], `reached at step {i}`)
		check(r.solved == (i == #p.solution), `solved only at the end ({i})`)
	end
	check(s.solved, "solved")
	eq(s:step(9).kind, "none", "no moves after solving")
	eq(s:press(1).kind, "none", "no presses after solving")
	check(not s:canUndo(), "no undo after solving")
	eq(s:clear().kind, "none", "no clear after solving")
	check(ZipRules.validate(p, s.path), "solved path validates")

	-- Cut by pressing a cell of the path; tap-to-extend; grab the end.
	s = ZipRules.new(p)
	s:press(1)
	for i = 2, 8 do
		s:step(p.solution[i])
	end
	s:release()
	r = s:press(p.solution[3])
	eq(r.kind, "cut", "press on the path cuts")
	check(r.active, "cut keeps dragging")
	eq(s:covered(), 3, "cut back to the pressed cell")
	s:release()
	r = s:press(p.solution[3])
	eq(r.kind, "grab", "press on the end grabs it")
	s:release()
	r = s:press(p.solution[4])
	eq(r.kind, "extend", "press next to the end extends")
	check(r.active, "tap-extend drags")
	s:release()
	r = s:press(16)
	eq(r.kind, "none", "press far away does nothing")
	s:release()
	eq(s:clear().kind, "clear", "clear")
	eq(s:covered(), 0, "clear empties")
	eq(s:clear().kind, "none", "clear twice does nothing")
	eq(s:undo().kind, "undo", "undo the clear")
	eq(s:covered(), 4, "undo clear restores")

	-- Ending on the last number too early.
	local big = ZipGenerator.generate(1234, 5, "easy")
	s = ZipRules.new(big)
	s:press(big.checkpoints[1])
	check(s:canEnter(big.checkpoints[1], big.solution[2]), "canEnter the next solution cell")
	for i = 2, #big.solution do
		s:step(big.solution[i])
	end
	check(s.solved, "random puzzle solved by its solution")
end

-- Walls block moves and canEnter.
do
	local p = ZipGenerator.practice()
	p.walls = { { 2, 3 } }
	p.wallSet = { [ZipGrid.edgeKey(2, 3)] = true }
	local s = ZipRules.new(p)
	s:press(1)
	s:step(2)
	eq(s:step(3).kind, "wall", "a wall blocks the move")
	check(not s:canEnter(2, 3), "canEnter respects walls")
	check(s:canEnter(2, 6), "canEnter opens elsewhere")
	check(not s:canEnter(1, 5), "canEnter respects number order")
	eq(s:step(6).kind, "extend", "the other way is open")
end

-- The last number ends the path: early arrival is reported, and there's no way past it.
do
	-- 3x3 board, numbers 1 at cell 1 and 2 (the last) at cell 7, reached after only 3 cells.
	local sol = ZipPath.snake(3)
	local p: ZipGenerator.Puzzle = {
		seed = 0,
		size = 3,
		difficulty = "easy",
		solution = sol,
		numbers = { [1] = 1, [7] = 2 },
		checkpoints = { 1, 7 },
		walls = {},
		wallSet = {},
		unique = false,
	}
	local s = ZipRules.new(p)
	s:press(1)
	s:step(4)
	local r = s:step(7)
	eq(r.kind, "extend", "can enter the last number early")
	check(r.endEarly, "early arrival is flagged")
	check(not s.solved, "not solved with cells empty")
	eq(s:step(8).kind, "ended", "no going past the last number")
	check(not s:canEnter(7, 8), "canEnter knows the path ended")
end

-- Restoring saves.
do
	local p = ZipGenerator.practice()
	local s = ZipRules.fromSave(p, ZipGrid.encode({ 1, 2, 3, 4, 8 }))
	eq(s:covered(), 5, "restores a valid path")
	eq(s.reached, 2, "restores reached numbers")
	check(not s:canUndo(), "restored path has no undo history")
	s = ZipRules.fromSave(p, ZipGrid.encode({ 1, 2, 3, 8, 12 }))
	eq(s:covered(), 3, "stops at the first diagonal")
	s = ZipRules.fromSave(p, ZipGrid.encode({ 1, 5, 6, 7, 8, 4 }))
	eq(s:covered(), 1, "stops before an out-of-order number")
	s = ZipRules.fromSave(p, ZipGrid.encode({ 2, 3 }))
	eq(s:covered(), 0, "a path not starting on 1 is dropped")
	for _, junk in { nil, 5, {}, "!!", string.rep("A", 99) } do
		eq(ZipRules.fromSave(p, junk):covered(), 0, `junk save {tostring(junk)}`)
	end
	local saved = ZipRules.fromSave(p, ZipGrid.encode({ 1, 2, 3 })):serialize()
	eq(saved, ZipGrid.encode({ 1, 2, 3 }), "serialize round trip")
end

---------------------------------------------------------------------------------------------
-- Hints

do
	-- Following hints alone solves every puzzle.
	local solvedByHints, total = 0, 0
	for _, diff in { "easy", "medium", "hard" } do
		for s = 1, 12 do
			local size = ZipGenerator.sizeFor(s * 5, diff)
			local p = ZipGenerator.generate(s * 5, size, diff)
			local st = ZipRules.new(p)
			total += 1
			for _ = 1, size * size + 2 do
				local h = st:hint()
				if not h then
					break
				end
				if h.kind == "start" then
					st:press(h.cell)
					st:release()
				else
					eq(h.kind, "next", "hints on the right track say next")
					st:press(st:head() :: number)
					st:step(h.cell)
					st:release()
				end
			end
			if st.solved then
				solvedByHints += 1
			end
		end
	end
	eq(solvedByHints, total, "hints alone solve every puzzle")

	-- After a wrong turn the hint says where to back up to, and cutting there works.
	local fixed = 0
	local tries = 0
	for s = 1, 30 do
		local p = ZipGenerator.generate(s * 11, 6, "medium")
		local st = ZipRules.new(p)
		st:press(p.solution[1])
		-- Follow the solution a while, then take a different free neighbor.
		local stop = 8
		for i = 2, stop do
			st:step(p.solution[i])
		end
		local wrong: number? = nil
		for _, nb in ZipGrid.neighbors(6)[st:head() :: number] do
			if nb ~= p.solution[stop + 1] and st:canEnter(st:head() :: number, nb) then
				wrong = nb
				break
			end
		end
		st:release()
		if wrong then
			st:press(st:head() :: number)
			st:step(wrong)
			st:release()
			tries += 1
			local h = st:hint()
			check(h ~= nil, "hint after a wrong turn")
			if h and h.kind == "backup" then
				check(st.pos[h.cell] ~= nil, "backup cell is on her path")
				st:press(h.cell)
				st:release()
				local h2 = st:hint()
				check(h2 ~= nil and h2.kind == "next", "after backing up the hint says next")
				fixed += 1
			elseif h then
				-- Her detour can still be finished: the hint must continue it.
				eq(h.kind, "next", "a finishable detour gets a next hint")
				check(st:canEnter(st:head() :: number, h.cell), "next hint is a legal move")
				fixed += 1
			end
		end
	end
	check(tries > 10 and fixed == tries, `wrong-turn hints ({fixed}/{tries})`)
	eq(ZipRules.new(ZipGenerator.practice()):hint().kind, "start", "empty path hint is start")
end

---------------------------------------------------------------------------------------------
-- Save sanitizer

do
	local good = { seed = 12, size = 6, difficulty = "hard", path = "ABH", elapsed = 42.7 }
	local c = ZipSave.sanitizeCurrent(good)
	check(c ~= nil, "valid current passes")
	if c then
		eq(c.seed, 12, "seed kept")
		eq(c.size, 6, "size kept")
		eq(c.difficulty, "hard", "difficulty kept")
		eq(c.path, "ABH", "path kept")
		eq(c.elapsed, 42, "elapsed floored")
		eq(c.daily, nil, "no daily")
	end
	local d = ZipSave.sanitizeCurrent({ seed = 1, size = 5, path = "", daily = "2026-12-25" })
	check(d ~= nil and d.daily == "2026-12-25" and d.difficulty == "medium", "daily kept, difficulty default")
	for _, junk in {
		nil,
		5,
		"x",
		{},
		{ seed = -1, size = 6 },
		{ seed = 1.5, size = 6 },
		{ seed = 0 / 0, size = 6 },
		{ seed = 1, size = 3 },
		{ seed = 1, size = 9 },
		{ seed = 1, size = "6" },
		{ seed = 2 ^ 40, size = 6 },
	} do
		eq(ZipSave.sanitizeCurrent(junk), nil, `junk current rejected`)
	end
	local e = ZipSave.sanitizeCurrent({
		seed = 1,
		size = 5,
		difficulty = "nightmare",
		path = "AA!",
		elapsed = 0 / 0,
		daily = "tomorrow",
	})
	check(e ~= nil, "partly bad current is kept")
	if e then
		eq(e.difficulty, "medium", "bad difficulty → medium")
		eq(e.path, "", "bad path dropped")
		eq(e.elapsed, 0, "NaN elapsed → 0")
		eq(e.daily, nil, "bad day key dropped")
	end
	local f = ZipSave.sanitizeCurrent({ seed = 1, size = 4, path = string.rep("A", 17), elapsed = 1e12 })
	check(f ~= nil and f.path == "" and f.elapsed == 360000, "long path dropped, elapsed capped")
	local g = ZipSave.sanitizeCurrent({ seed = 1, size = 4, path = { "A" } })
	check(g ~= nil and g.path == "", "non-string path dropped")
	local h = ZipSave.sanitizeCurrent({ seed = 1, size = 4, path = "Z" })
	check(h ~= nil and h.path == "", "path cell off a 4x4 board dropped")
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
			"  zip %-14s avg %5.2f ms  max %5.2f ms  unique %3d%%  numbers %4.1f  walls %3.1f",
			k,
			st.sum / st.n * 1000,
			st.max * 1000,
			math.floor(st.unique * 100 / st.n + 0.5),
			st.nums / st.n,
			st.walls / st.n
		)
	)
end
print(string.format("  zip slowest puzzle: %.2f ms", worst * 1000))
check(worst < 0.15, `every puzzle builds well under 0.2 s (slowest {worst * 1000} ms)`)

-- Review fix: parking today's daily in extra while she plays unlimited, and resuming a daily
-- left from an earlier day as unlimited.
do
	local today, yesterday = "2026-12-26", "2026-12-25"
	local daily = { seed = 11, size = 5, path = "", elapsed = 20, daily = "2026-12-26" }
	local unl = { seed = 12, size = 5, path = "", elapsed = 5 }
	eq(ZipSave.sanitizeExtra(7), nil, "junk extra rejected")
	local ex = ZipSave.sanitizeExtra({ parkedDaily = "nope", other = 1 }) :: any
	check(ex ~= nil and ex.parkedDaily == nil and ex.other == nil, "junk parked dropped")
	local ex2 = ZipSave.sanitizeExtra({ parkedDaily = unl }) :: any
	check(ex2 ~= nil and ex2.parkedDaily == nil, "an unlimited board is never parked")
	local ex3 = ZipSave.sanitizeExtra({ parkedDaily = daily }) :: any
	check(ex3 ~= nil and ex3.parkedDaily ~= nil and ex3.parkedDaily.daily == today, "parked kept")

	eq(ZipSave.park(nil, unl, today), nil, "nothing to park for unlimited")
	eq(ZipSave.park(nil, nil, today), nil, "nothing to park without a board")
	eq(ZipSave.park(nil, daily, yesterday), nil, "another day's daily isn't parked")
	local parked = ZipSave.park({ keep = "me" }, daily, today) :: any
	check(parked ~= nil and parked.parkedDaily.daily == today, "today's daily parked")
	check(parked ~= nil and parked.keep == "me", "other extra fields preserved")
	check(ZipSave.sanitizeExtra(parked) ~= nil, "parked extra sanitizes")

	local back = ZipSave.parkedFor(parked, today) :: any
	check(back ~= nil and back.seed == daily.seed and back.daily == today, "restored today")
	eq(ZipSave.parkedFor(parked, "2026-12-27"), nil, "a past day's parked daily is dropped")
	eq(ZipSave.parkedFor(nil, today), nil, "no extra, nothing parked")
	local cleared = ZipSave.unpark(parked) :: any
	check(cleared ~= nil and cleared.parkedDaily == nil and cleared.keep == "me", "unparked")
	check(parked.parkedDaily ~= nil, "unpark copies")
	eq(ZipSave.unpark({ keep = 1 }), nil, "unpark with nothing parked")

	local old = ZipSave.sanitizeCurrent(daily) :: any
	local r = ZipSave.forResume(old, "2026-12-27")
	check(r.daily == nil and r.seed == old.seed and r.elapsed == old.elapsed, "past daily -> unlimited")
	check(old.daily == today, "forResume doesn't change its input")
	check(ZipSave.sanitizeCurrent(r) ~= nil, "converted board sanitizes")
	check(ZipSave.forResume(old, today) == old, "today's daily resumes as daily")
end

print(`zip: {passed} passed, {failed} failed`)
if failed > 0 then
	error("zip tests failed")
end
