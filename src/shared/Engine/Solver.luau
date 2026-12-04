--!strict
-- Solvers. Pure Luau, no Roblox APIs.
--
-- findSolutions / countSolutions: exhaustive search, used by the generator to make sure
-- a puzzle has exactly one answer.
--
-- solveByLogic / step: solves the way a person would, one deduction at a time, and never
-- guesses. The generator throws away any puzzle this can't finish, so Leah never has to
-- guess. The same step function will power the hint button.
--
-- Technique levels (used for difficulty):
--   1 single     a row, column or region has only one open cell left
--   2 confine    a region trapped in one row/column clears the rest of that line
--                (or a line trapped in one region clears the rest of that region)
--   3 confine2/3 the same idea with 2 or 3 regions and lines at once
--   4 lookahead  a cell is ruled out because a piece there would leave some row,
--                column or region with nowhere to go

local Board = require(script.Parent.Board)

local Solver = {}

local function bit(i: number): number
	return bit32.lshift(1, i - 1)
end

-- Returns up to `limit` solutions. Each solution is a list where solution[row] = column.
function Solver.findSolutions(board: Board.Board, limit: number): { { number } }
	local n = board.size
	local regions = board.regions

	-- Search region by region, smallest region first: far fewer dead ends than row by row.
	local cells: { { { number } } } = {}
	for g = 1, n do
		cells[g] = {}
	end
	for r = 1, n do
		for c = 1, n do
			table.insert(cells[regions[r][c]], { r, c })
		end
	end
	local order: { number } = {}
	for g = 1, n do
		order[g] = g
	end
	table.sort(order, function(a, b)
		return #cells[a] < #cells[b]
	end)

	local pos = table.create(n, 0) -- pos[row] = column, 0 = empty
	local solutions: { { number } } = {}

	local function search(i: number, usedRows: number, usedCols: number)
		if #solutions >= limit then
			return
		end
		if i > n then
			table.insert(solutions, table.clone(pos))
			return
		end
		for _, cell in cells[order[i]] do
			local r, c = cell[1], cell[2]
			if bit32.btest(usedRows, bit(r)) or bit32.btest(usedCols, bit(c)) then
				continue
			end
			local above = if r > 1 then pos[r - 1] else 0
			if above ~= 0 and math.abs(above - c) <= 1 then
				continue
			end
			local below = if r < n then pos[r + 1] else 0
			if below ~= 0 and math.abs(below - c) <= 1 then
				continue
			end
			pos[r] = c
			search(i + 1, bit32.bor(usedRows, bit(r)), bit32.bor(usedCols, bit(c)))
			pos[r] = 0
			if #solutions >= limit then
				return
			end
		end
	end

	search(1, 0, 0)
	return solutions
end

function Solver.countSolutions(board: Board.Board, limit: number): number
	return #Solver.findSolutions(board, limit)
end

----------------------------------------------------------------------------------------
-- Logic solver
----------------------------------------------------------------------------------------

export type State = {
	n: number,
	regions: { { number } },
	cand: { { boolean } }, -- cand[r][c]: could a piece still go here?
	placed: { number }, -- placed[r] = column, 0 = row not solved yet
	placedCount: number,
	colDone: { boolean },
	regionDone: { boolean },
}

export type LogicResult = {
	hardest: number,
	steps: number,
	solution: { number },
}

function Solver.newState(board: Board.Board): State
	local n = board.size
	local cand = {}
	for r = 1, n do
		cand[r] = table.create(n, true)
	end
	return {
		n = n,
		regions = board.regions,
		cand = cand,
		placed = table.create(n, 0),
		placedCount = 0,
		colDone = table.create(n, false),
		regionDone = table.create(n, false),
	}
end

-- Would a piece at (r, c) rule out (rr, cc)?
local function blocks(s: State, r: number, c: number, rr: number, cc: number): boolean
	return rr == r
		or cc == c
		or s.regions[rr][cc] == s.regions[r][c]
		or (math.abs(rr - r) <= 1 and math.abs(cc - c) <= 1)
end

function Solver.place(s: State, r: number, c: number)
	s.placed[r] = c
	s.placedCount += 1
	s.colDone[c] = true
	s.regionDone[s.regions[r][c]] = true
	for rr = 1, s.n do
		for cc = 1, s.n do
			if (rr ~= r or cc ~= c) and s.cand[rr][cc] and blocks(s, r, c, rr, cc) then
				s.cand[rr][cc] = false
			end
		end
	end
end

