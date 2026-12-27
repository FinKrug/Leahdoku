--!strict
-- Server entry point. Runs once on Roblox's server when the game starts.
--
-- Jobs:
--   1. Create the remotes (the client <-> server "API", see docs/ARCHITECTURE.md).
--   2. Keep the game private: kick anyone not on Config.Game.allowedUserIds.
--   3. Load each player's save, keep it in memory, and update it when the client reports
--      changes (every payload is sanitized first, see Handlers.luau).
--   4. Write changed saves to the DataStore: every autosaveSeconds, when a player leaves, and
--      when the server shuts down. Leaving and shutdown saves release the session lock.
--   5. "Together" features: GetPartner returns the other player's progress for the Us card and
--      the Today hub, and every solve (Leahdoku or any hub game) is broadcast to all servers
--      (MessagingService) so the other player, if they're playing right now, gets a pop-up.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local MessagingService = game:GetService("MessagingService")

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Schema = require(Shared.Save.Schema)
local Net = require(Shared.Net)
local GameConfig = require(Shared.Config.Game)
local Games = require(Shared.Config.Games)

local SaveStore = require(script.Parent.SaveStore)
local Handlers = require(script.Parent.Handlers)
local RateLimit = require(script.Parent.RateLimit)
local GameServerHooks = require(script.Parent.GameServerHooks)

-- A load can take a while: waiting for another server to release the save (up to ~25 s) plus
-- DataStore retries. GetData waits this long, then tells the client to ask again.
local GET_DATA_TIMEOUT = 40
local LEAVING_WAIT_TIMEOUT = 30 -- seconds a rejoin waits for its own previous session's save
local KEEP_LOCK_FRESH_SECONDS = 90 -- re-save an idle profile this often to keep its lock fresh
local SOLVES_TOPIC = "LeahdokuSolves"
local SHUTDOWN_TIMEOUT = 25 -- seconds BindToClose waits for the final saves
local MAX_CALLS_PER_SECOND = 20 -- per remote, per player; extra calls are dropped
-- A finished game is written to the DataStore right away (then announced), at most this often.
local ANNOUNCE_SAVE_GAP = 6
local SHARE_DELAYS = { 0, 5, 15, 40 } -- seconds before each try at GameServerHooks.share on joining

-- A loaded player. `dirty` means the in-memory save has changes not yet in the DataStore.
type Profile = {
	userId: number,
	data: Schema.Data,
	handle: SaveStore.Handle?, -- nil if the load failed (then we never write, see SaveStore)
	dirty: boolean,
	saving: boolean,
	lastWrite: number, -- os.clock() of the last successful write (or the load)
	nextAnnounceSave: number, -- os.clock() before which no announce-save starts (see announce)
}

local profiles: { [Player]: Profile } = {}
local leavingSaves: { [number]: number } = {} -- userId -> final saves still running
local limiters: { RateLimit.Limiter } = {}

-- Pure 2D UI game: no avatar ever spawns, so nothing walks around or falls off the map.
Players.CharacterAutoLoads = false
Net.createAll()

----------------------------------------------------------------------------------------------
-- Saving

-- Writes one profile if it has unsaved changes. Only one write per profile at a time: a second
-- caller waits for the first to finish, then saves again only if more changes came in.
-- `final` (leaving / shutdown) always writes, to release the session lock.
local function saveProfile(profile: Profile, final: boolean?): boolean
	while profile.saving do
		task.wait(0.1)
	end
	local handle = profile.handle
	if handle == nil or not handle.canWrite then
		return true
	end
	if not profile.dirty and not final then
		return true
	end
	profile.saving = true
	profile.dirty = false -- changes made while the write is running set it back to true
	local ok = SaveStore.save(handle, Handlers.deepCopy(profile.data), final)
	if ok then
		profile.lastWrite = os.clock()
	else
		profile.dirty = true -- try again at the next autosave
	end
	profile.saving = false
	return ok
end

----------------------------------------------------------------------------------------------
-- Joining and leaving

local function isAllowed(player: Player): boolean
	-- Studio test sessions skip the allowlist (test players there have fake ids), unless
	-- Config.Game.allowlistInStudio is on.
	if RunService:IsStudio() and not GameConfig.allowlistInStudio then
		return true
	end
	return GameConfig.allowedUserIds[player.UserId] == true
