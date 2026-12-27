--!strict
-- Pure game state for one board: marks, pieces, hearts, undo, conflicts, win and lose.
--
-- Dependencies: NONE, on purpose. This module has no requires and touches no Roblox API, so
-- the standalone Luau CLI can run tests/session.test.luau against it. The rule check it needs
-- is tiny, so it carries its own copy of the rules in Shared/Engine/Board: one piece per row,
-- column and region, and two pieces may never touch, not even diagonally.
--
-- Cells are (row, col), 1-based. Every cell list in a Result is { { row, col }, ... }.
-- marks[row][col] is "." (empty), "x" (crossed) or "p" (piece).
--
-- Classic: a piece only goes on a cell that belongs to the answer (puzzle.solution, which is
-- unique). Anywhere else it costs a heart and isn't placed; the cell is crossed instead (kind =
-- "wrong"). Relaxed: pieces go anywhere and rule breaks are only reported as conflicts.
--
-- Every mutating call returns a Result describing what happened, so the view can animate and
-- play sounds without diffing the board itself. Once the board is solved or lost every input
-- is ignored (kind = "none") until restart().

local Session = {}
Session.__index = Session

export type Mark = string -- "." | "x" | "p"
export type Pos = { number } -- { row, col }

-- Only the fields of Generator.Puzzle that a session reads.
export type Puzzle = {
	seed: number,
	board: { size: number, regions: { { number } } },
	solution: { number }, -- solution[row] = column
}

export type Options = {
	playStyle: string, -- "classic" (hearts) | "relaxed"
	autoX: boolean,
	hearts: number?, -- starting and maximum hearts in classic, default 3
}

-- Same shape as Save/Schema.Current.
export type Current = {
	seed: number,
	size: number,
	marks: string,
	elapsed: number,
	hearts: number,
	characters: { string },
}

export type Result = {
	-- "none" | "mark" | "clear" | "place" | "remove" | "wrong" | "paint" | "undo" | "restart"
	kind: string,
	changed: { Pos }, -- every cell whose mark changed (includes autoCrossed)
	placed: Pos?, -- a piece appeared here
	removed: Pos?, -- a piece disappeared from here
	rejected: Pos?, -- classic: a piece was refused here (wrong cell, costs a heart)
	autoCrossed: { Pos }, -- cells crossed by auto-✕
	heartLost: boolean,
	hearts: number,
	conflicts: { Pos }, -- every piece that currently breaks a rule
	newConflicts: { Pos }, -- pieces that started breaking a rule with this action
	regionFilled: number?, -- first region completed by this action
	regionsFilled: { number }, -- every region completed by this action
	solved: boolean, -- the board is solved (became solved with this action, or already was)
	lost: boolean, -- out of hearts
}

type Change = { r: number, c: number, before: Mark, after: Mark }
type Entry = { changes: { Change } }

type SessionData = {
	puzzle: Puzzle,
	size: number,
	regions: { { number } },
	board: { size: number, regions: { { number } } },
	marks: { { Mark } },
	playStyle: string,
	autoX: boolean,
	maxHearts: number,
	hearts: number,
	elapsed: number,
	solved: boolean,
	lost: boolean,
	_undo: { Entry },
	_stroke: Entry?,
	_strokeQueued: boolean,
}

export type Session = typeof(setmetatable({} :: SessionData, Session))

local DEFAULT_HEARTS = 3

local function blankMarks(n: number): { { Mark } }
	local marks: { { Mark } } = {}
	for r = 1, n do
		marks[r] = table.create(n, ".")
	end
	return marks
end

local function emptyResult(self: Session, kind: string): Result
	return {
		kind = kind,
		changed = {},
		placed = nil,
		removed = nil,
		rejected = nil,
		autoCrossed = {},
		heartLost = false,
		hearts = self.hearts,
		conflicts = {},
		newConflicts = {},
		regionFilled = nil,
		regionsFilled = {},
		solved = self.solved,
		lost = self.lost,
	}
end

function Session.new(puzzle: Puzzle, opts: Options): Session
	local n = puzzle.board.size
	local maxHearts = opts.hearts or DEFAULT_HEARTS
	local self: SessionData = {
		puzzle = puzzle,
		size = n,
		regions = puzzle.board.regions,
		board = puzzle.board,
		marks = blankMarks(n),
		playStyle = if opts.playStyle == "relaxed" then "relaxed" else "classic",
		autoX = opts.autoX == true,
		maxHearts = maxHearts,
		hearts = maxHearts,
		elapsed = 0,
		solved = false,
		lost = false,
		_undo = {},
		_stroke = nil,
		_strokeQueued = false,
	}
	return setmetatable(self, Session)
