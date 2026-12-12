--!strict
-- Connect the pairs (Flow Free-style) puzzles: an N×N grid split into K simple paths, each
-- at least 3 cells long, that together use every cell. The two ends of each path get the same
-- sticker; she links them up again. Pure Luau, no Roblox APIs; the same (seed, size,
-- difficulty) always builds the same puzzle.
--
-- How a puzzle is made:
--   1. A random Hamiltonian path (shared with Zip: ZipPath), cut into K pieces whose lengths
--      are a random split of N² with every piece at least 3.
--   2. Reshaping, so it doesn't look like one snake cut up (where every end would sit next to
--      the next piece's end): many random moves of two kinds, each keeping a valid partition:
--        * backbite inside one path: join an end to a cell of the same path next to it and
--          flip the piece in between (same cells, the end moves somewhere else);
--        * hand-over: an end cell of a path (longer than 3) moves onto the end of a
--          neighboring path.
--   3. A pair whose two stickers touch is a dull pair: extra moves on those pieces nudge their
--      ends apart (rarely, a fresh start is needed; every retry is deterministic too).
-- A solution is any set of lines linking every pair and filling the board; this stored one is
-- only used for hints.
--
-- Sizes by difficulty: Easy 5–6, Medium 6–7, Hard 7–8. Longer lines (fewer pairs) are harder.

local ZipGrid = require(script.Parent.Parent.Zip.ZipGrid)
local ZipPath = require(script.Parent.Parent.Zip.ZipPath)
local ZipRng = require(script.Parent.Parent.Zip.ZipRng)

type ZipRng = ZipRng.ZipRng

export type Puzzle = {
	seed: number,
	size: number,
	difficulty: string,
	pairs: { { number } }, -- pairs[k] = { a, b }: the two endpoint cells
	solution: { { number } }, -- solution[k]: the cells from a to b
	endpointOf: { [number]: number }, -- endpoint cell -> pair index
	practice: boolean?,
}

local PairsGenerator = {}

PairsGenerator.MIN_SIZE = 4
PairsGenerator.MAX_SIZE = 8
PairsGenerator.MIN_LENGTH = 3
PairsGenerator.MAX_PAIRS = 12
PairsGenerator.SIZES = {
	easy = { 5, 6 },
	medium = { 6, 7 },
	hard = { 7, 8 },
}
-- Average line length by difficulty (decides how many pairs a board gets).
PairsGenerator.AVG_LENGTH = { easy = 4.6, medium = 5.6, hard = 7.2 }
PairsGenerator.TRIES = 4
PairsGenerator.FIX_MOVES = 300

local SALT_BUILD = 0x70617231
local SALT_SIZE = 0x70617232
local SALT_STICKERS = 0x70617233

local function cleanDifficulty(d: any): string
	if d == "easy" or d == "medium" or d == "hard" then
		return d
	end
	return "medium"
end
PairsGenerator.cleanDifficulty = cleanDifficulty

local function cleanSize(size: any): number
	if type(size) ~= "number" or size ~= size then
		return 6
	end
	return math.clamp(math.floor(size), PairsGenerator.MIN_SIZE, PairsGenerator.MAX_SIZE)
end

function PairsGenerator.sizeFor(seed: number, difficulty: string?): number
	local range = PairsGenerator.SIZES[cleanDifficulty(difficulty)]
	local rng = ZipRng.new(seed, SALT_SIZE)
	return rng:int(range[1], range[2])
end