end

local function onPlayerAdded(player: Player)
	if not isAllowed(player) then
		player:Kick("This game is private. 💌")
		return
	end

	-- If this account just left this server and its final save is still writing, wait for it,
	-- otherwise we could load the older copy. (The session lock covers other servers.)
	local waited = 0
	while leavingSaves[player.UserId] and waited < LEAVING_WAIT_TIMEOUT do
		waited += task.wait(0.2)
	end

	local data, handle = SaveStore.load(player.UserId)
	local profile: Profile = {
		userId = player.UserId,
		data = data,
		handle = handle,
		dirty = false,
		saving = false,
		lastWrite = os.clock(),
		nextAnnounceSave = 0,
	}
	if player.Parent ~= Players then
		-- Left while we were loading: give the lock straight back.
		saveProfile(profile, true)
		return
	end
	profiles[player] = profile
	-- Text of theirs that the partner may read gets prepared now, while they're here (Roblox may
	-- not be ready for a player who only just joined, so it's tried a few times).
	local partnerId = GameConfig.partnerOf(player.UserId)
	for _, id in Games.saveIds do
		task.spawn(function()
			for _, delay in SHARE_DELAYS do
				task.wait(delay)
				if
					profiles[player] ~= profile
					or GameServerHooks.share(id, player.UserId, partnerId, profile.data.games)
				then
					return
				end
			end
		end)
	end
end

local function onPlayerRemoving(player: Player)
	for _, limiter in limiters do
		limiter:forget(player)
	end
	local profile = profiles[player]
	if profile == nil then
		return
	end
	profiles[player] = nil
	leavingSaves[profile.userId] = (leavingSaves[profile.userId] or 0) + 1
	saveProfile(profile, true)
	local left = (leavingSaves[profile.userId] or 1) - 1
	leavingSaves[profile.userId] = if left > 0 then left else nil
end

----------------------------------------------------------------------------------------------
-- Remotes

local function newLimiter(): RateLimit.Limiter
	local limiter = RateLimit.new(MAX_CALLS_PER_SECOND, 1)
	table.insert(limiters, limiter)
	return limiter
end

-- GetData: the client calls this at startup. Waits for the profile to finish loading.
-- Answers { data, canSave }, or nil if it's still loading (the client then asks again).
-- canSave = false means the save couldn't be read: the client warns her and saves nothing.
do
	local limiter = newLimiter()
	Net.func("GetData").OnServerInvoke = function(player: Player): any
		if not limiter:allow(player) then
			return nil
		end
		local start = os.clock()
		while profiles[player] == nil and player.Parent == Players do
			if os.clock() - start > GET_DATA_TIMEOUT then
				warn(`[Main] {player.Name}'s save is still loading; the client will ask again`)
				return nil
			end
			task.wait(0.1)
		end
		local profile = profiles[player]
		if profile == nil then
			return nil -- player left
		end
		-- A copy, so nothing the network layer does can touch the live save.
		return { data = Handlers.deepCopy(profile.data), canSave = profile.handle ~= nil }
	end
end

-- Finds the loaded profile for a userId on this server, if any.
local function profileFor(userId: number): Profile?
	for _, profile in profiles do
		if profile.userId == userId then
			return profile
		end
	end
	return nil
end

-- GetPartner: the other player's progress for the Us card and the Today hub.
-- Answers { userId, name, online, savedAt, summary? }. summary is nil if they've never played.
-- summary.games[id].public goes through that game's preparePublic hook (GameServerHooks).
do
	local limiter = RateLimit.new(3, 6) -- a few asks per 6 s; each may read the DataStore
	table.insert(limiters, limiter)
	Net.func("GetPartner").OnServerInvoke = function(player: Player): any
		local viewer = profiles[player]
		if not limiter:allow(player) or viewer == nil then
			return nil
		end
		local partnerId = GameConfig.partnerOf(player.UserId)
		local reply: any = {
			userId = partnerId,
			name = GameConfig.names[partnerId] or "Your person",
			online = false,
			savedAt = 0,
			summary = nil,
		}
		local here = profileFor(partnerId)
		if here then
			reply.online = true
			reply.savedAt = os.time()
			reply.summary = Schema.summarize(here.data)
		else
			local summary, savedAt = SaveStore.peek(partnerId)
			-- A copy: the peek is cached, and the hooks below change the summary in place.
			reply.summary = if summary then Handlers.deepCopy(summary) else nil
			reply.savedAt = savedAt
		end
		if reply.summary then
			local ok, err = pcall(
				GameServerHooks.prepareSummary,
				reply.summary,
				partnerId,
				player.UserId,
				viewer.data.games
			)
			if not ok then
				warn(`[Main] preparing game summaries failed: {err}`)
				for _, g in reply.summary.games do
					g.public = nil
				end
			end
		end
		return reply
	end
