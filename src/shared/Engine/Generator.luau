--!strict
-- Puzzle generator for infinite mode, the daily puzzle and the level path.
-- Pure Luau, no Roblox APIs. The same seed and size always build the same puzzle.
--
--   1. Place the answer first: one piece per row and column, never touching.
--   2. Grow a region around each answer piece by random flood fill.
--   3. If another answer also fits, nudge one border cell into a neighboring region
--      (regions stay connected, answer cells never move) and check again.
--   4. Keep the board only if the logic solver can finish it without guessing.
--      Its hardest technique sets the difficulty.

local Board = require(script.Parent.Board)
local Rng = require(script.Parent.Rng)
local Solver = require(script.Parent.Solver)

local Generator = {}

export type Puzzle = {
	seed: number,
	board: Board.Board,
	solution: { number }, -- solution[row] = column
	difficulty: string, -- "easy" | "medium" | "hard"
	steps: number, -- logic steps needed, a finer measure of difficulty
}

local MAX_FIXES = 60
local MAX_RESTARTS = 300
local DIFFICULTY = { "easy", "easy", "medium", "hard" } -- by hardest technique level
local D4 = { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }

local function inBounds(n: number, r: number, c: number): boolean
	return r >= 1 and r <= n and c >= 1 and c <= n
end

local function placeAnswer(n: number, rng: Rng.Rng): { number }?
	local cols = table.create(n, 0)
	local function go(r: number, used: number, prev: number): boolean
		if r > n then
			return true
		end
		local order: { number } = {}
		for c = 1, n do
			order[c] = c
		end
		rng:shuffle(order)
		for _, c in order do
			local mask = bit32.lshift(1, c - 1)
			if bit32.btest(used, mask) or (prev > 0 and math.abs(c - prev) <= 1) then
				continue
			end
			cols[r] = c
			if go(r + 1, bit32.bor(used, mask), c) then
				return true
			end
		end
		return false
	end
	if go(1, 0, 0) then
		return cols
	end
	return nil
end

