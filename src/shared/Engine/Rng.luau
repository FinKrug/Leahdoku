--!strict
-- Deterministic xorshift32 random number generator.
-- Pure Luau with no Roblox APIs, so the same seed always builds the same puzzle,
-- and the engine can be ported line by line later (see README for the TypeScript twin).

local Rng = {}
Rng.__index = Rng

export type Rng = typeof(setmetatable({} :: { state: number }, Rng))

function Rng.new(seed: number): Rng
	local state = bit32.band(math.floor(seed), 0xFFFFFFFF)
	if state == 0 then
		state = 0x9E3779B9 -- xorshift can't start from 0
	end
	return setmetatable({ state = state }, Rng)
end

-- Next unsigned 32-bit integer.
function Rng.nextUint(self: Rng): number
	local x = self.state
	x = bit32.bxor(x, bit32.lshift(x, 13))
	x = bit32.bxor(x, bit32.rshift(x, 17))
	x = bit32.bxor(x, bit32.lshift(x, 5))
	self.state = x
	return x
end

-- Float in [0, 1).
function Rng.next(self: Rng): number
	return self:nextUint() / 4294967296
end

-- Integer in [min, max], inclusive.
function Rng.int(self: Rng, min: number, max: number): number
	return min + math.floor(self:next() * (max - min + 1))
end

-- Shuffles a list in place (Fisher-Yates) and returns it.
function Rng.shuffle(self: Rng, list: { any }): { any }
	for i = #list, 2, -1 do
		local j = self:int(1, i)
		list[i], list[j] = list[j], list[i]
	end
	return list
end

return Rng
