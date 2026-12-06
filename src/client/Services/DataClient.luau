--!strict
-- The client's copy of the save. Reads it once from the server, applies every change locally
-- right away (so the UI never waits on the network), and sends changes to the server.
--
-- `offline`: the server never answered, so this session runs on defaults.
-- `canSave`: false when offline OR when the server couldn't read the save. Then nothing is
-- sent at all (so a fresh-looking session can never overwrite her real progress), and Home
-- shows a "rejoin to try again" note.
--
-- Also: getPartner() asks for the other player's progress, and onPartnerSolved(fn) hears about
-- their solves while both are playing.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Net = require(Shared:WaitForChild("Net"))
local Schema = require(Shared:WaitForChild("Save"):WaitForChild("Schema"))
local GameConfig = require(Shared:WaitForChild("Config"):WaitForChild("Game"))

local REMOTES_TIMEOUT = 20 -- seconds to wait for the server to create its remotes
local INVOKE_TIMEOUT = 50 -- seconds to wait for one GetData answer (the server waits up to 40)
local ATTEMPTS = 4

export type Connection = { Connected: boolean, Disconnect: (self: Connection) -> () }

local DataClient = {}
DataClient.__index = DataClient

export type DataClient = typeof(setmetatable(
	{} :: {
		data: Schema.Data,
		offline: boolean,
		canSave: boolean,
		_partnerListeners: { [number]: (any) -> () },
		_listeners: { [number]: (Schema.Settings) -> () },
		_nextListener: number,
		_pendingCurrent: boolean,
		_sendScheduled: boolean,
		_changedLocally: boolean,
	},
	DataClient
))

local function remotesReady(): boolean
	local folder = ReplicatedStorage:FindFirstChild("Remotes")
	return folder ~= nil
end

-- Fires a RemoteEvent without ever yielding the caller; skipped when the server is missing.
local function send(name: string, ...: any)
	if not remotesReady() then
		return
	end
	local args = table.pack(...)
	task.spawn(function()
		local ok, err = pcall(function()
			Net.event(name):FireServer(table.unpack(args, 1, args.n))
		end)
		if not ok then
			warn("[DataClient] " .. name .. " failed: " .. tostring(err))
		end
	end)
end

-- Sends a change to the server, unless this session must not save (see canSave above).
local function fire(self: any, name: string, ...: any)
	if not self.canSave then
		return
	end
	send(name, ...)
end

-- One GetData call with a timeout. Returns (answered, result).
-- A call that times out keeps running; `onLate` gets its answer if it ever comes.
local function invokeOnce(onLate: (any) -> ()): (boolean, any)
	local state = { done = false, timedOut = false, result = nil :: any }
	task.spawn(function()
		local ok, res = pcall(function()
			return Net.func("GetData"):InvokeServer()
		end)
		state.result = if ok then res else nil
		state.done = true
		if not ok then
			warn("[DataClient] GetData failed: " .. tostring(res))
		end
		if state.timedOut and ok and type(res) == "table" and type(res.data) == "table" then
			onLate(res)
		end
	end)
	local start = os.clock()
	while not state.done and os.clock() - start < INVOKE_TIMEOUT do
		task.wait(0.05)
	end
	if not state.done then
		state.timedOut = true
		return false, nil
	end
	return true, state.result
end

function DataClient.new(): DataClient
	local self = setmetatable({
		data = Schema.defaults(),
		offline = true,
		canSave = false,
		_partnerListeners = {},
		_listeners = {},
		_nextListener = 0,
		_pendingCurrent = false,
		_sendScheduled = false,
		_changedLocally = false,
	}, DataClient)

	local function adopt(reply: any)
		self.data = Schema.sanitize(reply.data)
		self.offline = false
		self.canSave = reply.canSave == true
	end

	-- A late answer (after we gave up) is still welcome if nothing has changed locally yet.
	local function onLate(raw: any)
		if self.offline and not self._changedLocally then
			adopt(raw)
			self:_notify()
		end
	end

	if ReplicatedStorage:WaitForChild("Remotes", REMOTES_TIMEOUT) then
		for attempt = 1, ATTEMPTS do
			local answered, result = invokeOnce(onLate)
			if answered and type(result) == "table" and type(result.data) == "table" then
				adopt(result)
				break
			end
			if not answered then
				break -- the server is still busy; don't stack more calls on it
			end
			-- nil means "still loading" (or rate limited): ask again shortly.
			task.wait(attempt)
		end
	end
	if self.offline then
		warn("[DataClient] no save data from the server; playing on defaults, not saving")
	elseif not self.canSave then
		warn("[DataClient] the server couldn't read the save; not saving this session")
	end

	local remotes = ReplicatedStorage:FindFirstChild("Remotes")
	local partnerEvent = if remotes then remotes:FindFirstChild("PartnerSolved") else nil
	if partnerEvent and partnerEvent:IsA("RemoteEvent") then
		partnerEvent.OnClientEvent:Connect(function(payload: any)
			if type(payload) ~= "table" then
				return
			end
			for _, fn in self._partnerListeners do
				task.spawn(fn, payload)
			end
		end)
	end
	return self
