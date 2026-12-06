--!strict
-- Sound effects. app.audio:play("place"). Silent when the sound id in Config/Game is ""
-- or when the player turned sound off. One Sound instance per name, reused.

local SoundService = game:GetService("SoundService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local GameConfig =
	require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"):WaitForChild("Game"))

local Audio = {}
Audio.__index = Audio

export type Audio = typeof(setmetatable({} :: { app: any, sounds: { [string]: Sound } }, Audio))

function Audio.new(app: any): Audio
	return setmetatable({ app = app, sounds = {} }, Audio)
end

function Audio.play(self: Audio, name: string)
	local data = self.app.data
	if data and data.data.settings.sound == false then
		return
	end
	local id = (GameConfig.sounds :: { [string]: string })[name]
	if id == nil or id == "" then
		return
	end
	local sound = self.sounds[name]
	if not sound then
		local s = Instance.new("Sound")
		s.Name = "Leahdoku_" .. name
		s.SoundId = id
		s.Volume = GameConfig.soundVolume
		s.Parent = SoundService
		self.sounds[name] = s
		sound = s
	end
	sound.TimePosition = 0
	sound:Play()
end

return Audio
