--!strict
-- The game screen: top bar (back, size and difficulty, timer, hearts), the board, and the
-- bottom bar (Undo, Restart). Shows a loading card while a puzzle is generated, and the win
-- and out-of-hearts cards at the end.
--
-- params: { resume = true } continues data.current; { size = n, difficulty = d? } starts a new
-- puzzle (d defaults to the difficulty setting); { daily = true } starts today's daily puzzle.
-- While she plays, the next puzzle of the same size and difficulty is built in the background,
-- so "Next puzzle" is instant even for a big board.

local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Engine = Shared:WaitForChild("Engine")
local Generator = require(Engine:WaitForChild("Generator") :: ModuleScript)
local Hint = require(Engine:WaitForChild("Hint") :: ModuleScript)
local Schema = require(Shared:WaitForChild("Save"):WaitForChild("Schema") :: ModuleScript)
local Shapes = require(script.Parent.Parent.UI.Shapes)

local GameFolder = script.Parent.Parent.Game
local Session = require(GameFolder.Session)
local BoardView = require(GameFolder.BoardView)
local Effects = require(GameFolder.Effects)

type Session = Session.Session
type Result = Session.Result
type BoardView = BoardView.BoardView

local TOP_BAR = 60
local STATUS_ROW = 40
local BOTTOM_BAR = 92
local SAVE_EVERY = 5
local CONFIRM_SECONDS = 4
local LOADING_DELAY = 0.15

local GameScreen = {}

local function formatTime(seconds: number): string
	local s = math.max(0, math.floor(seconds))
	local h = s // 3600
	local m = (s % 3600) // 60
	if h > 0 then
		return string.format("%d:%02d:%02d", h, m, s % 60)
	end
	return string.format("%d:%02d", m, s % 60)
end

local function capitalize(text: string?): string
	if not text or text == "" then
		return ""
	end
	return string.upper(string.sub(text, 1, 1)) .. string.sub(text, 2)
end

