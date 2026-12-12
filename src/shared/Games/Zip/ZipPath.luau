--!strict
-- Random Hamiltonian paths (one path through every cell of an n×n grid), shared by the Zip and
-- Connect the pairs generators. Pure Luau, no Roblox APIs, deterministic for an Rng state.
--
-- 1. Randomized backtracking with Warnsdorff ordering: from a random start, always try the
--    neighbor with the fewest unvisited onward neighbors first (ties broken at random). That
--    almost never needs to backtrack on a grid; a step budget caps the rare bad start, and we
--    retry from another start (the Rng keeps going, so retries are deterministic too).
-- 2. Warnsdorff paths hug the walls, so the path is then shuffled with "backbite" moves: join
--    an end to one of its grid neighbors further along the path and reverse the piece in
--    between. Every move keeps a valid Hamiltonian path and a few hundred of them make it
--    wander like a hand-made puzzle.
-- If everything fails (it doesn't in practice) a snake path is used, so this never errors.

local ZipGrid = require(script.Parent.ZipGrid)
local ZipRng = require(script.Parent.ZipRng)

type ZipRng = ZipRng.ZipRng

local ZipPath = {}

ZipPath.STEP_BUDGET = 4000
ZipPath.STARTS = 12

-- Boustrophedon path: row 1 left to right, row 2 right to left, ...
function ZipPath.snake(n: number): { number }
	local out: { number } = {}
	for r = 1, n do
		for k = 1, n do
			local c = if r % 2 == 1 then k else n - k + 1
			table.insert(out, ZipGrid.index(n, r, c))
		end
	end
	return out
end

-- One Warnsdorff attempt from `start`; nil when the step budget runs out.
local function warnsdorff(n: number, start: number, rng: ZipRng, budget: number): { number }?
	local total = n * n
	local adj = ZipGrid.neighbors(n)
	local visited = table.create(total, false)
	local path: { number } = { start }
	visited[start] = true
	local steps = 0

	local function onward(cell: number): number
		local count = 0
		for _, nb in adj[cell] do
			if not visited[nb] then
				count += 1
			end
		end
		return count
	end

	local function dfs(): boolean
		if #path == total then
			return true
		end
		steps += 1
		if steps > budget then
			return false
		end
		local head = path[#path]
		local options: { number } = {}
		local keys: { [number]: number } = {}
		for _, nb in adj[head] do
			if not visited[nb] then
				table.insert(options, nb)
				keys[nb] = onward(nb) + rng:next() * 0.9
			end
		end
		table.sort(options, function(a, b)
			return keys[a] < keys[b]
		end)
		for _, nb in options do
			visited[nb] = true
			table.insert(path, nb)
			if dfs() then
				return true
			end
			if steps > budget then
				return false
			end
			table.remove(path)
			visited[nb] = false
		end
		return false
	end

	if dfs() then
		return path
	end
	return nil
end

-- Backbite moves: `moves` random reshapes of a Hamiltonian path, in place.
function ZipPath.backbite(n: number, path: { number }, rng: ZipRng, moves: number)
	local total = #path
	local adj = ZipGrid.neighbors(n)
	local pos = table.create(n * n, 0)
	for i, cell in path do
		pos[cell] = i
	end
	local function reverse(i: number, j: number)
		while i < j do
			local a, b = path[i], path[j]
			path[i], path[j] = b, a
			pos[b] = i
			pos[a] = j
			i += 1
			j -= 1
		end
	end
	for _ = 1, moves do
		if rng:next() < 0.5 then
			-- Work on the front end.
			local head = path[1]
			local options = adj[head]
			local nb = options[rng:int(1, #options)]
			local j = pos[nb]
			if j > 2 then
				reverse(1, j - 1)
			end
		else
			-- Work on the back end (the mirror image of the above).
			local tail = path[total]
			local options = adj[tail]
			local nb = options[rng:int(1, #options)]
			local j = pos[nb]
			if j < total - 1 then
				reverse(j + 1, total)
			end
		end
	end
end

-- A random Hamiltonian path over every cell of an n×n grid.
function ZipPath.hamiltonian(n: number, rng: ZipRng, shuffleMoves: number?): { number }
	local total = n * n
	local path: { number }? = nil
	for _ = 1, ZipPath.STARTS do
		local start = rng:int(1, total)
		if n % 2 == 1 then
			-- On an odd grid a Hamiltonian path must start on the majority color.
			local r, c = ZipGrid.rc(n, start)
			if (r + c) % 2 == 1 then
				start = if start < total then start + 1 else start - 1
			end
		end
		path = warnsdorff(n, start, rng, ZipPath.STEP_BUDGET)
		if path then
			break
		end
	end
	local result = path or ZipPath.snake(n)
	ZipPath.backbite(n, result, rng, shuffleMoves or total * 10)
	return result
end

return ZipPath
