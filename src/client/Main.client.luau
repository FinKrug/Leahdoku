--!strict
-- Client entry point: hides the default Roblox UI, parks the camera, loads the save,
-- builds the app and shows the first screen. The game is pure 2D UI over a backdrop.

local Players = game:GetService("Players")
local StarterGui = game:GetService("StarterGui")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui") :: PlayerGui

-- Phone-first: lock to portrait on mobile.
playerGui.ScreenOrientation = Enum.ScreenOrientation.Portrait

-- Core GUI calls can fail while the CoreScripts are still starting, so retry for a bit.
local function retry(label: string, fn: () -> ())
	task.spawn(function()
		for _ = 1, 20 do
			if pcall(fn) then
				return
			end
			task.wait(0.25)
		end
		warn("[Main] gave up on " .. label)
	end)
end

for _, coreGui in
	{
		Enum.CoreGuiType.Backpack,
		Enum.CoreGuiType.PlayerList,
		Enum.CoreGuiType.Health,
		Enum.CoreGuiType.EmotesMenu,
	}
do
	retry(coreGui.Name, function()
		StarterGui:SetCoreGuiEnabled(coreGui, false)
	end)
end
-- There is no character to reset, so the menu's Reset button would only confuse.
retry("ResetButtonCallback", function()
	StarterGui:SetCore("ResetButtonCallback", false)
end)

-- A still camera looking at open sky; the backdrop covers it anyway.
local function parkCamera()
	local camera = workspace.CurrentCamera
	if not camera then
		return
	end
	camera.CameraType = Enum.CameraType.Scriptable
	local eye = Vector3.new(0, 5000, 0)
	camera.CFrame = CFrame.lookAt(eye, eye + Vector3.new(0, 0.2, -1))
	camera.FieldOfView = 70
end
parkCamera()
workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(parkCamera)
-- The default camera scripts may switch the type back once a character spawns.
player.CharacterAdded:Connect(function()
	task.defer(parkCamera)
end)

local App = require(script.Parent:WaitForChild("App"))
local app = App.new()

if app.data.data.seenWelcome then
	app.router:show("Home")
else
	app.router:show("Welcome")
end
