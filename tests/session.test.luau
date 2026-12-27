--!strict
-- Tests for src/client/Game/Session.luau, run with the standalone Luau CLI (not in Roblox).
--
--   mkdir -p /tmp/sessiontest
--   cp src/shared/Engine/*.luau src/shared/Save/Schema.luau src/client/Game/Session.luau \
--      tests/session.test.luau /tmp/sessiontest/
--   sed -i -E 's/require\(script\.Parent\.([A-Za-z]+)\)/require(".\/\1")/' /tmp/sessiontest/*.luau
--   cd /tmp/sessiontest && luau session.test.luau

local Session = require("./Session")
local Generator = require("./Generator")
local Board = require("./Board")
local Schema = require("./Schema")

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

-- A hand-made 5x5 board (region ids). Rule checks don't need it to have a unique answer.
local REGIONS = {
	{ 1, 1, 2, 2, 2 },
	{ 1, 1, 2, 2, 3 },
	{ 4, 4, 4, 3, 3 },
	{ 4, 4, 5, 5, 3 },
	{ 5, 5, 5, 5, 5 },
}
-- One valid answer (row -> column); classic mode only accepts pieces on these cells.
local SOLUTION = { 4, 2, 5, 1, 3 }
local PUZZLE = { seed = 42, board = { size = 5, regions = REGIONS }, solution = SOLUTION }

local function fresh(style: string?, autoX: boolean?): any
	return Session.new(PUZZLE, { playStyle = style or "relaxed", autoX = autoX == true })
end

local function hasPos(list: { { number } }, r: number, c: number): boolean
	for _, p in list do
		if p[1] == r and p[2] == c then
			return true
		end
	end
	return false
end

-- Cycling ----------------------------------------------------------------------------------
do
	local s = fresh()
	eq(s.size, 5, "size")
	eq(s.marks[1][1], ".", "starts empty")
	local res = s:cycle(1, 1)
	eq(s.marks[1][1], "x", "tap 1 crosses")
	eq(res.kind, "mark", "tap 1 kind")
	eq(#res.changed, 1, "tap 1 changed one cell")
	res = s:cycle(1, 1)
	eq(s.marks[1][1], "p", "tap 2 places piece")
	eq(res.kind, "place", "tap 2 kind")
	check(res.placed ~= nil and res.placed[1] == 1 and res.placed[2] == 1, "tap 2 placed pos")
	res = s:cycle(1, 1)
	eq(s.marks[1][1], ".", "tap 3 empties")
	eq(res.kind, "remove", "tap 3 kind")
	check(res.removed ~= nil and res.removed[1] == 1, "tap 3 removed pos")
	eq(s:cycle(0, 1).kind, "none", "out of bounds ignored")
	eq(s:cycle(6, 1).kind, "none", "out of bounds ignored 2")
	eq(s:setMark(1, 1, "q").kind, "none", "bad mark ignored")
	eq(s:setMark(1, 1, ".").kind, "none", "same mark is a no-op")
end

-- placePiece / togglePiece ----------------------------------------------------------------
do
	local s = fresh()
	eq(s:placePiece(2, 2).kind, "place", "placePiece places")
	eq(s:placePiece(2, 2).kind, "none", "placePiece on a piece does nothing")
	eq(s:togglePiece(2, 2).kind, "remove", "togglePiece removes")
	eq(s.marks[2][2], ".", "togglePiece emptied")
	s:cycle(3, 3)
	eq(s:togglePiece(3, 3).kind, "place", "togglePiece on ✕ places")
end

-- Hearts (classic): a wrong cell costs one and the piece isn't placed -------------------------
do
	local s = fresh("classic")
	eq(s.hearts, 3, "classic starts with 3 hearts")
	local res = s:placePiece(1, 4)
	eq(res.kind, "place", "right cell places")
	check(not res.heartLost and res.rejected == nil, "right cell costs nothing")

	-- Breaks no rule, but isn't part of the answer: still wrong.
	check(not s:pieceConflicts(3, 3), "(3,3) breaks no rule yet")
	res = s:placePiece(3, 3)
	eq(res.kind, "wrong", "wrong cell kind")
	check(res.heartLost, "wrong cell costs a heart")
	check(res.rejected ~= nil and res.rejected[1] == 3 and res.rejected[2] == 3, "rejected cell")
	check(res.placed == nil, "nothing was placed")
	eq(s.marks[3][3], "x", "the cell is crossed instead")
	eq(#s:pieces(), 1, "still one piece")
	eq(s.hearts, 2, "2 hearts left")
	eq(res.hearts, 2, "result hearts")
	eq(#res.conflicts, 0, "nothing glows")

	-- By tapping: empty -> cross -> refused (the cross stays).
	s:cycle(2, 5)
	res = s:cycle(2, 5)
	eq(res.kind, "wrong", "second tap on a wrong cell is refused")
	eq(s.marks[2][5], "x", "its cross stays")
	eq(#res.changed, 0, "no mark changed")
	eq(s.hearts, 1, "1 heart left")
	check(not s.lost, "not lost with 1 heart")
	s:undo()
	eq(s.hearts, 1, "undo does not refund hearts")

	res = s:togglePiece(5, 5)
	check(res.heartLost and res.lost, "last heart loses")
	check(s.lost, "session lost")
	eq(s.hearts, 0, "0 hearts")
	eq(s:cycle(4, 4).kind, "none", "input ignored after lost")
	eq(s:undo().kind, "none", "undo ignored after lost")
	local before = s.elapsed
	s:tick(5)
	eq(s.elapsed, before, "clock stopped when lost")

	res = s:restart()
	eq(res.kind, "restart", "restart kind")
	check(not s.lost and s.hearts == 3 and s.elapsed == 0, "restart resets")
	eq(s:marksString(), string.rep(".", 25), "restart clears marks")
	check(not s:canUndo(), "restart clears undo")
	eq(s:cycle(1, 1).kind, "mark", "input works after restart")

	-- Taking a right piece off again is free.
	s:placePiece(1, 4)
	res = s:cycle(1, 4)
	check(res.kind == "remove" and not res.heartLost, "removing costs nothing")
end

-- Conflicts (relaxed keeps pieces anywhere and reports them) ----------------------------------
do
	local s = fresh("relaxed")
	eq(#s:placePiece(1, 1).conflicts, 0, "no conflicts yet")
	local res = s:placePiece(1, 4) -- same row
	eq(s.marks[1][4], "p", "conflicting piece stays")
	eq(#res.conflicts, 2, "both pieces conflict")
	eq(#res.newConflicts, 2, "both are new conflicts")
	check(hasPos(res.conflicts, 1, 1) and hasPos(res.conflicts, 1, 4), "conflict cells")
	local set = s:conflicts()
	check(set[s:key(1, 1)] == true and set[s:key(1, 4)] == true, "conflicts() set")
	res = s:placePiece(2, 2) -- touches (1,1) diagonally, same region as (1,1)
	eq(#res.newConflicts, 1, "only the new piece is a new conflict")
	res = s:cycle(1, 4)
	check(not hasPos(res.conflicts, 1, 4), "removed piece no longer conflicts")
end

-- Relaxed: no hearts ------------------------------------------------------------------------
do
	local s = fresh("relaxed")
	s:placePiece(1, 1)
	local res = s:placePiece(1, 3)
	check(not res.heartLost, "relaxed never costs hearts")
	eq(s.hearts, 3, "relaxed hearts unchanged")
	eq(#res.conflicts, 2, "relaxed still reports conflicts")
	for c = 1, 5 do
		s:setMark(3, c, "p")
	end
	check(not s.lost, "relaxed never loses")
end

-- Auto-✕ ------------------------------------------------------------------------------------
do
	local s = fresh("relaxed", true)
	s:cycle(1, 2) -- a ✕ that is already there must not be recorded again
	local res = s:placePiece(1, 1)
	eq(s.marks[1][1], "p", "autoX piece placed")
	-- row 1, column 1, region 1, and the neighbors (2,2) (2,1) (1,2)
	local expected = {
		{ 1, 3 },
		{ 1, 4 },
		{ 1, 5 },
		{ 2, 1 },
		{ 3, 1 },
		{ 4, 1 },
		{ 5, 1 },
		{ 2, 2 },
	}
	for _, p in expected do
		eq(s.marks[p[1]][p[2]], "x", `autoX crossed {p[1]},{p[2]}`)
		check(hasPos(res.autoCrossed, p[1], p[2]), `autoCrossed lists {p[1]},{p[2]}`)
	end
	eq(#res.autoCrossed, #expected, "autoCrossed count")
	check(not hasPos(res.autoCrossed, 1, 2), "existing ✕ not re-crossed")
	eq(s.marks[3][3], ".", "unrelated cell untouched")
	eq(#res.changed, #expected + 1, "changed = piece + crosses")
	eq(res.regionFilled, 1, "auto-✕ completes region 1")

	-- removing the piece leaves the crosses
	s:cycle(1, 1)
	eq(s.marks[1][1], ".", "piece removed")
	eq(s.marks[1][3], "x", "crosses stay after removal")
	-- undo the removal, then undo the placement: crosses go away as one step
	s:undo()
	eq(s.marks[1][1], "p", "undo restores piece")
	local u = s:undo()
	eq(u.kind, "undo", "undo kind")
	eq(s.marks[1][1], ".", "undo removes piece")
	check(u.removed ~= nil and u.removed[1] == 1 and u.removed[2] == 1, "undo reports removal")
	for _, p in expected do
		eq(s.marks[p[1]][p[2]], ".", `undo cleared auto ✕ {p[1]},{p[2]}`)
	end
	eq(s.marks[1][2], "x", "undo kept the manual ✕")
	eq(#u.changed, #expected + 1, "undo changed count")

	-- a conflicting piece does not auto-cross
	local t = fresh("relaxed", true)
	t:placePiece(1, 1)
	t:setMark(1, 3, ".") -- (1,3) was auto-crossed; clear it and put a clashing piece there
	local r2 = t:placePiece(1, 3)
	eq(#r2.autoCrossed, 0, "no auto-✕ for a conflicting piece")
end

-- Region filled without auto-✕ ---------------------------------------------------------------
do
	local s = fresh("relaxed", false)
	-- region 3 = (2,5) (3,4) (3,5) (4,5)
	s:cycle(2, 5)
	s:cycle(3, 4)
	local res = s:cycle(4, 5)
	check(res.regionFilled == nil, "crosses alone do not fill a region")
	res = s:placePiece(3, 5)
	eq(res.regionFilled, 3, "last piece fills region 3")
	res = s:cycle(1, 1)
	check(res.regionFilled == nil, "unrelated action does not refill")
end

-- Drag painting -----------------------------------------------------------------------------
do
	local s = fresh()
	s:placePiece(3, 3)
	s:cycle(1, 3)
	s:beginStroke()
	eq(s:paint(1, 1, "x").kind, "paint", "paint empty -> x")
	s:paint(1, 2, "x")
	eq(s:paint(1, 3, "x").kind, "none", "paint over existing ✕ does nothing")
	eq(s:paint(3, 3, "x").kind, "none", "paint never touches pieces")
	s:paint(1, 4, "x")
	s:endStroke()
	eq(s:marksString():sub(1, 5), "xxxx.", "painted row")
	eq(s.marks[3][3], "p", "piece intact")

	s:beginStroke()
	s:paint(1, 1, ".")
	s:paint(1, 2, ".")
	eq(s:paint(3, 3, ".").kind, "none", "erase never touches pieces")
	eq(s:paint(1, 5, ".").kind, "none", "erase on empty does nothing")
	s:endStroke()
	eq(s:marksString():sub(1, 5), "..xx.", "erased two")

	s:undo() -- the whole erase stroke
	eq(s:marksString():sub(1, 5), "xxxx.", "undo restores erase stroke as one step")
	s:undo() -- the whole paint stroke
	eq(s:marksString():sub(1, 5), "..x..", "undo removes paint stroke as one step")
	s:undo() -- the manual ✕
	eq(s.marks[1][3], ".", "undo manual ✕")
	s:undo() -- the piece
	eq(s.marks[3][3], ".", "undo piece")
	eq(s:undo().kind, "none", "empty undo stack")

	-- an empty stroke adds no undo step
	s:cycle(5, 5)
	s:beginStroke()
	s:paint(5, 5, "x")
	s:endStroke()
	s:undo()
	eq(s.marks[5][5], ".", "empty stroke left no undo entry")

	-- paint outside a stroke is its own step
	s:paint(4, 4, "x")
	s:paint(4, 3, "x")
	s:undo()
	eq(s.marks[4][3], ".", "single paint undone")
	eq(s.marks[4][4], "x", "earlier paint kept")
end

-- Solving with real generated puzzles ---------------------------------------------------------
for size = 5, 10 do
	local seed = 1000 + size * 7
	local puzzle = Generator.generate(seed, size)
	local s = Session.new(puzzle, { playStyle = "classic", autoX = size % 2 == 0 })
	local last: any
	for r = 1, size do
		check(not s.solved, `{size}: not solved before row {r}`)
		last = s:placePiece(r, puzzle.solution[r])
		check(not last.heartLost, `{size}: answer piece costs nothing`)
	end
	check(last.solved and s.solved, `{size}x{size} solved with the generator's answer`)
	eq(#last.conflicts, 0, `{size}: no conflicts`)
	-- cross-check with the engine
	local pieces = {}
	for _, p in s:pieces() do
		table.insert(pieces, { row = p[1], col = p[2] })
	end
	check(Board.isSolved(puzzle.board, pieces), `{size}: Engine agrees it is solved`)
	eq(s:cycle(1, 1).kind, "none", `{size}: input ignored after solved`)
	eq(s:undo().kind, "none", `{size}: undo ignored after solved`)
	local t = s.elapsed
	s:tick(3)
	eq(s.elapsed, t, `{size}: clock stopped when solved`)
end

-- Crosses on every other cell still count as solved; a ✕ instead of a piece does not.
do
	local puzzle = Generator.generate(777, 6)
	local s = Session.new(puzzle, { playStyle = "relaxed", autoX = false })
	for r = 1, 6 do
		for c = 1, 6 do
			if puzzle.solution[r] ~= c then
				s:cycle(r, c)
			end
		end
	end
	for r = 1, 5 do
		s:placePiece(r, puzzle.solution[r])
	end
	check(not s.solved, "5 of 6 pieces is not solved")
	local res = s:placePiece(6, puzzle.solution[6])
	check(res.solved, "6 of 6 with crosses solved")
end

-- Serialize / fromSave round trip -------------------------------------------------------------
do
	local puzzle = Generator.generate(31337, 7)
	local s = Session.new(puzzle, { playStyle = "classic", autoX = false })
	s:cycle(1, 1)
	local right = puzzle.solution[4]
	s:placePiece(4, right)
	s:placePiece(5, right) -- wrong (same column), costs a heart and only leaves a cross
	s:tick(42.7)
	local chars = { "a", "b", "c", "d", "e", "f", "g", "extra" }
	local cur = s:serialize(chars)
	eq(cur.seed, 31337, "serialize seed")
	eq(cur.size, 7, "serialize size")
	eq(#cur.marks, 49, "marks length")
	eq(string.sub(cur.marks, 1, 1), "x", "marks row-major (1,1)")
	eq(string.sub(cur.marks, 3 * 7 + right, 3 * 7 + right), "p", "marks row-major (row 4)")
	eq(string.sub(cur.marks, 4 * 7 + right, 4 * 7 + right), "x", "refused piece saved as a cross")
	eq(cur.elapsed, 42, "elapsed floored")
	eq(cur.hearts, 2, "hearts saved")
	eq(#cur.characters, 7, "characters trimmed to size")

	local clean = Schema.sanitizeCurrent(cur)
	check(clean ~= nil, "Schema accepts serialized board")
	assert(clean)
	local back = Session.fromSave(puzzle, clean, { playStyle = "classic", autoX = false })
	eq(back:marksString(), s:marksString(), "round trip marks")
	eq(back.elapsed, 42, "round trip elapsed")
	eq(back.hearts, 2, "round trip hearts")
	check(not back.solved and not back.lost, "round trip state")
	eq(#back:conflictList(), 0, "round trip conflicts")
	check(not back:canUndo(), "restored board has no undo history")

	-- lost board restores as lost
	local lostCur = table.clone(clean)
	lostCur.hearts = 0
	local l = Session.fromSave(puzzle, lostCur, { playStyle = "classic", autoX = false })
	check(l.lost, "0 hearts restores as lost")
	local relaxed = Session.fromSave(puzzle, lostCur, { playStyle = "relaxed", autoX = false })
	check(not relaxed.lost and relaxed.hearts == 3, "relaxed ignores saved hearts")

	-- bad marks are ignored
	local bad = table.clone(clean)
	bad.marks = "xx"
	local b = Session.fromSave(puzzle, bad, { playStyle = "classic", autoX = false })
	eq(b:marksString(), string.rep(".", 49), "bad marks start empty")

	-- custom heart count
	local h = Session.new(puzzle, { playStyle = "classic", autoX = false, hearts = 5 })
	eq(h.hearts, 5, "custom hearts")
	eq(h.maxHearts, 5, "custom max hearts")
end

-- tick ----------------------------------------------------------------------------------------
do
	local s = fresh()
	s:tick(1.5)
	s:tick(-3)
	s:tick(0.5)
	eq(s.elapsed, 2, "tick adds positive time only")
end

print(`session tests: {passed} passed, {failed} failed`)
if failed > 0 then
	error("session tests failed")
end