end

-- Restores a saved board. Marks with the wrong length are ignored (the board starts empty).
function Session.fromSave(puzzle: Puzzle, current: Current, opts: Options): Session
	local self = Session.new(puzzle, opts)
	local n = self.size
	local marks = current.marks
	if type(marks) == "string" and #marks == n * n then
		for r = 1, n do
			for c = 1, n do
				local i = (r - 1) * n + c
				local ch = string.sub(marks, i, i)
				if ch == "x" or ch == "p" then
					self.marks[r][c] = ch
				end
			end
		end
	end
	if type(current.elapsed) == "number" and current.elapsed == current.elapsed then
		self.elapsed = math.max(0, current.elapsed)
	end
	if type(current.hearts) == "number" then
		self.hearts = math.clamp(math.floor(current.hearts), 0, self.maxHearts)
	end
	if self.playStyle == "classic" then
		self.lost = self.hearts <= 0
	else
		self.hearts = self.maxHearts
	end
	self.solved = self:isSolved()
	return self
end

---------------------------------------------------------------------------------------------
-- Queries

function Session.key(self: Session, r: number, c: number): number
	return (r - 1) * self.size + c
end

function Session.get(self: Session, r: number, c: number): Mark
	return self.marks[r][c]
end

function Session.regionOf(self: Session, r: number, c: number): number
	return self.regions[r][c]
end

function Session.inBounds(self: Session, r: number, c: number): boolean
	return r >= 1 and r <= self.size and c >= 1 and c <= self.size
end

-- Every cell of a region, in reading order.
function Session.regionCells(self: Session, region: number): { Pos }
	local out: { Pos } = {}
	for r = 1, self.size do
		for c = 1, self.size do
			if self.regions[r][c] == region then
				table.insert(out, { r, c })
			end
		end
	end
	return out
end

function Session.pieces(self: Session): { Pos }
	local out: { Pos } = {}
	for r = 1, self.size do
		for c = 1, self.size do
			if self.marks[r][c] == "p" then
				table.insert(out, { r, c })
			end
		end
	end
	return out
end

-- True if pieces at a and b break a rule together.
function Session.clash(self: Session, ar: number, ac: number, br: number, bc: number): boolean
	if ar == br and ac == bc then
		return false
	end
	return ar == br
		or ac == bc
		or self.regions[ar][ac] == self.regions[br][bc]
		or (math.abs(ar - br) <= 1 and math.abs(ac - bc) <= 1)
end

-- Set of conflicting piece cells, keyed by session:key(r, c).
function Session.conflicts(self: Session): { [number]: boolean }
	local pieces = self:pieces()
	local bad: { [number]: boolean } = {}
	for i = 1, #pieces do
		local a = pieces[i]
		for j = i + 1, #pieces do
			local b = pieces[j]
			if self:clash(a[1], a[2], b[1], b[2]) then
				bad[self:key(a[1], a[2])] = true
				bad[self:key(b[1], b[2])] = true
			end
		end
	end
	return bad
end

-- The same as conflicts(), as a list of { row, col } in reading order.
function Session.conflictList(self: Session): { Pos }
	local bad = self:conflicts()
	local out: { Pos } = {}
	for r = 1, self.size do
		for c = 1, self.size do
			if bad[self:key(r, c)] then
				table.insert(out, { r, c })
			end
		end
	end
	return out
end

-- True if a piece at (r, c) clashes with any other piece on the board.
function Session.pieceConflicts(self: Session, r: number, c: number): boolean
	for rr = 1, self.size do
		for cc = 1, self.size do
			if self.marks[rr][cc] == "p" and self:clash(r, c, rr, cc) then
				return true
			end
		end
	end
	return false
end

function Session.isSolved(self: Session): boolean
	local pieces = self:pieces()
	return #pieces == self.size and next(self:conflicts()) == nil
end

-- A region is complete when it holds exactly one piece, that piece breaks no rule, and every
-- other cell of the region is crossed.
function Session.completeRegions(self: Session): { [number]: boolean }
	local bad = self:conflicts()
	local pieces: { [number]: number } = {}
	local blocked: { [number]: boolean } = {}
	for r = 1, self.size do
		for c = 1, self.size do
			local g = self.regions[r][c]
			local m = self.marks[r][c]
			if m == "p" then
				pieces[g] = (pieces[g] or 0) + 1
				if bad[self:key(r, c)] then
					blocked[g] = true
				end
			elseif m == "." then
				blocked[g] = true
			end
		end
	end
	local out: { [number]: boolean } = {}
	for g = 1, self.size do
		if pieces[g] == 1 and not blocked[g] then
			out[g] = true
		end
	end
	return out
