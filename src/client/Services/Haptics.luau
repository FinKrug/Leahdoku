--!strict
-- One place for every buzz in the game. app.haptics:tap() when a piece is placed,
-- :thud() when a rule is broken, :celebrate() when a board is solved.
-- Phones report their vibration motor as Gamepad1. Some iPhones don't vibrate on
-- every iOS version, so every call is wrapped in pcall and failing quietly is fine.
-- Does nothing while the player has haptics turned off in Settings.

local HapticService = game:GetService("HapticService")

local INPUT = Enum.UserInputType.Gamepad1

local Haptics = {}
Haptics.__index = Haptics

export type Haptics = typeof(setmetatable({} :: { app: any }, Haptics))

function Haptics.new(app: any): Haptics
	return setmetatable({ app = app }, Haptics)
end

local function pulse(motor: Enum.VibrationMotor, strength: number, seconds: number)
	pcall(function()
		HapticService:SetMotor(INPUT, motor, strength)
	end)
	task.delay(seconds, function()
		pcall(function()
			HapticService:SetMotor(INPUT, motor, 0)
		end)
	end)
end

function Haptics._enabled(self: Haptics): boolean
	local data = self.app.data
	return not (data and data.data.settings.haptics == false)
end

function Haptics.tap(self: Haptics)
	if self:_enabled() then
		pulse(Enum.VibrationMotor.Small, 0.5, 0.04)
	end
end

function Haptics.thud(self: Haptics)
	if self:_enabled() then
		pulse(Enum.VibrationMotor.Large, 0.8, 0.12)
	end
end

function Haptics.celebrate(self: Haptics)
	if not self:_enabled() then
		return
	end
	for i = 0, 2 do
		task.delay(i * 0.12, function()
			pulse(Enum.VibrationMotor.Small, 0.7, 0.05)
		end)
	end
end

return Haptics