end

-- Live solve pop-ups. Every solve is published to all servers; each server tells its players
-- whose partner just solved. Works in Studio too when API access is on; failures are harmless.
local partnerSolved = Net.event("PartnerSolved")

-- Message fields: u = userId, t = time, d = day key?, and for Leahdoku s = size, f = difficulty;
-- for a hub game g = game id, w = won, sc = score? (no `g` means Leahdoku, the original format).
local function onSolveMessage(message: any)
	local m = if type(message) == "table" then message.Data else nil
	if type(m) ~= "table" or type(m.u) ~= "number" then
		return
	end
	SaveStore.invalidatePeek(m.u)
	local payload: any
	if m.g ~= nil then
		if not Games.usesGameSave(m.g) then
			return -- a game this server doesn't know (e.g. an older server version)
		end
		local function whole(v: any): number?
			return if type(v) == "number" and v == v then math.clamp(math.floor(v), 0, 1e6) else nil
		end
		payload = {
			userId = m.u,
			name = GameConfig.names[m.u] or "Your person",
			game = m.g,
			time = whole(m.t),
			daily = if Schema.isDayKey(m.d) then m.d else nil,
			won = m.w ~= false,
			score = whole(m.sc),
		}
	else
		payload = {
			userId = m.u,
			name = GameConfig.names[m.u] or "Your person",
			game = "leahdoku",
			size = m.s,
			time = m.t,
			daily = m.d,
			difficulty = m.f,
		}
	end
	for player in profiles do
		if player.UserId ~= m.u and GameConfig.partnerOf(player.UserId) == m.u then
			partnerSolved:FireClient(player, payload)
		end
	end
end

task.spawn(function()
	local ok, err = pcall(function()
		MessagingService:SubscribeAsync(SOLVES_TOPIC, onSolveMessage)
	end)
	if not ok then
		warn(`[Main] Live solve pop-ups are off (MessagingService): {err}`)
	end
end)

local DIFFICULTY_SET = { easy = true, medium = true, hard = true }

-- The LeahdokuSolves message for a Leahdoku solve that was just recorded (or nil).
local function solveMessage(profile: Profile, payload: any): any?
	local solve = profile.data.recent[1]
	if not solve then
		return nil
	end
	local difficulty = if type(payload) == "table" and DIFFICULTY_SET[payload.difficulty]
		then payload.difficulty
		else nil
	return { u = profile.userId, s = solve.size, t = solve.time, d = solve.daily, f = difficulty }
end

-- The message for a hub game result that was just recorded (or nil). `newDaily`: this result
-- became that day's daily result (only then does the pop-up call it "today's").
local function gameResultMessage(profile: Profile, payload: any, newDaily: boolean): any?
	local result = Schema.sanitizeGameResult(payload)
	if result == nil or profile.data.games[payload.game] == nil then
		return nil
	end
	return {
		u = profile.userId,
		g = payload.game,
		t = result.time,
		d = if newDaily then payload.daily else nil,
		w = result.won,
		sc = result.score,
	}
end

