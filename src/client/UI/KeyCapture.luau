--!strict
-- KeyCapture: reliable physical-keyboard input for the word games (Leahdle, Word hive) on PC.
--
-- Why this exists: Roblox's default PlayerModule binds some letters through
-- ContextActionService (the camera zooms with I and O) and sinks them, so a plain
-- UserInputService.InputBegan listener never sees those keys. Binding our own action at a
-- higher priority means the game gets every letter first while a word game is on screen;
-- unbinding on hide hands the keys back.
--
-- Usage:
--   KeyCapture.bind("LeahdleKeys", function(code: Enum.KeyCode): boolean
--       ... return true if the key was used (it is then sunk), false to let it pass on
--   end)
--   KeyCapture.unbind("LeahdleKeys")

local ContextActionService = game:GetService("ContextActionService")
local UserInputService = game:GetService("UserInputService")

local KeyCapture = {}

-- Above Enum.ContextActionPriority.High (3000), so it beats the PlayerModule's camera keys.
local PRIORITY = Enum.ContextActionPriority.High.Value + 100

local CODES: { Enum.KeyCode } = {
	Enum.KeyCode.Return,
	Enum.KeyCode.KeypadEnter,
	Enum.KeyCode.Backspace,
	Enum.KeyCode.Delete,
	Enum.KeyCode.Space,
}
for i = string.byte("A"), string.byte("Z") do
	local code = (Enum.KeyCode :: any)[string.char(i)]
	if code then
		table.insert(CODES, code)
	end
end

function KeyCapture.bind(name: string, handler: (code: Enum.KeyCode) -> boolean)
	ContextActionService:UnbindAction(name)
	ContextActionService:BindActionAtPriority(
		name,
		function(_action: string, inputState: Enum.UserInputState, input: InputObject)
			if inputState ~= Enum.UserInputState.Begin then
				return Enum.ContextActionResult.Pass
			end
			-- Typing in a TextBox (e.g. Roblox chat) must never feed the game.
			if UserInputService:GetFocusedTextBox() ~= nil then
				return Enum.ContextActionResult.Pass
			end
			local ok, used = pcall(handler, input.KeyCode)
			if not ok then
				warn(`[KeyCapture] {name} handler failed: {used}`)
			elseif used then
				return Enum.ContextActionResult.Sink
			end
			return Enum.ContextActionResult.Pass
		end,
		false, -- no on-screen touch button
		PRIORITY,
		table.unpack(CODES)
	)
end

function KeyCapture.unbind(name: string)
	ContextActionService:UnbindAction(name)
end

return KeyCapture
