--!strict
-- Deterministic xorshift32 random numbers for the path games (Zip and Connect the pairs).
-- The same approach as Engine/Rng, copied here so the path generators only need
-- script.Parent requires (and run in the plain Luau CLI). Pure Luau, no Roblox APIs.

local ZipRng = {}
ZipRng.__index = ZipRng

export type ZipRng = typeof(setmetatable({} :: { state: number }, ZipRng))

function ZipRng.new(seed: number, salt: number?): ZipRng
	local state = bit32.band(math.floor(seed), 0xFFFFFFFF)
	if salt then
		state = bit32.bxor(state, salt)
	end
	if state == 0 then
		state = 0x9E3779B9 -- xorshift can't start from 0
	end
	local rng = setmetatable({ state = state }, ZipRng)
	-- xorshift's first outputs from a small seed are tiny and alike; warm it up.
	for _ = 1, 8 do
		rng:nextUint()
	end
	return rng
end

-- Next unsigned 32-bit integer.
function ZipRng.nextUint(self: ZipRng): number
	local x = self.state
	x = bit32.bxor(x, bit32.lshift(x, 13))
	x = bit32.bxor(x, bit32.rshift(x, 17))
	x = bit32.bxor(x, bit32.lshift(x, 5))
	self.state = x
	return x
end

-- Float in [0, 1).
function ZipRng.next(self: ZipRng): number
	return self:nextUint() / 4294967296
end

-- Integer in [min, max], inclusive.
function ZipRng.int(self: ZipRng, min: number, max: number): number
	return min + math.floor(self:next() * (max - min + 1))
end

-- Shuffles a list in place (Fisher-Yates) and returns it.
function ZipRng.shuffle<T>(self: ZipRng, list: { T }): { T }
	for i = #list, 2, -1 do
		local j = self:int(1, i)
		list[i], list[j] = list[j], list[i]
	end
	return list
end

return ZipRng
