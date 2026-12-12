--!strict
-- Loads each game's save module (src/shared/Games/<Name>/<Name>Save.luau) and calls it safely.
-- Pure Luau (no Roblox APIs beyond script.Parent requires), used by Schema on server and client.
--
-- A game's save module exports (see docs/GAMES.md):
--   sanitizeCurrent(raw): any?    required; the board in progress, or nil if unusable
--   sanitizeExtra(raw): any?      optional; game-owned extra state
--   publicExtra(extra): any?      optional; the part of `extra` the partner may see
--   sanitizePublic(raw): any?     optional; cleans `public` when it arrives at the partner
--                                 (without it, the generic plain-data copy below is used)
--
-- Safety, because a bug in one game must never cost Leah her save:
--   * Modules load lazily (on first use, after Schema has finished loading, so a save module
--     may itself require Schema) and inside pcall. A module that fails to load or has no
--     sanitizeCurrent counts as unavailable.
--   * Every call is pcall'd; an error means "unusable" (nil).
--   * Whatever a module returns goes through `plain`: a copy holding only strings, finite
--     numbers, booleans and tables (arrays 1..n or string-keyed dictionaries), with depth and
--     size limits, so the DataStore can always store it and no blob grows huge.
--   * `restore` (used when loading a stored save) keeps a stored blob as plain data when the
--     game's module is unavailable, so a broken module doesn't erase her board in progress.

local Games = require(script.Parent.Parent.Config.Games)

local GameSaves = {}

GameSaves.MAX_DEPTH = 8
GameSaves.MAX_NODES = 2000 -- table entries in one blob
GameSaves.MAX_STRING = 2000 -- characters in one string
GameSaves.MAX_KEY = 100 -- characters in one dictionary key
GameSaves.MAX_CHARS = 16000 -- characters of strings and keys in one blob (about 16 KB)

export type SaveModule = {
	sanitizeCurrent: (raw: any) -> any?,
	sanitizeExtra: ((raw: any) -> any?)?,
	publicExtra: ((extra: any) -> any?)?,
	sanitizePublic: ((raw: any) -> any?)?,
}

-- Static requires (one per game) so Rojo, luau-lsp and tools/run_tests.sh can all follow them.
local loaders: { [string]: () -> any } = {
	leahdle = function()
		return require(script.Parent.Parent.Games.Leahdle.LeahdleSave) :: any
	end,
	hive = function()
		return require(script.Parent.Parent.Games.Hive.HiveSave) :: any
	end,
	zip = function()
		return require(script.Parent.Parent.Games.Zip.ZipSave) :: any
	end,
	pairs = function()
		return require(script.Parent.Parent.Games.Pairs.PairsSave) :: any
	end,
	memory = function()
		return require(script.Parent.Parent.Games.Memory.MemorySave) :: any
	end,
	samebrain = function()
		return require(script.Parent.Parent.Games.SameBrain.SameBrainSave) :: any
	end,
}

-- id -> module, or false when it couldn't be loaded.
local cache: { [string]: any } = {}

local function report(message: string)
	pcall(warn, "[GameSaves] " .. message) -- (the plain Luau CLI has no warn: stays silent)
end

-- The save module for a game, or nil if it's unknown or unavailable.
function GameSaves.module(id: string): SaveModule?
	local cached = cache[id]
	if type(cached) == "table" then
		return cached :: SaveModule
	elseif cached == false then
		return nil
	end
	local loader = loaders[id]
	if loader == nil or not Games.usesGameSave(id) then
		return nil
	end
	local ok, result = pcall(loader)
	if ok and type(result) == "table" and type(result.sanitizeCurrent) == "function" then
		cache[id] = result :: SaveModule
		return result :: SaveModule
	end
	local why = if ok then "it has no sanitizeCurrent" else tostring(result)
	report(`save module for '{id}' is unavailable: {why}`)
	cache[id] = false
	return nil
end

function GameSaves.available(id: string): boolean
	return GameSaves.module(id) ~= nil
end

-- Every game id that has a loader (used by tests to check the table stays complete).
function GameSaves.loaderIds(): { string }
	local ids = {}
	for id in loaders do
		table.insert(ids, id)
	end
	table.sort(ids)
	return ids
end

------------------------------------------------------------------------------------------------
-- Plain data

local function isArray(t: { [any]: any }): (boolean, number)
	local n = 0
	for k in t do
		if type(k) ~= "number" then
			return false, 0
		end
		n += 1
	end
	for i = 1, n do
		if t[i] == nil then
			return false, 0
		end
	end
	return true, n
end

-- Copies `value` keeping only storable data. Returns (copy, ok); ok is false when a limit was
-- hit (the caller then drops the whole blob rather than keep a half-copied one).
type Budget = { nodes: number, chars: number }

