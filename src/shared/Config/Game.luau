--!strict
-- Game-wide settings. Safe to edit.

local Game = {}

-- Only these Roblox accounts can play. Anyone else is removed on join (not in Studio).
Game.allowedUserIds = {
	[3236670365] = true, -- detonator_707 (Finley)
	[379541433] = true, -- 505Leah (Leah)
}

-- Studio test sessions normally let anyone in (test players have fake ids). Set this to true
-- to check the allowlist in Studio: Test > Start Test Session with a test player should get
-- kicked. Leave it false otherwise.
Game.allowlistInStudio = false

-- What each player is called in the game (on the Us card and in pop-ups).
Game.names = {
	[3236670365] = "Finley",
	[379541433] = "Leah",
}

-- The other player for a userId (the game is for exactly two people). Any account that isn't
-- Leah's (e.g. a Studio test player) gets Leah as its partner.
local LEAH = 379541433
local FINLEY = 3236670365
function Game.partnerOf(userId: number): number
	return if userId == LEAH then FINLEY else LEAH
end

-- The daily puzzle: the same board for both players each day.
Game.dailySize = 7
Game.dailyDifficulty = "medium"

Game.minSize = 5
Game.maxSize = 10
Game.defaultSize = 6
Game.hearts = 3

Game.autosaveSeconds = 30 -- server writes to DataStore at most this often
Game.sendDebounceSeconds = 2 -- client batches board saves

Game.longPressSeconds = 0.35

-- Shown once, the first time Leah opens the game: Finley's note.
Game.welcomeTitle = "Merry Christmas, Leah!"
Game.welcomeNote = "I love you so much and I hope you like this game I made you! Let me know if you "
	.. "would like any changes done to it ever and it'll be just for the both of us! I love you!"
	.. "\n\n- Finley"

-- Sound asset ids ("rbxassetid://123"). Leave "" for silence.
Game.sounds = {
	place = "rbxassetid://85597112048383",
	mark = "rbxassetid://89057115406665",
	clear = "rbxassetid://83771611911264",
	ruleBreak = "rbxassetid://129208480422339",
	regionFilled = "rbxassetid://92411676378912",
	solved = "rbxassetid://88321779967635",
	outOfHearts = "rbxassetid://85529913970742",
	button = "rbxassetid://135096725559084",
}
Game.soundVolume = 0.6

-- Background music: one looping track. Leave "" for no music. She can turn it off in Settings.
Game.music = "rbxassetid://91798961566630"
Game.musicVolume = 0.25 -- quieter than the sound effects

return Game
