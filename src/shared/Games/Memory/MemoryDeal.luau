--!strict
-- Memory match: board sizes, the deal (which sticker goes on which card) and the card grid
-- layout. Pure Luau with no Roblox APIs, so the test runner can use it outside Roblox.
--
-- A deal is a list of "faces": one sticker id per card, every sticker exactly twice. It is
-- fully decided by a seed and a list of sticker ids, so:
--   * the daily deal uses Schema.gameDaySeed("memory", day) and the FULL character list
--     (Config/Characters order), never her on/off toggles, so both players get the same board;
--   * unlimited deals prefer her enabled characters and top up from the full list only when
--     there aren't enough of them (so a game always has distinct pairs when it can).
-- Cards match when their faces are equal. If there are fewer stickers in total than pairs
-- (never with the real list), stickers repeat and any two equal cards match.

local MemoryDeal = {}

export type Size = { pairs: number, cols: number, rows: number }

-- Portrait-first grids (cols × rows). The view may turn them sideways on a wide screen.
MemoryDeal.SIZES = {
	easy = { pairs = 6, cols = 3, rows = 4 },
	medium = { pairs = 8, cols = 4, rows = 4 },
	hard = { pairs = 12, cols = 4, rows = 6 },
} :: { [string]: Size }

MemoryDeal.DIFFICULTIES = { "easy", "medium", "hard" }
MemoryDeal.DAILY_DIFFICULTY = "medium" -- the shared daily board is always this size
MemoryDeal.PRACTICE_PAIRS = 3 -- a tiny 3×2 board
MemoryDeal.MIN_PAIRS = 2
MemoryDeal.MAX_PAIRS = 15

-- Salt so deals never mirror another game's stream for the same seed ("memo").
local SALT = 0x6D656D6F

---------------------------------------------------------------------------------------------
-- Tiny xorshift32 (same algorithm as Engine/Rng; kept local so this folder has no cross-folder
-- requires).

type Rng = { state: number }

local function rngNew(seed: number): Rng
	local state = bit32.band(bit32.bxor(math.floor(seed) % 4294967296, SALT), 0xFFFFFFFF)
	if state == 0 then
		state = 0x9E3779B9
	end
	local rng = { state = state }
	return rng
end

local function nextUint(rng: Rng): number
	local x = rng.state
	x = bit32.bxor(x, bit32.lshift(x, 13))
	x = bit32.bxor(x, bit32.rshift(x, 17))
	x = bit32.bxor(x, bit32.lshift(x, 5))
	rng.state = x
	return x
end

local function warm(rng: Rng)
	-- xorshift's first outputs from a small seed are tiny; skip them so day seeds look random.
	for _ = 1, 8 do
		nextUint(rng)
	end
end

local function randInt(rng: Rng, lo: number, hi: number): number
	return lo + math.floor(nextUint(rng) / 4294967296 * (hi - lo + 1))
end

local function shuffle<T>(rng: Rng, list: { T }): { T }
	for i = #list, 2, -1 do
		local j = randInt(rng, 1, i)
		list[i], list[j] = list[j], list[i]
	end
	return list
end

---------------------------------------------------------------------------------------------

local function validId(v: any): boolean
	return type(v) == "string" and #v > 0 and #v <= 64
end

-- Distinct valid ids from `list`, in order, skipping any already in `seen`.
local function distinct(list: { any }?, seen: { [string]: boolean }): { string }
	local out: { string } = {}
	if type(list) ~= "table" then
		return out
	end
	for _, id in list do
		if validId(id) and not seen[id] then
			seen[id] = true
			table.insert(out, id)
		end
	end
	return out
end

function MemoryDeal.clampPairs(pairs: any): number
	local n = if type(pairs) == "number" and pairs == pairs then math.floor(pairs) else 8
	return math.clamp(n, MemoryDeal.MIN_PAIRS, MemoryDeal.MAX_PAIRS)
end

-- Number of pairs for a difficulty ("medium" for anything unknown).
function MemoryDeal.pairsFor(difficulty: string?): number
	local size = MemoryDeal.SIZES[difficulty or ""] or MemoryDeal.SIZES.medium
	return size.pairs
end

