--!strict
-- A tiny "token bucket" rate limiter. Pure Luau (no Roblox APIs), so it can be unit tested.
--
-- Each key (we use the Player object) has a bucket that holds up to `maxCalls` tokens and
-- refills at `maxCalls` tokens per `perSeconds`. Every call spends one token; when the bucket
-- is empty the call is refused. That allows short bursts but caps the average rate, which keeps
-- a buggy (or modified) client from flooding the server with remote calls.

local RateLimit = {}
RateLimit.__index = RateLimit

type Bucket = { tokens: number, last: number }

export type Limiter = typeof(setmetatable(
	{} :: {
		maxCalls: number,
		refillPerSecond: number,
		clock: () -> number,
		buckets: { [any]: Bucket },
	},
	RateLimit
))

-- `clock` returns the current time in seconds. Leave it out in the game (it uses os.clock);
-- tests pass a fake clock so they can control time.
function RateLimit.new(maxCalls: number, perSeconds: number, clock: (() -> number)?): Limiter
	assert(maxCalls > 0 and perSeconds > 0, "RateLimit.new needs positive numbers")
	return setmetatable({
		maxCalls = maxCalls,
		refillPerSecond = maxCalls / perSeconds,
		clock = clock or os.clock,
		buckets = {},
	}, RateLimit)
end

-- Returns true if this call is allowed (and counts it), false if it should be dropped.
function RateLimit.allow(self: Limiter, key: any): boolean
	local now = self.clock()
	local bucket = self.buckets[key]
	if bucket == nil then
		bucket = { tokens = self.maxCalls, last = now }
		self.buckets[key] = bucket
	else
		local refill = (now - bucket.last) * self.refillPerSecond
		bucket.tokens = math.min(self.maxCalls, bucket.tokens + math.max(0, refill))
		bucket.last = now
	end
	if bucket.tokens >= 1 then
		bucket.tokens -= 1
		return true
	end
	return false
end

-- Drops a key's bucket (call when the player leaves so the table doesn't grow forever).
function RateLimit.forget(self: Limiter, key: any)
	self.buckets[key] = nil
end

return RateLimit
