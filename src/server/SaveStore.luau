--!strict
-- Reads and writes save data with Roblox's DataStoreService (a key-value store in the cloud).
-- One record per player: DataStore "LeahdokuSave_v1", key "u_<userId>". This module knows
-- nothing about Players; Main.server.luau decides when to load and save.
--
-- Safety rules:
--   * Everything read from the DataStore goes through Schema.sanitize.
--   * DataStore calls can fail (network, rate limits), so every call is wrapped in pcall and
--     retried a few times with a growing wait ("backoff").
--   * If a load fails we hand back default data so the game is still playable, but we REFUSE to
--     save for that player, so a failed load can never overwrite a real save with an empty one.
--   * Session lock: a server that loads a save writes its own `lock` id into the record and
--     keeps it fresh on every save; the final save on leave clears it. When the same account
--     joins another server (switching from phone to PC), Roblox removes it from the old one;
--     the new server waits for the old one's final save to clear the lock before loading, so
--     it never reads a copy that's about to be outdated. A server that finds its lock taken
--     over stops writing, so two servers can never overwrite each other back and forth.
--
-- Each successful load returns a Handle. Every save goes through that handle, so a player who
-- rejoins the same server gets a fresh handle that the old session's cleanup can't touch.

local DataStoreService = game:GetService("DataStoreService")
local HttpService = game:GetService("HttpService")
local RunService = game:GetService("RunService")
local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Schema = require(Shared.Save.Schema)

local SaveStore = {}

SaveStore.STORE_NAME = "LeahdokuSave_v1"
local MAX_TRIES = 3
local LOCK_STALE_SECONDS = 150 -- a lock not refreshed for this long belongs to a dead server
local LOCK_WAIT_SECONDS = 25 -- how long a new server waits for another server to let go
local LOCK_POLL_SECONDS = 2.5
local PEEK_CACHE_SECONDS = 20

local STUDIO_HINT = "In Studio: publish the place, then Home > Game Settings > Security > "
	.. "turn on 'Enable Studio Access to API Services'. Until then the game runs but nothing "
	.. "is saved."

export type Handle = {
	userId: number,
	lockId: string,
	canWrite: boolean, -- false once another server has taken the save over
}

local store: DataStore? = nil
local storeError = "unknown error"
local peekCache: { [number]: { at: number, summary: Schema.Summary?, savedAt: number } } = {}

local function keyFor(userId: number): string
	return "u_" .. tostring(userId)
end

-- GetDataStore itself errors when DataStores are unavailable (e.g. an unpublished place).
local function getStore(): DataStore?
	if store then
		return store
	end
	local ok, result = pcall(function()
		return DataStoreService:GetDataStore(SaveStore.STORE_NAME)
	end)
	if ok then
		store = result
		return result
	end
	storeError = tostring(result)
	return nil
end

-- Roblox gives each server a "budget" of DataStore requests that refills over time. If it is
-- empty, wait a little (up to ~5 s) instead of making a request that will be throttled.
local function waitForBudget(requestType: Enum.DataStoreRequestType)
	for _ = 1, 10 do
		local ok, budget = pcall(function()
			return DataStoreService:GetRequestBudgetForRequestType(requestType)
		end)
		if not ok or budget > 0 then
			return
		end
		task.wait(0.5)
	end
end

-- Errors that retrying won't fix (no API access in Studio, unpublished place).
local function isPermanent(err: string): boolean
	return string.find(err, "403", 1, true) ~= nil
		or string.find(err, "publish", 1, true) ~= nil
		or string.find(err, "StudioAccessToApis", 1, true) ~= nil
end

local function warnUnavailable(userId: number, err: string)
	warn(
		`[SaveStore] Could not load the save for user {userId}: {err}\n`
			.. `[SaveStore] Playing with default data and NOT saving this session. {STUDIO_HINT}`
	)
end

-- Returns the lock's (id, time, made-in-Studio).
local function lockOf(record: any): (string?, number, boolean)
	if type(record) == "table" and type(record.lock) == "table" then
		local id, at = record.lock.id, record.lock.at
		if type(id) == "string" and type(at) == "number" then
			return id, at, record.lock.studio == true
		end
	end
	return nil, 0, false
end

local function inStudio(): boolean
	local ok, result = pcall(function()
		return RunService:IsStudio()
	end)
	return ok and result == true
end