local function plainCopy(value: any, depth: number, budget: Budget): (any, boolean)
	local kind = type(value)
	if kind == "boolean" then
		return value, true
	elseif kind == "number" then
		if value ~= value or value == math.huge or value == -math.huge then
			return nil, true -- NaN / infinity can't be stored: drop the value
		end
		return value, true
	elseif kind == "string" then
		budget.chars -= #value
		if #value > GameSaves.MAX_STRING or budget.chars < 0 or utf8.len(value) == nil then
			return nil, false
		end
		return value, true
	elseif kind ~= "table" then
		return nil, true -- functions, userdata, Instances...: dropped
	end
	if depth > GameSaves.MAX_DEPTH then
		return nil, false
	end
	local out: { [any]: any } = {}
	local array, n = isArray(value)
	if array then
		for i = 1, n do
			budget.nodes -= 1
			if budget.nodes < 0 then
				return nil, false
			end
			local v, ok = plainCopy(value[i], depth + 1, budget)
			if not ok then
				return nil, false
			end
			if v == nil then
				v = false -- keep positions in an array (a hole would turn it into a dictionary)
			end
			out[i] = v
		end
		return out, true
	end
	for k, v in value do
		budget.nodes -= 1
		if budget.nodes < 0 then
			return nil, false
		end
		local key: string? = nil
		if type(k) == "string" then
			key = k
		elseif type(k) == "number" and k == k and k % 1 == 0 then
			key = tostring(k) -- mixed or sparse tables become string-keyed dictionaries
		end
		if key ~= nil then
			budget.chars -= #key
			if #key > GameSaves.MAX_KEY or budget.chars < 0 or utf8.len(key) == nil then
				return nil, false
			end
			local copy, ok = plainCopy(v, depth + 1, budget)
			if not ok then
				return nil, false
			end
			if copy ~= nil then
				out[key] = copy
			end
		end
	end
	return out, true
end

-- A storable copy of `value`, or nil if it is too big or too deep.
function GameSaves.plain(value: any): any?
	if value == nil then
		return nil
	end
	local ran, copy, ok = pcall(
		plainCopy,
		value,
		1,
		{ nodes = GameSaves.MAX_NODES, chars = GameSaves.MAX_CHARS }
	)
	if not ran or not ok then
		report("dropped a game blob that was too big or too deep")
		return nil
	end
	return copy
end

------------------------------------------------------------------------------------------------
-- Calls

-- Returns (cleaned value or nil, errored). `errored` is true only when the game's function threw
-- (as opposed to deliberately returning nil for an unusable blob); `restore` uses it.
local function call(id: string, name: string, raw: any): (any?, boolean)
	local module = GameSaves.module(id)
	if module == nil then
		return nil, false
	end
	local fn = (module :: any)[name]
	if type(fn) ~= "function" then
		return nil, false
	end
	local ok, result = pcall(fn, raw)
	if not ok then
		report(`{id}.{name} failed: {result}`)
		return nil, true
	end
	return GameSaves.plain(result), false
end

-- The board in progress, cleaned by the game, or nil if unusable / unknown game.
function GameSaves.sanitizeCurrent(id: string, raw: any): any?
	if raw == nil then
		return nil
	end
	return (call(id, "sanitizeCurrent", raw))
end

-- Game-owned extra state, or nil (also nil when the game has no sanitizeExtra).
function GameSaves.sanitizeExtra(id: string, raw: any): any?
	if raw == nil then
		return nil
	end
	return (call(id, "sanitizeExtra", raw))
end

-- What the partner may see of `extra` (nil when the game shares nothing).
function GameSaves.publicExtra(id: string, extra: any): any?
	if extra == nil then
		return nil
	end
	return (call(id, "publicExtra", extra))
end

-- Cleans a partner's `public` blob on arrival: the game's sanitizePublic if it has one,
-- otherwise the generic plain-data copy.
function GameSaves.sanitizePublic(id: string, raw: any): any?
	if raw == nil or not Games.usesGameSave(id) then
		return nil
	end
	local module = GameSaves.module(id)
	if module and type(module.sanitizePublic) == "function" then
		return (call(id, "sanitizePublic", raw))
	end
	return GameSaves.plain(raw)
end

-- For a stored save being loaded: `kind` is "current" or "extra". Cleans the blob with the
-- game's module; if the module is unavailable, keeps it as plain data so nothing is lost.
-- Likewise if the game's sanitize function THROWS on the stored blob (a bug in the game, not a
-- deliberate "unusable"): the blob is kept as plain data instead of being wiped, because the
-- cleaned save is written straight back to the DataStore and the loss would be permanent.
-- (Every stored blob already passed `plain` when it was saved, so it stays within limits.)
function GameSaves.restore(kind: string, id: string, raw: any): any?
	if raw == nil then
		return nil
	end
	if not GameSaves.available(id) then
		return GameSaves.plain(raw)
	end
	local name = if kind == "current" then "sanitizeCurrent" else "sanitizeExtra"
	local value, errored = call(id, name, raw)
	if errored then
		return GameSaves.plain(raw)
	end
	return value
end

-- Tests only: swap a module in (a table), mark it unavailable (false), or reload it (nil).
function GameSaves._setModule(id: string, module: any)
	cache[id] = module
end

return GameSaves
