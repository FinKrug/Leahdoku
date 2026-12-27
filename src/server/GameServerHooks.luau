--!strict
-- Optional server code for hub games: a ModuleScript named "<Screen>Server" in the GameServers
-- folder next to this module (src/server/GameServers/<Screen>Server.luau, where <Screen> is the
-- game's `screen` in Config/Games, e.g. SameBrainServer). Every hook is optional.
--
--   preparePublic(public, fromUserId, toUserId, viewerExtra?) -> any
--     Called before a game's `public` (from its save module's publicExtra) is sent to the other
--     player in GetPartner. May yield (e.g. TextService filtering). It gets its own copy.
--     `viewerExtra` is the receiving player's own `extra` for the game (read-only). If it
--     errors or takes longer than HOOK_TIMEOUT seconds, that game's `public` is sent as nil;
--     GetPartner itself never breaks. Not called when `public` is nil. If the module exists
--     but fails to load, `public` is sent as nil too (it may hold text that must be filtered).
--
--   shareAnswers(fromUserId, toUserId, extra)
--     Called while `fromUserId` is in this server: once after their save loads, and each time
--     they finish that game (before the partner hears about it). May yield; returns false to be
--     called again shortly. Same Brain filters
--     its answers here, because Roblox can't filter text whose author isn't in the server.
--
-- Modules are required once, at server start (loadAll), so their top-level setup runs early.

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Games = require(Shared.Config.Games)

local GameServerHooks = {}

local HOOK_TIMEOUT = 12 -- seconds (a first Same Brain filter pass may take a few)

-- Games whose `public` holds text a player typed, so Roblox requires it to be filtered before
-- the other player sees it. Their `public` is ONLY ever sent after their preparePublic hook ran:
-- if the hook module is missing (renamed, not synced by Rojo) or doesn't export preparePublic,
-- nil is sent instead of the raw, unfiltered answers.
GameServerHooks.MUST_PREPARE = { samebrain = true } :: { [string]: boolean }

-- game id -> module table, "none" when the game has no hook module, "broken" when it failed.
local cache: { [string]: any } = {}

local function folder(): Instance?
	return script.Parent:FindFirstChild("GameServers")
end

-- The hook module for a game (nil if none), and whether one exists but failed to load.
function GameServerHooks.module(gameId: string): (any?, boolean)
	local cached = cache[gameId]
	if cached == nil then
		local def = Games.byId[gameId]
		local hooks = folder()
		local inst = if def and hooks then hooks:FindFirstChild(def.screen .. "Server") else nil
		if inst == nil or not inst:IsA("ModuleScript") then
			cached = "none"
		else
			local ok, result = pcall(require, inst)
			if ok and type(result) == "table" then
				cached = result
			else
				warn(`[GameServerHooks] {inst.Name} failed to load: {result}`)
				cached = "broken"
			end
		end
		cache[gameId] = cached
	end
	if type(cached) == "table" then
		return cached, false
	end
	return nil, cached == "broken"
end

-- Requires every game's hook module that exists. Call once at server start.
-- Returns how many games have one.
function GameServerHooks.loadAll(): number
	local found = 0
	for _, id in Games.saveIds do
		if GameServerHooks.module(id) then
			found += 1
		end
	end
	return found
end

-- Runs a game's preparePublic hook (if any) on `public`. Returns what the hook returns, the
-- same `public` when the game has no hook, or nil on error / timeout.
function GameServerHooks.preparePublic(
	gameId: string,
	public: any,
	fromUserId: number,
	toUserId: number,
	viewerExtra: any?
): any?
	if public == nil then
		return nil
	end
	local module, broken = GameServerHooks.module(gameId)
	if broken then
		return nil
	end
	local hook = if module then module.preparePublic else nil
	if type(hook) ~= "function" then
		if GameServerHooks.MUST_PREPARE[gameId] then
			return nil -- never send unfiltered player text
		end
		return public
	end
	local state = { done = false, result = nil :: any }
	task.spawn(function()
		local ok, result = pcall(hook, public, fromUserId, toUserId, viewerExtra)
		if ok then
			state.result = result
		else
			warn(`[GameServerHooks] {gameId}.preparePublic failed: {result}`)
		end
		state.done = true
	end)
	local start = os.clock()
	while not state.done and os.clock() - start < HOOK_TIMEOUT do
		task.wait(0.05)
	end
	if not state.done then
		warn(`[GameServerHooks] {gameId}.preparePublic took too long; sending nothing`)
		return nil
	end
	return state.result
end

-- Passes every game's `public` in a summary (Schema.Summary) through its hook, all games at
-- once. `viewerGames` is `data.games` of the player who asked: each hook also gets that player's
-- own `extra` for its game (read-only). Changes `summary` in place, so give it a copy of anything
-- cached. Returns true when every hook finished in time.
function GameServerHooks.prepareSummary(
	summary: any,
	fromUserId: number,
	toUserId: number,
	viewerGames: any?
): boolean
	if type(summary) ~= "table" or type(summary.games) ~= "table" then
		return true
	end
	local pending = 0
	for id, game in summary.games do
		if type(game) == "table" and game.public ~= nil then
			pending += 1
			local own = if type(viewerGames) == "table" then viewerGames[id] else nil
			task.spawn(function()
				local ok, result = pcall(
					GameServerHooks.preparePublic,
					id,
					game.public,
					fromUserId,
					toUserId,
					if type(own) == "table" then own.extra else nil
				)
				game.public = if ok then result else nil
				pending -= 1
			end)
		end
	end
	local start = os.clock()
	while pending > 0 and os.clock() - start < HOOK_TIMEOUT + 1 do
		task.wait(0.05)
	end
	if pending > 0 then
		-- Shouldn't happen (each hook has its own timeout); never send a half-prepared blob.
		for _, game in summary.games do
			if type(game) == "table" then
				game.public = nil
			end
		end
		return false
	end
	return true
end

-- Runs one game's shareAnswers hook (if any). Yields; never errors. False = try again shortly.
function GameServerHooks.share(
	gameId: string,
	fromUserId: number,
	toUserId: number,
	games: any
): boolean
	local module = GameServerHooks.module(gameId)
	local g = if type(games) == "table" then games[gameId] else nil
	if module == nil or type(module.shareAnswers) ~= "function" or type(g) ~= "table" then
		return true
	end
	local ok, result = pcall(module.shareAnswers, fromUserId, toUserId, g.extra)
	if not ok then
		warn(`[GameServerHooks] {gameId}.shareAnswers failed: {result}`)
		return false
	end
	return result ~= false
end

-- Tests only: set a game's cached hook module (a table, "none" or "broken"), or nil to look it
-- up again.
function GameServerHooks._setModule(gameId: string, module: any)
	cache[gameId] = module
end

return GameServerHooks