function GameScreen.new(app: any)
	local theme = app.theme
	local colors = theme.colors
	local ui = app.ui
	local create = ui.create

	local frame: Frame = create("Frame", {
		Name = "Game",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Visible = false,
		Parent = app.root,
	})

	-- Everything sits in a centered column so wide desktop windows stay tidy.
	local column: Frame = create("Frame", {
		Name = "Column",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromScale(0.5, 0),
		Size = UDim2.fromScale(1, 1),
		Parent = frame,
	})
	create("UISizeConstraint", { MaxSize = Vector2.new(760, math.huge), Parent = column })

	-------------------------------------------------------------------------------------------
	-- Top bar

	local top: Frame = create("Frame", {
		Name = "TopBar",
		BackgroundTransparency = 1,
		Position = UDim2.new(0, 12, 0, 6),
		Size = UDim2.new(1, -24, 0, TOP_BAR),
		Parent = column,
	})

	local back: TextButton = create("TextButton", {
		Name = "Back",
		AutoButtonColor = false,
		BackgroundColor3 = colors.surface,
		Text = "‹",
		FontFace = theme.fonts.heading,
		TextSize = 38,
		TextColor3 = colors.text,
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.fromScale(0, 0.5),
		Size = UDim2.fromOffset(50, 50),
		Parent = top,
	})
	ui.corner(back, UDim.new(1, 0))
	ui.stroke(back, colors.backgroundAccent, 2)
	ui.addPressEffect(back)

	local badge: TextLabel = create("TextLabel", {
		Name = "Badge",
		BackgroundColor3 = colors.surface,
		Text = "",
		FontFace = theme.fonts.heading,
		TextSize = 20,
		TextColor3 = colors.text,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(0, 38),
		AutomaticSize = Enum.AutomaticSize.X,
		Parent = top,
	})
	ui.corner(badge, UDim.new(1, 0))
	ui.stroke(badge, colors.primary, 2)
	create("UIPadding", {
		PaddingLeft = UDim.new(0, 16),
		PaddingRight = UDim.new(0, 16),
		Parent = badge,
	})

	local timerPill: Frame = create("Frame", {
		Name = "Timer",
		BackgroundColor3 = colors.surface,
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.fromScale(1, 0.5),
		Size = UDim2.fromOffset(88, 38),
		Parent = top,
	})
	ui.corner(timerPill, UDim.new(1, 0))
	ui.stroke(timerPill, colors.backgroundAccent, 2)
	local timerLabel: TextLabel = create("TextLabel", {
		BackgroundTransparency = 1,
		Text = "0:00",
		FontFace = theme.fonts.heading,
		TextSize = 20,
		TextColor3 = colors.text,
		Size = UDim2.fromScale(1, 1),
		Parent = timerPill,
	})

	-------------------------------------------------------------------------------------------
	-- Hearts row

	local heartsRow: Frame = create("Frame", {
		Name = "Hearts",
		BackgroundTransparency = 1,
		Position = UDim2.new(0, 0, 0, TOP_BAR + 8),
		Size = UDim2.new(1, 0, 0, STATUS_ROW),
		Parent = column,
	})
	ui.list(heartsRow, 6, true)
	local heartIcons: { CanvasGroup } = {}

	-------------------------------------------------------------------------------------------
	-- Board area and loading card

	local boardTop = TOP_BAR + STATUS_ROW + 14
	local boardArea: Frame = create("Frame", {
		Name = "BoardArea",
		BackgroundTransparency = 1,
		Position = UDim2.new(0, 12, 0, boardTop),
		Size = UDim2.new(1, -24, 1, -(boardTop + BOTTOM_BAR)),
		Parent = column,
	})

	local loading: Frame = create("Frame", {
		Name = "Loading",
		BackgroundColor3 = colors.surface,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(270, 170),
		Visible = false,
		ZIndex = 5,
		Parent = boardArea,
	})
	ui.corner(loading)
	ui.stroke(loading, colors.backgroundAccent, 2)
	ui.list(loading, 4)
	local loadingHeartHolder: Frame = create("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 62),
		LayoutOrder = 1,
		Parent = loading,
	})
	local loadingHeart = Shapes.heart(colors.heart)
	loadingHeart.Size = UDim2.fromOffset(54, 54)
	loadingHeart.Parent = loadingHeartHolder
	local heartScale = Effects.scaleOf(loadingHeart)
	ui.label({
		text = "Making your puzzle…",
		font = theme.fonts.heading,
		size = 22,
		layoutOrder = 2,
		parent = loading,
	})
	ui.label({
		text = "Every one has exactly one answer",
		size = theme.textSize.small,
		color = colors.textMuted,
		layoutOrder = 3,
		parent = loading,
	})

	-------------------------------------------------------------------------------------------
	-- Bottom bar: Undo / Restart, swapped for an inline confirm when restarting

	local bottom: Frame = create("Frame", {
		Name = "BottomBar",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -14),
		Size = UDim2.new(1, -24, 0, 64),
		Parent = column,
	})
	create("UISizeConstraint", { MaxSize = Vector2.new(480, 64), Parent = bottom })

	local actions: Frame = create("Frame", {
		Name = "Actions",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Parent = bottom,
	})
	ui.list(actions, 12, true)

	local confirmRow: Frame = create("Frame", {
		Name = "Confirm",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Visible = false,
		Parent = bottom,
	})
	ui.list(confirmRow, 8, true)

	-- Hint message: floats over the hearts row, just above the board. Tap to dismiss.
	local hintBanner: TextButton = create("TextButton", {
		Name = "HintBanner",
		AutoButtonColor = false,
		Text = "",
		BackgroundColor3 = colors.surface,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, TOP_BAR + 2),
		Size = UDim2.new(1, -24, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		Visible = false,
		ZIndex = 12,
		Parent = column,
	})
	create("UISizeConstraint", { MaxSize = Vector2.new(520, math.huge), Parent = hintBanner })
	ui.corner(hintBanner, UDim.new(0, 16))
	local hintStroke = ui.stroke(hintBanner, colors.primary, 2)
	ui.padding(hintBanner, 10)
	local hintText: TextLabel = create("TextLabel", {
		BackgroundTransparency = 1,
		Text = "",
		FontFace = theme.fonts.bold,
		TextSize = theme.textSize.body,
		TextColor3 = colors.text,
		TextWrapped = true,
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		ZIndex = 13,
		Parent = hintBanner,
	})

	-------------------------------------------------------------------------------------------
	-- State

	local state = {
		shown = false,
		token = 0,
		puzzle = nil :: Generator.Puzzle?,
		session = nil :: Session?,
		view = nil :: BoardView?,
		characters = {} :: { string },
		heartbeat = nil :: RBXScriptConnection?,
		saveTimer = 0,
		lastSecond = -1,
		overlay = nil :: GuiObject?,
		confirmThread = nil :: thread?,
		loadingThread = nil :: thread?,
		loadingPulse = nil :: Tween?,
		target = nil :: string?, -- difficulty new puzzles are built as
		daily = nil :: string?, -- day key when the board is a daily puzzle
		prefetch = nil :: { size: number, target: string?, puzzle: Generator.Puzzle }?,
		prefetchJob = nil :: {}?,
		hintClear = nil :: (() -> ())?, -- removes the hint highlight and message
		hintsUsed = 0,
	}

	local screen = { frame = frame }

	local function save()
		local session = state.session
		if session and not session.solved then
			local current: any = session:serialize(state.characters)
			current.daily = state.daily
			app.data:setCurrent(current)
		end
	end

	local function updateTimer()
		local session = state.session
		local sec = if session then math.floor(session.elapsed) else 0
		if sec ~= state.lastSecond then
			state.lastSecond = sec
			timerLabel.Text = formatTime(sec)
		end
	end

	local function buildHearts(session: Session)
		for _, icon in heartIcons do
			icon:Destroy()
		end
		table.clear(heartIcons)
		heartsRow.Visible = session.playStyle == "classic"
		if not heartsRow.Visible then
			return
		end
		for i = 1, session.maxHearts do
			local icon = Shapes.heart(colors.heart)
			icon.AnchorPoint = Vector2.zero
			icon.Position = UDim2.fromScale(0, 0)
			icon.Size = UDim2.fromOffset(34, 34)
			icon.LayoutOrder = i
			icon.Parent = heartsRow
			Effects.scaleOf(icon)
			table.insert(heartIcons, icon)
		end
	end

	local function paintHearts(session: Session, lostIndex: number?)
		for i, icon in heartIcons do
			local full = i <= session.hearts
			if i == lostIndex then
				Effects.squish(icon, 0.55)
				icon.Rotation = -18
				TweenService:Create(icon, theme.tween.pop, { Rotation = 0 }):Play()
				Shapes.setHeartColor(icon, colors.heartEmpty, theme.tween.normal)
			else
				Shapes.setHeartColor(icon, if full then colors.heart else colors.heartEmpty)
			end
		end
	end

	local function setButtonEnabled(btn: TextButton, on: boolean)
		btn.Active = on
		btn.AutoButtonColor = false
		btn.TextTransparency = if on then 0 else 0.55
	end

	local undoButton: TextButton
	local hintButton: TextButton
	local restartButton: TextButton

	local function updateButtons()
		local session = state.session
		local playing = session ~= nil and not session.solved and not session.lost
		setButtonEnabled(undoButton, playing and session ~= nil and session:canUndo())
		setButtonEnabled(hintButton, playing)
		setButtonEnabled(restartButton, session ~= nil and not session.solved)
	end

	local function setConfirm(on: boolean)
		if state.confirmThread then
			if coroutine.status(state.confirmThread) == "suspended" then
				task.cancel(state.confirmThread)
			end
			state.confirmThread = nil
		end
		actions.Visible = not on
		confirmRow.Visible = on
		if on then
			Effects.pop(confirmRow, 0.85)
			state.confirmThread = task.delay(CONFIRM_SECONDS, function()
				state.confirmThread = nil
				actions.Visible = true
				confirmRow.Visible = false
			end)
		end
	end

	local function setLoading(on: boolean)
		if state.loadingThread then
			if coroutine.status(state.loadingThread) == "suspended" then
				task.cancel(state.loadingThread)
			end
			state.loadingThread = nil
		end
		if state.loadingPulse then
			state.loadingPulse:Cancel()
			state.loadingPulse = nil
		end
		if not on then
			loading.Visible = false
			heartScale.Scale = 1
			return
		end
		-- Only show the card if building takes long enough to notice.
		state.loadingThread = task.delay(LOADING_DELAY, function()
			state.loadingThread = nil
			loading.Visible = true
			Effects.pop(loading, 0.7)
			heartScale.Scale = 1
			local pulse = TweenService:Create(
				heartScale,
				TweenInfo.new(0.45, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
				{ Scale = 1.2 }
			)
			pulse:Play()
			state.loadingPulse = pulse
		end)
	end

	local function hideOverlay()
		local overlay = state.overlay
		state.overlay = nil
		if overlay then
			overlay:Destroy()
		end
	end

	-- Dims the screen and shows a card; build(card) fills it.
	local function showOverlay(build: (Frame) -> ())
		hideOverlay()
		local overlay: TextButton = create("TextButton", {
			Name = "Overlay",
			AutoButtonColor = false,
			Text = "",
			BackgroundColor3 = Color3.fromRGB(74, 40, 62),
			BackgroundTransparency = 1,
			-- Twice the screen's size and centered on it, so the dim also covers the strip under
			-- Roblox's top bar (the screen itself is inset below it).
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromScale(2, 2),
			ZIndex = 20,
			Parent = frame,
		})
		TweenService:Create(overlay, theme.tween.normal, { BackgroundTransparency = 0.5 }):Play()
		local card: Frame = ui.card(overlay)
		card.AnchorPoint = Vector2.new(0.5, 0.5)
		card.Position = UDim2.fromScale(0.5, 0.5)
		card.Size = UDim2.new(0.43, 0, 0, 0) -- 86% of the screen (the overlay is 2x)
		create("UISizeConstraint", { MaxSize = Vector2.new(380, math.huge), Parent = card })
		build(card)
		Effects.pop(card, 0.6)
		state.overlay = overlay
	end

	-------------------------------------------------------------------------------------------
	-- Board lifecycle

	local onAction: (Result) -> ()
	local startNew: (number, string?) -> ()

	local function clearHint()
		if state.hintClear then
			state.hintClear()
			state.hintClear = nil
		end
		hintBanner.Visible = false
	end

	local PLACE_TEXT: { [string]: string } = {
		row = "This row has only one spot left, so a piece goes here.",
		column = "This column has only one spot left, so a piece goes here.",
		region = "This color has only one spot left, so a piece goes here.",
	}

	-- Works out the next tip for the board as it is now and shows it.
	local function showHint()
		local session = state.session
		local puzzle = state.puzzle
		local view = state.view
		if
			not session
			or not puzzle
			or not view
			or session.solved
			or session.lost
			or state.overlay
		then
			return
		end
		clearHint()
		local h = Hint.next(puzzle.board, puzzle.solution, function(r: number, c: number): string
			return session.marks[r][c]
		end)
		if not h then
			return
		end
		local text: string
		local color = colors.good
		if h.kind == "wrongPiece" then
			text = "This piece isn't part of the answer. Tap it to take it off."
			color = colors.bad
		elseif h.kind == "wrongCross" then
			text = "A piece belongs under this ×."
			color = colors.bad
		elseif h.kind == "place" then
			local group: string = if type(h.group) == "string" then h.group else "region"
			text = PLACE_TEXT[group] or PLACE_TEXT.region
		elseif h.kind == "cross" then
			color = colors.primary
			if h.level == 4 then
				text =
					"A piece here would leave another row, column or color with no room. Cross it out!"
			elseif h.level == 3 then
				text =
					"These colors are squeezed into the same lines, so these cells can't hold a piece."
			else
				text = "A color is squeezed into one line, so these cells can't hold a piece."
			end
		else
			text = "Here's a spot that's part of the answer."
		end
		state.hintsUsed += 1
		state.hintClear = view:highlight(h.cells, color)
		hintText.Text = text
		hintStroke.Color = color
		hintBanner.Visible = true
		Effects.pop(hintBanner, 0.85)
		app.haptics:tap()
	end

	hintBanner.Activated:Connect(clearHint)

	local function cleanupBoard()
		clearHint()
		if state.view then
			state.view:destroy()
			state.view = nil
		end
		state.session = nil
		state.puzzle = nil
	end

	local function goHome()
		save()
		app.data:flush()
		app.router:show("LeahdokuLobby")
	end

	local function restartBoard()
		local view = state.view
		local session = state.session
		if not view or not session then
			return
		end
		hideOverlay()
		view:restart()
		paintHearts(session)
		updateTimer()
		updateButtons()
	end

	local function showLost()
		local session = state.session
		if not session then
			return
		end
		showOverlay(function(card)
			local holder: Frame = create("Frame", {
				BackgroundTransparency = 1,
				Size = UDim2.new(1, 0, 0, 64),
				LayoutOrder = 1,
				Parent = card,
			})
			local emptyHeart = Shapes.heart(colors.heartEmpty)
			emptyHeart.Size = UDim2.fromOffset(56, 56)
			emptyHeart.Rotation = -10
			emptyHeart.Parent = holder
			ui.label({
				text = "Out of hearts",
				font = theme.fonts.title,
				size = 34,
				layoutOrder = 2,
				parent = card,
			})
			ui.label({
				text = "No worries! This puzzle can be solved without guessing. Want another go?",
				size = theme.textSize.body,
				color = colors.textMuted,
				wrap = true,
				layoutOrder = 3,
				parent = card,
			})
			ui.button({
				text = "Try again",
				style = "primary",
				layoutOrder = 4,
				parent = card,
				onClick = restartBoard,
			})
			if state.daily then
				ui.button({
					text = "Back",
					style = "secondary",
					layoutOrder = 5,
					parent = card,
					onClick = function()
						hideOverlay()
						goHome()
					end,
				})
			else
				ui.button({
					text = "New puzzle",
					style = "secondary",
					layoutOrder = 5,
					parent = card,
					onClick = function()
						hideOverlay()
						startNew(session.size, state.target)
					end,
				})
			end
		end)
	end

	local function showWin(
		time: number,
		isBest: boolean,
		size: number,
		difficulty: string,
		daily: string?
	)
		local hints = state.hintsUsed
		local hintNote = if hints == 1
			then " · 1 hint"
			elseif hints > 1 then ` · {hints} hints`
			else ""
		showOverlay(function(card)
			ui.label({
				text = "Solved!",
				font = theme.fonts.title,
				size = theme.textSize.title,
				color = colors.primary,
				height = 54,
				layoutOrder = 1,
				parent = card,
			})
			ui.label({
				text = (if daily
					then `Daily puzzle · {size}×{size}`
					else `{size}×{size} · {capitalize(difficulty)}`) .. hintNote,
				size = theme.textSize.body,
				color = colors.textMuted,
				layoutOrder = 2,
				parent = card,
			})
			ui.label({
				text = formatTime(time),
				font = theme.fonts.heading,
				size = 40,
				height = 48,
				layoutOrder = 3,
				parent = card,
			})
			if isBest then
				local holder: Frame = create("Frame", {
					BackgroundTransparency = 1,
					Size = UDim2.new(1, 0, 0, 40),
					LayoutOrder = 4,
					Parent = card,
				})
				local best: TextLabel = create("TextLabel", {
					BackgroundColor3 = colors.good,
					Text = "New best! ♥",
					FontFace = theme.fonts.heading,
					TextSize = 20,
					TextColor3 = colors.primaryText,
					AnchorPoint = Vector2.new(0.5, 0.5),
					Position = UDim2.fromScale(0.5, 0.5),
					Size = UDim2.fromOffset(0, 36),
					AutomaticSize = Enum.AutomaticSize.X,
					Rotation = -4,
					Parent = holder,
				})
				ui.corner(best, UDim.new(1, 0))
				create("UIPadding", {
					PaddingLeft = UDim.new(0, 16),
					PaddingRight = UDim.new(0, 16),
					Parent = best,
				})
				best.Visible = false
				task.delay(0.3, function()
					if best.Parent then
						best.Visible = true
						Effects.pop(best)
					end
				end)
			end
			if daily then
				-- How the other player did on the same puzzle.
				local partnerLine = ui.label({
					text = "Checking…",
					size = theme.textSize.body,
					color = colors.textMuted,
					wrap = true,
					layoutOrder = 5,
					parent = card,
				})
				task.spawn(function()
					local partner = app.data:getPartner()
					if not partnerLine.Parent then
						return
					end
					if not partner then
						partnerLine.Visible = false
						return
					end
					local theirs = partner.summary and partner.summary.daily[daily]
					if theirs then
						local note = if theirs > time
							then " · you were faster!"
							elseif theirs < time then ` · {partner.name} was faster!`
							else " · a tie!"
						partnerLine.Text = `{partner.name}: {formatTime(theirs)}{note}`
						partnerLine.TextColor3 = colors.text
					else
						partnerLine.Text = `{partner.name} hasn't solved today's yet ♥`
					end
				end)
				ui.button({
					text = "Back",
					style = "primary",
					layoutOrder = 6,
					parent = card,
					onClick = function()
						hideOverlay()
						app.data:flush()
						app.router:show("LeahdokuLobby")
					end,
				})
				ui.button({
					text = "New puzzle",
					style = "secondary",
					layoutOrder = 7,
					parent = card,
					onClick = function()
						hideOverlay()
						startNew(app.data.data.settings.lastSize)
					end,
				})
				return
			end
			ui.button({
				text = "Next puzzle",
				style = "primary",
				layoutOrder = 5,
				parent = card,
				onClick = function()
					hideOverlay()
					startNew(size, state.target)
				end,
			})
			ui.button({
				text = "Back",
				style = "secondary",
				layoutOrder = 6,
				parent = card,
				onClick = function()
					hideOverlay()
					app.data:flush()
					app.router:show("LeahdokuLobby")
				end,
			})
		end)
	end

	local function onSolved(session: Session)
		local puzzle = state.puzzle
		local view = state.view
		if not puzzle or not view then
			return
		end
		local token = state.token
		local time = math.floor(session.elapsed)
		local duration = view:celebrate()
		-- Clear the saved board first so a pending debounced save can't bring it back.
		app.data:setCurrent(nil)
		local daily = state.daily
		local ok, best = pcall(function()
			return app.data:recordSolve(
				puzzle.seed,
				session.size,
				time,
				{ daily = daily, difficulty = puzzle.difficulty }
			)
		end)
		local isBest = ok and best == true
		local difficulty = puzzle.difficulty
		task.delay(duration, function()
			if state.token == token and state.shown then
				showWin(time, isBest, session.size, difficulty, daily)
			end
		end)
	end

	onAction = function(result: Result)
		local session = state.session
		if not session then
			return
		end
		clearHint() -- any move answers (or ignores) the hint
		if result.heartLost then
			paintHearts(session, session.hearts + 1)
		elseif result.kind == "restart" then
			paintHearts(session)
		end
		updateButtons()
		if result.solved then
			setConfirm(false)
			updateTimer()
			onSolved(session)
			return
		end
		save()
		if result.lost then
			setConfirm(false)
			local view = state.view
			if view then
				view:setInputEnabled(false)
			end
			local token = state.token
			task.delay(0.8, function()
				if state.token == token and state.shown then
					showLost()
				end
			end)
		end
	end

	local function attach(puzzle: Generator.Puzzle, session: Session, characters: { string })
		state.puzzle = puzzle
		state.session = session
		state.characters = characters
		state.saveTimer = 0
		state.lastSecond = -1
		state.hintsUsed = 0
		badge.Text = if state.daily
			then `Daily · {session.size}×{session.size}`
			else `{session.size}×{session.size} · {capitalize(puzzle.difficulty)}`
		buildHearts(session)
		paintHearts(session)
		updateTimer()
		local view = BoardView.new(app, boardArea, session, characters, { onAction = onAction })
		state.view = view
		-- Slide up into place. (No UIScale here: it would change the board's AbsoluteSize, which
		-- BoardView lays out from.)
		view.container.Position = UDim2.new(0.5, 0, 0.5, 28)
		TweenService:Create(view.container, theme.tween.pop, {
			Position = UDim2.fromScale(0.5, 0.5),
		}):Play()
		updateButtons()
		if session.lost then
			view:setInputEnabled(false)
			showLost()
		end
	end

	-- Quietly builds the next puzzle of this size and difficulty while she plays, yielding every
	-- attempt so the game stays smooth. Only the newest request is kept.
	local function prefetchNext(size: number, target: string?)
		local job = {}
		state.prefetchJob = job
		local p = state.prefetch
		if p and p.size == size and p.target == target then
			return -- already waiting
		end
		state.prefetch = nil
		task.spawn(function()
			local seed = Random.new():NextInteger(1, 2 ^ 31 - 1)
			local ok, puzzle = pcall(Generator.generateFor, seed, size, target, function()
				task.wait()
				if state.prefetchJob ~= job then
					error("cancelled")
				end
			end)
			if ok and state.prefetchJob == job then
				state.prefetch = { size = size, target = target, puzzle = puzzle }
			end
		end)
	end

	-- Builds the puzzle for seed/size (yielding now and then so the screen stays smooth), then
	-- shows it. `current` restores a saved board (rebuilt exactly from its seed); otherwise
	-- opts.target picks the difficulty and opts.daily marks a daily puzzle.
	local function loadPuzzle(
		seed: number,
		size: number,
		current: any?,
		opts: { target: string?, daily: string? }?
	)
		state.token += 1
		local token = state.token
		hideOverlay()
		setConfirm(false)
		cleanupBoard()
		state.daily = if current then current.daily else (opts and opts.daily)
		if opts and opts.target then
			state.target = opts.target
		elseif not state.target then
			state.target = app.data.data.settings.difficulty
		end
		badge.Text = `{size}×{size}`
		heartsRow.Visible = false
		timerLabel.Text = "0:00"
		updateButtons()

		-- A fresh, non-daily board can come straight from the background build.
		local ready: Generator.Puzzle? = nil
		local pre = state.prefetch
		if
			not current
			and not state.daily
			and pre
			and pre.size == size
			and pre.target == state.target
		then
			ready = pre.puzzle
			state.prefetch = nil
			seed = pre.puzzle.seed
		end
		if not ready then
			setLoading(true)
		end
		task.spawn(function()
			local target = state.target
			local ok, puzzle = true, ready :: any
			if not ready then
				local function onAttempt(attempt: number)
					if attempt % 2 == 0 then
						task.wait()
					end
					if state.token ~= token then
						error("cancelled")
					end
				end
				if current then
					ok, puzzle = pcall(Generator.generate, seed, size, onAttempt)
				else
					ok, puzzle = pcall(Generator.generateFor, seed, size, target, onAttempt)
				end
			end
			if state.token ~= token or not state.shown then
				return
			end
			setLoading(false)
			if not ok then
				if current then
					-- The saved seed can't be rebuilt; start fresh rather than getting stuck.
					app.data:setCurrent(nil)
				end
				warn("Leahdoku: could not build puzzle", seed, size, puzzle)
				startNew(size, state.target)
				return
			end
			local settings = app.data.data.settings
			local opts = {
				playStyle = settings.playStyle,
				autoX = settings.autoX,
				hearts = app.config.hearts,
			}
			local session: Session
			local characters: { string }
			if current then
				session = Session.fromSave(puzzle, current, opts)
				characters = current.characters
			else
				session = Session.new(puzzle, opts)
				characters = app.characters:pickForBoard(puzzle.seed, size)
			end
			attach(puzzle, session, characters)
			if not current then
				save()
			end
			if not state.daily then
				prefetchNext(size, state.target)
			end
		end)
	end

	startNew = function(size: number, target: string?)
		local n = math.clamp(math.floor(size), app.config.minSize, app.config.maxSize)
		local t = target or app.data.data.settings.difficulty
		loadPuzzle(Random.new():NextInteger(1, 2 ^ 31 - 1), n, nil, { target = t })
	end

	local function startDaily()
		local key = Schema.dayKey(os.time())
		loadPuzzle(Schema.daySeed(key), app.config.dailySize, nil, {
			target = app.config.dailyDifficulty,
			daily = key,
		})
	end

	-------------------------------------------------------------------------------------------
	-- Buttons

	back.Activated:Connect(goHome)

	undoButton = ui.button({
		text = "Undo",
		style = "secondary",
		width = UDim.new(1 / 3, -8),
		height = 60,
		layoutOrder = 1,
		parent = actions,
		onClick = function()
			local view = state.view
			local session = state.session
			if view and session and session:canUndo() then
				view:undo()
			end
		end,
	})

	hintButton = ui.button({
		text = "Hint",
		style = "secondary",
		width = UDim.new(1 / 3, -8),
		height = 60,
		layoutOrder = 2,
		parent = actions,
		onClick = showHint,
	})

	restartButton = ui.button({
		text = "Restart",
		style = "secondary",
		width = UDim.new(1 / 3, -8),
		height = 60,
		layoutOrder = 3,
		parent = actions,
		onClick = function()
			local session = state.session
			if session and not session.solved then
				setConfirm(true)
			end
		end,
	})

	create("TextLabel", {
		BackgroundTransparency = 1,
		Text = "Start over?",
		FontFace = theme.fonts.heading,
		TextSize = 20,
		TextColor3 = colors.text,
		TextWrapped = true,
		Size = UDim2.new(0.34, -8, 1, 0),
		LayoutOrder = 1,
		Parent = confirmRow,
	})
	ui.button({
		text = "Yes",
		style = "danger",
		width = UDim.new(0.33, -4),
		height = 60,
		layoutOrder = 2,
		parent = confirmRow,
		onClick = function()
			setConfirm(false)
			restartBoard()
		end,
	})
	ui.button({
		text = "No",
		style = "ghost",
		width = UDim.new(0.33, -4),
		height = 60,
		layoutOrder = 3,
		parent = confirmRow,
		onClick = function()
			setConfirm(false)
		end,
	})

	-------------------------------------------------------------------------------------------
	-- Screen contract

	function screen.onShow(_self: any, params: any?)
		state.shown = true
		local p = if type(params) == "table" then params else {}
		if state.heartbeat then
			state.heartbeat:Disconnect()
		end
		state.heartbeat = RunService.Heartbeat:Connect(function(dt: number)
			local session = state.session
			if not session or state.overlay or session.solved or session.lost then
				return
			end
			session:tick(dt)
			updateTimer()
			state.saveTimer += dt
			if state.saveTimer >= SAVE_EVERY then
				state.saveTimer = 0
				save()
			end
		end)

		local current = app.data.data.current
		state.target = nil
		if p.resume and current then
			loadPuzzle(current.seed, current.size, current)
		elseif p.daily then
			startDaily()
		else
			local settings = app.data.data.settings
			startNew(p.size or settings.lastSize or app.config.defaultSize, p.difficulty)
		end
	end

	function screen.onHide(_self: any)
		save()
		state.shown = false
		state.token += 1
		state.prefetchJob = nil -- stop building in the background (a finished one is kept)
		if state.heartbeat then
			state.heartbeat:Disconnect()
			state.heartbeat = nil
		end
		setLoading(false)
		setConfirm(false)
		hideOverlay()
		cleanupBoard()
	end

	return screen
end

return GameScreen
