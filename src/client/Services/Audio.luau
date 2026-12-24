--!strict
-- Sound effects. app.audio:play("place"). Silent when the sound id in Config/Game is ""
-- or when the player turned sound off. One Sound instance per name, reused.
-- Background music (Config/Game.music) loops the whole time, on its own Settings switch:
-- app.audio:updateMusic() starts or stops it to match the setting, with a short fade.

local SoundService = game:GetService("SoundService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local GameConfig =
	require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"):WaitForChild("Game"))

local Audio = {}
Audio.__index = Audio

local MUSIC_FADE = 1.2 -- seconds

export type Audio = typeof(setmetatable(
	{} :: { app: any, sounds: { [string]: Sound }, music: Sound?, musicOn: boolean },
	Audio
))

function Audio.new(app: any): Audio
	return setmetatable({ app = app, sounds = {}, music = nil, musicOn = false }, Audio)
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

-- Starts, stops or leaves the music alone so it matches settings.music.
function Audio.updateMusic(self: Audio)
	local data = self.app.data
	local on = GameConfig.music ~= "" and not (data and data.data.settings.music == false)
	if on == self.musicOn then
		return
	end
	self.musicOn = on
	local music = self.music
	if music == nil then
		local s = Instance.new("Sound")
		s.Name = "Leahdoku_music"
		s.SoundId = GameConfig.music
		s.Looped = true
		s.Volume = 0
		s.Parent = SoundService
		self.music = s
		music = s
	end
	local sound = music :: Sound
	if on and not sound.IsPlaying then
		sound:Play()
	end
	local fade = TweenService:Create(
		sound,
		TweenInfo.new(MUSIC_FADE, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut),
		{ Volume = if on then GameConfig.musicVolume else 0 }
	)
	fade.Completed:Once(function(state: Enum.PlaybackState)
		-- Fully faded out and still off: stop it (turning it on again starts it over).
		if state == Enum.PlaybackState.Completed and not self.musicOn then
			sound:Stop()
		end
	end)
	fade:Play()
end

return Audio