end

function Session.canUndo(self: Session): boolean
	return #self._undo > 0 and not self.solved and not self.lost
end

---------------------------------------------------------------------------------------------
-- Mutation internals

type Before = { conflicts: { [number]: boolean }, complete: { [number]: boolean } }

local function snapshot(self: Session): Before
	return { conflicts = self:conflicts(), complete = self:completeRegions() }
end

local function write(self: Session, entry: Entry, result: Result, r: number, c: number, mark: Mark)
	local before = self.marks[r][c]
	if before == mark then
		return
	end
	self.marks[r][c] = mark
	table.insert(entry.changes, { r = r, c = c, before = before, after = mark })
	table.insert(result.changed, { r, c })
	if mark == "p" then
		result.placed = { r, c }
	elseif before == "p" then
		result.removed = { r, c }
	end
end

-- Crosses every empty cell that a piece at (r, c) rules out.
local function autoCross(self: Session, entry: Entry, result: Result, r: number, c: number)
	local n = self.size
	local g = self.regions[r][c]
	for rr = 1, n do
		for cc = 1, n do
			if self.marks[rr][cc] == "." then
				local near = math.abs(rr - r) <= 1 and math.abs(cc - c) <= 1
				if rr == r or cc == c or near or self.regions[rr][cc] == g then
					write(self, entry, result, rr, cc, "x")
					table.insert(result.autoCrossed, { rr, cc })
				end
			end
		end
	end
end

-- Puts a piece at (r, c) and applies auto-✕. Auto-✕ is skipped for a piece that breaks a rule:
-- it is a mistake, and crossing cells around it would only spread the mistake.
local function placeAt(self: Session, entry: Entry, result: Result, r: number, c: number)
	write(self, entry, result, r, c, "p")
	if self.autoX and not self:pieceConflicts(r, c) then
		autoCross(self, entry, result, r, c)
	end
end

