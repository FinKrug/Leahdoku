--!strict
-- Every character that can appear as a piece.
-- `image` is an uploaded sticker (see tools/stickers/asset_ids.md).
-- `userId` is a Roblox account whose avatar headshot is loaded live in the game
-- (nothing uploaded, so no moderation). Never add photos of real people as images.
-- Rename `name` freely; it is only shown on the Characters screen.

export type Character = {
	id: string,
	name: string,
	group: string, -- "Chiikawa" | "Hamsters" | "Stickers" | "Us"
	image: string?, -- "rbxassetid://..."
	userId: number?,
}

local function img(id: number): string
	return "rbxassetid://" .. tostring(id)
end

local list: { Character } = {
	{ id = "chiikawa", name = "Chiikawa", group = "Chiikawa", image = img(86315844174391) },
	{ id = "hachiware", name = "Hachiware", group = "Chiikawa", image = img(124312385247132) },
	{ id = "usagi", name = "Usagi", group = "Chiikawa", image = img(87167693447031) },
	{ id = "momonga", name = "Momonga", group = "Chiikawa", image = img(100897475601698) },

	{ id = "hamster_tongue", name = "Blep", group = "Hamsters", image = img(111369799383266) },
	{ id = "hamster_blush_smile", name = "Blushy", group = "Hamsters", image = img(88771456996738) },
	{ id = "hamster_screaming", name = "Screamy", group = "Hamsters", image = img(83030781165250) },
	{ id = "hamster_smirk", name = "Smirk", group = "Hamsters", image = img(71904639782377) },
	{ id = "hamster_real_bow", name = "Bow", group = "Hamsters", image = img(84030697037852) },
	{ id = "hamster_tutu_wand", name = "Fairy", group = "Hamsters", image = img(89652233076461) },
	{ id = "hamster_unicorn_rainbow", name = "Unicorn Rider", group = "Hamsters", image = img(98927070177269) },
	{ id = "hamster_glasses", name = "Nerd", group = "Hamsters", image = img(87985560776747) },
	{ id = "hamster_pajamas_candle", name = "Sleepy", group = "Hamsters", image = img(99043750060644) },
	{ id = "hamster_batman", name = "Bat Hamster", group = "Hamsters", image = img(106070379752135) },
	{ id = "hamster_kissy_lashes", name = "Kissy", group = "Hamsters", image = img(79078225517752) },
	{ id = "hamster_laughing", name = "Laughing", group = "Hamsters", image = img(109820610460299) },
	{ id = "hamster_lollipop_hat", name = "Lollipop", group = "Hamsters", image = img(113422134986600) },
	{ id = "hamster_pink_cloud", name = "Oops", group = "Hamsters", image = img(83018968288982) },

	{ id = "sticker_01", name = "Toothy", group = "Stickers", image = img(133318167320706) },
	{ id = "sticker_03", name = "Alien", group = "Stickers", image = img(129720955293508) },
	{ id = "sticker_04", name = "Chihuahua", group = "Stickers", image = img(103410130272834) },
	{ id = "sticker_05", name = "Donkey", group = "Stickers", image = img(73708042115245) },
	{ id = "sticker_06", name = "Mable's pearly whites", group = "Stickers", image = img(138832175684621) },
	{ id = "sticker_07", name = "Donkey Grin", group = "Stickers", image = img(82291415944531) },
	{ id = "sticker_08", name = "Princess Monkey", group = "Stickers", image = img(126611654353483) },
	{ id = "sticker_09", name = "Avatar", group = "Stickers", image = img(120563207849629) },
	{ id = "sticker_11", name = "Echidna", group = "Stickers", image = img(134485583048177) },
	{ id = "sticker_12", name = "Donkey Wow", group = "Stickers", image = img(116192630440651) },

	{ id = "finley", name = "Finley", group = "Us", userId = 3236670365 }, -- detonator_707
	{ id = "leah", name = "Leah", group = "Us", userId = 379541433 }, -- 505Leah
}

local byId: { [string]: Character } = {}
for _, c in list do
	byId[c.id] = c
end

local Characters = {
	list = list,
	byId = byId,
	groups = { "Chiikawa", "Hamsters", "Stickers", "Us" },
	default = "chiikawa", -- shown when an image can't load
}

return Characters
