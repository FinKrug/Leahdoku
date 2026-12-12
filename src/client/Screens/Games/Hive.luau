--!strict
-- Word hive: make words from seven letters in a honeycomb; every word uses the center letter.
--
-- params: { daily = true }      today's hive (the same for both players)
--         { unlimited = true }  a fresh hive (her first 3 are small hives of everyday words)
--         { resume = true }     continues data.games.hive.current
--         { practice = true }   the PEACEFUL hive with coach bubbles (never saved or recorded)
--
-- Rules and the generator live in Shared/Games/Hive/HiveEngine (pure).
--
-- Recording (a hive has no single "solved" moment, and a day may hold only one result):
--   * Her running score lives in `current` (found words; the score is recomputed from them).
--   * The result is recorded ONCE per hive, when she taps "Done" or first reaches Genius:
--     { daily = day?, time, won = (score >= Nice threshold), score }.
--   * After Genius she can keep going for Queen Leah: `current` is saved again with
--     recorded = true. Later words still save, but nothing is recorded again; "Finish" then
--     just clears `current`.
--   * Reaching Nice shows a note that today's hive now counts as a win.
--   * `extra.done` keeps the words of her last finished daily so reopening it shows her list
--     (and the words she missed); `extra.parkedDaily` holds today's daily set aside while she
--     plays unlimited, so it is never lost (Review fix: was `extra.daily`; renamed so every
--     game parks its daily under the same name, which GameLobby reads).
--
-- Hexagons: three rounded rectangles (R x sqrt(3)R) rotated 0/60/120 degrees make a soft
-- flat-topped hexagon, with a darker copy underneath for depth. Taps go to an unrotated round
-- button inside each hex (rotated GuiObjects don't hit-test rotated).

local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Schema = require(Shared:WaitForChild("Save"):WaitForChild("Schema") :: ModuleScript)
local HiveFolder = Shared:WaitForChild("Games"):WaitForChild("Hive")
local HiveEngine = require(HiveFolder:WaitForChild("HiveEngine") :: ModuleScript)
local HiveSave = require(HiveFolder:WaitForChild("HiveSave") :: ModuleScript)

local Client = script.Parent.Parent.Parent
local GameShell = require(Client.UI.GameShell)
local Effects = require(Client.Game.Effects)

type Puzzle = HiveEngine.Puzzle

local GAME_ID = "hive"
local SQRT3 = math.sqrt(3)
local MAX_INPUT = 19
local RANK_ROW = 62
local FOUND_BAR = 46
local INPUT_ROW = 56
local WIDE = 700 -- content wider than this shows the word list beside the hive

local HONEY = Color3.fromRGB(255, 228, 168)
local HONEY_SHADOW = Color3.fromRGB(232, 190, 120)
local CENTER = Color3.fromRGB(255, 122, 167)
local CENTER_SHADOW = Color3.fromRGB(214, 86, 132)
local HONEY_TEXT = Color3.fromRGB(92, 58, 30)
local CENTER_HEX = "#FF6E9E"
local BAD_LETTER_HEX = "#C8B4C0"

local MONTHS = { "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" }

local REASONS: { [string]: string } = {
	short = "Too short",
	center = "Missing center letter",
	letters = "Only hive letters!",
	notword = "Not in word list",
	found = "Already found",
}

---------------------------------------------------------------------------------------------
-- Helpers

local function tween(inst: Instance, info: TweenInfo, goal: { [string]: any }): Tween
	local t = TweenService:Create(inst, info, goal)
	t:Play()
	return t
end

local function formatTime(seconds: number): string
	local s = math.max(0, math.floor(seconds))
	local h = s // 3600
	local m = (s % 3600) // 60
	if h > 0 then
		return string.format("%d:%02d:%02d", h, m, s % 60)
	end
	return string.format("%d:%02d", m, s % 60)
end

local function dayLabel(day: string): string
	local m = tonumber(string.sub(day, 6, 7)) or 1
	local d = tonumber(string.sub(day, 9, 10)) or 1
	return `{MONTHS[m] or ""} {d}`
end

local function plural(n: number, word: string): string
	return if n == 1 then `1 {word}` else `{n} {word}s`
end

local function praise(word: string, pangram: boolean): string
	if pangram then
		return "Pangram!"
	elseif #word >= 7 then
		return "Awesome!"
	elseif #word >= 5 then
		return "Nice!"
	end
	return "Good!"
end

export type Hex = {
	holder: Frame,
	body: Frame,
	letter: TextLabel,
	button: TextButton,
	scale: UIScale,
	parts: { Frame },
}

-- A soft flat-topped hexagon of circumradius r (its box is 2r x 2r), with a shadow copy.
local function makeHex(create: any, parent: Instance, r: number, color: Color3, shadow: Color3): Hex
	local holder: Frame = create("Frame", {
		Name = "Hex",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Size = UDim2.fromOffset(2 * r, 2 * r),
		Parent = parent,
	})
	local scale: UIScale = create("UIScale", { Parent = holder })
	local parts: { Frame } = {}
	local function layer(name: string, c: Color3, dy: number, z: number): Frame
		local body: Frame = create("Frame", {
			Name = name,
			BackgroundTransparency = 1,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.5, 0, 0.5, dy),
			Size = UDim2.fromScale(1, 1),
			ZIndex = z,
			Parent = holder,
		})
		for _, angle in { 0, 60, 120 } do
			local rect: Frame = create("Frame", {
				BackgroundColor3 = c,
				BorderSizePixel = 0,
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromScale(0.5, 0.5),
				Size = UDim2.fromScale(0.5, SQRT3 / 2), -- r x sqrt(3)r in a 2r box
				Rotation = angle,
				ZIndex = z,
				Parent = body,
			})
			create("UICorner", { CornerRadius = UDim.new(0.18, 0), Parent = rect })
			if name == "Body" then
				table.insert(parts, rect)
			end
		end
		return body
	end
	layer("Shadow", shadow, 4, 1)
	local body = layer("Body", color, 0, 2)
	local letter: TextLabel = create("TextLabel", {
		BackgroundTransparency = 1,
		Text = "",
		FontFace = Font.fromEnum(Enum.Font.FredokaOne),
		TextSize = math.floor(r * 0.8),
		TextColor3 = HONEY_TEXT,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(1, 1),
		ZIndex = 4,
		Parent = holder,
	})
	create("UIScale", { Parent = letter })
	local button: TextButton = create("TextButton", {
		Name = "Tap",
		BackgroundTransparency = 1,
		Text = "",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.82, 0.82),
		ZIndex = 5,
		Parent = holder,
	})
	return { holder = holder, body = body, letter = letter, button = button, scale = scale, parts = parts }
end

local function setHexColor(hex: Hex, color: Color3, info: TweenInfo?)
	for _, p in hex.parts do
		if info then
			tween(p, info, { BackgroundColor3 = color })
		else
			p.BackgroundColor3 = color
		end
	end
end

-- Positions of the 7 cells for hex radius r and gap g: center first, then around (flat-top
-- neighbors sit at 90, 30, -30, -90, -150, 150 degrees).
local function hivePositions(r: number, g: number): { Vector2 }
	local d = SQRT3 * r + g
	local out = { Vector2.new(0, 0) }
	for _, deg in { -90, -30, 30, 90, 150, 210 } do
		local a = math.rad(deg)
		table.insert(out, Vector2.new(math.cos(a) * d, math.sin(a) * d))
	end
	return out
end