end

function DataClient._notify(self: DataClient)
	local settings = self.data.settings
	for _, fn in self._listeners do
		task.spawn(fn, settings)
	end
end

function DataClient.onSettingsChanged(self: DataClient, fn: (Schema.Settings) -> ()): Connection
	self._nextListener += 1
	local key = self._nextListener
	self._listeners[key] = fn
	local conn = { Connected = true } :: any
	function conn.Disconnect(c: Connection)
		c.Connected = false
		self._listeners[key] = nil
	end
	return conn :: Connection
end

function DataClient.setSettings(self: DataClient, patch: { [string]: any })
	local previous: { [string]: any } = self.data.settings :: any
	local merged: { [string]: any } = table.clone(previous)
	for k, v in patch do
		merged[k] = v
	end
	-- sanitizeSettings swaps a bad value for its default; keep the previous value instead.
	local clean: { [string]: any } = Schema.sanitizeSettings(merged) :: any
	for k, v in patch do
		if type(v) ~= "table" and clean[k] ~= v then
			clean[k] = previous[k]
		end
	end
	self.data.settings = clean :: any
	self._changedLocally = true
	fire(self, "SaveSettings", self.data.settings)
	self:_notify()
end

function DataClient._sendCurrent(self: DataClient)
	self._pendingCurrent = false
	local current = self.data.current
	fire(self, "SaveCurrent", if current then current else false)
end

function DataClient.setCurrent(self: DataClient, current: Schema.Current?)
	self._changedLocally = true
	if current == nil then
		self.data.current = nil
		self._pendingCurrent = false
		fire(self, "SaveCurrent", false)
		return
	end
	local clean = Schema.sanitizeCurrent(current)
	if not clean then
		warn("[DataClient] setCurrent ignored an invalid board")
		return
	end
	self.data.current = clean
	self._pendingCurrent = true
	if not self._sendScheduled then
		self._sendScheduled = true
		task.delay(GameConfig.sendDebounceSeconds, function()
			self._sendScheduled = false
			if self._pendingCurrent then
				self:_sendCurrent()
			end
		end)
	end
end

function DataClient.flush(self: DataClient)
	if self._pendingCurrent then
		self:_sendCurrent()
	end
end

-- extra: { daily = day key?, difficulty = string? } (difficulty is only for the pop-up).
function DataClient.recordSolve(
	self: DataClient,
	seed: number,
	size: number,
	time: number,
	extra: { daily: string?, difficulty: string? }?
): boolean
	self._changedLocally = true
	local seconds = math.max(0, math.floor(time))
	local daily = if extra then extra.daily else nil
	local solve = { seed = seed, size = size, time = seconds, daily = daily }
	local isBest = Schema.applySolve(self.data, solve, os.time())
	self.data.current = nil
	self._pendingCurrent = false
	fire(self, "RecordSolve", {
		seed = seed,
		size = size,
		time = seconds,
		daily = daily,
		difficulty = if extra then extra.difficulty else nil,
	})
	return isBest
end

-- Asks the server for the other player's progress. Yields; returns nil if it can't be had.
-- { userId, name, online, savedAt, summary? (Schema.Summary) }
function DataClient.getPartner(self: DataClient): any?
	if self.offline or not remotesReady() then
		return nil
	end
	local ok, reply = pcall(function()
		return Net.func("GetPartner"):InvokeServer()
	end)
	if not ok or type(reply) ~= "table" or type(reply.userId) ~= "number" then
		return nil
	end
	return {
		userId = reply.userId,
		name = if type(reply.name) == "string" then reply.name else "Your person",
		online = reply.online == true,
		savedAt = if type(reply.savedAt) == "number" then reply.savedAt else 0,
		summary = Schema.sanitizeSummary(reply.summary),
	}
end

-- fn({ userId, name, size, time, daily?, difficulty? }) when the other player solves something.
function DataClient.onPartnerSolved(self: DataClient, fn: (any) -> ()): Connection
	self._nextListener += 1
	local key = self._nextListener
	self._partnerListeners[key] = fn
	local conn = { Connected = true } :: any
	function conn.Disconnect(c: Connection)
		c.Connected = false
		self._partnerListeners[key] = nil
	end
	return conn :: Connection
end

function DataClient.markWelcomeSeen(self: DataClient)
	self._changedLocally = true
	self.data.seenWelcome = true
	fire(self, "MarkWelcomeSeen")
end

return DataClient