-- Loads a player's save and takes its session lock. Returns (data, handle). handle is nil when
-- the DataStore couldn't be read: `data` is then the defaults and nothing may be saved.
function SaveStore.load(userId: number): (Schema.Data, Handle?)
	local ds = getStore()
	if ds == nil then
		warnUnavailable(userId, storeError)
		return Schema.defaults(), nil
	end

	local lockId = HttpService:GenerateGUID(false)
	local studio = inStudio()
	local started = os.clock()
	local lastError = "unknown error"
	local failures = 0
	while true do
		waitForBudget(Enum.DataStoreRequestType.UpdateAsync)
		local heldByOther = false
		local loaded: any = nil
		local ok, err = pcall(function()
			ds:UpdateAsync(keyFor(userId), function(old: any)
				local now = os.time()
				local otherId, otherAt, otherStudio = lockOf(old)
				local waitedEnough = os.clock() - started >= LOCK_WAIT_SECONDS
				-- Studio's Stop button can end a test before its last save; one Studio test may
				-- take over another's lock right away (live servers always wait).
				local studioLeftover = studio and otherStudio
				if
					otherId
					and otherId ~= lockId
					and now - otherAt < LOCK_STALE_SECONDS
					and not waitedEnough
					and not studioLeftover
				then
					heldByOther = true
					return nil -- returning nil cancels the write
				end
				heldByOther = false
				loaded = old
				local record: any = if type(old) == "table" then old else {}
				record.lock = { id = lockId, at = now, studio = studio }
				return record
			end)
		end)
		if ok and not heldByOther then
			if os.clock() - started >= LOCK_WAIT_SECONDS then
				warn(`[SaveStore] User {userId}: took over a save lock that was never released.`)
			end
			return Schema.sanitize(loaded), { userId = userId, lockId = lockId, canWrite = true }
		end
		if ok then
			-- Another server still has this save (the same account just left it). Wait for its
			-- final save to finish and let go.
			task.wait(LOCK_POLL_SECONDS)
		else
			lastError = tostring(err)
			failures += 1
			if isPermanent(lastError) or failures >= MAX_TRIES then
				break
			end
			task.wait(2 ^ (failures - 1)) -- 1 s, then 2 s
		end
	end

	warnUnavailable(userId, lastError)
	return Schema.defaults(), nil
end

-- Writes a player's save through its handle. `final` releases the session lock (call it when
-- the player leaves). Returns true on success.
function SaveStore.save(handle: Handle, data: Schema.Data, final: boolean?): boolean
	if not handle.canWrite then
		warn(`[SaveStore] Not saving user {handle.userId}: another server has this save now.`)
		return false
	end
	local ds = getStore()
	if ds == nil then
		return false
	end

	-- The stored record is the sanitized save plus bookkeeping (savedAt, lock). Schema.sanitize
	-- ignores unknown fields, so loading it back gives a clean Schema.Data.
	local record: any = Schema.sanitize(data)
	local lostLock = false

	local lastError = "unknown error"
	for attempt = 1, MAX_TRIES do
		waitForBudget(Enum.DataStoreRequestType.UpdateAsync)
		local ok, err = pcall(function()
			-- UpdateAsync hands us the stored record and writes whatever we return. Roblox may
			-- call this function more than once, so it must not have other side effects.
			ds:UpdateAsync(keyFor(handle.userId), function(old: any)
				local otherId = lockOf(old)
				if otherId ~= nil and otherId ~= handle.lockId then
					lostLock = true
					return nil -- another server owns this save now: don't touch it
				end
				lostLock = false
				local now = os.time()
				record.savedAt = now
				record.lock = if final
					then nil
					else { id = handle.lockId, at = now, studio = inStudio() }
				return record
			end)
		end)
		if ok then
			if lostLock then
				handle.canWrite = false
				warn(
					`[SaveStore] User {handle.userId} is playing on another server; stopped saving here.`
				)
				return false
			end
			peekCache[handle.userId] = nil
			return true
		end
		lastError = tostring(err)
		if attempt < MAX_TRIES then
			task.wait(2 ^ (attempt - 1))
		end
	end

	warn(`[SaveStore] Saving user {handle.userId} failed after {MAX_TRIES} tries: {lastError}`)
	return false
end

-- Reads another player's save without locking or writing it, for the Us card. Returns
-- (summary or nil if they've never played / it can't be read, savedAt). Cached briefly.
function SaveStore.peek(userId: number): (Schema.Summary?, number)
	local cached = peekCache[userId]
	if cached and os.clock() - cached.at < PEEK_CACHE_SECONDS then
		return cached.summary, cached.savedAt
	end
	local ds = getStore()
	if ds == nil then
		return nil, 0
	end
	waitForBudget(Enum.DataStoreRequestType.GetAsync)
	local ok, result = pcall(function()
		return ds:GetAsync(keyFor(userId))
	end)
	if not ok then
		return nil, 0 -- not cached, so the next ask tries again
	end
	local raw = result :: any
	local summary = if type(raw) == "table" then Schema.summarize(Schema.sanitize(raw)) else nil
	local savedAt = if type(raw) == "table" and type(raw.savedAt) == "number"
		then raw.savedAt
		else 0
	peekCache[userId] = { at = os.clock(), summary = summary, savedAt = savedAt }
	return summary, savedAt
end

-- Drops the cached peek for a user (call when they just solved something).
function SaveStore.invalidatePeek(userId: number)
	peekCache[userId] = nil
end

return SaveStore
