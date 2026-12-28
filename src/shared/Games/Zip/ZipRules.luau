--!strict
-- Zip rules: the path she is drawing, and what each touch does to it. Pure Luau, no Roblox
-- APIs (PathBoard reports touches, the screen draws whatever this returns).
--
--   press(cell)   finger down. On 1 (or anywhere when the path is empty and it's 1) starts the
--                 path; on a cell of the path cuts it back to there; on a free neighbor of the
--                 end, extends. Starts a stroke (one undo step) either way.
--   step(cell)    the finger moved onto a neighbor of the end: extend. Back onto the cell the
--                 path just came from: retract. Running into any other part of the path blocks
--                 (it never cuts the line). Diagonals, walls and out-of-order numbers never
--                 count.
--   release()     finger up: ends the stroke.
--   undo / clear / hint, serialize / fromSave.
--
-- Rules: start on 1, never revisit a cell, never cross a wall, reach the numbers in order,
-- the path ends on the last number. Solved when every cell is covered.

local ZipGrid = require(script.Parent.ZipGrid)
local ZipGenerator = require(script.Parent.ZipGenerator)

type Puzzle = ZipGenerator.Puzzle

export type Result = {
	kind: string, -- "none" | "start" | "extend" | "retract" | "cut" | "grab" | "needStart"
	--               | "order" | "wall" | "self" | "ended" | "undo" | "clear"
	changed: boolean,
	active: boolean, -- press only: the finger now drags the end of the path
	reached: number?, -- checkpoint number just reached
	cell: number?, -- the cell the result is about (the blocked number, the new end, ...)
	endEarly: boolean, -- reached the last number with cells still empty
	solved: boolean,
}

export type Hint = {
	kind: string, -- "start" (begin on 1), "next" (go here next), "backup" (cut back to here)
	cell: number,
}

local ZipRules = {}
ZipRules.__index = ZipRules

ZipRules.MAX_UNDO = 200
ZipRules.HINT_BUDGET = 6000

type Data = {
	puzzle: Puzzle,
	n: number,
	total: number,
	last: number, -- the last checkpoint number
	path: { number },
	pos: { [number]: number }, -- cell -> index in path
	reached: number, -- highest checkpoint on the path (0 when empty)
	history: { { number } },
	strokeStart: { number }?,
	solved: boolean,
}

export type State = typeof(setmetatable({} :: Data, ZipRules))

local function result(kind: string, changed: boolean): Result
	return {
		kind = kind,
		changed = changed,
		active = false,
		reached = nil,
		cell = nil,
		endEarly = false,
		solved = false,
	}
end

function ZipRules.new(puzzle: Puzzle): State
	local self: Data = {
		puzzle = puzzle,
		n = puzzle.size,
		total = puzzle.size * puzzle.size,
		last = #puzzle.checkpoints,
		path = {},
		pos = {},
		reached = 0,
		history = {},
		strokeStart = nil,
		solved = false,
	}
	return setmetatable(self, ZipRules)
end

---------------------------------------------------------------------------------------------
-- State helpers

function ZipRules.head(self: State): number?
	return self.path[#self.path]
end

function ZipRules.covered(self: State): number
	return #self.path
end

function ZipRules._setPath(self: State, cells: { number })
	self.path = cells
	table.clear(self.pos)
	local reached = 0
	for i, cell in cells do
		self.pos[cell] = i
		local k = self.puzzle.numbers[cell]
		if k and k > reached then
			reached = k
		end
	end
	self.reached = reached
	self.solved = #cells == self.total and reached == self.last
end

function ZipRules._truncate(self: State, keep: number)
	local path = self.path
	for i = #path, keep + 1, -1 do
		self.pos[path[i]] = nil
		path[i] = nil
	end
	local reached = 0
	for _, cell in path do
		local k = self.puzzle.numbers[cell]
		if k and k > reached then
			reached = k
		end
	end
	self.reached = reached
	self.solved = false
end

-- Would a forward move from `from` into `to` be allowed (assuming `from` were the end)?
-- PathBoard asks this to fill diagonal gaps in fast drags.
function ZipRules.canEnter(self: State, from: number, to: number): boolean
	if not ZipGrid.isCell(self.n, from) or not ZipGrid.isCell(self.n, to) then
		return false
	end
	if self.pos[to] or not ZipGrid.adjacent(self.n, from, to) then
		return false
	end
	if self.puzzle.wallSet[ZipGrid.edgeKey(from, to)] then
		return false
	end
	if self.puzzle.numbers[from] == self.last then
		return false
	end
	local k = self.puzzle.numbers[to]
	if k and k ~= self.reached + 1 then
		return false
	end
	return true
end

---------------------------------------------------------------------------------------------
-- Moves

function ZipRules.step(self: State, cell: number): Result
	if self.solved or not ZipGrid.isCell(self.n, cell) then
		return result("none", false)
	end
	local head = self:head()
	if not head or cell == head then
		return result("none", false)
	end
	-- Backing up. Two cells back is a corner cut while backing up (it's never next to the end,
	-- so it can't be the end running into the line).
	local at = self.pos[cell]
	if at and at >= #self.path - 2 then
		self:_truncate(at)
		local r = result("retract", true)
		r.cell = cell
		return r
	end
	if not ZipGrid.adjacent(self.n, head, cell) then
		return result("none", false)
	end
	if at then
		local r = result("self", false)
		r.cell = cell
		return r
	end
	if self.puzzle.wallSet[ZipGrid.edgeKey(head, cell)] then
		local r = result("wall", false)
		r.cell = cell
		return r
	end
	if self.reached == self.last then
		local r = result("ended", false)
		r.cell = head
		return r
	end
	local k = self.puzzle.numbers[cell]
	if k and k ~= self.reached + 1 then
		local r = result("order", false)
		r.cell = cell
		return r
	end
	table.insert(self.path, cell)
	self.pos[cell] = #self.path
	local r = result("extend", true)
	r.cell = cell
	if k then
		self.reached = k
		r.reached = k
	end
	if #self.path == self.total and self.reached == self.last then
		self.solved = true
		r.solved = true
	elseif k == self.last then
		r.endEarly = true
	end
	return r
end

function ZipRules.press(self: State, cell: number): Result
	if self.solved or not ZipGrid.isCell(self.n, cell) then
		return result("none", false)
	end
	self:beginStroke()
	if #self.path == 0 then
		if self.puzzle.numbers[cell] == 1 then
			self:_setPath({ cell })
			local r = result("start", true)
			r.active = true
			r.cell = cell
			r.reached = 1
			return r
		end
		local r = result("needStart", false)
		r.cell = self.puzzle.checkpoints[1]
		return r
	end
	local at = self.pos[cell]
	if at then
		if at == #self.path then
			local r = result("grab", false)
			r.active = true
			r.cell = cell
			return r
		end
		self:_truncate(at)
		local r = result("cut", true)
		r.active = true
		r.cell = cell
		return r
	end
	local head = self:head() :: number
	if ZipGrid.adjacent(self.n, head, cell) then
		local r = self:step(cell)
		r.active = r.changed and not r.solved
		return r
	end
	return result("none", false)
end

---------------------------------------------------------------------------------------------
-- Strokes, undo, clear

function ZipRules.beginStroke(self: State)
	if not self.strokeStart then
		self.strokeStart = table.clone(self.path)
	end
end

local function samePath(a: { number }, b: { number }): boolean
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

-- Ends the stroke; pushes one undo step if the path changed. Returns whether it did.
function ZipRules.release(self: State): boolean
	local start = self.strokeStart
	self.strokeStart = nil
	if start and not samePath(start, self.path) then
		table.insert(self.history, start)
		if #self.history > ZipRules.MAX_UNDO then
			table.remove(self.history, 1)
		end
		return true
	end
	return false
end

function ZipRules.canUndo(self: State): boolean
	return #self.history > 0 and not self.solved
end

function ZipRules.undo(self: State): Result
	self:release()
	if self.solved then
		return result("none", false)
	end
	local prev = table.remove(self.history)
	if not prev then
		return result("none", false)
	end
	self:_setPath(prev)
	return result("undo", true)
end

function ZipRules.clear(self: State): Result
	self:release()
	if self.solved or #self.path == 0 then
		return result("none", false)
	end
	table.insert(self.history, table.clone(self.path))
	self:_setPath({})
	return result("clear", true)
end

---------------------------------------------------------------------------------------------
-- Hint

-- What to do next. If her path can still be finished, the next cell of a finish (preferring
-- the stored solution); if it can't, the furthest cell of her path she can back up to and
-- still finish. Falls back to comparing with the stored solution when the search gives up.
function ZipRules.hint(self: State): Hint?
	if self.solved then
		return nil
	end
	local puzzle = self.puzzle
	local solution = puzzle.solution
	local path = self.path
	if #path == 0 then
		return { kind = "start", cell = puzzle.checkpoints[1] }
	end
	local common = 0
	for i = 1, #path do
		if path[i] ~= solution[i] then
			break
		end
		common = i
	end
	if common == #path then
		return { kind = "next", cell = solution[#path + 1] }
	end
	local budget = ZipRules.HINT_BUDGET
	-- (status, the cell after `prefix` in a finish when status == "found")
	local function search(prefix: { number }, nodes: number): (string, number?)
		local r = ZipGenerator.search(self.n, puzzle.checkpoints, puzzle.numbers, puzzle.wallSet, {
			prefix = prefix,
			prefer = solution,
			budget = nodes,
		})
		budget -= r.nodes
		local p = r.path
		if r.status == "found" and p and #p > #prefix then
			return "found", p[#prefix + 1]
		end
		return r.status, nil
	end

	local status, nextCell = search(path, budget)
	if nextCell then
		return { kind = "next", cell = nextCell }
	end
	if status == "none" then
		-- Can't be finished from here: find the furthest point that can.
		for keep = #path - 1, common + 1, -1 do
			if budget <= 0 then
				break
			end
			local _, cell = search(table.move(path, 1, keep, 1, {}), math.min(budget, 1500))
			if cell then
				return { kind = "backup", cell = path[keep] }
			end
		end
	end
	return { kind = "backup", cell = path[math.max(common, 1)] }
end

---------------------------------------------------------------------------------------------
-- Saving and checking

function ZipRules.serialize(self: State): string
	return ZipGrid.encode(self.path)
end

-- Restores a saved path, keeping only its valid start (a hand-edited or stale save can't
-- break the rules).
function ZipRules.fromSave(puzzle: Puzzle, saved: any): State
	local state = ZipRules.new(puzzle)
	local cells = ZipGrid.decode(saved, puzzle.size)
	if not cells or #cells == 0 or puzzle.numbers[cells[1]] ~= 1 then
		return state
	end
	state:_setPath({ cells[1] })
	for i = 2, #cells do
		local r = state:step(cells[i])
		if r.kind ~= "extend" then
			break
		end
	end
	state.history = {}
	state.strokeStart = nil
	return state
end

-- Checks a whole path against the rules. Returns (ok, reason).
function ZipRules.validate(puzzle: Puzzle, path: { number }): (boolean, string?)
	local n = puzzle.size
	local total = n * n
	if type(path) ~= "table" or #path ~= total then
		return false, "length"
	end
	if not ZipGrid.isSimplePath(n, path) then
		return false, "not a simple path"
	end
	local reached = 0
	for i, cell in path do
		if i > 1 and puzzle.wallSet[ZipGrid.edgeKey(path[i - 1], cell)] then
			return false, "crosses a wall"
		end
		local k = puzzle.numbers[cell]
		if k then
			if k ~= reached + 1 then
				return false, "numbers out of order"
			end
			reached = k
		end
	end
	if puzzle.numbers[path[1]] ~= 1 then
		return false, "doesn't start on 1"
	end
	if reached ~= #puzzle.checkpoints or puzzle.numbers[path[total]] ~= reached then
		return false, "doesn't end on the last number"
	end
	return true, nil
end

return ZipRules
