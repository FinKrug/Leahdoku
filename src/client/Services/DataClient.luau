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
--
-- Hub games (docs/GAMES.md): gameSave(id), saveGameCurrent(id, current | false) (debounced),
-- recordGameResult(id, result) -> isBest, saveGameExtra(id, extra), markGameHelpSeen(id).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Net = require(Shared:WaitForChild("Net"))
local Schema = require(Shared:WaitForChild("Save"):WaitForChild("Schema"))
local GameConfig = require(Shared:WaitForChild("Config"):WaitForChild("Game"))
local Games = require(Shared:WaitForChild("Config"):WaitForChild("Games"))
local GameSaves = require(Shared:WaitForChild("Save"):WaitForChild("GameSaves"))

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
		_pendingGames: { [string]: boolean }, -- game id -> a debounced current is waiting
		_gameSendScheduled: { [string]: boolean },
		_partnerCache: { at: number, value: any }?, -- the last good getPartner answer
		_partnerFetching: boolean,
		_partnerGen: number, -- bumped by every PartnerSolved (see getPartner)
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
		_pendingGames = {},
		_gameSendScheduled = {},
		_partnerCache = nil,
		_partnerFetching = false,
		_partnerGen = 0,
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
			local cache = self._partnerCache
			if cache then
				cache.at = -math.huge -- stale now: the next getPartner(maxAge) asks again
			end
			self._partnerGen += 1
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
	for id, pending in self._pendingGames do
		if pending then
			self:_sendGameCurrent(id)
		end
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

------------------------------------------------------------------------------------------------
-- Hub games

-- The game's save (stats, daily results, current, extra, seenHelp). Always a table: defaults
-- for a game with nothing saved yet. Treat it as read-only; change it through the calls below.
function DataClient.gameSave(self: DataClient, id: string): Schema.GameSave
	local g = self.data.games[id]
	if g == nil then
		g = Schema.defaultGameSave()
		if Games.usesGameSave(id) then
			self.data.games[id] = g
		end
	end
	return g
end

function DataClient._sendGameCurrent(self: DataClient, id: string)
	self._pendingGames[id] = false
	local g = self.data.games[id]
	local current = if g then g.current else nil
	fire(self, "SaveGameCurrent", {
		game = id,
		current = if current ~= nil then current else false,
	})
end

-- Saves the game in progress (debounced like setCurrent), or clears it with false / nil.
-- The blob goes through the game's <Name>Save.sanitizeCurrent first; an unusable one is ignored.
function DataClient.saveGameCurrent(self: DataClient, id: string, current: any)
	if not Games.usesGameSave(id) then
		warn("[DataClient] saveGameCurrent: unknown game " .. tostring(id))
		return
	end
	self._changedLocally = true
	local g = self:gameSave(id)
	if current == nil or current == false then
		g.current = nil
		self._pendingGames[id] = false
		fire(self, "SaveGameCurrent", { game = id, current = false })
		return
	end
	local clean = GameSaves.sanitizeCurrent(id, current)
	if clean == nil then
		warn(`[DataClient] saveGameCurrent ignored an unusable {id} board`)
		return
	end
	g.current = clean
	self._pendingGames[id] = true
	if not self._gameSendScheduled[id] then
		self._gameSendScheduled[id] = true
		task.delay(GameConfig.sendDebounceSeconds, function()
			self._gameSendScheduled[id] = false
			if self._pendingGames[id] then
				self:_sendGameCurrent(id)
			end
		end)
	end
end

-- Records a finished game: { daily = day key?, time, won, score?, grid? }. Applies it locally
-- right away (stats, the day's first result, clears current) and tells the server, which
-- announces it to the other player. Returns true for a new best (score for scored games,
-- otherwise time). A result that can't be used is ignored (returns false).
function DataClient.recordGameResult(self: DataClient, id: string, result: any): boolean
	if type(result) ~= "table" then
		return false
	end
	self._changedLocally = true
	local payload = {
		game = id,
		daily = if Schema.isDayKey(result.daily) then result.daily else nil,
		time = result.time,
		won = result.won,
		score = result.score,
		grid = result.grid,
	}
	local applied, isBest = Schema.applyGameResult(self.data, id, payload, os.time())
	if not applied then
		warn(`[DataClient] recordGameResult ignored an unusable {tostring(id)} result`)
		return false
	end
	self._pendingGames[id] = false -- the result clears the board; don't send a stale one
	local clean = Schema.sanitizeGameResult(payload) :: Schema.GameResult
	fire(self, "RecordGameResult", {
		game = id,
		daily = payload.daily,
		time = clean.time,
		won = clean.won,
		score = clean.score,
		grid = clean.grid,
	})
	return isBest
end

-- Saves game-owned extra state (through the game's sanitizeExtra), or clears it with false.
function DataClient.saveGameExtra(self: DataClient, id: string, extra: any)
	if not Games.usesGameSave(id) then
		warn("[DataClient] saveGameExtra: unknown game " .. tostring(id))
		return
	end
	self._changedLocally = true
	local g = self:gameSave(id)
	if extra == nil or extra == false then
		g.extra = nil
		fire(self, "SaveGameExtra", { game = id, extra = false })
		return
	end
	local clean = GameSaves.sanitizeExtra(id, extra)
	if clean == nil then
		warn(`[DataClient] saveGameExtra ignored unusable {id} state`)
		return
	end
	g.extra = clean
	fire(self, "SaveGameExtra", { game = id, extra = clean })
end

-- The game's how-to-play has been shown (GameLobby opens it automatically until then).
function DataClient.markGameHelpSeen(self: DataClient, id: string)
	if not Games.usesGameSave(id) then
		return
	end
	local g = self:gameSave(id)
	if g.seenHelp then
		return
	end
	self._changedLocally = true
	g.seenHelp = true
	fire(self, "MarkGameHelpSeen", { game = id })
end

-- Asks the server for the other player's progress. Yields; returns nil if it can't be had.
-- { userId, name, online, savedAt, summary? (Schema.Summary, with games[id] = { stats, daily,
-- public? }) }
--
-- `maxAge` (seconds, optional): reuse the last answer if it is at least that fresh, so screens
-- that open one after another don't each ask (the server allows a few asks per 6 s). Asks that
-- overlap share one request. If an ask fails, the last good answer (if any) is returned.
function DataClient.getPartner(self: DataClient, maxAge: number?): any?
	local cache = self._partnerCache
	if maxAge and cache and os.clock() - cache.at < maxAge then
		return cache.value
	end
	if self._partnerFetching then
		local start = os.clock()
		while self._partnerFetching and os.clock() - start < 30 do
			task.wait(0.1)
		end
		local after = self._partnerCache
		return if after then after.value else nil
	end
	self._partnerFetching = true
	local gen = self._partnerGen
	local ok, answer = pcall(self._askPartner, self)
	self._partnerFetching = false
	if ok and answer ~= nil then
		-- If the partner finished something while this ask was in flight, the answer may predate
		-- it: keep it as the fallback, but stale, so the next getPartner(maxAge) asks again
		-- instead of reusing it for PARTNER_MAX_AGE.
		local at = if self._partnerGen == gen then os.clock() else -math.huge
		self._partnerCache = { at = at, value = answer }
		return answer
	end
	return if cache then cache.value else nil
end

function DataClient._askPartner(self: DataClient): any?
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

-- fn(payload) when the other player solves something. Leahdoku:
-- { userId, name, game = "leahdoku" (or nil), size, time, daily?, difficulty? }. A hub game:
-- { userId, name, game = id, time?, daily?, won, score? }.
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
