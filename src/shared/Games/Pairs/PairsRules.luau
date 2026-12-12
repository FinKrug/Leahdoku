--!strict
-- Connect the pairs rules: one line per pair, what each touch does to them. Pure Luau, no
-- Roblox APIs (PathBoard reports touches, the screen draws whatever this returns).
--
--   press(cell)  finger down. On a sticker: starts that pair's line fresh from it (a tap alone
--                clears the line). On a cell of a line: cuts that line back to there and keeps
--                drawing it. Starts a stroke (one undo step).
--   step(cell)   the finger moved onto a neighbor of the line's end: extend. Onto a cell of
--                the same line: retract to it. Onto another line: cuts that line (it comes
--                back if she backs off again during the same stroke, like Flow). Onto the
--                matching sticker: the pair is connected. Other stickers block.
--   release()    finger up: ends the stroke.
--   undo / clear / hint, serialize / fromSave, validate.
--
-- Solved when every pair is connected and every cell is covered by a line.

local ZipGrid = require(script.Parent.Parent.Zip.ZipGrid)
local PairsGenerator = require(script.Parent.PairsGenerator)

type Puzzle = PairsGenerator.Puzzle

export type Result = {
	kind: string, -- "none" | "start" | "resume" | "extend" | "retract" | "complete" | "blocked"
	--               | "undo" | "clear" | "hint"
	changed: boolean,
	active: boolean, -- press only: the finger now drags this pair's line
	pair: number?, -- the pair the result is about
	cell: number?,
	completed: number?, -- the pair this move connected
	cut: { number }, -- other pairs whose lines this move cut
	restored: { number }, -- other pairs whose lines this move gave back
	solved: boolean,
}

local PairsRules = {}
PairsRules.__index = PairsRules

PairsRules.MAX_UNDO = 200

type Data = {
	puzzle: Puzzle,
	n: number,
	total: number,
	lines: { { number } }, -- lines[k]: cells from one of pair k's stickers
	owner: { [number]: number }, -- cell -> pair whose line covers it
	active: number?, -- pair being drawn
	strokeStart: { { number } }?, -- every line when the stroke began (undo + cut/restore)
	history: { { { number } } },
	solved: boolean,
}

export type State = typeof(setmetatable({} :: Data, PairsRules))

local function result(kind: string, changed: boolean): Result
	return {
		kind = kind,
		changed = changed,
		active = false,
		pair = nil,
		cell = nil,
		completed = nil,
		cut = {},
		restored = {},
		solved = false,
	}
end

local function copyLines(lines: { { number } }): { { number } }
	local out: { { number } } = {}
	for k, line in lines do
		out[k] = table.clone(line)
	end
	return out
end

local function sameLine(a: { number }, b: { number }): boolean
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

function PairsRules.new(puzzle: Puzzle): State
	local lines: { { number } } = {}
	for k = 1, #puzzle.pairs do
		lines[k] = {}
	end
	local self: Data = {
		puzzle = puzzle,
		n = puzzle.size,
		total = puzzle.size * puzzle.size,
		lines = lines,
		owner = {},
		active = nil,
		strokeStart = nil,
		history = {},
		solved = false,
	}
	return setmetatable(self, PairsRules)
end

---------------------------------------------------------------------------------------------
-- Queries

function PairsRules.pairCount(self: State): number
	return #self.puzzle.pairs
end

