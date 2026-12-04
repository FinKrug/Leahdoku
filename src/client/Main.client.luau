--!strict
-- Client entry point: builds the UI and runs the game on the player's device.

local Players = game:GetService("Players")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui") :: PlayerGui

-- Phone-first: lock to portrait on mobile.
playerGui.ScreenOrientation = Enum.ScreenOrientation.Portrait

-- TODO (Phase 2, Playable): home screen, board UI, controls, win screen.
print("Leahdoku client started")
