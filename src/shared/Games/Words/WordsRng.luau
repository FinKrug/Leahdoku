--!strict
-- Deterministic xorshift32 random numbers for the word games (same seed, same puzzle on every
-- device). Pure Luau. Mirrors Engine/Rng, kept here so the word games only require their own
-- folders.

local WordsRng = {}
WordsRng.__index = WordsRng

export type WordsRng = typeof(setmetatable({} :: { state: number }, WordsRng))

function WordsRng.new(seed: number): WordsRng
	local state = bit32.band(math.floor(seed), 0xFFFFFFFF)
	if state == 0 then
		state = 0x9E3779B9 -- xorshift can't start from 0
	end
	local self = setmetatable({ state = state }, WordsRng)
	-- Stir a few times so nearby seeds (day 1, day 2...) start far apart.
	for _ = 1, 4 do
		self:nextUint()
	end
	return self
end

function WordsRng.nextUint(self: WordsRng): number
	local x = self.state
	x = bit32.bxor(x, bit32.lshift(x, 13))
	x = bit32.bxor(x, bit32.rshift(x, 17))
	x = bit32.bxor(x, bit32.lshift(x, 5))
	self.state = x
	return x
end

-- Float in [0, 1).
function WordsRng.next(self: WordsRng): number
	return self:nextUint() / 4294967296
end

-- Integer in [min, max], inclusive.
function WordsRng.int(self: WordsRng, min: number, max: number): number
	return min + math.floor(self:next() * (max - min + 1))
end

-- Shuffles a list in place (Fisher-Yates) and returns it.
function WordsRng.shuffle<T>(self: WordsRng, list: { T }): { T }
	for i = #list, 2, -1 do
		local j = self:int(1, i)
		list[i], list[j] = list[j], list[i]
	end
	return list
end

return WordsRng