-- Candidate cells of every unfinished row, column and region, plus the per-region lists.
local function openGroups(s: State): ({ { { number } } }, { { { number } } })
	local n = s.n
	local groups: { { { number } } } = {}
	for r = 1, n do
		if s.placed[r] == 0 then
			local g = {}
			for c = 1, n do
				if s.cand[r][c] then
					table.insert(g, { r, c })
				end
			end
			table.insert(groups, g)
		end
	end
	for c = 1, n do
		if not s.colDone[c] then
			local g = {}
			for r = 1, n do
				if s.cand[r][c] then
					table.insert(g, { r, c })
				end
			end
			table.insert(groups, g)
		end
	end
	local byRegion: { { { number } } } = {}
	for g = 1, n do
		byRegion[g] = {}
	end
	for r = 1, n do
		if s.placed[r] == 0 then
			for c = 1, n do
				if s.cand[r][c] then
					table.insert(byRegion[s.regions[r][c]], { r, c })
				end
			end
		end
	end
	for g = 1, n do
		if not s.regionDone[g] then
			table.insert(groups, byRegion[g])
		end
	end
	return groups, byRegion
end

-- Calls fn with every k-sized pick from list; stops early when fn returns true.
local function combos(list: { number }, k: number, fn: ({ number }) -> boolean): boolean
	local pick: { number } = {}
	local function go(start: number, depth: number): boolean
		if depth > k then
			return fn(pick)
		end
		for i = start, #list do
			pick[depth] = list[i]
			if go(i + 1, depth + 1) then
				return true
			end
		end
		return false
	end
	return go(1, 1)
end

local function lineOf(axis: number, r: number, c: number): number
	return if axis == 1 then r else c
end

-- k regions confined to k lines, or k lines confined to k regions.
local function eliminateConfined(s: State, byRegion: { { { number } } }, k: number): boolean
	local n = s.n
	local live: { number } = {}
	for g = 1, n do
		if not s.regionDone[g] and #byRegion[g] > 0 then
			table.insert(live, g)
		end
	end

	for axis = 1, 2 do -- 1 = rows, 2 = columns
		local found = combos(live, k, function(pick)
			local lines: { [number]: boolean } = {}
			local inPick: { [number]: boolean } = {}
			local count = 0
			for i = 1, k do
				inPick[pick[i]] = true
				for _, p in byRegion[pick[i]] do
					local l = p[axis]
					if not lines[l] then
						lines[l] = true
						count += 1
					end
				end
			end
			if count ~= k then
				return false
			end
			local changed = false
			for r = 1, n do
				for c = 1, n do
					if s.cand[r][c] and lines[lineOf(axis, r, c)] and not inPick[s.regions[r][c]] then
						s.cand[r][c] = false
						changed = true
					end
				end
			end
			return changed
		end)
		if found then
			return true
		end

		local openLines: { number } = {}
		for l = 1, n do
			local done = if axis == 1 then s.placed[l] ~= 0 else s.colDone[l]
			if not done then
				table.insert(openLines, l)
			end
		end
		found = combos(openLines, k, function(pick)
			local inPick: { [number]: boolean } = {}
			for i = 1, k do
				inPick[pick[i]] = true
			end
			local regs: { [number]: boolean } = {}
			local count, any = 0, false
			for r = 1, n do
				for c = 1, n do
					if s.cand[r][c] and inPick[lineOf(axis, r, c)] then
						any = true
						local g = s.regions[r][c]
						if not regs[g] then
							regs[g] = true
							count += 1
						end
					end
				end
			end
			if not any or count ~= k then
				return false
			end
			local changed = false
			for r = 1, n do
				for c = 1, n do
					if s.cand[r][c] and regs[s.regions[r][c]] and not inPick[lineOf(axis, r, c)] then
						s.cand[r][c] = false
						changed = true
					end
				end
			end
			return changed
		end)
		if found then
			return true
		end
	end
	return false
end

-- Makes one deduction. Returns its name and level, or nil when stuck (or contradiction).
function Solver.step(s: State): (string?, number)
	local groups, byRegion = openGroups(s)

	for _, g in groups do
		if #g == 0 then
			return nil, 0
		end
	end
	for _, g in groups do
		if #g == 1 then
			Solver.place(s, g[1][1], g[1][2])
			return "single", 1
		end
	end

	for k = 1, 3 do
		if eliminateConfined(s, byRegion, k) then
			if k == 1 then
				return "confine", 2
			end
			return "confine" .. k, 3
		end
	end

	for r = 1, s.n do
		if s.placed[r] == 0 then
			for c = 1, s.n do
				if s.cand[r][c] then
					for _, g in groups do
						local wiped, contains = true, false
						for _, p in g do
							if p[1] == r and p[2] == c then
								contains = true
								break
							end
							if not blocks(s, r, c, p[1], p[2]) then
								wiped = false
								break
							end
						end
						if wiped and not contains then
							s.cand[r][c] = false
							return "lookahead", 4
						end
					end
				end
			end
		end
	end

	return nil, 0
end

-- Solves without guessing. Returns nil if a person would get stuck.
function Solver.solveByLogic(board: Board.Board): LogicResult?
	local s = Solver.newState(board)
	local hardest, steps = 0, 0
	while s.placedCount < s.n do
		local name, level = Solver.step(s)
		if not name then
			return nil
		end
		hardest = math.max(hardest, level)
		steps += 1
	end
	return { hardest = hardest, steps = steps, solution = table.clone(s.placed) }
end

return Solver