-- regions[r][c] = region id; region k is the one holding the answer piece in row k.
local function growRegions(n: number, cols: { number }, rng: Rng.Rng): { { number } }
	local reg: { { number } } = {}
	for r = 1, n do
		reg[r] = table.create(n, 0)
	end
	for r = 1, n do
		reg[r][cols[r]] = r
	end
	local left = n * n - n
	while left > 0 do
		local options = {}
		for r = 1, n do
			for c = 1, n do
				if reg[r][c] == 0 then
					local neighbors: { number } = {}
					for _, d in D4 do
						local rr, cc = r + d[1], c + d[2]
						if inBounds(n, rr, cc) and reg[rr][cc] ~= 0 then
							table.insert(neighbors, reg[rr][cc])
						end
					end
					if #neighbors > 0 then
						table.insert(options, { r = r, c = c, neighbors = neighbors })
					end
				end
			end
		end
		local pick = options[rng:int(1, #options)]
		reg[pick.r][pick.c] = pick.neighbors[rng:int(1, #pick.neighbors)]
		left -= 1
	end
	return reg
end

local function isConnected(n: number, reg: { { number } }, g: number): boolean
	local startR, startC, total = 0, 0, 0
	for r = 1, n do
		for c = 1, n do
			if reg[r][c] == g then
				total += 1
				if startR == 0 then
					startR, startC = r, c
				end
			end
		end
	end
	if total == 0 then
		return false
	end
	local seen: { [number]: boolean } = { [startR * 16 + startC] = true }
	local stack = { { startR, startC } }
	local count = 1
	while #stack > 0 do
		local p = table.remove(stack) :: { number }
		for _, d in D4 do
			local rr, cc = p[1] + d[1], p[2] + d[2]
			local key = rr * 16 + cc
			if inBounds(n, rr, cc) and reg[rr][cc] == g and not seen[key] then
				seen[key] = true
				count += 1
				table.insert(stack, { rr, cc })
			end
		end
	end
	return count == total
end

local function sameAnswer(a: { number }, b: { number }): boolean
	for i = 1, #a do
		if a[i] ~= b[i] then
			return false
		end
	end
	return true
end

-- Moves one cell of the other answer into a neighboring region so that answer stops fitting.
local function breakAlternative(
	n: number,
	reg: { { number } },
	cols: { number },
	alt: { number },
	rng: Rng.Rng
): boolean
	local altRegions: { [number]: boolean } = {}
	for r = 1, n do
		altRegions[reg[r][alt[r]]] = true
	end
	local diff: { { number } } = {}
	for r = 1, n do
		if alt[r] ~= cols[r] then
			table.insert(diff, { r, alt[r] })
		end
	end
	rng:shuffle(diff)
	for _, cell in diff do
		local r, c = cell[1], cell[2]
		local old = reg[r][c]
		local seen: { [number]: boolean } = {}
		local neighbors: { number } = {}
		for _, d in D4 do
			local rr, cc = r + d[1], c + d[2]
			if inBounds(n, rr, cc) then
				local g = reg[rr][cc]
				if g ~= old and not seen[g] then
					seen[g] = true
					table.insert(neighbors, g)
				end
			end
		end
		rng:shuffle(neighbors)
		-- Prefer a region the other answer already uses: it then has two pieces in one region.
		table.sort(neighbors, function(a, b)
			return (if altRegions[a] then 1 else 0) > (if altRegions[b] then 1 else 0)
		end)
		for _, g in neighbors do
			reg[r][c] = g
			if isConnected(n, reg, old) then
				return true
			end
			reg[r][c] = old
		end
	end
	return false
end

-- onAttempt (optional) is called after each failed attempt; the client can pass a function
-- that yields (task.wait) so building a big board never freezes the screen.
function Generator.generate(seed: number, size: number, onAttempt: ((number) -> ())?): Puzzle
	assert(size >= 4 and size <= 10, "board size must be 4 to 10")
	local rng = Rng.new(seed)
	for attempt = 1, MAX_RESTARTS do
		local cols = placeAnswer(size, rng)
		if cols then
			local board: Board.Board = { size = size, regions = growRegions(size, cols, rng) }
			for _ = 1, MAX_FIXES do
				local solutions = Solver.findSolutions(board, 2)
				if #solutions == 1 then
					local logic = Solver.solveByLogic(board)
					if logic then
						return {
							seed = seed,
							board = board,
							solution = cols,
							difficulty = DIFFICULTY[logic.hardest] or "hard",
							steps = logic.steps,
						}
					end
					break -- one answer, but it needs guessing: start over
				end
				local alt = solutions[1]
				if sameAnswer(alt, cols) then
					alt = solutions[2]
				end
				if not breakAlternative(size, board.regions, cols, alt, rng) then
					break
				end
			end
		end
		if onAttempt then
			onAttempt(attempt)
		end
	end
	error(`Generator could not build a {size}x{size} puzzle from seed {seed}`)
end

local MAX_SEEDS = 400 -- seeds tried by generateFor before settling for the closest puzzle
local LEVEL = { easy = 1, medium = 2, hard = 3 }

-- Like generate, but keeps trying seeds (seed, seed + step, ...) until the puzzle's difficulty
-- is `target` ("easy" | "medium" | "hard"; nil means any). Deterministic: the same seed, size
-- and target always give the same puzzle, and the returned puzzle's `seed` rebuilds it with
-- plain generate(). If no seed matches within MAX_SEEDS, returns the closest one found.
-- onAttempt is also called once per seed tried, so the caller can yield or cancel.
function Generator.generateFor(
	seed: number,
	size: number,
	target: string?,
	onAttempt: ((number) -> ())?
): Puzzle
	local want = if target then LEVEL[target] else nil
	if want == nil then
		return Generator.generate(seed, size, onAttempt)
	end
	local closest: Puzzle? = nil
	local closestGap = math.huge
	for i = 0, MAX_SEEDS - 1 do
		local s = ((seed - 1 + i * 7919) % 2147483646) + 1
		local ok, puzzle = pcall(Generator.generate, s, size, onAttempt)
		if ok then
			local gap = math.abs((LEVEL[puzzle.difficulty] or 3) - want)
			if gap == 0 then
				return puzzle
			end
			if gap < closestGap then
				closest, closestGap = puzzle, gap
			end
		elseif string.find(tostring(puzzle), "cancelled", 1, true) then
			error(puzzle, 0) -- the caller's onAttempt cancelled: stop right away
		end
		if onAttempt then
			onAttempt(-i - 1)
		end
	end
	if closest then
		return closest
	end
	return Generator.generate(seed, size, onAttempt)
end

return Generator