-- True when pair k's line runs from one of its stickers to the other.
function PairsRules.isComplete(self: State, k: number): boolean
	local line = self.lines[k]
	local pair = self.puzzle.pairs[k]
	if not line or not pair or #line < 2 then
		return false
	end
	local a, b = line[1], line[#line]
	return (a == pair[1] and b == pair[2]) or (a == pair[2] and b == pair[1])
end

function PairsRules.connectedCount(self: State): number
	local count = 0
	for k = 1, #self.lines do
		if self:isComplete(k) then
			count += 1
		end
	end
	return count
end

-- Cells covered by a line (lines of one cell, a sticker just touched, don't count).
function PairsRules.coveredCount(self: State): number
	local count = 0
	for _, line in self.lines do
		if #line >= 2 then
			count += #line
		end
	end
	return count
end

-- The "pipes" percentage shown while playing (100 only when every cell is covered).
function PairsRules.pipesPercent(self: State): number
	local covered = self:coveredCount()
	if covered >= self.total then
		return 100
	end
	return math.min(99, math.floor(covered * 100 / self.total))
end

function PairsRules.head(self: State): number?
	local k = self.active
	if not k then
		return nil
	end
	local line = self.lines[k]
	return line[#line]
end

function PairsRules._rebuildOwner(self: State)
	table.clear(self.owner)
	for k, line in self.lines do
		for _, cell in line do
			self.owner[cell] = k
		end
	end
	local solved = true
	for k = 1, #self.lines do
		if not self:isComplete(k) then
			solved = false
			break
		end
	end
	self.solved = solved and self:coveredCount() == self.total
end

-- During a stroke, every other line is its stroke-start self cut short just before the first
-- cell the active line now covers. That makes cuts heal when she backs off again.
function PairsRules._settleOthers(self: State, r: Result)
	local k = self.active
	local base = self.strokeStart
	if not k or not base then
		self:_rebuildOwner()
		return
	end
	local mine: { [number]: boolean } = {}
	for _, cell in self.lines[k] do
		mine[cell] = true
	end
	for j, line in self.lines do
		if j ~= k then
			local from: { number } = base[j] or {}
			local keep = #from
			for i, cell in from do
				if mine[cell] then
					keep = i - 1
					break
				end
			end
			local before = #line
			if keep ~= before or not sameLine(line, table.move(from, 1, keep, 1, {})) then
				self.lines[j] = table.move(from, 1, keep, 1, {})
				if keep < before then
					table.insert(r.cut, j)
				else
					table.insert(r.restored, j)
				end
			end
		end
	end
	self:_rebuildOwner()
end

-- Would a forward move from `from` into `to` be allowed for the active line?
function PairsRules.canEnter(self: State, from: number, to: number): boolean
	local k = self.active
	if not k or not ZipGrid.isCell(self.n, from) or not ZipGrid.isCell(self.n, to) then
		return false
	end
	if not ZipGrid.adjacent(self.n, from, to) then
		return false
	end
	local line = self.lines[k]
	if table.find(line, to) then
		return false
	end
	if self:isComplete(k) and from == line[#line] then
		return false
	end
	local ep = self.puzzle.endpointOf[to]
	return ep == nil or ep == k
end

---------------------------------------------------------------------------------------------
-- Moves

function PairsRules.beginStroke(self: State)
	if not self.strokeStart then
		self.strokeStart = copyLines(self.lines)
	end
end

function PairsRules.press(self: State, cell: number): Result
	if self.solved or not ZipGrid.isCell(self.n, cell) then
		return result("none", false)
	end
	self:beginStroke()
	local ep = self.puzzle.endpointOf[cell]
	if ep then
		local before = self.lines[ep]
		self.lines[ep] = { cell }
		self.active = ep
		local r = result("start", not sameLine(before, self.lines[ep]))
		r.active = true
		r.pair = ep
		r.cell = cell
		self:_settleOthers(r)
		return r
	end
	local k = self.owner[cell]
	if k then
		local line = self.lines[k]
		local at = table.find(line, cell) :: number
		local changed = at < #line
		self.lines[k] = table.move(line, 1, at, 1, {})
		self.active = k
		local r = result("resume", changed)
		r.active = true
		r.pair = k
		r.cell = cell
		self:_settleOthers(r)
		return r
	end
	return result("none", false)
end

function PairsRules.step(self: State, cell: number): Result
	local k = self.active
	if self.solved or not k or not ZipGrid.isCell(self.n, cell) then
		return result("none", false)
	end
	local line = self.lines[k]
	local head = line[#line]
	if not head or cell == head then
		return result("none", false)
	end
	local at = table.find(line, cell)
	if at then
		self.lines[k] = table.move(line, 1, at, 1, {})
		local r = result("retract", true)
		r.pair = k
		r.cell = cell
		self:_settleOthers(r)
		return r
	end
	if not ZipGrid.adjacent(self.n, head, cell) then
		return result("none", false)
	end
	if self:isComplete(k) then
		return result("none", false) -- connected: only backing up moves it
	end
	local ep = self.puzzle.endpointOf[cell]
	if ep and ep ~= k then
		local r = result("blocked", false)
		r.pair = ep
		r.cell = cell
		return r
	end
	table.insert(line, cell)
	local r = result(if ep == k then "complete" else "extend", true)
	r.pair = k
	r.cell = cell
	if ep == k then
		r.completed = k
	end
	self:_settleOthers(r)
	r.solved = self.solved
	return r
end

-- Ends the stroke; pushes one undo step if any line changed. Returns whether it did.
function PairsRules.release(self: State): boolean
	local start = self.strokeStart
	self.strokeStart = nil
	self.active = nil
	if not start then
		return false
	end
	for k, line in self.lines do
		if not sameLine(line, start[k] or {}) then
			table.insert(self.history, start)
			if #self.history > PairsRules.MAX_UNDO then
				table.remove(self.history, 1)
			end
			return true
		end
	end
	return false
end

function PairsRules.canUndo(self: State): boolean
	return #self.history > 0 and not self.solved
end

function PairsRules.undo(self: State): Result
	self:release()
	if self.solved then
		return result("none", false)
	end
	local prev = table.remove(self.history)
	if not prev then
		return result("none", false)
	end
	self.lines = prev
	self:_rebuildOwner()
	return result("undo", true)
end

function PairsRules.clear(self: State): Result
	self:release()
	if self.solved or next(self.owner) == nil then
		return result("none", false)
	end
	table.insert(self.history, copyLines(self.lines))
	for k = 1, #self.lines do
		self.lines[k] = {}
	end
	self:_rebuildOwner()
	return result("clear", true)
end

---------------------------------------------------------------------------------------------
-- Hint

-- Draws one pair from the stored solution, cutting any lines in its way. Picks the first pair
-- that isn't connected yet; if all are (but cells are empty), the first one that differs from
-- the stored solution. Returns a Result with kind "hint" (pair = the one drawn), or nil.
function PairsRules.hint(self: State): Result?
	self:release()
	if self.solved then
		return nil
	end
	local solution = self.puzzle.solution
	local pick: number? = nil
	for k = 1, #self.lines do
		if not self:isComplete(k) then
			pick = k
			break
		end
	end
	if not pick then
		for k = 1, #self.lines do
			local line = self.lines[k]
			local back: { number } = {}
			for i = #solution[k], 1, -1 do
				table.insert(back, solution[k][i])
			end
			if not sameLine(line, solution[k]) and not sameLine(line, back) then
				pick = k
				break
			end
		end
	end
	if not pick then
		return nil
	end
	table.insert(self.history, copyLines(self.lines))
	local path = solution[pick]
	local taken: { [number]: boolean } = {}
	for _, cell in path do
		taken[cell] = true
	end
	local r = result("hint", true)
	r.pair = pick
	r.completed = pick
	for j, line in self.lines do
		if j ~= pick then
			for i, cell in line do
				if taken[cell] then
					self.lines[j] = table.move(line, 1, i - 1, 1, {})
					table.insert(r.cut, j)
					break
				end
			end
		end
	end
	self.lines[pick] = table.clone(path)
	self:_rebuildOwner()
	r.solved = self.solved
	return r
end

---------------------------------------------------------------------------------------------
-- Saving and checking

function PairsRules.serialize(self: State): { string }
	local out: { string } = {}
	for k, line in self.lines do
		out[k] = ZipGrid.encode(line)
	end
	return out
end

-- Restores saved lines, keeping only what follows the rules: each line starts on one of its
-- stickers, steps between neighbors, avoids other stickers and earlier lines, and stops once
-- it reaches its twin.
function PairsRules.fromSave(puzzle: Puzzle, saved: any): State
	local state = PairsRules.new(puzzle)
	if type(saved) ~= "table" then
		return state
	end
	local n = puzzle.size
	local used: { [number]: boolean } = {}
	for k, pair in puzzle.pairs do
		local cells = ZipGrid.decode(saved[k], n)
		local line: { number } = {}
		if cells and #cells > 0 and (cells[1] == pair[1] or cells[1] == pair[2]) then
			local goal = if cells[1] == pair[1] then pair[2] else pair[1]
			for i, cell in cells do
				if used[cell] then
					break
				end
				if i > 1 then
					if not ZipGrid.adjacent(n, line[#line], cell) then
						break
					end
					local ep = puzzle.endpointOf[cell]
					if ep and ep ~= k then
						break
					end
				end
				table.insert(line, cell)
				if i > 1 and cell == goal then
					break
				end
			end
		end
		for _, cell in line do
			used[cell] = true
		end
		state.lines[k] = line
	end
	state:_rebuildOwner()
	return state
end

-- Checks a full set of lines against the rules. Returns (ok, reason).
function PairsRules.validate(puzzle: Puzzle, lines: { { number } }): (boolean, string?)
	local n = puzzle.size
	if type(lines) ~= "table" or #lines ~= #puzzle.pairs then
		return false, "wrong number of lines"
	end
	local used: { [number]: boolean } = {}
	local count = 0
	for k, line in lines do
		local pair = puzzle.pairs[k]
		if #line < 2 or not ZipGrid.isSimplePath(n, line) then
			return false, `line {k} is not a simple path`
		end
		local a, b = line[1], line[#line]
		if not ((a == pair[1] and b == pair[2]) or (a == pair[2] and b == pair[1])) then
			return false, `line {k} doesn't link its pair`
		end
		for i, cell in line do
			if used[cell] then
				return false, "lines cross"
			end
			used[cell] = true
			count += 1
			local ep = puzzle.endpointOf[cell]
			if ep and (ep ~= k or (i > 1 and i < #line)) then
				return false, `line {k} runs through a sticker`
			end
		end
	end
	if count ~= n * n then
		return false, "cells left empty"
	end
	return true, nil
end

return PairsRules