---------------------------------------------------------------------------------------------
-- How to play

local HiveScreen = {}

-- A small honeycomb for the how-to demos; returns the hexes (center first).
local function demoHive(app: any, frame: Frame, letters: string, r: number): { Hex }
	local create = app.ui.create
	local holder: Frame = create("Frame", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.55),
		Size = UDim2.fromOffset(1, 1),
		Parent = frame,
	})
	local hexes: { Hex } = {}
	for i, pos in hivePositions(r, 3) do
		local isCenter = i == 1
		local hex = makeHex(create, holder, r, if isCenter then CENTER else HONEY, if isCenter
			then CENTER_SHADOW
			else HONEY_SHADOW)
		hex.holder.Position = UDim2.fromOffset(pos.X, pos.Y)
		hex.letter.Text = string.sub(letters, i, i)
		hex.letter.TextColor3 = if isCenter then Color3.new(1, 1, 1) else HONEY_TEXT
		hex.button.Visible = false
		table.insert(hexes, hex)
	end
	return hexes
end

local function demoWord(app: any, frame: Frame): TextLabel
	return app.ui.create("TextLabel", {
		BackgroundTransparency = 1,
		Text = "",
		RichText = true,
		FontFace = app.theme.fonts.heading,
		TextSize = 24,
		TextColor3 = app.theme.colors.text,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromScale(0.5, 0),
		Size = UDim2.new(1, 0, 0, 28),
		ZIndex = 6,
		Parent = frame,
	})
end

function HiveScreen.howToCards(app: any): { any }
	local letters = "APECFUL" -- center first, then around
	local function index(ch: string): number
		return (string.find(letters, ch, 1, true)) or 1
	end
	local function spell(frame: Frame, hexes: { Hex }, label: TextLabel, word: string)
		label.Text = ""
		for i = 1, #word do
			if not frame.Parent then
				return
			end
			local ch = string.sub(word, i, i)
			Effects.squish(hexes[index(ch)].holder, 0.85)
			local shown = string.sub(word, 1, i)
			label.Text = (string.gsub(shown, "A", `<font color="{CENTER_HEX}">A</font>`))
			task.wait(0.3)
		end
	end
	return {
		{
			title = "Make words",
			body = "Tap the letters to make words of four letters or more. "
				.. "You can use a letter more than once.",
			demo = function(frame: Frame)
				local hexes = demoHive(app, frame, letters, 19)
				local label = demoWord(app, frame)
				task.spawn(function()
					while frame.Parent do
						for _, w in { "PLACE", "APPLE" } do
							spell(frame, hexes, label, w)
							task.wait(1.1)
						end
					end
				end)
			end,
		},
		{
			title = "Always the center",
			body = "Every word has to use the pink letter in the middle. "
				.. "PEEL doesn't count here, but PALE does!",
			demo = function(frame: Frame)
				local hexes = demoHive(app, frame, letters, 19)
				local label = demoWord(app, frame)
				task.spawn(function()
					while frame.Parent do
						Effects.pop(hexes[1].holder, 0.7)
						spell(frame, hexes, label, "PALE")
						task.wait(1.4)
					end
				end)
			end,
		},
		{
			title = "Climb the ranks",
			body = "4-letter words score 1, longer words score a point per letter, and a word "
				.. "using all seven letters is a pangram (+7). Reach Nice to win the day; "
				.. "find every word to become Queen Leah!",
			demo = function(frame: Frame)
				local hexes = demoHive(app, frame, letters, 19)
				local label = demoWord(app, frame)
				task.spawn(function()
					while frame.Parent do
						spell(frame, hexes, label, "PEACEFUL")
						if not frame.Parent then
							return
						end
						label.Text = `<font color="{CENTER_HEX}">Pangram! +15</font>`
						Effects.pop(label, 0.6)
						for _, h in hexes do
							Effects.squish(h.holder, 0.9)
						end
						task.wait(1.8)
					end
				end)
			end,
		},
	}
end

---------------------------------------------------------------------------------------------
-- Screen

