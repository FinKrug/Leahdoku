--!strict
-- One place for every buzz in the game. Call Haptics.tap() when a piece is placed,
-- Haptics.thud() when a rule is broken, Haptics.celebrate() when a board is solved.
-- Phones report their vibration motor as Gamepad1. Some iPhones don't vibrate on
-- every iOS version, so every call is wrapped in pcall and failing quietly is fine.

local HapticService = game:GetService("HapticService")

local INPUT = Enum.UserInputType.Gamepad1

local Haptics = {}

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

function Haptics.tap()
	pulse(Enum.VibrationMotor.Small, 0.5, 0.04)
end

function Haptics.thud()
	pulse(Enum.VibrationMotor.Large, 0.8, 0.12)
end

function Haptics.celebrate()
	for i = 0, 2 do
		task.delay(i * 0.12, function()
			pulse(Enum.VibrationMotor.Small, 0.7, 0.05)
		end)
	end
end

return Haptics
