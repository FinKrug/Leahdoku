--!strict
-- Zip puzzles: one path through every cell of an N×N grid that visits the numbered cells
-- 1, 2, 3, ... in order. Pure Luau, no Roblox APIs; the same (seed, size, difficulty) always
-- builds the same puzzle.
--
-- How a puzzle is made:
--   1. A random Hamiltonian path (ZipPath: Warnsdorff backtracking, then backbite shuffles).
--      This is the stored solution.
--   2. Checkpoints along it: 1 on the first cell, the last number on the last cell, and a few
--      spread out in between (fewer = harder).
--   3. Tightening: a small solver looks for a different solution. When it finds one, a
--      checkpoint (or on Hard, a wall between two cells the stored path never crosses) is
--      added that rules it out, and it looks again. This stops when the puzzle is unique or the
--      search budget runs out, so every puzzle builds fast and most have exactly one answer.
--      Any path that follows the rules is accepted anyway; uniqueness just makes them nicer.
--
-- Sizes by difficulty: Easy 5–6, Medium 6–7, Hard 7–8 (`sizeFor` picks one from a seed).

local ZipGrid = require(script.Parent.ZipGrid)
local ZipPath = require(script.Parent.ZipPath)
local ZipRng = require(script.Parent.ZipRng)

type ZipRng = ZipRng.ZipRng

export type Puzzle = {
	seed: number,
	size: number,
	difficulty: string,
	solution: { number }, -- every cell, in order
	numbers: { [number]: number }, -- cell -> checkpoint number
	checkpoints: { number }, -- checkpoint number -> cell
	walls: { { number } }, -- { a, b } pairs of neighboring cells, a < b
	wallSet: { [number]: boolean }, -- ZipGrid.edgeKey(a, b) -> true
	unique: boolean, -- the solver proved the stored solution is the only one
	practice: boolean?,
}

local ZipGenerator = {}

ZipGenerator.MIN_SIZE = 4
ZipGenerator.MAX_SIZE = 8
ZipGenerator.SIZES = {
	easy = { 5, 6 },
	medium = { 6, 7 },
	hard = { 7, 8 },
}
-- Share of the cells that start out numbered (both ends included).
ZipGenerator.CHECKPOINT_SHARE = { easy = 0.24, medium = 0.16, hard = 0.13 }
ZipGenerator.MAX_CHECKPOINT_SHARE = 0.4
-- Solver nodes per puzzle, over all tightening rounds (nodes cost more on bigger boards).
ZipGenerator.SEARCH_BUDGET = 9000
ZipGenerator.SEARCH_BUDGET_8 = 6000
ZipGenerator.MAX_ROUNDS = 24

local SALT_PATH = 0x7A697031
local SALT_SIZE = 0x7A697032

local function cleanDifficulty(d: any): string
	if d == "easy" or d == "medium" or d == "hard" then
		return d
	end
	return "medium"
end
ZipGenerator.cleanDifficulty = cleanDifficulty

-- The board size for a seed and difficulty (so a daily seed also decides its size).
function ZipGenerator.sizeFor(seed: number, difficulty: string?): number
	local range = ZipGenerator.SIZES[cleanDifficulty(difficulty)]
	local rng = ZipRng.new(seed, SALT_SIZE)
	return rng:int(range[1], range[2])
end

---------------------------------------------------------------------------------------------
-- Solver: looks for a solution other than the stored one.

-- For each cell, its 8 surrounding cells clockwise from north (0 = off the board). Odd slots
-- (N, E, S, W) are the orthogonal ones.
local ringCache: { [number]: { { number } } } = {}
local RING_DR = { -1, -1, 0, 1, 1, 1, 0, -1 }
local RING_DC = { 0, 1, 1, 1, 0, -1, -1, -1 }
local function ringOffsets(n: number): { { number } }
	local cached = ringCache[n]
	if cached then
		return cached
	end
	local out: { { number } } = {}
	for r = 1, n do
		for c = 1, n do
			local list = table.create(8, 0)
			for k = 1, 8 do
				local rr, cc = r + RING_DR[k], c + RING_DC[k]
				if rr >= 1 and rr <= n and cc >= 1 and cc <= n then
					list[k] = ZipGrid.index(n, rr, cc)
				end
			end
			out[ZipGrid.index(n, r, c)] = list
		end
	end
	ringCache[n] = out
	return out
end

export type SearchResult = {
	status: string, -- "found" (a solution), "none" (searched everything), "budget" (gave up)
	path: { number }?,
	nodes: number,
}