-- `pairs` sticker ids for a board: a seeded pick from `preferred`, topped up from `extra` when
-- `preferred` is too short, repeating only if both together are still too short.
function MemoryDeal.pickStickers(
	seed: number,
	pairs: number,
	preferred: { string },
	extra: { string }?
): { string }
	local n = MemoryDeal.clampPairs(pairs)
	local rng = rngNew(seed)
	warm(rng)
	local seen: { [string]: boolean } = {}
	local first = shuffle(rng, distinct(preferred, seen))
	local picked: { string } = {}
	for i = 1, math.min(n, #first) do
		picked[i] = first[i]
	end
	if #picked < n then
		local more = shuffle(rng, distinct(extra, seen))
		for i = 1, math.min(n - #picked, #more) do
			table.insert(picked, more[i])
		end
	end
	if #picked == 0 then
		picked[1] = "chiikawa" -- nothing usable at all: the screen shows its default sticker
	end
	local unique = #picked
	while #picked < n do
		table.insert(picked, picked[(#picked - unique) % unique + 1])
	end
	return picked
end

-- The full deal: every picked sticker twice, shuffled. Same inputs → same faces.
function MemoryDeal.deal(
	seed: number,
	pairs: number,
	preferred: { string },
	extra: { string }?
): { string }
	local stickers = MemoryDeal.pickStickers(seed, pairs, preferred, extra)
	local faces: { string } = {}
	for _, id in stickers do
		table.insert(faces, id)
		table.insert(faces, id)
	end
	-- A second stream for the card order, so changing one sticker doesn't reshuffle the board.
	local rng = rngNew(bit32.bxor(math.floor(seed) % 4294967296, 0x0BADCAFE))
	warm(rng)
	return shuffle(rng, faces)
end

-- Today's shared board: the full character list in Config order, never her toggles.
function MemoryDeal.daily(seed: number, allIds: { string }): { string }
	return MemoryDeal.deal(seed, MemoryDeal.pairsFor(MemoryDeal.DAILY_DIFFICULTY), allIds)
end

-- An unlimited board: her enabled characters first, then the rest of the list if needed.
function MemoryDeal.unlimited(
	seed: number,
	difficulty: string?,
	enabledIds: { string },
	allIds: { string }
): { string }
	return MemoryDeal.deal(seed, MemoryDeal.pairsFor(difficulty), enabledIds, allIds)
end

-- Builds a deal from a description, as the screen does (handy for tests):
-- { mode = "daily" | "unlimited" | "practice", seed, difficulty?, enabled, all }
function MemoryDeal.build(spec: {
	mode: string,
	seed: number,
	difficulty: string?,
	enabled: { string },
	all: { string },
}): { string }
	if spec.mode == "daily" then
		return MemoryDeal.daily(spec.seed, spec.all)
	elseif spec.mode == "practice" then
		return MemoryDeal.deal(spec.seed, MemoryDeal.PRACTICE_PAIRS, spec.enabled, spec.all)
	end
	return MemoryDeal.unlimited(spec.seed, spec.difficulty, spec.enabled, spec.all)
end

---------------------------------------------------------------------------------------------
-- Layout: the grid that gives the biggest cards for `count` cards in a width × height area
-- (pixels), with `gap` px between cards and cards `aspect` wide per 1 tall. Only full grids
-- (cols × rows == count, at least 2 each way) are used when there is one, and squarer grids
-- win close calls, so a board reads as a neat block (4×4 rather than 8×2).

export type Layout = { cols: number, rows: number, cardW: number, cardH: number }

function MemoryDeal.layout(
	count: number,
	width: number,
	height: number,
	gap: number,
	aspect: number,
	maxCardW: number?
): Layout
	local n = math.max(1, count)
	local function fit(cols: number): (number, number)
		local rows = math.ceil(n / cols)
		local w = (width - gap * (cols - 1)) / cols
		local h = (height - gap * (rows - 1)) / rows
		local cardW = math.max(0, math.min(w, h * aspect))
		if maxCardW then
			cardW = math.min(cardW, maxCardW)
		end
		return rows, cardW
	end
	local hasFull = false
	for cols = 2, n // 2 do
		if n % cols == 0 then
			hasFull = true
			break
		end
	end
	local best: Layout? = nil
	local bestScore = -math.huge
	for cols = 1, n do
		local rows, cardW = fit(cols)
		local full = cols * rows == n and cols >= 2 and rows >= 2
		if full or not hasFull then
			local lopsided = math.abs(math.log(cols / rows, 2))
			local score = cardW * (1 - 0.06 * lopsided)
			if score > bestScore + 1e-6 then
				bestScore = score
				best = { cols = cols, rows = rows, cardW = cardW, cardH = cardW / aspect }
			end
		end
	end
	return best :: Layout
end

return MemoryDeal
