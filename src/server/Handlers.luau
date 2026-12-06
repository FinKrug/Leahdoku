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

-- Remote name -> handler. Main.server.luau connects one RemoteEvent per entry.
Handlers.events = {
	SaveSettings = Handlers.SaveSettings,
	SaveCurrent = Handlers.SaveCurrent,
	RecordSolve = Handlers.RecordSolve,
	MarkWelcomeSeen = Handlers.MarkWelcomeSeen,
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
