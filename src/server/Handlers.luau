--!strict
-- What each RemoteEvent does to a player's save data. Pure logic (no Roblox APIs besides the
-- require below), so the tests can feed it junk payloads and check nothing bad gets stored.
--
-- Every handler takes the player's in-memory save (`data`), the payload the client sent, and the
-- current unix time, changes `data` in place, and returns true if anything changed (meaning the
-- save is "dirty" and should be written to the DataStore at the next autosave).
--
-- Never trust a payload: a client can send any value at all (nil, a number, a huge table...).
-- Schema's sanitize functions turn whatever arrives into a valid shape or reject it.

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Schema = require(Shared.Save.Schema)
local GameSaves = require(Shared.Save.GameSaves)
local Games = require(Shared.Config.Games)

local Handlers = {}

export type Handler = (data: Schema.Data, payload: any, now: number) -> boolean

-- SaveSettings(settings): replaces the whole settings table. A payload that isn't a table is
-- ignored, so a broken client can't reset Leah's settings to the defaults.
function Handlers.SaveSettings(data: Schema.Data, payload: any, _now: number): boolean
	if type(payload) ~= "table" then
		return false
	end
	data.settings = Schema.sanitizeSettings(payload)
	return true
end

-- SaveCurrent(current | false): `false` clears the board in progress; a table replaces it.
-- An unusable board (wrong size, bad marks...) is ignored and the old board is kept.
function Handlers.SaveCurrent(data: Schema.Data, payload: any, _now: number): boolean
	if payload == false then
		local changed = data.current ~= nil
		data.current = nil
		return changed
	end
	local current = Schema.sanitizeCurrent(payload)
	if current == nil then
		return false
	end
	data.current = current
	return true
end

-- RecordSolve({ seed, size, time }): adds the solve to stats and the recent list and clears
-- the board in progress. Schema.applySolve rejects bad values (it returns false both for "not a
-- best time" and "rejected", so we compare the solve count to know whether it was applied).
function Handlers.RecordSolve(data: Schema.Data, payload: any, now: number): boolean
	if type(payload) ~= "table" then
		return false
	end
	local before = data.stats.solved
	Schema.applySolve(data, payload, now)
	return data.stats.solved ~= before
end

-- MarkWelcomeSeen(): the welcome note has been read, don't show it on the next launch.
function Handlers.MarkWelcomeSeen(data: Schema.Data, _payload: any, _now: number): boolean
	if data.seenWelcome then
		return false
	end
	data.seenWelcome = true
	return true
end

------------------------------------------------------------------------------------------------
-- Hub games (every game except Leahdoku). Every payload is { game = id, ... }; an unknown id,
-- Leahdoku's id, or a payload that isn't a table is ignored.

-- The game's save for a valid payload, or nil.
local function gameSaveFor(data: Schema.Data, payload: any): (Schema.GameSave?, string)
	if type(payload) ~= "table" or not Games.usesGameSave(payload.game) then
		return nil, ""
	end
	local id: string = payload.game
	local g = data.games[id]
	if g == nil then
		g = Schema.defaultGameSave()
		data.games[id] = g
	end
	return g, id
end

-- SaveGameCurrent({ game, current }): `current = false` clears the game in progress; a table
-- replaces it after the game's sanitizeCurrent. An unusable blob is ignored (old one kept).
function Handlers.SaveGameCurrent(data: Schema.Data, payload: any, _now: number): boolean
	local g, id = gameSaveFor(data, payload)
	if g == nil then
		return false
	end
	if payload.current == false then
		local changed = g.current ~= nil
		g.current = nil
		return changed
	end
	local current = GameSaves.sanitizeCurrent(id, payload.current)
	if current == nil then
		return false
	end
	g.current = current
	return true
end

-- RecordGameResult({ game, daily?, time, won, score?, grid? }): stats, the day's first result,
-- clears the game in progress (Schema.applyGameResult). Junk results are ignored.
function Handlers.RecordGameResult(data: Schema.Data, payload: any, now: number): boolean
	if type(payload) ~= "table" then
		return false
	end
	local applied = Schema.applyGameResult(data, payload.game, payload, now)
	return applied
end

-- True when the day named by a RecordGameResult payload (`payload.daily`) already has a result
-- for that game. Main checks it before and after the handler so the partner's pop-up only says
-- "today's" for the day's FIRST result (the one that counts), never for a replay whose time
-- isn't the one stored.
function Handlers.hasDailyResult(data: Schema.Data, payload: any): boolean
	if type(payload) ~= "table" or not Games.usesGameSave(payload.game) then
		return false
	end
	if not Schema.isDayKey(payload.daily) then
		return false
	end
	local g = data.games[payload.game]
	return g ~= nil and g.daily[payload.daily] ~= nil
end

-- SaveGameExtra({ game, extra }): game-owned state through the game's sanitizeExtra.
-- `extra = false` clears it. Games without sanitizeExtra store nothing.
function Handlers.SaveGameExtra(data: Schema.Data, payload: any, _now: number): boolean
	local g, id = gameSaveFor(data, payload)
	if g == nil then
		return false
	end
	if payload.extra == false then
		local changed = g.extra ~= nil
		g.extra = nil
		return changed
	end
	local extra = GameSaves.sanitizeExtra(id, payload.extra)
	if extra == nil then
		return false
	end
	g.extra = extra
	return true
end

-- MarkGameHelpSeen({ game }): that game's how-to-play has been shown.
function Handlers.MarkGameHelpSeen(data: Schema.Data, payload: any, _now: number): boolean
	local g = gameSaveFor(data, payload)
	if g == nil or g.seenHelp then
		return false
	end
	g.seenHelp = true
	return true
end

-- Remote name -> handler. Main.server.luau connects one RemoteEvent per entry.
Handlers.events = {
	SaveSettings = Handlers.SaveSettings,
	SaveCurrent = Handlers.SaveCurrent,
	RecordSolve = Handlers.RecordSolve,
	MarkWelcomeSeen = Handlers.MarkWelcomeSeen,
	SaveGameCurrent = Handlers.SaveGameCurrent,
	RecordGameResult = Handlers.RecordGameResult,
	SaveGameExtra = Handlers.SaveGameExtra,
	MarkGameHelpSeen = Handlers.MarkGameHelpSeen,
} :: { [string]: Handler }

-- Copies a table and every table inside it. Used so the client (and the DataStore write) get a
-- snapshot that later changes to the live save can't affect.
local function copyValue(value: any): any
	if type(value) ~= "table" then
		return value
	end
	local copy = {}
	for k, v in value do
		copy[copyValue(k)] = copyValue(v)
	end
	return copy
end

function Handlers.deepCopy<T>(value: T): T
	return copyValue(value)
end

return Handlers