-- Announces a finished game to every server. The other player's GetPartner reads this save
-- from the DataStore (SaveStore.peek, cached 20 s, and dropped when this message arrives), but
-- an ordinary autosave can be up to 30 s away: the pop-up would say "Leah solved today's Zip"
-- while her card still showed nothing, and Same Brain's waiting screen kept waiting for a
-- round that was only in this server's memory. So the save is written FIRST (an ordinary,
-- non-final save: the session lock works exactly as in the autosave), then the message goes
-- out. At most one such save per ANNOUNCE_SAVE_GAP seconds; a later one waits for the gap.
local function announce(player: Player, profile: Profile, message: any?)
	if message == nil then
		return
	end
	task.spawn(function()
		local gap = profile.nextAnnounceSave - os.clock()
		if gap > 0 then
			task.wait(gap)
		end
		if profiles[player] == profile then -- (after leaving, the final save takes care of it)
			profile.nextAnnounceSave = os.clock() + ANNOUNCE_SAVE_GAP
			if message.g ~= nil then
				-- First, so what the partner may read is ready when they see the new result.
				local partnerId = GameConfig.partnerOf(player.UserId)
				GameServerHooks.share(message.g, player.UserId, partnerId, profile.data.games)
			end
			saveProfile(profile, false)
		end
		local ok, err = pcall(function()
			MessagingService:PublishAsync(SOLVES_TOPIC, message)
		end)
		if not ok then
			warn(`[Main] Could not announce a finished game: {err}`)
		end
	end)
end

-- The RemoteEvents: SaveSettings, SaveCurrent, RecordSolve, MarkWelcomeSeen, and the hub's
-- SaveGameCurrent, RecordGameResult, SaveGameExtra, MarkGameHelpSeen (see Handlers.luau).
for name, handler in Handlers.events do
	local limiter = newLimiter()
	Net.event(name).OnServerEvent:Connect(function(player: Player, payload: any)
		if not limiter:allow(player) then
			return
		end
		local profile = profiles[player]
		if profile == nil then
			return -- not loaded yet (or already left)
		end
		local hadDaily = name == "RecordGameResult"
			and Handlers.hasDailyResult(profile.data, payload)
		local ok, changed = pcall(handler, profile.data, payload, os.time())
		if not ok then
			warn(`[Main] {name} from {player.Name} failed: {changed}`)
		elseif changed then
			profile.dirty = true
			if name == "RecordSolve" then
				announce(player, profile, solveMessage(profile, payload))
			elseif name == "RecordGameResult" then
				local newDaily = not hadDaily and Handlers.hasDailyResult(profile.data, payload)
				announce(player, profile, gameResultMessage(profile, payload, newDaily))
			end
		end
	end)
end

----------------------------------------------------------------------------------------------
-- Start

-- Games' optional server modules (src/server/GameServers), loaded early so their setup runs.
task.spawn(function()
	local ok, err = pcall(GameServerHooks.loadAll)
	if not ok then
		warn(`[Main] Game server hooks failed to load: {err}`)
	end
end)

Players.PlayerAdded:Connect(onPlayerAdded)
Players.PlayerRemoving:Connect(onPlayerRemoving)
for _, player in Players:GetPlayers() do -- anyone who joined before this script ran
	task.spawn(onPlayerAdded, player)
end

-- Autosave loop.
task.spawn(function()
	while true do
		task.wait(GameConfig.autosaveSeconds)
		for _, profile in profiles do
			if profile.handle and not profile.saving then
				-- An idle player is re-saved now and then so their session lock stays fresh.
				if os.clock() - profile.lastWrite > KEEP_LOCK_FRESH_SECONDS then
					profile.dirty = true
				end
				if profile.dirty then
					task.spawn(saveProfile, profile, false)
				end
			end
		end
	end
end)

-- The server is shutting down (last player left, or an update). Roblox gives us up to 30 s:
-- save everyone at the same time and wait for all of them (or 25 s, whichever is first).
game:BindToClose(function()
	local pending = 0
	for _, profile in profiles do
		pending += 1
		task.spawn(function()
			saveProfile(profile, true)
			pending -= 1
		end)
	end
	-- Also wait for final saves already running for players who just left. (When the last
	-- player leaves, PlayerRemoving has already taken them out of `profiles`, and the server
	-- would otherwise close before their save finished.)
	local start = os.clock()
	while (pending > 0 or next(leavingSaves) ~= nil) and os.clock() - start < SHUTDOWN_TIMEOUT do
		task.wait(0.1)
	end
end)

print("Leahdoku server started")
