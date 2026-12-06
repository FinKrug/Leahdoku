--!strict
-- The character list for this device: sticker images plus live Roblox avatar headshots,
-- which settings are on, and which character goes on each region of a board.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Characters = require(Shared:WaitForChild("Config"):WaitForChild("Characters"))
local Rng = require(Shared:WaitForChild("Engine"):WaitForChild("Rng"))

export type Entry = { id: string, name: string, group: string, image: string }

local CharacterService = {}
CharacterService.__index = CharacterService

export type CharacterService = typeof(setmetatable(
	{} :: {
		data: any, -- DataClient (only `data.data.settings` is read)
		entries: { Entry },
		byId: { [string]: Entry },
	},
	CharacterService
))

local function headshot(userId: number): string
	return "rbxthumb://type=AvatarHeadShot&id=" .. string.format("%d", userId) .. "&w=420&h=420"
end

function CharacterService.new(data: any): CharacterService
	local entries: { Entry } = {}
	local byId: { [string]: Entry } = {}
	for _, c in Characters.list do
		local image = if c.userId then headshot(c.userId) else (c.image or "")
		local entry: Entry = { id = c.id, name = c.name, group = c.group, image = image }
		table.insert(entries, entry)
		byId[c.id] = entry
	end
	return setmetatable({ data = data, entries = entries, byId = byId }, CharacterService)
end

-- Loads every image in the background so pieces never pop in blank. Call once at startup.
function CharacterService.preload(self: CharacterService)
	local images: { any } = {}
	for _, e in self.entries do
		if e.image ~= "" then
			table.insert(images, e.image)
		end
	end
	task.spawn(function()
		local ContentProvider = game:GetService("ContentProvider")
		local ok, err = pcall(function()
			ContentProvider:PreloadAsync(images)
		end)
		if not ok then
			warn("[CharacterService] preload failed: " .. tostring(err))
		end
	end)
end

function CharacterService.all(self: CharacterService): { Entry }
	return table.clone(self.entries)
end

function CharacterService.get(self: CharacterService, id: string): Entry
	return self.byId[id] or self.byId[Characters.default] or self.entries[1]
end

function CharacterService.imageFor(self: CharacterService, id: string): string
	return self:get(id).image
end

function CharacterService._settings(self: CharacterService): any
	return self.data.data.settings
end

-- Ids that are switched on, in list order. Never empty: if everything is off, all are on.
function CharacterService.enabledIds(self: CharacterService): { string }
	local off: { [string]: boolean } = {}
	for _, id in self:_settings().disabled do
		off[id] = true
	end
	local ids: { string } = {}
	for _, e in self.entries do
		if not off[e.id] then
			table.insert(ids, e.id)
		end
	end
	if #ids == 0 then
		for _, e in self.entries do
			table.insert(ids, e.id)
		end
	end
	return ids
end

-- One character id per region (index = region id), deterministic for a seed.
function CharacterService.pickForBoard(
	self: CharacterService,
	seed: number,
	size: number
): { string }
	local settings = self:_settings()
	local mode: string = settings.pieceMode
	local result: { string } = {}

	if mode == "favorite" then
		local fav: string = settings.favorite
		local id = if self.byId[fav] then fav else self:get(fav).id
		for i = 1, size do
			result[i] = id
		end
		return result
	end

	local enabled = self:enabledIds()
	-- Salted so the picks don't mirror the puzzle generator's stream, and warmed up because
	-- xorshift's first few outputs from a small seed are tiny (every board would match).
	local rng = Rng.new(bit32.bxor(seed, 0x6C656168))
	for _ = 1, 8 do
		rng:nextUint()
	end
	if mode == "mixBoards" then
		local id = enabled[rng:int(1, #enabled)]
		for i = 1, size do
			result[i] = id
		end
		return result
	end

	-- "mixPieces" (and anything unexpected): a different character per region when possible.
	local pool = rng:shuffle(table.clone(enabled))
	for i = 1, size do
		result[i] = pool[(i - 1) % #pool + 1]
	end
	return result
end

return CharacterService