export type SearchOptions = {
	prefix: { number }?, -- a valid start of a path to continue (default: just the 1 cell)
	prefer: { number }?, -- a known solution: followed first (fast), see rejectPrefer
	rejectPrefer: boolean?, -- true = only a solution different from `prefer` counts
	budget: number, -- most search nodes to visit
}

local function passableNeighbors(n: number, wallSet: { [number]: boolean }): { { number } }
	local all = ZipGrid.neighbors(n)
	local out: { { number } } = {}
	for i = 1, n * n do
		local list: { number } = {}
		for _, nb in all[i] do
			if not wallSet[ZipGrid.edgeKey(i, nb)] then
				table.insert(list, nb)
			end
		end
		out[i] = list
	end
	return out
end

-- Depth-first search for a valid full path. Prunes dead ends: after each move, every
-- unvisited cell next to the old head must still have two open neighbors (one for the end
-- cell), the last number may only be entered as the very last cell, and when a move could cut
-- the free cells in two, a flood fill checks they are still in one piece.
function ZipGenerator.search(
	n: number,
	checkpoints: { number },
	numbers: { [number]: number },
	wallSet: { [number]: boolean },
	opts: SearchOptions
): SearchResult
	local budget = opts.budget
	local stored: { number } = opts.prefer or {}
	local reject = opts.rejectPrefer == true and opts.prefer ~= nil
	local total = n * n
	local adj = passableNeighbors(n, wallSet)
	local count = #checkpoints
	local endCell = checkpoints[count]
	local visited = table.create(total, false)
	local free = table.create(total, 0)
	for i = 1, total do
		free[i] = #adj[i]
	end
	local path = table.create(total, 0)
	local nodes = 0
	local found: { number }? = nil
	local outOfBudget = false

	local function visit(v: number)
		visited[v] = true
		for _, nb in adj[v] do
			free[nb] -= 1
		end
	end
	local function unvisit(v: number)
		visited[v] = false
		for _, nb in adj[v] do
			free[nb] += 1
		end
	end

	-- Every unvisited cell must still be reachable from the head through unvisited cells.
	local mark = table.create(total, 0)
	local stamp = 0
	local stack = table.create(total, 0)
	local function connected(head: number, remaining: number): boolean
		stamp += 1
		local top = 0
		local reachedCount = 0
		for _, nb in adj[head] do
			if not visited[nb] and mark[nb] ~= stamp then
				mark[nb] = stamp
				top += 1
				stack[top] = nb
			end
		end
		while top > 0 do
			local cell = stack[top]
			top -= 1
			reachedCount += 1
			for _, nb in adj[cell] do
				if not visited[nb] and mark[nb] ~= stamp then
					mark[nb] = stamp
					top += 1
					stack[top] = nb
				end
			end
		end
		return reachedCount == remaining
	end

	-- Cheap test first: visiting `v` can only cut the free cells in two when the free cells in
	-- the ring of 8 around it form two or more separate arcs that touch an orthogonal neighbor.
	local ring = ringOffsets(n)
	local function mightSplit(v: number): boolean
		local cells = ring[v]
		local start = 0
		for k = 1, 8 do
			local cell = cells[k]
			if cell == 0 or visited[cell] then
				start = k
				break
			end
		end
		if start == 0 then
			return false
		end
		-- Walk the ring once, starting just after a blocked slot and ending on it, so every
		-- arc is closed by the end.
		local arcs = 0
		local inArc = false
		local orth = false
		for step = 1, 8 do
			local k = (start + step - 1) % 8 + 1
			local cell = cells[k]
			if cell > 0 and not visited[cell] then
				if not inArc then
					inArc = true
					orth = false
				end
				if k % 2 == 1 then
					orth = true
				end
			elseif inArc then
				inArc = false
				if orth then
					arcs += 1
				end
			end
		end
		return arcs >= 2
	end

	local function dfs(head: number, reached: number, len: number, matching: boolean): boolean
		if len == total then
			if not (reject and matching) then
				found = table.clone(path)
				return true
			end
			return false
		end
		if head == endCell then
			return false -- the path must end on the last number
		end
		nodes += 1
		if nodes > budget then
			outOfBudget = true
			return true
		end
		local storedNext = if matching then (stored[len + 1] or 0) else 0
		local options = adj[head]
		-- Follow the stored path first: backtracking then starts from its far end, where small
		-- local detours (the usual other solutions) are cheap to find.
		for pass = 1, 2 do
			for _, v in options do
				if visited[v] or ((v == storedNext) ~= (pass == 1)) then
					continue
				end
				local k = numbers[v]
				local nextReached = reached
				if k then
					if k ~= reached + 1 then
						continue
					end
					if v == endCell and len + 1 ~= total then
						continue
					end
					nextReached = k
				end
				visit(v)
				path[len + 1] = v
				local alive = true
				for _, w in adj[head] do
					if not visited[w] and free[w] < (if w == endCell then 1 else 2) then
						alive = false
						break
					end
				end
				if
					alive
					and len + 1 < total - 2
					and mightSplit(v)
					and not connected(v, total - len - 1)
				then
					alive = false
				end
				if alive and dfs(v, nextReached, len + 1, matching and v == storedNext) then
					return true
				end
				path[len + 1] = 0
				unvisit(v)
			end
		end
		return false
	end

	local prefix: { number } = opts.prefix or { checkpoints[1] }
	local reached = 0
	local matching = true
	for i, cell in prefix do
		visit(cell)
		path[i] = cell
		local k = numbers[cell]
		if k and k > reached then
			reached = k
		end
		matching = matching and stored[i] == cell
	end
	if #prefix > 0 then
		dfs(prefix[#prefix], reached, #prefix, matching)
	end
	if found then
		return { status = "found", path = found, nodes = nodes }
	elseif outOfBudget then
		return { status = "budget", path = nil, nodes = nodes }
	end
	return { status = "none", path = nil, nodes = nodes }
end

-- Looks for a solution other than `stored`: "other" (found one), "unique", or "budget".
function ZipGenerator.findOther(
	n: number,
	checkpoints: { number },
	numbers: { [number]: number },
	wallSet: { [number]: boolean },
	stored: { number },
	budget: number
): { status: string, other: { number }?, nodes: number }
	local r = ZipGenerator.search(n, checkpoints, numbers, wallSet, {
		prefer = stored,
		rejectPrefer = true,
		budget = budget,
	})
	local status = if r.status == "found"
		then "other"
		elseif r.status == "none" then "unique"
		else "budget"
	return { status = status, other = r.path, nodes = r.nodes }
end

---------------------------------------------------------------------------------------------
-- Building

-- Checkpoint numbers follow the stored path, so they're just sorted positions on it.
local function renumber(
	solution: { number },
	positions: { number }
): ({ number }, { [number]: number })
	table.sort(positions)
	local checkpoints: { number } = {}
	local numbers: { [number]: number } = {}
	for k, p in positions do
		local cell = solution[p]
		checkpoints[k] = cell
		numbers[cell] = k
	end
	return checkpoints, numbers
end

local function spreadPositions(total: number, count: number, rng: ZipRng): { number }
	local positions: { number } = { 1 }
	local used: { [number]: boolean } = { [1] = true, [total] = true }
	local step = (total - 1) / (count - 1)
	local jitter = math.floor(step / 3)
	for j = 2, count - 1 do
		local p = math.floor(1 + (j - 1) * step + 0.5) + rng:int(-jitter, jitter)
		p = math.clamp(p, 2, total - 1)
		-- Nudge off a taken spot.
		local tries = 0
		while used[p] and tries < total do
			p = if p < total - 1 then p + 1 else 2
			tries += 1
		end
		if not used[p] then
			used[p] = true
			table.insert(positions, p)
		end
	end
	table.insert(positions, total)
	return positions
end

-- Picks a change that rules out `other` while keeping `solution` valid. Returns true when it
-- changed something.
local function ruleOut(
	n: number,
	solution: { number },
	other: { number },
	positions: { number },
	numbers: { [number]: number },
	walls: { { number } },
	wallSet: { [number]: boolean },
	useWall: boolean,
	rng: ZipRng
): boolean
	local total = n * n
	if useWall then
		local storedEdges: { [number]: boolean } = {}
		for i = 2, total do
			storedEdges[ZipGrid.edgeKey(solution[i - 1], solution[i])] = true
		end
		local options: { { number } } = {}
		for i = 2, total do
			local a, b = other[i - 1], other[i]
			local key = ZipGrid.edgeKey(a, b)
			if not storedEdges[key] and not wallSet[key] then
				table.insert(options, { math.min(a, b), math.max(a, b) })
			end
		end
		if #options > 0 then
			local pick = options[rng:int(1, #options)]
			table.insert(walls, pick)
			wallSet[ZipGrid.edgeKey(pick[1], pick[2])] = true
			return true
		end
	end

	-- A new checkpoint on a cell that falls between different numbers in the two paths.
	local storedPos = table.create(total, 0)
	for i, cell in solution do
		storedPos[cell] = i
	end
	local isCheckpointPos: { [number]: boolean } = {}
	for _, p in positions do
		isCheckpointPos[p] = true
	end
	local storedInterval = table.create(total, 0)
	local seen = 0
	for i, cell in solution do
		if isCheckpointPos[i] then
			seen += 1
		end
		storedInterval[cell] = seen
	end
	local options: { number } = {}
	seen = 0
	for _, cell in other do
		if numbers[cell] then
			seen += 1
		elseif storedInterval[cell] ~= seen then
			table.insert(options, storedPos[cell])
		end
	end
	if #options > 0 then
		table.insert(positions, options[rng:int(1, #options)])
		return true
	end

	-- Same intervals everywhere: number the first cell where they part ways, and the cell the
	-- other path took instead (the stored path reaches them in the opposite order).
	for i = 1, total do
		if solution[i] ~= other[i] then
			local added = false
			for _, cell in { solution[i], other[i] } do
				if not numbers[cell] then
					table.insert(positions, storedPos[cell])
					added = true
				end
			end
			return added
		end
	end
	return false
end

local function cleanSize(size: any): number
	if type(size) ~= "number" or size ~= size then
		return 6
	end
	return math.clamp(math.floor(size), ZipGenerator.MIN_SIZE, ZipGenerator.MAX_SIZE)
end

function ZipGenerator.generate(seed: number, size: number, difficulty: string?): Puzzle
	local n = cleanSize(size)
	local diff = cleanDifficulty(difficulty)
	local total = n * n
	local rng = ZipRng.new(seed + n * 7919, SALT_PATH)
	local solution = ZipPath.hamiltonian(n, rng)

	local share = ZipGenerator.CHECKPOINT_SHARE[diff]
	local count = math.max(3, math.floor(total * share + 0.5))
	local positions = spreadPositions(total, count, rng)
	local checkpoints, numbers = renumber(solution, positions)
	local walls: { { number } } = {}
	local wallSet: { [number]: boolean } = {}
	local wallCap = if diff == "hard" then n else 0
	local maxCheckpoints = math.floor(total * ZipGenerator.MAX_CHECKPOINT_SHARE)

	local budget = if n >= 8 then ZipGenerator.SEARCH_BUDGET_8 else ZipGenerator.SEARCH_BUDGET
	local unique = false
	for _ = 1, ZipGenerator.MAX_ROUNDS do
		if budget <= 0 then
			break
		end
		local result = ZipGenerator.findOther(n, checkpoints, numbers, wallSet, solution, budget)
		budget -= result.nodes
		if result.status == "unique" then
			unique = true
			break
		end
		local other = result.other
		if not other then
			break
		end
		local useWall = #walls < wallCap
		if not useWall and #positions >= maxCheckpoints then
			break
		end
		if not ruleOut(n, solution, other, positions, numbers, walls, wallSet, useWall, rng) then
			break
		end
		checkpoints, numbers = renumber(solution, positions)
	end

	-- Hard always gets a couple of walls, even when the numbers already pin the path down.
	if diff == "hard" and #walls < 2 then
		local storedEdges: { [number]: boolean } = {}
		for i = 2, total do
			storedEdges[ZipGrid.edgeKey(solution[i - 1], solution[i])] = true
		end
		local options: { { number } } = {}
		local adj = ZipGrid.neighbors(n)
		for a = 1, total do
			for _, b in adj[a] do
				local key = ZipGrid.edgeKey(a, b)
				if a < b and not storedEdges[key] and not wallSet[key] then
					table.insert(options, { a, b })
				end
			end
		end
		rng:shuffle(options)
		for _, e in options do
			if #walls >= 2 then
				break
			end
			table.insert(walls, e)
			wallSet[ZipGrid.edgeKey(e[1], e[2])] = true
		end
	end

	table.sort(walls, function(x, y)
		return if x[1] == y[1] then x[2] < y[2] else x[1] < y[1]
	end)
	return {
		seed = seed,
		size = n,
		difficulty = diff,
		solution = solution,
		numbers = numbers,
		checkpoints = checkpoints,
		walls = walls,
		wallSet = wallSet,
		unique = unique,
	}
end

-- The guided practice puzzle: a fixed 4×4 snake with five numbers and exactly one answer.
--   1 · · 2
--   3 · · ·
--   · · · ·
--   5 · · 4
-- (across row 1, back along row 2, across row 3, back along row 4).
function ZipGenerator.practice(): Puzzle
	local n = 4
	local solution = ZipPath.snake(n)
	local positions = { 1, 4, 8, 13, 16 }
	local checkpoints, numbers = renumber(solution, positions)
	return {
		seed = 0,
		size = n,
		difficulty = "easy",
		solution = solution,
		numbers = numbers,
		checkpoints = checkpoints,
		walls = {},
		wallSet = {},
		unique = true,
		practice = true,
	}
end

return ZipGenerator
