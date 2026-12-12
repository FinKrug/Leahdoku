--!strict
-- Leahdle: guess the secret five-letter word in six tries (Wordle-style).
--
-- params: { daily = true }      today's word (the same for both players)
--         { unlimited = true }  a fresh word (her first 3 games use the most common words)
--         { resume = true }     continues data.games.leahdle.current
--         { practice = true }   the word HEART with coach bubbles (never saved or recorded)
--
-- Rules live in Shared/Games/Leahdle/LeahdleEngine (pure). This module draws the board and the
-- keyboard, animates them, and talks to GameShell / DataClient.
--
-- Saving: `current` = { mode, day?, answer, guesses, hint?, elapsed } is saved after every
-- accepted guess and on hide. A finished game is recorded once with recordGameResult
-- ({ daily = day?, time, won, score = guesses when won, grid = "BYBBG.GGGGG(.H)" }).
-- `extra` keeps recent unlimited answers (so they don't repeat), a daily in progress that was
-- set aside to play unlimited, and the last finished daily's guesses (to show the board again).
--
-- Each tile is a holder (positioned in its row; the win wave moves it) with a face inside
-- (squashed to 0 height and back for the flip, ClipsDescendants so the letter flips with it).

local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Schema = require(Shared:WaitForChild("Save"):WaitForChild("Schema") :: ModuleScript)
local LeahdleFolder = Shared:WaitForChild("Games"):WaitForChild("Leahdle")
local LeahdleEngine = require(LeahdleFolder:WaitForChild("LeahdleEngine") :: ModuleScript)
local LeahdleSave = require(LeahdleFolder:WaitForChild("LeahdleSave") :: ModuleScript)

local Client = script.Parent.Parent.Parent
local GameShell = require(Client.UI.GameShell)
local Effects = require(Client.Game.Effects)

type Game = LeahdleEngine.Game

local GAME_ID = "leahdle"
local LENGTH = 5
local ROWS = 6
local TILE_GAP = 6
local KEY_GAP = 6
local STATUS_H = 34
local COACH_SPACE = 92 -- room kept above the board for the practice coach bubble
local FLIP_HALF = 0.13
local FLIP_STAGGER = 0.24
local ENTER = "<"
local DELETE = ">"
local KEY_ROWS = { "QWERTYUIOP", "ASDFGHJKL", "<ZXCVBNM>" }

-- Warm, cute colors that stay easy to tell apart (pink vs honey differ in hue AND brightness).
local MARK_COLORS: { [string]: Color3 } = {
	G = Color3.fromRGB(255, 108, 158), -- pink: right letter, right spot
	Y = Color3.fromRGB(255, 194, 70), -- honey: in the word, another spot
	B = Color3.fromRGB(176, 160, 172), -- soft mauve gray: not in the word
}
local MARK_TEXT: { [string]: Color3 } = {
	G = Color3.fromRGB(255, 255, 255),
	Y = Color3.fromRGB(92, 58, 30),
	B = Color3.fromRGB(255, 255, 255),
}
local KEY_IDLE = Color3.fromRGB(242, 228, 237)
local TILE_EMPTY_STROKE = Color3.fromRGB(236, 214, 226)
local TILE_FILLED_STROKE = Color3.fromRGB(186, 150, 172)

local WIN_TITLES = { "Genius!", "Amazing!", "Splendid!", "So good!", "Great!", "Phew!" }
local MONTHS = { "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" }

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

local function ordinal(n: number): string
	return ({ "1st", "2nd", "3rd", "4th", "5th" })[n] or tostring(n)
end

local function plural(n: number, word: string): string
	-- Review fix: "guess" is the word used here, and "guesss" isn't one.
	local many = if string.sub(word, -1) == "s" then word .. "es" else word .. "s"
	return if n == 1 then `1 {word}` else `{n} {many}`
end

-- A small grid of colored squares (no letters) for a result grid's rows.
local function miniGrid(
	create: any,
	parent: Instance,
	rows: { string },
	cell: number,
	layoutOrder: number?
): Frame
	local gap = math.max(2, math.floor(cell / 5))
	local count = math.max(#rows, 1)
	local frame: Frame = create("Frame", {
		Name = "MiniGrid",
		BackgroundTransparency = 1,
		Size = UDim2.fromOffset(LENGTH * cell + (LENGTH - 1) * gap, count * cell + (count - 1) * gap),
		LayoutOrder = layoutOrder or 0,
		Parent = parent,
	})
	for r, marks in rows do
		for c = 1, LENGTH do
			local mark = string.sub(marks, c, c)
			local sq: Frame = create("Frame", {
				BackgroundColor3 = MARK_COLORS[mark] or MARK_COLORS.B,
				BorderSizePixel = 0,
				Position = UDim2.fromOffset((c - 1) * (cell + gap), (r - 1) * (cell + gap)),
				Size = UDim2.fromOffset(cell, cell),
				Parent = frame,
			})
			create("UICorner", { CornerRadius = UDim.new(0, math.max(2, cell // 4)), Parent = sq })
		end
	end
	return frame
end

---------------------------------------------------------------------------------------------
-- How to play (cards with tiny animated demos)

local LeahdleScreen = {}

-- A row of demo tiles in `frame`; returns the faces and letters so a demo can animate them.
local function demoRow(app: any, frame: Frame, size: number): ({ Frame }, { TextLabel })
	local create = app.ui.create
	local row: Frame = create("Frame", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(LENGTH * size + (LENGTH - 1) * 6, size),
		Parent = frame,
	})
	local faces: { Frame } = {}
	local letters: { TextLabel } = {}
	for i = 1, LENGTH do
		local holder: Frame = create("Frame", {
			BackgroundTransparency = 1,
			Position = UDim2.fromOffset((i - 1) * (size + 6), 0),
			Size = UDim2.fromOffset(size, size),
			Parent = row,
		})
		local face: Frame = create("Frame", {
			BackgroundColor3 = app.theme.colors.surface,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromScale(1, 1),
			ClipsDescendants = true,
			Parent = holder,
		})
		create("UICorner", { CornerRadius = UDim.new(0, 8), Parent = face })
		create("UIStroke", {
			Color = TILE_EMPTY_STROKE,
			Thickness = 2,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
			Parent = face,
		})
		local letter: TextLabel = create("TextLabel", {
			BackgroundTransparency = 1,
			Text = "",
			FontFace = app.theme.fonts.heading,
			TextSize = math.floor(size * 0.55),
			TextColor3 = app.theme.colors.text,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromOffset(size, size),
			Parent = face,
		})
		table.insert(faces, face)
		table.insert(letters, letter)
	end
	return faces, letters
end

local function resetDemoTile(app: any, face: Frame, letter: TextLabel)
	face.BackgroundColor3 = app.theme.colors.surface
	local stroke = face:FindFirstChildOfClass("UIStroke")
	if stroke then
		stroke.Color = TILE_EMPTY_STROKE
	end
	letter.Text = ""
	letter.TextColor3 = app.theme.colors.text
end

local function demoFlip(face: Frame, letter: TextLabel, mark: string)
	local t = tween(face, TweenInfo.new(FLIP_HALF, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
		Size = UDim2.fromScale(1, 0),
	})
	t.Completed:Once(function()
		if not face.Parent then
			return
		end
		face.BackgroundColor3 = MARK_COLORS[mark]
		local stroke = face:FindFirstChildOfClass("UIStroke")
		if stroke then
			stroke.Color = MARK_COLORS[mark]
		end
		letter.TextColor3 = MARK_TEXT[mark]
		tween(face, TweenInfo.new(FLIP_HALF, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			Size = UDim2.fromScale(1, 1),
		})
	end)
end

function LeahdleScreen.howToCards(app: any): { any }
	local create = app.ui.create
	return {
		{
			title = "Guess the word",
			body = "Find the secret five-letter word in six guesses. Type any real word and tap Enter.",
			demo = function(frame: Frame)
				local faces, letters = demoRow(app, frame, 34)
				task.spawn(function()
					while frame.Parent do
						for i = 1, LENGTH do
							resetDemoTile(app, faces[i], letters[i])
						end
						task.wait(0.5)
						for i, ch in { "H", "A", "P", "P", "Y" } do
							if not frame.Parent then
								return
							end
							letters[i].Text = ch
							local stroke = faces[i]:FindFirstChildOfClass("UIStroke")
							if stroke then
								stroke.Color = TILE_FILLED_STROKE
							end
							Effects.pop(faces[i], 0.8)
							task.wait(0.28)
						end
						task.wait(1.6)
					end
				end)
			end,
		},
		{
			title = "Read the colors",
			body = "Pink: right letter, right spot. Honey: in the word, but in another spot. "
				.. "Gray: not in the word at all.",
			demo = function(frame: Frame)
				local faces, letters = demoRow(app, frame, 34)
				local word, marks = "PLANE", "BBGBY"
				task.spawn(function()
					while frame.Parent do
						for i = 1, LENGTH do
							resetDemoTile(app, faces[i], letters[i])
							letters[i].Text = string.sub(word, i, i)
						end
						task.wait(0.8)
						for i = 1, LENGTH do
							if not frame.Parent then
								return
							end
							demoFlip(faces[i], letters[i], string.sub(marks, i, i))
							task.wait(FLIP_STAGGER)
						end
						task.wait(2.4)
					end
				end)
			end,
		},
		{
			title = "Same word for you two",
			body = "You both get the same word each day. When you've both finished, you can see "
				.. "each other's colors (never the letters). Unlimited mode has endless extra words.",
			demo = function(frame: Frame)
				local holder: Frame = create("Frame", {
					BackgroundTransparency = 1,
					AnchorPoint = Vector2.new(0.5, 0.5),
					Position = UDim2.fromScale(0.5, 0.5),
					Size = UDim2.fromOffset(200, 86),
					Parent = frame,
				})
				create("UIListLayout", {
					FillDirection = Enum.FillDirection.Horizontal,
					HorizontalAlignment = Enum.HorizontalAlignment.Center,
					VerticalAlignment = Enum.VerticalAlignment.Center,
					Padding = UDim.new(0, 28),
					SortOrder = Enum.SortOrder.LayoutOrder,
					Parent = holder,
				})
				local grids = {
					{ "BYBBB", "BGYBG", "GGGGG" },
					{ "BBYBB", "YBBYB", "BGGGB", "GGGGG" },
				}
				local made: { Frame } = {}
				for i, rows in grids do
					local g = miniGrid(create, holder, rows, 12, i)
					table.insert(made, g)
				end
				task.spawn(function()
					while frame.Parent do
						for _, g in made do
							Effects.pop(g, 0.4)
							task.wait(0.35)
						end
						task.wait(2.6)
					end
				end)
			end,
		},
	}
end

---------------------------------------------------------------------------------------------
-- Screen

type Tile = {
	holder: Frame,
	face: Frame,
	stroke: UIStroke,
	letter: TextLabel,
	scale: UIScale,
}

function LeahdleScreen.new(app: any)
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
		game = nil :: Game?,
		typed = "",
		busy = false, -- revealing a guess
		finished = false,
		easy = false,
		inputConn = nil :: RBXScriptConnection?,
		messageThread = nil :: thread?,
		revealedKeys = {} :: { [string]: string },
		layoutBottom = 0,
	}

	local shell: any
	local onHint: () -> ()

	-- Back saves first; help uses GameShell's default (this module's howToCards).
	shell = GameShell.new(app, {
		id = GAME_ID,
		title = "Leahdle",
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
	-- The keyboard lives in the content area (it needs more room than the bottom bar).
	shell.bottom.Visible = false
	local content: Frame = shell.content

	-------------------------------------------------------------------------------------------
	-- Status row: mode pill and hint pill

	local statusRow: Frame = create("Frame", {
		Name = "Status",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, STATUS_H),
		Parent = content,
	})
	create("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		HorizontalAlignment = Enum.HorizontalAlignment.Center,
		VerticalAlignment = Enum.VerticalAlignment.Center,
		Padding = UDim.new(0, 8),
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = statusRow,
	})
	local function pill(order: number, stroke: Color3): TextLabel
		local p: TextLabel = create("TextLabel", {
			BackgroundColor3 = colors.surface,
			Text = "",
			FontFace = theme.fonts.bold,
			TextSize = theme.textSize.small,
			TextColor3 = colors.text,
			Size = UDim2.fromOffset(0, 28),
			AutomaticSize = Enum.AutomaticSize.X,
			LayoutOrder = order,
			Parent = statusRow,
		})
		ui.corner(p, UDim.new(1, 0))
		ui.stroke(p, stroke, 2)
		create("UIPadding", {
			PaddingLeft = UDim.new(0, 12),
			PaddingRight = UDim.new(0, 12),
			Parent = p,
		})
		return p
	end
	local modePill = pill(1, colors.backgroundAccent)
	local hintPill = pill(2, MARK_COLORS.G)
	hintPill.Visible = false

	-------------------------------------------------------------------------------------------
	-- Board

	local boardArea: Frame = create("Frame", {
		Name = "BoardArea",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, STATUS_H),
		Size = UDim2.new(1, 0, 1, -STATUS_H),
		Parent = content,
	})
	local board: Frame = create("Frame", {
		Name = "Board",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Parent = boardArea,
	})

	local rowFrames: { Frame } = {}
	local tiles: { { Tile } } = {}
	for r = 1, ROWS do
		local row: Frame = create("Frame", {
			Name = "Row" .. r,
			BackgroundTransparency = 1,
			Parent = board,
		})
		rowFrames[r] = row
		tiles[r] = {}
		for c = 1, LENGTH do
			local holder: Frame = create("Frame", {
				Name = "Tile" .. c,
				BackgroundTransparency = 1,
				Parent = row,
			})
			local face: Frame = create("Frame", {
				Name = "Face",
				BackgroundColor3 = colors.surface,
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromScale(0.5, 0.5),
				Size = UDim2.fromScale(1, 1),
				ClipsDescendants = true,
				Parent = holder,
			})
			ui.corner(face, UDim.new(0, 10))
			local stroke: UIStroke = create("UIStroke", {
				Color = TILE_EMPTY_STROKE,
				Thickness = 2,
				ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
				Parent = face,
			})
			local letter: TextLabel = create("TextLabel", {
				BackgroundTransparency = 1,
				Text = "",
				FontFace = theme.fonts.heading,
				TextColor3 = colors.text,
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromScale(0.5, 0.5),
				Parent = face,
			})
			local scale: UIScale = create("UIScale", { Parent = face })
			tiles[r][c] = { holder = holder, face = face, stroke = stroke, letter = letter, scale = scale }
		end
	end

	-- Floating message ("Not in word list"), over the top of the board.
	local message: TextLabel = create("TextLabel", {
		Name = "Message",
		BackgroundColor3 = colors.text,
		Text = "",
		FontFace = theme.fonts.bold,
		TextSize = theme.textSize.body,
		TextColor3 = colors.primaryText,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, STATUS_H + 4),
		Size = UDim2.fromOffset(0, 40),
		AutomaticSize = Enum.AutomaticSize.X,
		Visible = false,
		ZIndex = 20,
		Parent = content,
	})
	ui.corner(message, UDim.new(1, 0))
	create("UIPadding", {
		PaddingLeft = UDim.new(0, 18),
		PaddingRight = UDim.new(0, 18),
		Parent = message,
	})

	-------------------------------------------------------------------------------------------
	-- Keyboard

	local keyboard: Frame = create("Frame", {
		Name = "Keyboard",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -6),
		Parent = content,
	})
	local keys: { [string]: TextButton } = {}
	local keyList: { { key: string, button: TextButton, row: number, index: number } } = {}

	local onKey: (string) -> ()

	for r, rowText in KEY_ROWS do
		for i = 1, #rowText do
			local k = string.sub(rowText, i, i)
			local label = if k == ENTER then "Enter" elseif k == DELETE then "Del" else k
			local btn: TextButton = create("TextButton", {
				Name = "Key" .. (if k == ENTER then "Enter" elseif k == DELETE then "Delete" else k),
				AutoButtonColor = false,
				BackgroundColor3 = KEY_IDLE,
				Text = label,
				FontFace = theme.fonts.heading,
				TextSize = if k == ENTER or k == DELETE then 16 else 22,
				TextColor3 = colors.text,
				Parent = keyboard,
			})
			ui.corner(btn, UDim.new(0, 8))
			ui.addPressEffect(btn)
			btn.Activated:Connect(function()
				onKey(k)
			end)
			keys[k] = btn
			table.insert(keyList, { key = k, button = btn, row = r, index = i })
		end
	end

	-------------------------------------------------------------------------------------------
	-- Results panel (replaces the keyboard once a game is over)

	local panel: Frame = create("Frame", {
		Name = "Results",
		BackgroundColor3 = colors.surface,
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -6),
		Size = UDim2.new(1, -16, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		Visible = false,
		ZIndex = 5,
		Parent = content,
	})
	create("UISizeConstraint", { MaxSize = Vector2.new(460, math.huge), Parent = panel })
	ui.corner(panel)
	ui.stroke(panel, colors.backgroundAccent, 2)
	ui.padding(panel, 12)
	ui.list(panel, 8)

	-------------------------------------------------------------------------------------------
	-- Layout

	local function tileSizeFor(width: number, height: number): number
		local byWidth = (math.min(width - 24, 360) - (LENGTH - 1) * TILE_GAP) / LENGTH
		local byHeight = (height - (ROWS - 1) * TILE_GAP) / ROWS
		return math.floor(math.clamp(math.min(byWidth, byHeight), 28, 66))
	end

	local function layout()
		local size = content.AbsoluteSize
		local w, h = size.X, size.Y
		if w < 10 or h < 10 then
			return
		end
		-- Keyboard: 10 keys across; at least 44 px tall (taller on tall phones).
		local kbW = math.min(w - 8, 520)
		local keyW = (kbW - 9 * KEY_GAP) / 10
		local keyH = math.floor(math.clamp(h * 0.09, theme.minTouch, 58))
		local kbH = 3 * keyH + 2 * KEY_GAP
		keyboard.Size = UDim2.fromOffset(kbW, kbH)
		for _, entry in keyList do
			local x: number
			local width = keyW
			if entry.row == 1 then
				x = (entry.index - 1) * (keyW + KEY_GAP)
			elseif entry.row == 2 then
				x = (keyW + KEY_GAP) / 2 + (entry.index - 1) * (keyW + KEY_GAP)
			else
				local wide = keyW * 1.5 + KEY_GAP / 2
				if entry.key == ENTER then
					x, width = 0, wide
				elseif entry.key == DELETE then
					x, width = kbW - wide, wide
				else
					x = wide + KEY_GAP + (entry.index - 2) * (keyW + KEY_GAP)
				end
			end
			entry.button.Position = UDim2.fromOffset(math.floor(x), (entry.row - 1) * (keyH + KEY_GAP))
			entry.button.Size = UDim2.fromOffset(math.floor(width), keyH)
		end

		local bottomH = if panel.Visible then math.max(panel.AbsoluteSize.Y, kbH) else kbH
		state.layoutBottom = bottomH
		local topSpace = if state.mode == "practice" and not state.finished then COACH_SPACE else 0
		statusRow.Position = UDim2.fromOffset(0, topSpace)
		message.Position = UDim2.new(0.5, 0, 0, topSpace + STATUS_H + 4)
		boardArea.Position = UDim2.fromOffset(0, topSpace + STATUS_H)
		local boardH = h - topSpace - STATUS_H - bottomH - 22
		boardArea.Size = UDim2.new(1, 0, 0, math.max(boardH, 60))
		local tile = tileSizeFor(w, boardH)
		local bw = LENGTH * tile + (LENGTH - 1) * TILE_GAP
		local bh = ROWS * tile + (ROWS - 1) * TILE_GAP
		board.Size = UDim2.fromOffset(bw, bh)
		for r = 1, ROWS do
			local row = rowFrames[r]
			local pos = UDim2.fromOffset(0, (r - 1) * (tile + TILE_GAP))
			row.Position = pos
			row.Size = UDim2.fromOffset(bw, tile)
			Effects.setRestPosition(row, pos)
			for c = 1, LENGTH do
				local t = tiles[r][c]
				local tp = UDim2.fromOffset((c - 1) * (tile + TILE_GAP), 0)
				t.holder.Position = tp
				t.holder.Size = UDim2.fromOffset(tile, tile)
				Effects.setRestPosition(t.holder, tp)
				t.letter.Size = UDim2.fromOffset(tile, tile)
				t.letter.TextSize = math.floor(tile * 0.56)
			end
		end
	end
	content:GetPropertyChangedSignal("AbsoluteSize"):Connect(layout)
	panel:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		if panel.Visible and math.abs(panel.AbsoluteSize.Y - state.layoutBottom) > 1 then
			layout()
		end
	end)

	-------------------------------------------------------------------------------------------
	-- Drawing

	local function showMessage(text: string, seconds: number?)
		if state.messageThread and coroutine.status(state.messageThread) == "suspended" then
			task.cancel(state.messageThread)
		end
		message.Text = text
		message.TextTransparency = 0
		message.BackgroundTransparency = 0.05
		message.Visible = true
		Effects.pop(message, 0.7)
		state.messageThread = task.delay(seconds or 1.6, function()
			state.messageThread = nil
			local t = tween(message, theme.tween.normal, { TextTransparency = 1, BackgroundTransparency = 1 })
			t.Completed:Once(function()
				if message.TextTransparency >= 1 then
					message.Visible = false
				end
			end)
		end)
	end

	local function paintEmpty(t: Tile)
		t.face.BackgroundColor3 = colors.surface
		t.face.Size = UDim2.fromScale(1, 1)
		t.stroke.Color = TILE_EMPTY_STROKE
		t.letter.Text = ""
		t.letter.TextColor3 = colors.text
		t.letter.TextTransparency = 0
		t.scale.Scale = 1
	end

	local function paintTyped(t: Tile, ch: string)
		t.face.BackgroundColor3 = colors.surface
		t.stroke.Color = TILE_FILLED_STROKE
		t.letter.Text = ch
		t.letter.TextColor3 = colors.text
		t.letter.TextTransparency = 0
	end

	local function paintMark(t: Tile, ch: string, mark: string)
		t.face.BackgroundColor3 = MARK_COLORS[mark]
		t.stroke.Color = MARK_COLORS[mark]
		t.letter.Text = ch
		t.letter.TextColor3 = MARK_TEXT[mark]
		t.letter.TextTransparency = 0
	end

	-- The hint letter shows faintly in its spot on the row she's typing.
	local function paintGhost(t: Tile, ch: string)
		t.face.BackgroundColor3 = colors.surface
		t.stroke.Color = MARK_COLORS.G
		t.letter.Text = ch
		t.letter.TextColor3 = MARK_COLORS.G
		t.letter.TextTransparency = 0.45
	end

	local function paintKeys(animated: boolean)
		local game = state.game
		local states = if game then LeahdleEngine.keyStates(game) else {}
		state.revealedKeys = states
		for k, btn in keys do
			local mark = states[k]
			local bg = if mark then MARK_COLORS[mark] else KEY_IDLE
			local fg = if mark then MARK_TEXT[mark] else colors.text
			if animated then
				tween(btn, theme.tween.normal, { BackgroundColor3 = bg, TextColor3 = fg })
			else
				btn.BackgroundColor3 = bg
				btn.TextColor3 = fg
			end
		end
	end

	-- The row being typed: typed letters, the hint ghost, empty tiles.
	local function paintActiveRow()
		local game = state.game
		if not game or game.status ~= "playing" then
			return
		end
		local r = #game.guesses + 1
		if r > ROWS then
			return
		end
		for c = 1, LENGTH do
			local t = tiles[r][c]
			local ch = string.sub(state.typed, c, c)
			if ch ~= "" then
				paintTyped(t, ch)
			elseif game.hint == c then
				paintGhost(t, string.sub(game.answer, c, c))
			else
				paintEmpty(t)
			end
		end
	end

	local function paintBoard()
		local game = state.game
		for r = 1, ROWS do
			for c = 1, LENGTH do
				local t = tiles[r][c]
				local guess = game and game.guesses[r]
				if guess then
					paintMark(t, string.sub(guess, c, c), string.sub(game.marks[r], c, c))
					t.face.Size = UDim2.fromScale(1, 1)
					t.scale.Scale = 1
				else
					paintEmpty(t)
				end
			end
		end
		paintActiveRow()
		paintKeys(false)
	end

	local function updateHintUi()
		local game = state.game
		if game and game.hint then
			hintPill.Text = `Hint: {ordinal(game.hint)} letter is {string.sub(game.answer, game.hint, game.hint)}`
			hintPill.Visible = true
		else
			hintPill.Visible = false
		end
		local canHint = game ~= nil
			and not state.finished
			and LeahdleEngine.hintPosition(game) ~= nil
		shell:setHintEnabled(canHint)
	end

	-------------------------------------------------------------------------------------------
	-- Saving

	local function save()
		local game = state.game
		if not game or state.mode == "practice" or state.finished then
			return
		end
		app.data:saveGameCurrent(GAME_ID, {
			mode = state.mode,
			day = state.day,
			answer = game.answer,
			guesses = table.clone(game.guesses),
			hint = game.hint,
			elapsed = math.floor(shell:getElapsed()),
		})
	end

	local function extraTable(): { [string]: any }
		local g = app.data:gameSave(GAME_ID)
		local e = g.extra
		local out: { [string]: any } = {}
		if type(e) == "table" then
			for k, v in e do
				out[k] = v
			end
		end
		return out
	end

	-------------------------------------------------------------------------------------------
	-- Coach (practice)

	local function coach()
		if state.mode ~= "practice" then
			return
		end
		local game = state.game
		if not game then
			return
		end
		local n = #game.guesses
		if game.status == "won" then
			shell:showCoach(nil)
			return
		end
		local text: string
		if n == 0 then
			text = "Let's warm up! Tap P-L-A-N-E on the keyboard, then tap Enter."
		elseif n == 1 then
			if game.guesses[1] == "PLANE" then
				text = "Pink A: right letter, right spot! Honey E: it's in the word, just "
					.. "somewhere else. Gray letters aren't in it. Now try TEARS."
			else
				text = "Pink = right letter, right spot. Honey = in the word, another spot. "
					.. "Gray = not in the word. Try TEARS next!"
			end
		elseif n == 2 then
			text = "Keep the pink letters where they are and move the honey ones. "
				.. "Stuck? Tap the hint button. (Psst: it's something you have lots of ♥)"
		else
			text = "Use every color clue. You've got this!"
		end
		shell:showCoach(text)
	end

	-------------------------------------------------------------------------------------------
	-- Finishing

	local startUnlimited: () -> ()
	local startDaily: () -> ()

	local function addPanelButton(text: string, style: string, order: number, onClick: () -> ())
		local b = ui.button({
			text = text,
			style = style,
			height = 48,
			textSize = 20,
			width = UDim.new(0.5, -6),
			layoutOrder = order,
			onClick = onClick,
		})
		return b
	end

	-- Fills the results panel: the word, both color grids (daily), and next-step buttons.
	local function showResults(
		game: Game,
		partnerRows: { string }?,
		partnerTitle: string?,
		partnerNote: string?
	)
		for _, child in panel:GetChildren() do
			if child:IsA("GuiObject") then
				child:Destroy()
			end
		end
		local won = game.status == "won"
		ui.label({
			text = if won then `The word was {game.answer} ♥` else `The word was {game.answer}`,
			font = theme.fonts.heading,
			size = 22,
			layoutOrder = 1,
			parent = panel,
		})
		if state.mode == "daily" then
			local grids: Frame = create("Frame", {
				BackgroundTransparency = 1,
				Size = UDim2.new(1, 0, 0, 0),
				AutomaticSize = Enum.AutomaticSize.Y,
				LayoutOrder = 2,
				Parent = panel,
			})
			create("UIListLayout", {
				FillDirection = Enum.FillDirection.Horizontal,
				HorizontalAlignment = Enum.HorizontalAlignment.Center,
				VerticalAlignment = Enum.VerticalAlignment.Top,
				Padding = UDim.new(0, 28),
				SortOrder = Enum.SortOrder.LayoutOrder,
				Parent = grids,
			})
			local function column(order: number, title: string, rows: { string }?, note: string?)
				local col: Frame = create("Frame", {
					BackgroundTransparency = 1,
					Size = UDim2.fromOffset(120, 0),
					AutomaticSize = Enum.AutomaticSize.Y,
					LayoutOrder = order,
					Parent = grids,
				})
				ui.list(col, 4)
				ui.label({
					text = title,
					font = theme.fonts.bold,
					size = theme.textSize.small,
					color = colors.textMuted,
					layoutOrder = 1,
					parent = col,
				})
				if rows and #rows > 0 then
					local g = miniGrid(create, col, rows, 12, 2)
					for i, sq in g:GetChildren() do
						if sq:IsA("Frame") then
							sq.Visible = false
							task.delay(i * 0.02, function()
								if sq.Parent then
									sq.Visible = true
									Effects.pop(sq, 0.3)
								end
							end)
						end
					end
				end
				if note then
					ui.label({
						text = note,
						size = theme.textSize.small,
						color = colors.textMuted,
						wrap = true,
						layoutOrder = 3,
						parent = col,
					})
				end
			end
			local myRows = table.clone(game.marks)
			column(1, "You" .. (if game.hint then " · hint" else ""), myRows, nil)
			if partnerTitle then
				column(2, partnerTitle, partnerRows, partnerNote)
			end
		end
		local buttons: Frame = create("Frame", {
			BackgroundTransparency = 1,
			Size = UDim2.new(1, 0, 0, 48),
			LayoutOrder = 3,
			Parent = panel,
		})
		ui.list(buttons, 12, true)
		local primary = if state.mode == "unlimited" then "Next word" else "Unlimited"
		addPanelButton(primary, "primary", 1, function()
			startUnlimited()
		end).Parent = buttons
		addPanelButton("Back", "secondary", 2, function()
			screen.goBack()
		end).Parent = buttons
		local wasVisible = panel.Visible
		panel.Visible = true
		keyboard.Visible = false
		if not wasVisible then
			-- Slide up (no UIScale: it would change AbsoluteSize, which the layout reads).
			panel.Position = UDim2.new(0.5, 0, 1, 60)
			tween(panel, theme.tween.pop, { Position = UDim2.new(0.5, 0, 1, -6) })
		end
		layout()
	end

	-- The other player's result for a day (daily only). Calls onReady(nil) if it can't be had.
	type PartnerInfo = { name: string, result: any? }
	local function fetchPartner(day: string, token: number, onReady: (PartnerInfo?) -> ())
		task.spawn(function()
			local ok, partner = pcall(function()
				return app.data:getPartner()
			end)
			if state.token ~= token or not state.shown then
				return
			end
			if not ok or not partner then
				onReady(nil)
				return
			end
			local summary = partner.summary
			local games = summary and summary.games
			local theirs = games and games[GAME_ID]
			local result = theirs and theirs.daily and theirs.daily[day]
			onReady({ name = partner.name, result = result })
		end)
	end

	-- Results panel with the partner's grid (or a note about it).
	local function showDailyResults(game: Game, info: PartnerInfo?)
		if info == nil then
			showResults(game, nil, nil, nil)
		elseif info.result then
			local rows, hinted = LeahdleEngine.parseGrid(info.result.grid)
			local note = if info.result.won then nil else "Didn't get it"
			showResults(game, rows, info.name .. (if hinted then " · hint" else ""), note)
		else
			showResults(game, nil, info.name, "Hasn't played yet ♥")
		end
	end

	local function loadPartner(game: Game, day: string, token: number)
		showResults(game, nil, "…", "Checking…")
		fetchPartner(day, token, function(info)
			showDailyResults(game, info)
		end)
	end

	-- "Finley: 4 guesses · 2:13" for the win card.
	local function partnerLine(info: PartnerInfo?): string?
		if info == nil then
			return nil
		end
		local r = info.result
		if r == nil then
			return `{info.name} hasn't played today's word yet ♥`
		end
		if not r.won then
			return `{info.name} didn't get this one`
		end
		local rows = LeahdleEngine.parseGrid(r.grid)
		local n = if r.score then r.score else #rows
		return `{info.name}: {plural(n, "guess")} · {formatTime(r.time or 0)}`
	end

	local function finish(game: Game)
		state.finished = true
		state.busy = false
		shell:setTimerRunning(false)
		shell:setHintEnabled(false)
		local time = math.floor(shell:getElapsed())
		local won = game.status == "won"
		local token = state.token
		local isBest = false
		-- Ask about the other player now, while the board celebrates.
		local partnerInfo: PartnerInfo? = nil
		local partnerReady = false
		local panelUp = false
		if state.mode == "daily" and state.day then
			fetchPartner(state.day, token, function(info)
				partnerInfo, partnerReady = info, true
				if panelUp then
					showDailyResults(game, info)
				end
			end)
		end
		if state.mode ~= "practice" then
			local ok, best = pcall(function()
				return app.data:recordGameResult(GAME_ID, {
					daily = if state.mode == "daily" then state.day else nil,
					time = time,
					won = won,
					score = if won then #game.guesses else nil,
					grid = LeahdleEngine.grid(game),
				})
			end)
			isBest = ok and best == true
			local extra = extraTable()
			if state.mode == "unlimited" then
				extra.recent = LeahdleEngine.pushRecent(extra.recent, game.answer)
			elseif state.mode == "daily" and state.day then
				extra.done = { day = state.day, guesses = table.clone(game.guesses) }
				-- Review fix: the stash is `parkedDaily` now (`daily` in older saves).
				local parked = extra.parkedDaily or extra.daily
				if type(parked) == "table" and parked.day == state.day then
					extra.parkedDaily = nil
					extra.daily = nil
				end
			end
			pcall(function()
				app.data:saveGameExtra(GAME_ID, extra)
			end)
		end

		local guesses = #game.guesses
		local winDelay = 0
		if won then
			app.audio:play("solved")
			app.haptics:celebrate()
			local r = guesses
			local items: { Effects.WaveItem } = {}
			for c = 1, LENGTH do
				table.insert(items, { gui = tiles[r][c].holder :: GuiObject, distance = c - 1 })
			end
			winDelay = Effects.wave(items, 0.09, 0.4)
			local row = rowFrames[r]
			task.delay(0.25, function()
				if row.Parent then
					local rel = row.AbsolutePosition - content.AbsolutePosition
					Effects.heartBurst(
						content,
						UDim2.fromOffset(rel.X + row.AbsoluteSize.X / 2, rel.Y + row.AbsoluteSize.Y / 2),
						18,
						170
					)
				end
			end)
		else
			app.audio:play("outOfHearts")
			app.haptics:thud()
			showMessage(game.answer, 2.4)
			winDelay = 1.2
		end

		task.delay(winDelay + 0.2, function()
			if state.token ~= token or not state.shown then
				return
			end
			panelUp = true
			if state.mode == "daily" and partnerReady then
				showDailyResults(game, partnerInfo)
			elseif state.mode == "daily" then
				showResults(game, nil, "…", "Checking…")
			else
				showResults(game, nil, nil, nil)
			end
			if state.mode == "practice" then
				shell:showCoach(nil)
				shell:showWin({
					title = "You're a natural!",
					lines = {
						`You found {game.answer} in {plural(guesses, "guess")}.`,
						"Every day there's a new word, and Unlimited has as many as you like.",
					},
					primary = {
						text = "Play today's word",
						onClick = function()
							shell:hideOverlay()
							startDaily()
						end,
					},
					secondary = {
						text = "Back",
						onClick = function()
							shell:hideOverlay()
							screen.goBack()
						end,
					},
				})
				return
			end
			local lines: { string } = {}
			if won then
				table.insert(lines, game.answer)
				table.insert(lines, `{plural(guesses, "guess")} · {formatTime(time)}`)
			else
				table.insert(lines, `The word was {game.answer}. So close, try another!`)
			end
			if game.hint then
				table.insert(lines, "(with a hint)")
			end
			if isBest and won then
				table.insert(lines, "New best! ♥")
			end
			local title = if won then (WIN_TITLES[guesses] or "Got it!") else "Next time!"
			local seeGrids = {
				text = if state.mode == "daily" then "See our grids" else "See board",
				onClick = function()
					shell:hideOverlay()
				end,
			}
			local nextAction = {
				text = if state.mode == "unlimited" then "Next word" else "Play unlimited",
				onClick = function()
					shell:hideOverlay()
					startUnlimited()
				end,
			}
			if won then
				shell:showWin({
					title = title,
					lines = lines,
					partnerLine = if partnerReady then partnerLine(partnerInfo) else nil,
					primary = nextAction,
					secondary = seeGrids,
				})
			else
				local pl = if partnerReady then partnerLine(partnerInfo) else nil
				if pl then
					table.insert(lines, pl)
				end
				shell:showMessage({
					title = title,
					body = table.concat(lines, "\n"),
					primary = nextAction,
					secondary = seeGrids,
				})
			end
		end)
	end

	-------------------------------------------------------------------------------------------
	-- Revealing a guess

	local function reveal(row: number, guess: string, marks: string, onDone: () -> ())
		state.busy = true
		local token = state.token
		for c = 1, LENGTH do
			local t = tiles[row][c]
			local mark = string.sub(marks, c, c)
			task.delay((c - 1) * FLIP_STAGGER, function()
				if state.token ~= token then
					return
				end
				local down = tween(
					t.face,
					TweenInfo.new(FLIP_HALF, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
					{ Size = UDim2.fromScale(1, 0) }
				)
				down.Completed:Once(function()
					if state.token ~= token then
						return
					end
					paintMark(t, string.sub(guess, c, c), mark)
					tween(
						t.face,
						TweenInfo.new(FLIP_HALF, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
						{ Size = UDim2.fromScale(1, 1) }
					)
					if mark == "G" then
						app.audio:play("mark")
					end
				end)
			end)
		end
		task.delay((LENGTH - 1) * FLIP_STAGGER + FLIP_HALF * 2 + 0.05, function()
			if state.token ~= token then
				return
			end
			state.busy = false
			paintKeys(true)
			onDone()
		end)
	end

	local function rejectRow(text: string)
		local game = state.game
		if not game then
			return
		end
		local r = #game.guesses + 1
		if rowFrames[r] then
			Effects.shake(rowFrames[r], 1.3)
		end
		showMessage(text)
		app.audio:play("ruleBreak")
		app.haptics:thud()
	end

	local function submit()
		local game = state.game
		if not game or state.busy or state.finished or game.status ~= "playing" then
			return
		end
		if #state.typed < LENGTH then
			rejectRow("Not enough letters")
			return
		end
		local row = #game.guesses + 1
		local guess = state.typed
		local result = LeahdleEngine.submit(game, guess)
		if not result.ok then
			rejectRow(if result.reason == "notword" then "Not in word list" else "Try another word")
			return
		end
		state.typed = ""
		app.haptics:tap()
		save()
		reveal(row, guess, result.marks :: string, function()
			if result.won or result.lost then
				finish(game)
				return
			end
			paintActiveRow()
			updateHintUi()
			coach()
		end)
	end

	onKey = function(k: string)
		local game = state.game
		if not game or not state.shown or state.finished or game.status ~= "playing" then
			return
		end
		if k == ENTER then
			submit()
			return
		end
		if state.busy then
			return
		end
		local r = #game.guesses + 1
		if k == DELETE then
			if #state.typed > 0 then
				state.typed = string.sub(state.typed, 1, #state.typed - 1)
				paintActiveRow()
			end
			return
		end
		if #state.typed >= LENGTH or r > ROWS then
			return
		end
		state.typed ..= k
		local c = #state.typed
		paintActiveRow()
		local t = tiles[r][c]
		t.scale.Scale = 1.14
		tween(t.scale, TweenInfo.new(0.14, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {
			Scale = 1,
		})
		app.haptics:tap()
	end

	onHint = function()
		local game = state.game
		if not game or state.finished or state.busy then
			return
		end
		local pos, letter = LeahdleEngine.useHint(game)
		if not pos or not letter then
			return
		end
		app.audio:play("place")
		app.haptics:tap()
		updateHintUi()
		Effects.pop(hintPill, 0.6)
		paintActiveRow()
		local r = #game.guesses + 1
		if tiles[r] then
			Effects.pop(tiles[r][pos].face, 0.5)
		end
		save()
	end

	-------------------------------------------------------------------------------------------
	-- Starting games

	local function begin(mode: string, day: string?, game: Game, elapsed: number)
		state.token += 1
		state.mode = mode
		state.day = day
		state.game = game
		state.typed = ""
		state.busy = false
		state.finished = false
		shell:hideOverlay()
		shell:showCoach(nil)
		panel.Visible = false
		keyboard.Visible = true
		message.Visible = false
		if mode == "daily" and day then
			modePill.Text = `Daily · {dayLabel(day)}`
		elseif mode == "practice" then
			modePill.Text = "Practice"
		else
			modePill.Text = if state.easy then "Unlimited · easy word" else "Unlimited"
		end
		shell:setTitle("Leahdle")
		shell:setElapsed(elapsed)
		layout()
		paintBoard()
		updateHintUi()
		-- Drop the board in, row by row.
		for r = 1, ROWS do
			for c = 1, LENGTH do
				local t = tiles[r][c]
				t.scale.Scale = 0.6
				task.delay((r - 1) * 0.03 + (c - 1) * 0.015, function()
					tween(t.scale, theme.tween.pop, { Scale = 1 })
				end)
			end
		end
		if game.status ~= "playing" then
			-- Finished but never recorded (e.g. she left mid-reveal): wrap it up now.
			finish(game)
			return
		end
		shell:setTimerRunning(true)
		coach()
	end

	local function stashDailyIfNeeded()
		-- Starting unlimited replaces `current`; keep an unfinished daily safe in `extra`.
		-- Review fix: only today's unrecorded daily is parked (as `parkedDaily`, the name every
		-- game uses), so a stale board can't push out today's parked one.
		local g = app.data:gameSave(GAME_ID)
		local cur = g.current
		local today = Schema.dayKey(os.time())
		if
			type(cur) == "table"
			and cur.mode == "daily"
			and cur.day == today
			and g.daily[today] == nil
		then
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
		local extra = g.extra
		local recent = LeahdleEngine.unpackRecent(if type(extra) == "table" then extra.recent else nil)
		state.easy = g.stats.played < 3
		local seed = Random.new():NextInteger(1, 2 ^ 31 - 1)
		local answer = LeahdleEngine.randomAnswer(seed, state.easy, recent)
		begin("unlimited", nil, LeahdleEngine.newGame(answer), 0)
		save()
	end

	-- Opens the finished daily again: the board (if she finished on this device's save) and
	-- both grids.
	local function showDoneDaily(day: string, answer: string)
		local g = app.data:gameSave(GAME_ID)
		local extra = g.extra
		local guesses: { string } = {}
		if type(extra) == "table" and type(extra.done) == "table" and extra.done.day == day then
			guesses = extra.done.guesses
		end
		local game = LeahdleEngine.restore(answer, guesses, nil)
		local result = g.daily[day]
		state.token += 1
		state.mode = "daily"
		state.day = day
		state.game = game
		state.typed = ""
		state.finished = true
		state.busy = false
		shell:hideOverlay()
		shell:showCoach(nil)
		shell:setTimerRunning(false)
		shell:setElapsed(if result then result.time else 0)
		modePill.Text = `Daily · {dayLabel(day)} · done`
		if #game.guesses == 0 and result then
			-- No letters saved here: show her colors only.
			local rows, hinted = LeahdleEngine.parseGrid(result.grid)
			game.marks = rows
			game.hint = if hinted then 1 else nil
			game.status = if result.won then "won" else "lost"
		end
		layout()
		paintBoard()
		if #game.guesses == 0 then
			for r, marks in game.marks do
				for c = 1, LENGTH do
					local mark = string.sub(marks, c, c)
					local t = tiles[r][c]
					t.face.BackgroundColor3 = MARK_COLORS[mark] or MARK_COLORS.B
					t.stroke.Color = MARK_COLORS[mark] or MARK_COLORS.B
				end
			end
		end
		hintPill.Visible = false
		shell:setHintEnabled(false)
		loadPartner(game, day, state.token)
	end

	startDaily = function()
		local day = Schema.dayKey(os.time())
		local answer = LeahdleEngine.dailyAnswer(Schema.gameDaySeed(GAME_ID, day))
		local g = app.data:gameSave(GAME_ID)
		state.easy = false
		local extra = g.extra
		local stash = if type(extra) == "table" then extra.parkedDaily or extra.daily else nil
		if stash ~= nil then
			-- Review fix: the parked daily is cleared once she opens the Daily (restored below
			-- and saved as `current`, superseded by `current`, done, or from a past day).
			local e = extraTable()
			e.parkedDaily = nil
			e.daily = nil
			pcall(function()
				app.data:saveGameExtra(GAME_ID, e)
			end)
		end
		if g.daily[day] then
			showDoneDaily(day, answer)
			return
		end
		local cur = g.current
		if type(cur) == "table" and cur.mode == "daily" and cur.day == day then
			begin("daily", day, LeahdleEngine.restore(answer, cur.guesses, cur.hint), cur.elapsed)
			return
		end
		if type(stash) == "table" and stash.day == day then
			begin("daily", day, LeahdleEngine.restore(answer, stash.guesses, stash.hint), stash.elapsed)
		else
			begin("daily", day, LeahdleEngine.newGame(answer), 0)
		end
		save()
	end

	local function startPractice()
		state.easy = true
		begin("practice", nil, LeahdleEngine.newGame(LeahdleEngine.PRACTICE_ANSWER), 0)
	end

	local function resume(): boolean
		local saved = LeahdleSave.sanitizeCurrent(app.data:gameSave(GAME_ID).current)
		if not saved then
			return false
		end
		-- Review fix: a daily left from an earlier day resumes as unlimited (same word), so it
		-- records with no daily key instead of as a late "today's" daily.
		local cur = LeahdleSave.forResume(saved, Schema.dayKey(os.time()))
		if cur.mode == "daily" and type(cur.day) == "string" then
			local answer = LeahdleEngine.dailyAnswer(Schema.gameDaySeed(GAME_ID, cur.day))
			local game = LeahdleEngine.restore(answer, cur.guesses, cur.hint)
			begin("daily", cur.day, game, cur.elapsed)
			return true
		elseif cur.mode == "unlimited" and LeahdleEngine.isAnswer(cur.answer) then
			state.easy = false
			begin("unlimited", nil, LeahdleEngine.restore(cur.answer, cur.guesses, cur.hint), cur.elapsed)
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
	-- Physical keyboard (PC)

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
			onKey(ENTER)
		elseif code == Enum.KeyCode.Backspace or code == Enum.KeyCode.Delete then
			onKey(DELETE)
		else
			local name = code.Name
			if #name == 1 and string.find(name, "^%u$") then
				local btn = keys[name]
				if btn then
					local s = btn:FindFirstChildOfClass("UIScale")
					if s then
						s.Scale = 0.9
						tween(s, theme.tween.pop, { Scale = 1 })
					end
				end
				onKey(name)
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

return LeahdleScreen