function HiveScreen.new(app: any)
	local theme = app.theme
	local colors = theme.colors
	local ui = app.ui
	local create = ui.create

	local screen: any = {}

	local state = {
		shown = false,
		token = 0,
		mode = "unlimited" :: string, -- "daily" | "unlimited" | "practice"
		day = nil :: string?,
		puzzle = nil :: Puzzle?,
		found = {} :: { string }, -- counted words, in the order found
		bonus = {} :: { string },
		foundSet = {} :: { [string]: boolean }, -- counted and bonus
		typed = "",
		hints = 0,
		hintWord = nil :: string?,
		recorded = false,
		finished = false,
		score = 0,
		rank = 1,
		listOpen = false,
		wide = false,
		inputConn = nil :: RBXScriptConnection?,
		messageThread = nil :: thread?,
		order = { 2, 3, 4, 5, 6, 7 } :: { number }, -- which outer letter sits in each outer hex
		hexRadius = 40,
	}

	local shell: any
	local onHint: () -> ()

	shell = GameShell.new(app, {
		id = GAME_ID,
		title = "Word hive",
		showTimer = true,
		onBack = function()
			screen.goBack()
		end,
		onHint = function()
			onHint()
		end,
	})
	screen.shell = shell
	screen.frame = shell.frame
	local content: Frame = shell.content
	shell.bottom.Size = UDim2.new(1, -24, 0, 60)

	-------------------------------------------------------------------------------------------
	-- Rank row: rank name, progress track with a dot per rank, Done button

	local rankRow: Frame = create("Frame", {
		Name = "Rank",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, RANK_ROW),
		Parent = content,
	})
	local rankName: TextLabel = create("TextLabel", {
		BackgroundTransparency = 1,
		Text = "Beginner",
		FontFace = theme.fonts.heading,
		TextSize = 20,
		TextColor3 = colors.text,
		TextXAlignment = Enum.TextXAlignment.Left,
		Position = UDim2.fromOffset(4, 2),
		Size = UDim2.fromOffset(110, 28),
		Parent = rankRow,
	})
	local rankNext: TextLabel = create("TextLabel", {
		BackgroundTransparency = 1,
		Text = "",
		FontFace = theme.fonts.body,
		TextSize = theme.textSize.small,
		TextColor3 = colors.textMuted,
		TextXAlignment = Enum.TextXAlignment.Left,
		Position = UDim2.fromOffset(4, 36),
		Size = UDim2.new(1, -110, 0, 20),
		Parent = rankRow,
	})
	local doneButton: TextButton = ui.button({
		text = "Done",
		style = "secondary",
		width = UDim.new(0, 84),
		height = theme.minTouch,
		textSize = 18,
		parent = rankRow,
		onClick = function()
			screen.onDone()
		end,
	})
	doneButton.AnchorPoint = Vector2.new(1, 0)
	doneButton.Position = UDim2.new(1, 0, 0, 0)

	local track: Frame = create("Frame", {
		Name = "Track",
		BackgroundColor3 = colors.backgroundAccent,
		BorderSizePixel = 0,
		Position = UDim2.new(0, 120, 0, 15),
		Size = UDim2.new(1, -224, 0, 4),
		Parent = rankRow,
	})
	ui.corner(track, UDim.new(1, 0))
	local trackFill: Frame = create("Frame", {
		BackgroundColor3 = CENTER,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(0, 1),
		Parent = track,
	})
	ui.corner(trackFill, UDim.new(1, 0))
	local rankDots: { Frame } = {}
	for i = 1, #HiveEngine.RANKS do
		local dot: Frame = create("Frame", {
			BackgroundColor3 = colors.backgroundAccent,
			BorderSizePixel = 0,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale((i - 1) / (#HiveEngine.RANKS - 1), 0.5),
			Size = UDim2.fromOffset(10, 10),
			Parent = track,
		})
		ui.corner(dot, UDim.new(1, 0))
		rankDots[i] = dot
	end
	local scoreBubble: TextLabel = create("TextLabel", {
		BackgroundColor3 = CENTER,
		Text = "0",
		FontFace = theme.fonts.heading,
		TextSize = 15,
		TextColor3 = Color3.new(1, 1, 1),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0, 0.5),
		Size = UDim2.fromOffset(30, 30),
		ZIndex = 3,
		Parent = track,
	})
	ui.corner(scoreBubble, UDim.new(1, 0))

	-------------------------------------------------------------------------------------------
	-- Found words: a bar (tap to open the list on phones) and the list itself

	local foundBar: TextButton = create("TextButton", {
		Name = "FoundBar",
		AutoButtonColor = false,
		BackgroundColor3 = colors.surface,
		Text = "",
		Position = UDim2.fromOffset(0, RANK_ROW),
		Size = UDim2.new(1, 0, 0, FOUND_BAR),
		ZIndex = 8,
		Parent = content,
	})
	ui.corner(foundBar, UDim.new(0, 14))
	ui.stroke(foundBar, colors.backgroundAccent, 2)
	local foundText: TextLabel = create("TextLabel", {
		BackgroundTransparency = 1,
		Text = "Your words will show up here",
		FontFace = theme.fonts.bold,
		TextSize = theme.textSize.small + 1,
		TextColor3 = colors.textMuted,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Position = UDim2.fromOffset(14, 0),
		Size = UDim2.new(1, -50, 1, 0),
		ZIndex = 9,
		Parent = foundBar,
	})
	local chevron: TextLabel = create("TextLabel", {
		BackgroundTransparency = 1,
		Text = "›",
		FontFace = theme.fonts.heading,
		TextSize = 30,
		TextColor3 = colors.textMuted,
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -12, 0.5, 0),
		Size = UDim2.fromOffset(24, 24),
		ZIndex = 9,
		Parent = foundBar,
	})
	ui.addPressEffect(foundBar)

	local listPanel: Frame = create("Frame", {
		Name = "WordList",
		BackgroundColor3 = colors.surface,
		Active = true, -- taps on the open list don't reach the hive underneath
		Visible = false,
		ZIndex = 7,
		Parent = content,
	})
	ui.corner(listPanel, UDim.new(0, 14))
	ui.stroke(listPanel, colors.backgroundAccent, 2)
	local listTitle: TextLabel = create("TextLabel", {
		BackgroundTransparency = 1,
		Text = "",
		FontFace = theme.fonts.bold,
		TextSize = theme.textSize.small + 1,
		TextColor3 = colors.textMuted,
		TextXAlignment = Enum.TextXAlignment.Left,
		Position = UDim2.fromOffset(14, 6),
		Size = UDim2.new(1, -28, 0, 26),
		ZIndex = 8,
		Parent = listPanel,
	})
	local listScroll: ScrollingFrame = create("ScrollingFrame", {
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(8, 34),
		Size = UDim2.new(1, -16, 1, -42),
		CanvasSize = UDim2.new(0, 0, 0, 0),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollBarThickness = 4,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		ZIndex = 8,
		Parent = listPanel,
	})
	create("UIGridLayout", {
		CellSize = UDim2.new(0.5, -6, 0, 30),
		CellPadding = UDim2.fromOffset(6, 2),
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = listScroll,
	})

	-------------------------------------------------------------------------------------------
	-- Play area: message, input word, honeycomb

	local playArea: Frame = create("Frame", {
		Name = "Play",
		BackgroundTransparency = 1,
		Parent = content,
	})
	local inputRow: Frame = create("Frame", {
		Name = "Input",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, INPUT_ROW),
		Parent = playArea,
	})
	create("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		HorizontalAlignment = Enum.HorizontalAlignment.Center,
		VerticalAlignment = Enum.VerticalAlignment.Center,
		Padding = UDim.new(0, 2),
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = inputRow,
	})
	local inputLabel: TextLabel = create("TextLabel", {
		BackgroundTransparency = 1,
		Text = "",
		RichText = true,
		FontFace = theme.fonts.heading,
		TextSize = 36,
		TextColor3 = colors.text,
		Size = UDim2.fromOffset(0, INPUT_ROW),
		AutomaticSize = Enum.AutomaticSize.X,
		LayoutOrder = 1,
		Parent = inputRow,
	})
	local caret: Frame = create("Frame", {
		BackgroundColor3 = CENTER,
		BorderSizePixel = 0,
		Size = UDim2.fromOffset(3, 36),
		LayoutOrder = 2,
		Parent = inputRow,
	})
	ui.corner(caret, UDim.new(1, 0))
	tween(
		caret,
		TweenInfo.new(0.55, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
		{ BackgroundTransparency = 1 }
	)

	local message: TextLabel = create("TextLabel", {
		Name = "Message",
		BackgroundColor3 = colors.text,
		Text = "",
		FontFace = theme.fonts.bold,
		TextSize = theme.textSize.body,
		TextColor3 = colors.primaryText,
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 0, -2),
		Size = UDim2.fromOffset(0, 38),
		AutomaticSize = Enum.AutomaticSize.X,
		Visible = false,
		ZIndex = 20,
		Parent = playArea,
	})
	ui.corner(message, UDim.new(1, 0))
	create("UIPadding", {
		PaddingLeft = UDim.new(0, 18),
		PaddingRight = UDim.new(0, 18),
		Parent = message,
	})

	local hintPill: TextButton = create("TextButton", {
		Name = "HintPill",
		AutoButtonColor = false,
		BackgroundColor3 = colors.surface,
		Text = "",
		FontFace = theme.fonts.bold,
		TextSize = theme.textSize.small + 1,
		TextColor3 = colors.text,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, INPUT_ROW),
		Size = UDim2.fromOffset(0, 32),
		AutomaticSize = Enum.AutomaticSize.X,
		Visible = false,
		ZIndex = 6,
		Parent = playArea,
	})
	ui.corner(hintPill, UDim.new(1, 0))
	ui.stroke(hintPill, CENTER, 2)
	create("UIPadding", {
		PaddingLeft = UDim.new(0, 14),
		PaddingRight = UDim.new(0, 14),
		Parent = hintPill,
	})

	local hiveFrame: Frame = create("Frame", {
		Name = "Hive",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Size = UDim2.fromOffset(1, 1),
		Parent = playArea,
	})
	local hexes: { Hex } = {}
	for i = 1, 7 do
		local isCenter = i == 1
		local hex = makeHex(create, hiveFrame, 40, if isCenter then CENTER else HONEY, if isCenter
			then CENTER_SHADOW
			else HONEY_SHADOW)
		hex.letter.TextColor3 = if isCenter then Color3.new(1, 1, 1) else HONEY_TEXT
		hexes[i] = hex
	end

	-------------------------------------------------------------------------------------------
	-- Bottom: Delete / Shuffle / Enter while playing; Unlimited / Back once finished

	local playButtons: Frame = create("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Parent = shell.bottom,
	})
	ui.list(playButtons, 12, true)
	local afterButtons: Frame = create("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Visible = false,
		Parent = shell.bottom,
	})
	ui.list(afterButtons, 12, true)

	local onLetter: (string) -> ()
	local onDelete: () -> ()
	local onEnter: () -> ()
	local onShuffle: () -> ()
	local startUnlimited: () -> ()
	local startDaily: () -> ()

	ui.button({
		text = "Delete",
		style = "secondary",
		width = UDim.new(1 / 3, -8),
		height = 56,
		textSize = 20,
		layoutOrder = 1,
		parent = playButtons,
		onClick = function()
			onDelete()
		end,
	})
	ui.button({
		text = "Shuffle",
		style = "secondary",
		width = UDim.new(1 / 3, -8),
		height = 56,
		textSize = 20,
		layoutOrder = 2,
		parent = playButtons,
		onClick = function()
			onShuffle()
		end,
	})
	ui.button({
		text = "Enter",
		style = "primary",
		width = UDim.new(1 / 3, -8),
		height = 56,
		textSize = 20,
		layoutOrder = 3,
		parent = playButtons,
		onClick = function()
			onEnter()
		end,
	})
	local afterPrimary = ui.button({
		text = "Play unlimited",
		style = "primary",
		width = UDim.new(0.5, -6),
		height = 56,
		textSize = 20,
		layoutOrder = 1,
		parent = afterButtons,
		onClick = function()
			startUnlimited()
		end,
	})
	ui.button({
		text = "Back",
		style = "secondary",
		width = UDim.new(0.5, -6),
		height = 56,
		textSize = 20,
		layoutOrder = 2,
		parent = afterButtons,
		onClick = function()
			screen.goBack()
		end,
	})

	-------------------------------------------------------------------------------------------
	-- Layout

	local function layoutHive(areaW: number, areaH: number)
		-- Honeycomb size for radius r and gap g: width 2(d cos30 + r), height 2d + sqrt(3) r,
		-- with d = sqrt(3) r + g.
		local g = 6
		local top = INPUT_ROW + (if hintPill.Visible then 34 else 6)
		local availH = areaH - top - 8
		local rByH = (availH - 2 * g) / (3 * SQRT3)
		local rByW = (areaW - 8 - 2 * g * 0.866) / (2 * 1.5 + 2) -- 2(d*0.866 + r) <= areaW
		local r = math.floor(math.clamp(math.min(rByH, rByW), 26, 58))
		state.hexRadius = r
		local positions = hivePositions(r, g)
		hiveFrame.Position = UDim2.fromOffset(areaW / 2, top + availH / 2 + 2)
		for i, hex in hexes do
			local pos = UDim2.fromOffset(positions[i].X, positions[i].Y)
			hex.holder.Size = UDim2.fromOffset(2 * r, 2 * r)
			hex.holder.Position = pos
			Effects.setRestPosition(hex.holder, pos)
			hex.letter.TextSize = math.floor(r * 0.82)
		end
	end

	local function layout()
		local size = content.AbsoluteSize
		local w, h = size.X, size.Y
		if w < 10 or h < 10 then
			return
		end
		state.wide = w >= WIDE
		local listTop = RANK_ROW + FOUND_BAR + 6
		if state.wide then
			-- Word list always open on the right.
			local listW = math.min(300, math.floor(w * 0.38))
			foundBar.Size = UDim2.new(0, listW, 0, FOUND_BAR)
			foundBar.Position = UDim2.new(1, -listW, 0, RANK_ROW)
			listPanel.Position = UDim2.new(1, -listW, 0, listTop)
			listPanel.Size = UDim2.new(0, listW, 1, -listTop)
			listPanel.Visible = true
			chevron.Visible = false
			playArea.Position = UDim2.fromOffset(0, RANK_ROW + 10)
			playArea.Size = UDim2.new(1, -listW - 16, 1, -(RANK_ROW + 10))
			layoutHive(w - listW - 16, h - RANK_ROW - 10)
		else
			foundBar.Size = UDim2.new(1, 0, 0, FOUND_BAR)
			foundBar.Position = UDim2.fromOffset(0, RANK_ROW)
			listPanel.Position = UDim2.fromOffset(0, listTop)
			listPanel.Size = UDim2.new(1, 0, 1, -listTop)
			listPanel.Visible = state.listOpen
			chevron.Visible = true
			chevron.Rotation = if state.listOpen then -90 else 90
			local playTop = RANK_ROW + FOUND_BAR + 34 -- room for the message above the word
			playArea.Position = UDim2.fromOffset(0, playTop)
			playArea.Size = UDim2.new(1, 0, 1, -playTop)
			layoutHive(w, h - playTop)
		end
	end
	content:GetPropertyChangedSignal("AbsoluteSize"):Connect(layout)

	-------------------------------------------------------------------------------------------
	-- Drawing

	local function showMessage(text: string, color: Color3?, seconds: number?)
		if state.messageThread and coroutine.status(state.messageThread) == "suspended" then
			task.cancel(state.messageThread)
		end
		message.Text = text
		message.BackgroundColor3 = color or colors.text
		message.TextTransparency = 0
		message.BackgroundTransparency = 0.05
		message.Visible = true
		Effects.pop(message, 0.6)
		state.messageThread = task.delay(seconds or 1.4, function()
			state.messageThread = nil
			local t = tween(message, theme.tween.normal, { TextTransparency = 1, BackgroundTransparency = 1 })
			t.Completed:Once(function()
				if message.TextTransparency >= 1 then
					message.Visible = false
				end
			end)
		end)
	end

	local function paintInput()
		local puzzle = state.puzzle
		local parts: { string } = {}
		for i = 1, #state.typed do
			local ch = string.sub(state.typed, i, i)
			if puzzle and ch == puzzle.center then
				table.insert(parts, `<font color="{CENTER_HEX}">{ch}</font>`)
			elseif puzzle and not string.find(puzzle.letters, ch, 1, true) then
				table.insert(parts, `<font color="{BAD_LETTER_HEX}">{ch}</font>`)
			else
				table.insert(parts, ch)
			end
		end
		inputLabel.Text = table.concat(parts)
		local len = #state.typed
		inputLabel.TextSize = if len > 14 then 26 elseif len > 10 then 30 else 36
		caret.Visible = not state.finished
	end

	local function paintLetters()
		local puzzle = state.puzzle
		if not puzzle then
			return
		end
		hexes[1].letter.Text = puzzle.center
		for i = 2, 7 do
			hexes[i].letter.Text = puzzle.outer[state.order[i - 1] - 1] or ""
		end
	end

	local function paintList()
		for _, child in listScroll:GetChildren() do
			if child:IsA("TextLabel") then
				child:Destroy()
			end
		end
		local puzzle = state.puzzle
		if not puzzle then
			return
		end
		local entries: { { word: string, kind: string } } = {}
		for _, w in state.found do
			table.insert(entries, { word = w, kind = "found" })
		end
		for _, w in state.bonus do
			table.insert(entries, { word = w, kind = "bonus" })
		end
		if state.finished then
			for _, w in puzzle.words do
				if not state.foundSet[w] then
					table.insert(entries, { word = w, kind = "missed" })
				end
			end
		end
		table.sort(entries, function(a, b)
			return a.word < b.word
		end)
		for i, e in entries do
			local isPangram = HiveEngine.isPangram(e.word) and e.kind ~= "bonus"
			local text = string.upper(string.sub(e.word, 1, 1)) .. string.lower(string.sub(e.word, 2))
			if e.kind == "bonus" then
				text ..= " (bonus)"
			end
			create("TextLabel", {
				BackgroundTransparency = 1,
				Text = text,
				FontFace = if isPangram then theme.fonts.heading else theme.fonts.body,
				TextSize = theme.textSize.body,
				TextColor3 = if e.kind == "missed" or e.kind == "bonus"
					then colors.textMuted
					elseif isPangram then CENTER
					else colors.text,
				TextTransparency = if e.kind == "missed" then 0.25 else 0,
				TextXAlignment = Enum.TextXAlignment.Left,
				LayoutOrder = i,
				ZIndex = 9,
				Parent = listScroll,
			})
		end
		local n = #state.found
		if state.finished then
			listTitle.Text = `You found {n} of {#puzzle.words} words · missed words in gray`
		else
			listTitle.Text = `You found {plural(n, "word")}`
				.. (if #state.bonus > 0 then ` + {#state.bonus} bonus` else "")
		end
		if n == 0 and #state.bonus == 0 and not state.finished then
			foundText.Text = "Your words will show up here"
			foundText.TextColor3 = colors.textMuted
		else
			-- Newest few words first, so she sees what she just found.
			local recent: { string } = {}
			for i = #state.found, math.max(1, #state.found - 5), -1 do
				local w = state.found[i]
				table.insert(recent, string.upper(string.sub(w, 1, 1)) .. string.lower(string.sub(w, 2)))
			end
			foundText.Text = `{plural(n, "word")}  ·  {table.concat(recent, "  ")}`
			foundText.TextColor3 = colors.text
		end
	end

	local function rankProgress(score: number, max: number): number
		-- Position along the track: ranks are evenly spaced dots; interpolate between them.
		local ranks = #HiveEngine.RANKS
		local r = HiveEngine.rankFor(score, max)
		if r >= ranks then
			return 1
		end
		local lo = HiveEngine.rankThreshold(r, max)
		local hi = HiveEngine.rankThreshold(r + 1, max)
		local within = if hi > lo then (score - lo) / (hi - lo) else 0
		return ((r - 1) + math.clamp(within, 0, 1)) / (ranks - 1)
	end

	local function paintRank(animate: boolean)
		local puzzle = state.puzzle
		if not puzzle then
			return
		end
		local max = puzzle.maxScore
		local r = HiveEngine.rankFor(state.score, max)
		state.rank = r
		rankName.Text = HiveEngine.rankName(r)
		local nextRank = r + 1
		if nextRank <= #HiveEngine.RANKS then
			local need = HiveEngine.rankThreshold(nextRank, max) - state.score
			rankNext.Text = `{plural(need, "point")} to {HiveEngine.rankName(nextRank)}`
		else
			rankNext.Text = "Every word found ♥"
		end
		scoreBubble.Text = tostring(state.score)
		local p = rankProgress(state.score, max)
		local info = if animate then theme.tween.pop else TweenInfo.new(0)
		tween(trackFill, info, { Size = UDim2.fromScale(p, 1) })
		tween(scoreBubble, info, { Position = UDim2.fromScale(p, 0.5) })
		for i, dot in rankDots do
			dot.BackgroundColor3 = if i <= r then CENTER else colors.backgroundAccent
		end
	end

	local function paintHint()
		local w = state.hintWord
		if w and not state.foundSet[w] and not state.finished then
			hintPill.Text = `Hint: starts with {string.sub(w, 1, 2)}… ({#w} letters)`
			hintPill.Visible = true
		else
			hintPill.Visible = false
		end
		local canHint = state.puzzle ~= nil
			and not state.finished
			and state.hints < HiveEngine.MAX_HINTS
			and #state.found < #(state.puzzle :: Puzzle).words
		shell:setHintEnabled(canHint)
	end

	local function paintAll()
		paintLetters()
		paintInput()
		paintList()
		paintRank(false)
		paintHint()
		playButtons.Visible = not state.finished
		afterButtons.Visible = state.finished
		doneButton.Visible = not state.finished
		afterPrimary.Text = if state.mode == "unlimited" then "New hive" else "Play unlimited"
		layout()
	end

	-------------------------------------------------------------------------------------------
	-- Saving and recording

	local function save()
		local puzzle = state.puzzle
		if not puzzle or state.mode == "practice" or state.finished then
			return
		end
		-- A recorded daily she keeps playing is saved as "extra" (see HiveSave).
		local extraMode = state.mode == "daily" and state.recorded
		app.data:saveGameCurrent(GAME_ID, {
			mode = if extraMode then "extra" else state.mode,
			day = if extraMode then nil else state.day,
			of = if extraMode then state.day else nil,
			seed = puzzle.seed,
			easy = puzzle.easy,
			found = table.clone(state.found),
			bonus = table.clone(state.bonus),
			hints = state.hints,
			elapsed = math.floor(shell:getElapsed()),
			recorded = state.recorded,
		})
	end

	local function extraTable(): { [string]: any }
		local e = app.data:gameSave(GAME_ID).extra
		local out: { [string]: any } = {}
		if type(e) == "table" then
			for k, v in e do
				out[k] = v
			end
		end
		return out
	end

	local function winThreshold(): number
		local puzzle = state.puzzle
		return if puzzle then HiveEngine.rankThreshold(HiveEngine.WIN_RANK, puzzle.maxScore) else 0
	end

	-- Keeps the words of a finished (or recorded) daily so reopening it can show them.
	local function saveDone()
		if state.mode ~= "daily" or not state.day then
			return
		end
		local extra = extraTable()
		extra.done = { day = state.day, found = table.clone(state.found) }
		-- Review fix: the stash is `parkedDaily` now (`daily` in older saves).
		local parked = extra.parkedDaily or extra.daily
		if type(parked) == "table" and (parked.day == state.day or parked.of == state.day) then
			extra.parkedDaily = nil
			extra.daily = nil
		end
		pcall(function()
			app.data:saveGameExtra(GAME_ID, extra)
		end)
	end

	-- Records this hive's one result (not for practice, never twice). Returns isBest.
	local function record(): boolean
		if state.recorded or state.mode == "practice" then
			return false
		end
		state.recorded = true
		local ok, best = pcall(function()
			return app.data:recordGameResult(GAME_ID, {
				daily = if state.mode == "daily" then state.day else nil,
				time = math.floor(shell:getElapsed()),
				won = state.score >= winThreshold(),
				score = state.score,
			})
		end)
		saveDone()
		return ok and best == true
	end

	-- The partner's daily hive result, as a line for the win card (yields).
	local function partnerLine(): string?
		if state.mode ~= "daily" or not state.day then
			return nil
		end
		local ok, partner = pcall(function()
			return app.data:getPartner()
		end)
		if not ok or not partner then
			return nil
		end
		local games = partner.summary and partner.summary.games
		local theirs = games and games[GAME_ID]
		local r = theirs and theirs.daily and theirs.daily[state.day]
		if not r then
			return `{partner.name} hasn't finished today's hive yet ♥`
		end
		local puzzle = state.puzzle
		local rank = if puzzle and r.score
			then " · " .. HiveEngine.rankName(HiveEngine.rankFor(r.score, puzzle.maxScore))
			else ""
		return `{partner.name}: {plural(r.score or 0, "point")}{rank}`
	end

	-- Ends play for this hive: shows the missed words and the after-game buttons.
	local function enterFinished()
		state.finished = true
		state.typed = ""
		state.hintWord = nil
		shell:setTimerRunning(false)
		if state.mode ~= "practice" then
			saveDone()
			app.data:saveGameCurrent(GAME_ID, false)
		end
		paintAll()
	end

	local function showSummary(isBest: boolean, title: string?)
		local puzzle = state.puzzle
		if not puzzle then
			return
		end
		local token = state.token
		task.spawn(function()
			local line = partnerLine()
			if state.token ~= token or not state.shown then
				return
			end
			local won = state.score >= winThreshold()
			local lines = {
				`{plural(state.score, "point")} · {HiveEngine.rankName(state.rank)}`,
				`{#state.found} of {#puzzle.words} words · {formatTime(shell:getElapsed())}`,
			}
			if isBest then
				table.insert(lines, "New best score! ♥")
			end
			if state.mode == "daily" then
				table.insert(lines, if won then "Today's hive counts as a win ♥" else "Reach Nice next time to win the day!")
			end
			shell:showWin({
				title = title or (if won then HiveEngine.rankName(state.rank) .. "!" else "Nice try!"),
				lines = lines,
				partnerLine = line,
				primary = {
					text = if state.mode == "unlimited" then "New hive" else "Play unlimited",
					onClick = function()
						startUnlimited()
					end,
				},
				secondary = {
					text = "See all words",
					onClick = function()
						if not state.wide then
							state.listOpen = true
							layout()
						end
					end,
				},
			})
		end)
	end

	-- Asked from the Done button (and by reaching Queen Leah).
	local function finishNow(title: string?)
		local isBest = record()
		enterFinished()
		app.audio:play("solved")
		app.haptics:celebrate()
		showSummary(isBest, title)
	end

	-------------------------------------------------------------------------------------------
	-- Coach (practice)

	local function coach()
		if state.mode ~= "practice" then
			return
		end
		local n = #state.found
		local hasPangram = state.foundSet[HiveEngine.PRACTICE_PANGRAM] == true
		local text: string
		if hasPangram then
			text = "A pangram! You've got it ♥ Find a few more, or tap Done when you're ready."
		elseif n == 0 then
			text = "Make words from these letters. Every word needs the pink middle letter, A. "
				.. "Tap P-A-L-E, then Enter."
		elseif n == 1 then
			text = "+1! Four-letter words are worth 1 point; longer words get a point per letter. "
				.. "Try PLACE."
		elseif n == 2 then
			text = "Letters can repeat! Try APPLE."
		else
			text = "One word uses all seven letters: a pangram, worth 7 extra! "
				.. "Hint: it's how a calm, quiet day feels."
		end
		shell:showCoach(text)
	end

	-------------------------------------------------------------------------------------------
	-- Input

	local function flyWord(word: string, points: number)
		-- The typed word floats up toward the list and fades; "+N" pops above the hive.
		local ghost: TextLabel = create("TextLabel", {
			BackgroundTransparency = 1,
			Text = word,
			FontFace = theme.fonts.heading,
			TextSize = 32,
			TextColor3 = CENTER,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.5, 0, 0, INPUT_ROW / 2),
			Size = UDim2.fromOffset(300, INPUT_ROW),
			ZIndex = 15,
			Parent = playArea,
		})
		tween(ghost, TweenInfo.new(0.5, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
			Position = UDim2.new(0.5, 0, 0, -60),
			TextTransparency = 1,
			TextSize = 18,
		}).Completed:Once(function()
			ghost:Destroy()
		end)
		local plus: TextLabel = create("TextLabel", {
			BackgroundColor3 = CENTER,
			Text = `+{points}`,
			FontFace = theme.fonts.heading,
			TextSize = 18,
			TextColor3 = Color3.new(1, 1, 1),
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.5, 0, 0, INPUT_ROW + 20),
			Size = UDim2.fromOffset(52, 30),
			ZIndex = 16,
			Parent = playArea,
		})
		ui.corner(plus, UDim.new(1, 0))
		Effects.pop(plus, 0.3)
		task.delay(0.55, function()
			if plus.Parent then
				tween(plus, theme.tween.slow, {
					Position = UDim2.new(0.5, 0, 0, INPUT_ROW - 10),
					BackgroundTransparency = 1,
					TextTransparency = 1,
				}).Completed:Once(function()
					plus:Destroy()
				end)
			end
		end)
	end

	local function celebrateHive(strong: boolean)
		for i, hex in hexes do
			task.delay((i - 1) * 0.04, function()
				Effects.squish(hex.holder, if strong then 0.8 else 0.9)
			end)
		end
		if strong then
			local center = hiveFrame.AbsolutePosition - content.AbsolutePosition
			Effects.heartBurst(content, UDim2.fromOffset(center.X, center.Y), 20, 180)
		end
	end

	local function onRankUp(old: number, new: number)
		local name = HiveEngine.rankName(new)
		Effects.pop(rankName, 0.6)
		Effects.pop(scoreBubble, 0.5)
		app.audio:play("regionFilled")
		if state.mode == "practice" then
			return
		end
		if old < HiveEngine.WIN_RANK and new >= HiveEngine.WIN_RANK and new < HiveEngine.GENIUS_RANK then
			local note = if state.mode == "daily" then "Nice! Today's hive counts ♥" else "Nice! That's a win ♥"
			task.delay(1.0, function()
				if state.shown then
					showMessage(note, CENTER, 2.4)
				end
			end)
		elseif new < HiveEngine.GENIUS_RANK then
			task.delay(0.9, function()
				if state.shown then
					showMessage(`{name}!`, CENTER, 1.6)
				end
			end)
		end
	end

	local function afterFind()
		local puzzle = state.puzzle :: Puzzle
		if #state.found >= #puzzle.words then
			-- Queen Leah: every word.
			local token = state.token
			task.delay(0.9, function()
				if state.token ~= token or not state.shown or state.finished then
					return
				end
				if state.mode == "practice" then
					screen.onDone()
				else
					finishNow("Queen Leah!")
				end
			end)
			return
		end
		if state.mode ~= "practice" and state.rank >= HiveEngine.GENIUS_RANK and not state.recorded then
			local isBest = record()
			save() -- keep playing allowed: current comes back with recorded = true
			app.haptics:celebrate()
			app.audio:play("solved")
			celebrateHive(true)
			local token = state.token
			task.delay(0.8, function()
				if state.token ~= token or not state.shown then
					return
				end
				local line = partnerLine()
				if state.token ~= token or not state.shown then
					return
				end
				local lines = {
					`{plural(state.score, "point")}`,
					(if state.mode == "daily" then "Today's hive is saved as a win. " else "")
						.. `{plural(#puzzle.words - #state.found, "word")} left for Queen Leah!`,
				}
				if isBest then
					table.insert(lines, "New best score! ♥")
				end
				shell:showWin({
					title = "Genius!",
					lines = lines,
					partnerLine = line,
					primary = {
						text = "Keep going",
						onClick = function()
							shell:setTimerRunning(true)
						end,
					},
					secondary = {
						text = "I'm done",
						onClick = function()
							enterFinished()
						end,
					},
				})
			end)
		end
	end

	onEnter = function()
		local puzzle = state.puzzle
		if not puzzle or state.finished or not state.shown then
			return
		end
		if state.typed == "" then
			return
		end
		local result = HiveEngine.check(puzzle, state.foundSet, state.typed)
		if result.ok then
			state.typed = ""
			paintInput()
			table.insert(state.found, result.word)
			state.foundSet[result.word] = true
			local oldRank = state.rank
			state.score += result.points
			paintRank(true)
			paintList()
			Effects.squish(foundBar, 0.94)
			flyWord(result.word, result.points)
			if result.pangram then
				showMessage("Pangram! ♥", CENTER, 2)
				celebrateHive(true)
				app.audio:play("solved")
				app.haptics:celebrate()
			else
				showMessage(praise(result.word, false), nil, 1.1)
				app.audio:play("place")
				app.haptics:tap()
			end
			if state.hintWord == result.word then
				state.hintWord = nil
			end
			paintHint()
			if state.rank > oldRank then
				onRankUp(oldRank, state.rank)
			end
			save()
			coach()
			afterFind()
		elseif result.bonus then
			state.typed = ""
			paintInput()
			table.insert(state.bonus, result.word)
			state.foundSet[result.word] = true
			paintList()
			showMessage("Bonus word! No points, but wow", nil, 1.8)
			app.audio:play("mark")
			app.haptics:tap()
			save()
		else
			Effects.shake(inputRow, 1.3)
			showMessage(REASONS[result.reason or "notword"] or "Not in word list", nil, 1.3)
			app.audio:play("ruleBreak")
			app.haptics:thud()
			local token = state.token
			task.delay(0.45, function()
				if state.token == token then
					state.typed = ""
					paintInput()
				end
			end)
		end
	end

	onLetter = function(ch: string)
		if not state.puzzle or state.finished or #state.typed >= MAX_INPUT then
			return
		end
		state.typed ..= ch
		paintInput()
		Effects.squish(inputLabel, 0.92)
		app.haptics:tap()
	end

	onDelete = function()
		if state.finished or #state.typed == 0 then
			return
		end
		state.typed = string.sub(state.typed, 1, #state.typed - 1)
		paintInput()
	end

	onShuffle = function()
		if not state.puzzle then
			return
		end
		local rng = Random.new()
		local order = state.order
		for i = #order, 2, -1 do
			local j = rng:NextInteger(1, i)
			order[i], order[j] = order[j], order[i]
		end
		app.audio:play("button")
		for i = 2, 7 do
			local hex = hexes[i]
			local s = hex.letter:FindFirstChildOfClass("UIScale") :: UIScale
			task.delay((i - 2) * 0.03, function()
				local t = tween(s, TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
					Scale = 0,
				})
				t.Completed:Once(function()
					paintLetters()
					tween(s, theme.tween.pop, { Scale = 1 })
				end)
			end)
		end
	end

	for i, hex in hexes do
		hex.button.MouseButton1Down:Connect(function()
			tween(hex.scale, theme.tween.fast, { Scale = 0.9 })
		end)
		local function release()
			tween(hex.scale, theme.tween.pop, { Scale = 1 })
		end
		hex.button.MouseButton1Up:Connect(release)
		hex.button.MouseLeave:Connect(release)
		hex.button.Activated:Connect(function()
			local puzzle = state.puzzle
			if not puzzle then
				return
			end
			local ch = if i == 1 then puzzle.center else puzzle.outer[state.order[i - 1] - 1]
			if ch then
				onLetter(ch)
				setHexColor(hex, (if i == 1 then CENTER else HONEY):Lerp(Color3.new(1, 1, 1), 0.35))
				setHexColor(hex, if i == 1 then CENTER else HONEY, theme.tween.normal)
			end
		end)
	end

	foundBar.Activated:Connect(function()
		if state.wide then
			return
		end
		state.listOpen = not state.listOpen
		layout()
		if state.listOpen then
			Effects.pop(listPanel, 0.92)
		end
	end)
	hintPill.Activated:Connect(function()
		hintPill.Visible = false
		layout()
	end)

	onHint = function()
		local puzzle = state.puzzle
		if not puzzle or state.finished or state.hints >= HiveEngine.MAX_HINTS then
			return
		end
		if state.hintWord and not state.foundSet[state.hintWord] then
			-- Still working on the last one: just show it again.
			paintHint()
			Effects.pop(hintPill, 0.6)
			layout()
			return
		end
		local w = HiveEngine.hintWord(puzzle, state.foundSet)
		if not w then
			return
		end
		state.hints += 1
		state.hintWord = w
		paintHint()
		Effects.pop(hintPill, 0.6)
		layout()
		app.audio:play("place")
		app.haptics:tap()
		save()
	end

	function screen.onDone()
		local puzzle = state.puzzle
		if not puzzle or state.finished then
			return
		end
		if state.mode == "practice" then
			shell:showCoach(nil)
			shell:showWin({
				title = "You're ready!",
				lines = {
					`{plural(state.score, "point")} · {HiveEngine.rankName(state.rank)}`,
					"Every day there's a new hive to share, plus as many extra ones as you like.",
				},
				primary = {
					text = "Play today's hive",
					onClick = function()
						startDaily()
					end,
				},
				secondary = {
					text = "Back",
					onClick = function()
						screen.goBack()
					end,
				},
			})
			return
		end
		if state.recorded then
			-- Already saved at Genius; she's finished hunting for more.
			enterFinished()
			showSummary(false, nil)
			return
		end
		local need = winThreshold() - state.score
		local body = `You have {plural(state.score, "point")} ({HiveEngine.rankName(state.rank)}).`
		if need > 0 then
			body ..= ` {plural(need, "more point")} would reach Nice and make it a win.`
		end
		shell:showMessage({
			title = if state.mode == "daily" then "Done for today?" else "Finish this hive?",
			body = body,
			primary = {
				text = "Finish",
				onClick = function()
					finishNow(nil)
				end,
			},
			secondary = {
				text = "Keep playing",
				onClick = function()
					shell:setTimerRunning(true)
				end,
			},
		})
	end

	-------------------------------------------------------------------------------------------
	-- Starting hives

	local function begin(mode: string, day: string?, puzzle: Puzzle, saved: any?)
		state.token += 1
		state.mode = mode
		state.day = day
		state.puzzle = puzzle
		state.typed = ""
		state.hintWord = nil
		state.finished = false
		state.listOpen = false
		state.order = { 2, 3, 4, 5, 6, 7 }
		state.found = {}
		state.bonus = {}
		state.foundSet = {}
		state.hints = 0
		state.recorded = false
		if type(saved) == "table" then
			-- Only words that really belong to this hive come back.
			for _, w in saved.found or {} do
				if puzzle.wordSet[w] and not state.foundSet[w] then
					table.insert(state.found, w)
					state.foundSet[w] = true
				end
			end
			for _, w in saved.bonus or {} do
				if not state.foundSet[w] and not puzzle.wordSet[w] then
					table.insert(state.bonus, w)
					state.foundSet[w] = true
				end
			end
			state.hints = tonumber(saved.hints) or 0
			state.recorded = saved.recorded == true
		end
		state.score = HiveEngine.scoreOf(state.found)
		state.rank = HiveEngine.rankFor(state.score, puzzle.maxScore)
		shell:hideOverlay()
		shell:showCoach(nil)
		message.Visible = false
		if mode == "daily" and day then
			shell:setTitle(`Word hive · {dayLabel(day)}`)
		elseif mode == "practice" then
			shell:setTitle("Word hive · practice")
		else
			shell:setTitle(if puzzle.easy then "Word hive · easy" else "Word hive")
		end
		doneButton.Text = if mode == "practice" then "Done" elseif state.recorded then "Finish" else "Done"
		shell:setElapsed(if type(saved) == "table" then tonumber(saved.elapsed) or 0 else 0)
		paintAll()
		-- Hexes pop in from the center outward.
		for i, hex in hexes do
			hex.scale.Scale = 0
			task.delay(if i == 1 then 0 else 0.08 + (i - 2) * 0.04, function()
				tween(hex.scale, theme.tween.pop, { Scale = 1 })
			end)
		end
		shell:setTimerRunning(true)
		coach()
	end

	local function stashDailyIfNeeded()
		-- Review fix: only today's hive is parked (as `parkedDaily`, the name every game uses),
		-- so a stale one can't push out today's; one from a past day would be dropped anyway.
		local cur = app.data:gameSave(GAME_ID).current
		local today = Schema.dayKey(os.time())
		local isToday = type(cur) == "table"
			and ((cur.mode == "daily" and cur.day == today) or (cur.mode == "extra" and cur.of == today))
		if isToday then
			local extra = extraTable()
			extra.parkedDaily = cur
			extra.daily = nil
			pcall(function()
				app.data:saveGameExtra(GAME_ID, extra)
			end)
		end
	end

	startUnlimited = function()
		stashDailyIfNeeded()
		local g = app.data:gameSave(GAME_ID)
		local easy = g.stats.played < 3
		local seed = Random.new():NextInteger(1, 2 ^ 31 - 1)
		begin("unlimited", nil, HiveEngine.generate(seed, easy), nil)
		save()
	end

	-- Today's hive is already finished: show it with her words and the ones she missed.
	local function showDoneDaily(day: string, puzzle: Puzzle)
		local g = app.data:gameSave(GAME_ID)
		local extra = g.extra
		local saved = nil
		if type(extra) == "table" and type(extra.done) == "table" and extra.done.day == day then
			saved = { found = extra.done.found }
		end
		begin("daily", day, puzzle, saved)
		local result = g.daily[day]
		state.recorded = true
		state.finished = true
		shell:setTimerRunning(false)
		shell:setElapsed(if result then result.time else 0)
		if result and result.score and #state.found == 0 then
			state.score = result.score
			state.rank = HiveEngine.rankFor(result.score, puzzle.maxScore)
		end
		paintAll()
		showMessage("Today's hive is done ♥", CENTER, 2.2)
	end

	startDaily = function()
		local day = Schema.dayKey(os.time())
		local puzzle = HiveEngine.generate(Schema.gameDaySeed(GAME_ID, day), false)
		local g = app.data:gameSave(GAME_ID)
		local function isToday(c: any): boolean
			return type(c) == "table"
				and ((c.mode == "daily" and c.day == day) or (c.mode == "extra" and c.of == day))
		end
		local extra = g.extra
		local stash = if type(extra) == "table" then extra.parkedDaily or extra.daily else nil
		if stash ~= nil then
			-- Review fix: the parked hive is cleared once she opens the Daily (restored below
			-- and saved as `current`, superseded by `current`, done, or from a past day).
			local e = extraTable()
			e.parkedDaily = nil
			e.daily = nil
			pcall(function()
				app.data:saveGameExtra(GAME_ID, e)
			end)
		end
		local cur = g.current
		if isToday(cur) then
			begin("daily", day, puzzle, cur) -- includes "kept going after Genius"
			return
		end
		if isToday(stash) then
			begin("daily", day, puzzle, stash)
			save()
			return
		end
		if g.daily[day] then
			showDoneDaily(day, puzzle)
			return
		end
		begin("daily", day, puzzle, nil)
		save()
	end

	local function startPractice()
		begin("practice", nil, HiveEngine.practice(), nil)
	end

	local function resume(): boolean
		local saved = HiveSave.sanitizeCurrent(app.data:gameSave(GAME_ID).current)
		if not saved then
			return false
		end
		-- Review fix: a daily left unfinished on an earlier day resumes as an unlimited hive,
		-- so it records with no daily key instead of as a late "today's" daily.
		local cur = HiveSave.forResume(saved, Schema.dayKey(os.time()))
		if cur.mode == "daily" and type(cur.day) == "string" then
			begin("daily", cur.day, HiveEngine.generate(cur.seed, cur.easy == true), cur)
			return true
		elseif cur.mode == "extra" and type(cur.of) == "string" then
			begin("daily", cur.of, HiveEngine.generate(cur.seed, cur.easy == true), cur)
			return true
		elseif cur.mode == "unlimited" then
			begin("unlimited", nil, HiveEngine.generate(cur.seed, cur.easy == true), cur)
			return true
		end
		return false
	end

	function screen.goBack()
		save()
		app.data:flush()
		app.router:show("GameLobby", { game = GAME_ID })
	end

	-------------------------------------------------------------------------------------------
	-- Physical keyboard (PC): letters, Enter, Backspace, Space shuffles

	-- Review fix: `processed` is ignored on purpose. The default PlayerModule binds some
	-- letters (camera keys such as I / O) through ContextActionService, which marks them as
	-- processed and swallowed them. Instead, skip keys while typing in a TextBox, while this
	-- screen is hidden, or while an overlay / how-to-play is open (keys used to type into the
	-- board behind How to play).
	local function onInput(input: InputObject, _processed: boolean)
		if input.UserInputType ~= Enum.UserInputType.Keyboard or not state.shown then
			return
		end
		if UserInputService:GetFocusedTextBox() ~= nil or shell:isBlocked() then
			return
		end
		local code = input.KeyCode
		if code == Enum.KeyCode.Return or code == Enum.KeyCode.KeypadEnter then
			onEnter()
		elseif code == Enum.KeyCode.Backspace or code == Enum.KeyCode.Delete then
			onDelete()
		elseif code == Enum.KeyCode.Space then
			onShuffle()
		else
			local name = code.Name
			if #name == 1 and string.find(name, "^%u$") then
				onLetter(name)
				local puzzle = state.puzzle
				if puzzle then
					for i, hex in hexes do
						local ch = if i == 1 then puzzle.center else puzzle.outer[state.order[i - 1] - 1]
						if ch == name then
							Effects.squish(hex.holder, 0.88)
						end
					end
				end
			end
		end
	end

	-------------------------------------------------------------------------------------------
	-- Screen contract

	function screen.onShow(_self: any, params: any?)
		state.shown = true
		local p = if type(params) == "table" then params else {}
		if state.inputConn then
			state.inputConn:Disconnect()
		end
		state.inputConn = UserInputService.InputBegan:Connect(onInput)
		shell:onShow()
		HiveEngine.warm()
		layout()
		if p.practice then
			startPractice()
		elseif p.resume and resume() then
			return
		elseif p.daily then
			startDaily()
		else
			startUnlimited()
		end
	end

	function screen.onHide(_self: any)
		-- Review fix: reaching Nice says "Today's hive counts", but a daily was only recorded at
		-- Genius or on Done. Leaving without Done (the usual way out of a Spelling Bee) left
		-- today unrecorded: no partner pop-up, no streak. Lock it in now, as Genius does; the
		-- save below then keeps it as "extra" so she can come back and keep finding words.
		if
			state.mode == "daily"
			and state.puzzle ~= nil
			and not state.recorded
			and not state.finished
			and state.score >= winThreshold()
		then
			record()
		end
		save()
		state.shown = false
		state.token += 1
		if state.inputConn then
			state.inputConn:Disconnect()
			state.inputConn = nil
		end
		shell:setTimerRunning(false)
		shell:showCoach(nil)
		shell:hideOverlay()
		shell:onHide()
	end

	return screen
end

return HiveScreen