-- Classic, wrong cell: a heart goes, no piece appears, and the cell is crossed (it can't hold one).
local function rejectAt(self: Session, entry: Entry, result: Result, r: number, c: number)
	write(self, entry, result, r, c, "x")
	result.rejected = { r, c }
	result.heartLost = true
	self.hearts = math.max(0, self.hearts - 1)
	if self.hearts <= 0 then
		self.lost = true
	end
end

local function finish(self: Session, result: Result, before: Before): Result
	local after = self:conflicts()
	for r = 1, self.size do
		for c = 1, self.size do
			local k = self:key(r, c)
			if after[k] then
				table.insert(result.conflicts, { r, c })
				if not before.conflicts[k] then
					table.insert(result.newConflicts, { r, c })
				end
			end
		end
	end
	if result.kind ~= "undo" and #result.changed > 0 then
		local complete = self:completeRegions()
		for g = 1, self.size do
			if complete[g] and not before.complete[g] then
				table.insert(result.regionsFilled, g)
			end
		end
		result.regionFilled = result.regionsFilled[1]
	end
	if not self.lost and self:isSolved() then
		self.solved = true
	end
	result.solved = self.solved
	result.lost = self.lost
	result.hearts = self.hearts
	return result
end

local function commit(self: Session, entry: Entry)
	if #entry.changes > 0 then
		table.insert(self._undo, entry)
	end
end

local function locked(self: Session, r: number, c: number): boolean
	return self.solved or self.lost or not self:inBounds(r, c)
end

local function kindFor(before: Mark, after: Mark): string
	if after == "p" then
		return "place"
	elseif before == "p" then
		return "remove"
	elseif after == "x" then
		return "mark"
	end
	return "clear"
end

---------------------------------------------------------------------------------------------
-- Actions

-- Sets one cell to a mark. Setting "p" counts as placing a piece (hearts, auto-✕); in classic a
-- wrong cell refuses it.
function Session.setMark(self: Session, r: number, c: number, mark: Mark): Result
	if locked(self, r, c) or (mark ~= "." and mark ~= "x" and mark ~= "p") then
		return emptyResult(self, "none")
	end
	local current = self.marks[r][c]
	if current == mark then
		return emptyResult(self, "none")
	end
	local before = snapshot(self)
	local wrong = mark == "p" and self.playStyle == "classic" and self.puzzle.solution[r] ~= c
	local result = emptyResult(self, if wrong then "wrong" else kindFor(current, mark))
	local entry: Entry = { changes = {} }
	if wrong then
		rejectAt(self, entry, result, r, c)
	elseif mark == "p" then
		placeAt(self, entry, result, r, c)
	else
		write(self, entry, result, r, c, mark)
	end
	commit(self, entry)
	return finish(self, result, before)
end

-- Tap: empty -> ✕ -> piece -> empty.
function Session.cycle(self: Session, r: number, c: number): Result
	if locked(self, r, c) then
		return emptyResult(self, "none")
	end
	local m = self.marks[r][c]
	local nextMark = if m == "." then "x" elseif m == "x" then "p" else "."
	return self:setMark(r, c, nextMark)
end

-- Places a piece directly (long-press / right-click). Does nothing on a piece.
function Session.placePiece(self: Session, r: number, c: number): Result
	return self:setMark(r, c, "p")
end

-- Long-press / right-click: places a piece, or removes the piece that is already there.
function Session.togglePiece(self: Session, r: number, c: number): Result
	if locked(self, r, c) then
		return emptyResult(self, "none")
	end
	return self:setMark(r, c, if self.marks[r][c] == "p" then "." else "p")
end

-- Groups the paint() calls of one drag into a single undo step. Call endStroke() when the
-- finger lifts. paint() outside a stroke is its own undo step.
function Session.beginStroke(self: Session)
	self._stroke = { changes = {} }
	self._strokeQueued = false
end

function Session.endStroke(self: Session)
	self._stroke = nil
	self._strokeQueued = false
end

-- Drag painting. mark "x" crosses an empty cell; mark "." erases a ✕. Pieces are never touched
-- and nothing else changes.
function Session.paint(self: Session, r: number, c: number, mark: Mark): Result
	if locked(self, r, c) then
		return emptyResult(self, "none")
	end
	local current = self.marks[r][c]
	local ok = (mark == "x" and current == ".") or (mark == "." and current == "x")
	if not ok then
		return emptyResult(self, "none")
	end
	local before = snapshot(self)
	local result = emptyResult(self, "paint")
	local entry: Entry
	local stroke = self._stroke
	if stroke then
		entry = stroke
	else
		entry = { changes = {} }
	end
	write(self, entry, result, r, c, mark)
	if stroke then
		if not self._strokeQueued then
			table.insert(self._undo, stroke)
			self._strokeQueued = true
		end
	else
		commit(self, entry)
	end
	return finish(self, result, before)
end

-- Reverts the last action (a whole drag, or a placement together with its auto-✕ crosses).
-- Hearts already lost stay lost.
function Session.undo(self: Session): Result
	if self.solved or self.lost or #self._undo == 0 then
		return emptyResult(self, "none")
	end
	local entry = table.remove(self._undo) :: Entry
	if self._stroke == entry then
		self:endStroke()
	end
	local before = snapshot(self)
	local result = emptyResult(self, "undo")
	for i = #entry.changes, 1, -1 do
		local ch = entry.changes[i]
		self.marks[ch.r][ch.c] = ch.before
		table.insert(result.changed, { ch.r, ch.c })
		if ch.before == "p" then
			result.placed = { ch.r, ch.c }
		elseif ch.after == "p" then
			result.removed = { ch.r, ch.c }
		end
	end
	return finish(self, result, before)
end

-- Same puzzle from scratch: no marks, full hearts, timer at 0, empty undo history.
function Session.restart(self: Session): Result
	local result = emptyResult(self, "restart")
	for r = 1, self.size do
		for c = 1, self.size do
			if self.marks[r][c] ~= "." then
				self.marks[r][c] = "."
				table.insert(result.changed, { r, c })
			end
		end
	end
	self.hearts = self.maxHearts
	self.elapsed = 0
	self.solved = false
	self.lost = false
	self._undo = {}
	self:endStroke()
	result.hearts = self.hearts
	result.solved = false
	result.lost = false
	return result
end

-- Adds play time; the clock stops once the board is solved or lost.
function Session.tick(self: Session, dt: number)
	if not self.solved and not self.lost and dt > 0 then
		self.elapsed += dt
	end
end

function Session.marksString(self: Session): string
	local parts = table.create(self.size * self.size, ".")
	for r = 1, self.size do
		for c = 1, self.size do
			parts[(r - 1) * self.size + c] = self.marks[r][c]
		end
	end
	return table.concat(parts)
end

-- Save/Schema.Current for this board. characters[regionId] = character id.
function Session.serialize(self: Session, characters: { string }): Current
	local chars: { string } = {}
	for i = 1, self.size do
		chars[i] = characters[i]
	end
	return {
		seed = self.puzzle.seed,
		size = self.size,
		marks = self:marksString(),
		elapsed = math.floor(self.elapsed),
		hearts = self.hearts,
		characters = chars,
	}
end

return Session