-- How many pairs a board of `total` cells gets.
local function pairCount(total: number, difficulty: string, rng: ZipRng): number
	local avg = PairsGenerator.AVG_LENGTH[difficulty]
	local k = math.floor(total / avg + rng:next() * 1.4 - 0.2)
	local most = math.min(PairsGenerator.MAX_PAIRS, total // PairsGenerator.MIN_LENGTH)
	return math.clamp(k, 3, most)
end

-- Cuts a Hamiltonian path into `k` pieces, each at least MIN_LENGTH long (a uniformly random
-- split, by stars and bars).
local function cut(path: { number }, k: number, rng: ZipRng): { { number } }
	local total = #path
	local spare = total - k * PairsGenerator.MIN_LENGTH
	local slots = spare + k - 1
	local bars: { number } = {}
	for i = 1, slots do
		bars[i] = i
	end
	rng:shuffle(bars)
	local chosen = table.move(bars, 1, k - 1, 1, {})
	table.sort(chosen)
	local lengths: { number } = {}
	local prev = 0
	for i, b in chosen do
		lengths[i] = PairsGenerator.MIN_LENGTH + (b - prev - 1)
		prev = b
	end
	lengths[k] = PairsGenerator.MIN_LENGTH + (slots - prev)
	local pieces: { { number } } = {}
	local at = 1
	for i = 1, k do
		pieces[i] = table.move(path, at, at + lengths[i] - 1, 1, {})
		at += lengths[i]
	end
	return pieces
end

local function reverse(list: { number })
	local i, j = 1, #list
	while i < j do
		list[i], list[j] = list[j], list[i]
		i += 1
		j -= 1
	end
end

-- Random reshaping moves (see the header) on a partition into pieces.
type Shaper = { move: (k: number) -> (), dull: () -> { number } }

local function shaper(n: number, pieces: { { number } }, rng: ZipRng, maxLength: number): Shaper
	local adj = ZipGrid.neighbors(n)
	local owner = table.create(n * n, 0)
	for k, piece in pieces do
		for _, cell in piece do
			owner[cell] = k
		end
	end

	-- One move on piece k, at a random end.
	local function move(k: number)
		local piece = pieces[k]
		if rng:next() < 0.5 then
			reverse(piece) -- work on either end with the same code
		end
		local head = piece[1]
		local options = adj[head]
		local nb = options[rng:int(1, #options)]
		local other = owner[nb]
		if other == k then
			-- Backbite inside the piece: nb at index j >= 3 -> flip piece[1 .. j-1].
			local j = table.find(piece, nb) :: number
			if j >= 3 then
				local a, b = 1, j - 1
				while a < b do
					piece[a], piece[b] = piece[b], piece[a]
					a += 1
					b -= 1
				end
			end
		elseif #piece > PairsGenerator.MIN_LENGTH then
			-- Hand the end cell over to the neighboring piece, if nb is one of its ends.
			local target = pieces[other]
			if #target >= maxLength then
				return
			end
			if target[1] == nb then
				table.insert(target, 1, head)
				table.remove(piece, 1)
				owner[head] = other
			elseif target[#target] == nb then
				table.insert(target, head)
				table.remove(piece, 1)
				owner[head] = other
			end
		end
	end

	-- Pieces whose two ends touch (dull: the obvious link is wrong or trivial).
	local function dull(): { number }
		local out: { number } = {}
		for k, piece in pieces do
			if ZipGrid.adjacent(n, piece[1], piece[#piece]) then
				table.insert(out, k)
			end
		end
		return out
	end

	return { move = move, dull = dull }
end

local function build(
	seed: number,
	n: number,
	difficulty: string,
	pieces: { { number } },
	rng: ZipRng
): Puzzle
	-- Random order (so colors and stickers land at random) and random direction.
	rng:shuffle(pieces)
	local pairs: { { number } } = {}
	local endpointOf: { [number]: number } = {}
	for k, piece in pieces do
		if rng:next() < 0.5 then
			reverse(piece)
		end
		pairs[k] = { piece[1], piece[#piece] }
		endpointOf[piece[1]] = k
		endpointOf[piece[#piece]] = k
	end
	return {
		seed = seed,
		size = n,
		difficulty = difficulty,
		pairs = pairs,
		solution = pieces,
		endpointOf = endpointOf,
	}
end

function PairsGenerator.generate(seed: number, size: number, difficulty: string?): Puzzle
	local n = cleanSize(size)
	local diff = cleanDifficulty(difficulty)
	local total = n * n
	local rng = ZipRng.new(seed + n * 6151, SALT_BUILD)
	-- Hand-overs never grow a line past this, so one line can't eat half the board.
	local maxLength = math.max(6, math.floor(PairsGenerator.AVG_LENGTH[diff] * 2.6))
	local best: { { number } }? = nil
	local bestDull = math.huge
	for _ = 1, PairsGenerator.TRIES do
		local path = ZipPath.hamiltonian(n, rng, total * 4)
		local pieces = cut(path, pairCount(total, diff, rng), rng)
		local shape = shaper(n, pieces, rng, maxLength)
		for _ = 1, total * 12 do
			shape.move(rng:int(1, #pieces))
		end
		-- Then nudge the dull pieces (and their neighbors, through hand-overs) until none are.
		local dull = shape.dull()
		for _ = 1, PairsGenerator.FIX_MOVES do
			if #dull == 0 then
				break
			end
			shape.move(dull[rng:int(1, #dull)])
			dull = shape.dull()
		end
		if #dull < bestDull then
			best, bestDull = pieces, #dull
		end
		if #dull == 0 then
			break
		end
	end
	return build(seed, n, diff, best :: { { number } }, rng)
end

-- The guided practice puzzle: a fixed 4×4 with three pairs (A, B, C below; she sees only the
-- ends). One answer is drawn here; one other one also works (A can dip through the middle).
--   A A A A        A: 1 2 3 4 8
--   B C C A        B: 5 9 13 14
--   B C C C        C: 10 6 7 11 12 16 15
--   B B C C
function PairsGenerator.practice(): Puzzle
	local pieces = {
		{ 1, 2, 3, 4, 8 },
		{ 5, 9, 13, 14 },
		{ 10, 6, 7, 11, 12, 16, 15 },
	}
	local pairs: { { number } } = {}
	local endpointOf: { [number]: number } = {}
	for k, piece in pieces do
		pairs[k] = { piece[1], piece[#piece] }
		endpointOf[piece[1]] = k
		endpointOf[piece[#piece]] = k
	end
	return {
		seed = 0,
		size = 4,
		difficulty = "easy",
		pairs = pairs,
		solution = pieces,
		endpointOf = endpointOf,
		practice = true,
	}
end

-- One sticker (character id) per pair, picked from `enabled` deterministically for the seed.
-- Returns at most #enabled ids (no repeats); pairs past the end get plain colored dots.
function PairsGenerator.pickStickers(seed: number, enabled: { string }, count: number): { string }
	local rng = ZipRng.new(seed, SALT_STICKERS)
	local pool: { string } = {}
	local seen: { [string]: boolean } = {}
	for _, id in enabled do
		if type(id) == "string" and not seen[id] then
			seen[id] = true
			table.insert(pool, id)
		end
	end
	rng:shuffle(pool)
	return table.move(pool, 1, math.min(count, #pool), 1, {})
end

return PairsGenerator
