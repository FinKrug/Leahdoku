--!strict
-- Standard chrome for every hub game screen, so they all look and feel the same as Leahdoku
-- (see docs/GAMES.md):
--
-- local shell = GameShell.new(app, { id = "zip", title = "Zip", showTimer = true,
--                                    onBack = fn?, onHelp = fn?, onHint = fn? })
-- shell.frame     the screen's root Frame (the screen returns it as `frame`; don't parent it)
-- shell.content   the area between the top bars and the bottom area; put the game here
-- shell.bottom    Frame for game buttons (undo, restart, keyboard...). Change its height with
--                 shell.bottom.Size = UDim2.new(1, -24, 0, h) (or hide it); content follows.
-- shell:setTimerRunning(on)  shell:getElapsed()  shell:setElapsed(seconds)  shell:setTitle(text)
-- shell:setHintEnabled(on)
-- shell:showCoach(text?)     coach bubble for practice steps; nil hides it
-- shell:showWin({ title, lines = {string}, partnerLine = string?, image = string?,
--                 primary = { text, onClick }, secondary = { text, onClick }? })
-- shell:showMessage({ title, body, primary, secondary? })   generic overlay (lost, confirm...)
-- shell:hideOverlay()
-- shell:isBlocked()          true while hidden or an overlay / how-to-play is open (keyboard)
-- shell:onShow() / shell:onHide()   call from the screen's onShow / onHide
-- shell:destroy()
--
-- Top bar: back (‹), title pill, help (?). Under it a status row with the timer pill and the
-- Hint pill (only when showTimer / onHint are given). Defaults: back goes to the game's lobby
-- (GameLobby { game = id }); help opens HowToPlay with the game module's howToCards(app) or the
-- registry's text cards. The timer only counts while the screen is shown and no overlay or
-- how-to-play is open. Overlay buttons hide the overlay, then run their onClick. showWin plays a
-- heart burst but no sound: play app.audio:play("solved") / app.haptics:celebrate() yourself.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Games = require(Shared:WaitForChild("Config"):WaitForChild("Games") :: ModuleScript)

local Effects = require(script.Parent.Parent.Game.Effects)
local HowToPlay = require(script.Parent.HowToPlay)

local GameShell = {}
GameShell.__index = GameShell

local TOP_BAR = 60
local STATUS_ROW = 48
local BOTTOM_MARGIN = 14
local DEFAULT_BOTTOM = 64

export type Button = { text: string, onClick: () -> () }
export type WinOptions = {
	title: string?,
	lines: { string }?,
	partnerLine: string?,
	image: string?,
	primary: Button?,
	secondary: Button?,
}
export type MessageOptions = {
	title: string?,
	body: string?,
	primary: Button?,
	secondary: Button?,
}
export type Options = {
	id: string,
	title: string?,
	showTimer: boolean?,
	onBack: (() -> ())?,
	onHelp: (() -> ())?,
	onHint: (() -> ())?,
}

export type GameShell = typeof(setmetatable(
	{} :: {
		app: any,
		id: string,
		frame: Frame,
		content: Frame,
		bottom: Frame,
		_column: Frame,
		_title: TextLabel,
		_timerPill: Frame,
		_timerLabel: TextLabel,
		_hintButton: TextButton?,
		_statusRow: Frame,
		_coach: TextButton,
		_coachText: TextLabel,
		_overlay: GuiObject?,
		_elapsed: number,
		_running: boolean,
		_shown: boolean,
		_lastSecond: number,
		_heartbeat: RBXScriptConnection?,
		_connections: { RBXScriptConnection },
		_destroyed: boolean,
	},
	GameShell
))

local function headshot(userId: number): string
	return "rbxthumb://type=AvatarHeadShot&id=" .. string.format("%d", userId) .. "&w=150&h=150"
end

local function roundButton(app: any, text: string, parent: Instance): TextButton
	local theme = app.theme
	local btn: TextButton = app.ui.create("TextButton", {
		AutoButtonColor = false,
		BackgroundColor3 = theme.colors.surface,
		Text = text,
		FontFace = theme.fonts.heading,
		TextSize = if text == "‹" then 38 else 26,
		TextColor3 = theme.colors.text,
		AnchorPoint = Vector2.new(0, 0.5),
		Size = UDim2.fromOffset(50, 50),
		Parent = parent,
	})
	app.ui.corner(btn, UDim.new(1, 0))
	app.ui.stroke(btn, theme.colors.backgroundAccent, 2)
	app.ui.addPressEffect(btn)
	return btn
end

function GameShell.new(app: any, opts: Options): GameShell
	local ui = app.ui
	local theme = app.theme
	local colors = theme.colors
	local create = ui.create
	local def = Games.byId[opts.id]
	local accent: Color3 = if def then theme.regions[def.accent] or colors.primary else colors.primary

	local frame: Frame = create("Frame", {
		Name = if def then def.screen else "GameScreen",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
	})
	local column: Frame = create("Frame", {
		Name = "Column",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromScale(0.5, 0),
		Size = UDim2.fromScale(1, 1),
		Parent = frame,
	})
	create("UISizeConstraint", { MaxSize = Vector2.new(760, math.huge), Parent = column })

	-- Top bar: back, title, help.
	local top: Frame = create("Frame", {
		Name = "TopBar",
		BackgroundTransparency = 1,
		Position = UDim2.new(0, 12, 0, 6),
		Size = UDim2.new(1, -24, 0, TOP_BAR),
		Parent = column,
	})
	local back = roundButton(app, "‹", top)
	back.Name = "Back"
	back.Position = UDim2.fromScale(0, 0.5)
	local help = roundButton(app, "?", top)
	help.Name = "Help"
	help.AnchorPoint = Vector2.new(1, 0.5)
	help.Position = UDim2.fromScale(1, 0.5)

	local title: TextLabel = create("TextLabel", {
		Name = "Title",
		BackgroundColor3 = colors.surface,
		Text = opts.title or (if def then def.name else ""),
		FontFace = theme.fonts.heading,
		TextSize = 20,
		TextColor3 = colors.text,
		TextTruncate = Enum.TextTruncate.AtEnd,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(0, 38),
		AutomaticSize = Enum.AutomaticSize.X,
		Parent = top,
	})
	ui.corner(title, UDim.new(1, 0))
	ui.stroke(title, accent:Lerp(colors.primary, 0.35), 2)
	create("UIPadding", {
		PaddingLeft = UDim.new(0, 16),
		PaddingRight = UDim.new(0, 16),
		Parent = title,
	})
	create("UISizeConstraint", { MaxSize = Vector2.new(220, 38), Parent = title })

	-- Status row: timer and hint pills.
	local statusRow: Frame = create("Frame", {
		Name = "Status",
		BackgroundTransparency = 1,
		Position = UDim2.new(0, 12, 0, TOP_BAR + 8),
		Size = UDim2.new(1, -24, 0, STATUS_ROW - 4),
		Parent = column,
	})
	ui.list(statusRow, 10, true)

	local timerPill: Frame = create("Frame", {
		Name = "Timer",
		BackgroundColor3 = colors.surface,
		Size = UDim2.fromOffset(92, 44),
		LayoutOrder = 1,
		Visible = opts.showTimer == true,
		Parent = statusRow,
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

	local hintButton: TextButton? = nil
	if opts.onHint then
		local onHint = opts.onHint
		local hb = ui.button({
			text = "Hint",
			style = "secondary",
			width = UDim.new(0, 92),
			height = 44,
			textSize = 20,
			layoutOrder = 2,
			parent = statusRow,
			onClick = function()
				onHint()
			end,
		})
		hb.Name = "Hint"
		hintButton = hb
	end
	local hasStatus = opts.showTimer == true or opts.onHint ~= nil
	statusRow.Visible = hasStatus

	-- Bottom area for the game's buttons.
	local bottom: Frame = create("Frame", {
		Name = "Bottom",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -BOTTOM_MARGIN),
		Size = UDim2.new(1, -24, 0, DEFAULT_BOTTOM),
		Parent = column,
	})
	create("UISizeConstraint", { MaxSize = Vector2.new(520, math.huge), Parent = bottom })

	local contentTop = TOP_BAR + (if hasStatus then STATUS_ROW + 10 else 14)
	local content: Frame = create("Frame", {
		Name = "Content",
		BackgroundTransparency = 1,
		Position = UDim2.new(0, 12, 0, contentTop),
		Size = UDim2.new(1, -24, 1, -(contentTop + DEFAULT_BOTTOM + BOTTOM_MARGIN + 10)),
		Parent = column,
	})

	-- Coach bubble (practice steps): floats over the top of the content.
	local coach: TextButton = create("TextButton", {
		Name = "Coach",
		AutoButtonColor = false,
		Text = "",
		BackgroundColor3 = colors.surface,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, contentTop - 4),
		Size = UDim2.new(1, -24, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		Visible = false,
		ZIndex = 12,
		Parent = column,
	})
	create("UISizeConstraint", { MaxSize = Vector2.new(520, math.huge), Parent = coach })
	ui.corner(coach, UDim.new(0, 16))
	ui.stroke(coach, accent:Lerp(colors.primary, 0.5), 2)
	ui.padding(coach, 10)
	create("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		VerticalAlignment = Enum.VerticalAlignment.Center,
		Padding = UDim.new(0, 10),
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = coach,
	})
	local coachIcon: ImageLabel = create("ImageLabel", {
		BackgroundColor3 = accent,
		Image = if def then app.characters:imageFor(def.icon) else "",
		ScaleType = Enum.ScaleType.Fit,
		Size = UDim2.fromOffset(40, 40),
		LayoutOrder = 1,
		ZIndex = 13,
		Parent = coach,
	})
	ui.corner(coachIcon, UDim.new(1, 0))
	local coachText: TextLabel = create("TextLabel", {
		BackgroundTransparency = 1,
		Text = "",
		FontFace = theme.fonts.bold,
		TextSize = theme.textSize.body,
		TextColor3 = colors.text,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		Size = UDim2.new(1, -50, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		LayoutOrder = 2,
		ZIndex = 13,
		Parent = coach,
	})
	-- Review fix: the bubble floats over the top of the content (Word hive's Done button and
	-- rank row, the top row of a practice board on small phones) and, being a button, it
	-- swallowed every tap there. Tapping it now tucks it away; the next coach step shows again.
	coach.Activated:Connect(function()
		coach.Visible = false
	end)

	local self = setmetatable({
		app = app,
		id = opts.id,
		frame = frame,
		content = content,
		bottom = bottom,
		_column = column,
		_title = title,
		_timerPill = timerPill,
		_timerLabel = timerLabel,
		_hintButton = hintButton,
		_statusRow = statusRow,
		_coach = coach,
		_coachText = coachText,
		_overlay = nil :: GuiObject?,
		_elapsed = 0,
		_running = false,
		_shown = false,
		_lastSecond = -1,
		_heartbeat = nil :: RBXScriptConnection?,
		_connections = {},
		_destroyed = false,
	}, GameShell)

	-- Content fills whatever the bottom area leaves.
	local function relayout()
		local bottomHeight = if bottom.Visible then bottom.Size.Y.Offset else 0
		content.Size = UDim2.new(1, -24, 1, -(contentTop + bottomHeight + BOTTOM_MARGIN + 10))
	end
	table.insert(self._connections, bottom:GetPropertyChangedSignal("Size"):Connect(relayout))
	table.insert(self._connections, bottom:GetPropertyChangedSignal("Visible"):Connect(relayout))

	back.Activated:Connect(function()
		app.audio:play("button")
		app.haptics:tap()
		if opts.onBack then
			opts.onBack()
		else
			local lobby = if def and def.lobby then def.lobby else "GameLobby"
			app.router:show(lobby, { game = opts.id })
		end
	end)
	help.Activated:Connect(function()
		app.audio:play("button")
		app.haptics:tap()
		if opts.onHelp then
			opts.onHelp()
		else
			GameShell.showHowTo(app, opts.id)
		end
	end)
	return self
end

-- A game's sticker on a soft circle in its accent color (used by Home, lobbies and
-- placeholders). Returns the circle (size it / position it yourself) and the sticker image.
function GameShell.iconBadge(app: any, id: string, size: number): (Frame, ImageLabel)
	local theme = app.theme
	local def = Games.byId[id]
	local accent: Color3 = if def then theme.regions[def.accent] or theme.colors.primary
		else theme.colors.primary
	local circle: Frame = app.ui.create("Frame", {
		Name = "Icon",
		BackgroundColor3 = accent,
		Size = UDim2.fromOffset(size, size),
	})
	app.ui.corner(circle, UDim.new(1, 0))
	app.ui.stroke(circle, accent:Lerp(Color3.new(1, 1, 1), 0.5), 3)
	local image: ImageLabel = app.ui.create("ImageLabel", {
		Name = "Sticker",
		BackgroundTransparency = 1,
		Image = if def then app.characters:imageFor(def.icon) else "",
		ScaleType = Enum.ScaleType.Fit,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.86, 0.86),
		Parent = circle,
	})
	return circle, image
end

-- The accent color for a game (Theme.regions[def.accent]).
function GameShell.accent(app: any, id: string): Color3
	local def = Games.byId[id]
	return if def then app.theme.regions[def.accent] or app.theme.colors.primary
		else app.theme.colors.primary
end

-- Avatar headshot image for a Roblox user id.
GameShell.headshot = headshot

-- Opens a game's how-to-play: the game screen module's howToCards(app) when it has one,
-- otherwise the registry's text cards.
function GameShell.showHowTo(app: any, id: string, onDone: (() -> ())?)
	local def = Games.byId[id]
	local cards: any = if def then def.howTo else {}
	local module = if app.gameModule then app.gameModule(id) else nil
	if module and type(module.howToCards) == "function" then
		local ok, result = pcall(module.howToCards, app)
		if ok and type(result) == "table" and #result > 0 then
			cards = result
		elseif not ok then
			warn(`[GameShell] {id}.howToCards failed: {result}`)
		end
	end
	HowToPlay.show(app, {
		title = "How to play " .. (if def then def.name else ""),
		cards = cards,
		onDone = onDone,
	})
end

------------------------------------------------------------------------------------------------
-- Timer

function GameShell._paintTimer(self: GameShell)
	local sec = math.floor(self._elapsed)
	if sec ~= self._lastSecond then
		self._lastSecond = sec
		self._timerLabel.Text = Games.formatTime(sec)
	end
end

function GameShell._syncHeartbeat(self: GameShell)
	local want = self._running and self._shown and not self._destroyed
	if want and not self._heartbeat then
		self._heartbeat = RunService.Heartbeat:Connect(function(dt: number)
			if self._overlay or HowToPlay.isOpen() then
				return
			end
			self._elapsed += dt
			self:_paintTimer()
		end)
	elseif not want and self._heartbeat then
		self._heartbeat:Disconnect()
		self._heartbeat = nil
	end
end

function GameShell.setTimerRunning(self: GameShell, on: boolean)
	self._running = on
	self:_syncHeartbeat()
end

function GameShell.getElapsed(self: GameShell): number
	return self._elapsed
end

function GameShell.setElapsed(self: GameShell, seconds: number)
	self._elapsed = if type(seconds) == "number" and seconds == seconds
		then math.max(0, seconds)
		else 0
	self._lastSecond = -1
	self:_paintTimer()
end

function GameShell.setTitle(self: GameShell, text: string)
	self._title.Text = text
end

function GameShell.setHintEnabled(self: GameShell, on: boolean)
	local hb = self._hintButton
	if hb then
		hb.Active = on
		hb.TextTransparency = if on then 0 else 0.55
	end
end

------------------------------------------------------------------------------------------------
-- Coach bubble

function GameShell.showCoach(self: GameShell, text: string?)
	if text == nil or text == "" then
		self._coach.Visible = false
		return
	end
	local wasVisible = self._coach.Visible
	self._coachText.Text = text
	self._coach.Visible = true
	Effects.pop(self._coach, if wasVisible then 0.92 else 0.7)
end

------------------------------------------------------------------------------------------------
-- Overlays

function GameShell.hideOverlay(self: GameShell)
	local overlay = self._overlay
	self._overlay = nil
	if overlay then
		overlay:Destroy()
	end
end

-- Dims the screen and shows a card; build(card) fills it. Returns the card.
function GameShell._showOverlay(self: GameShell, build: (Frame) -> ()): Frame
	self:hideOverlay()
	local app = self.app
	local ui = app.ui
	local theme = app.theme
	local overlay: TextButton = ui.create("TextButton", {
		Name = "Overlay",
		AutoButtonColor = false,
		Text = "",
		BackgroundColor3 = Color3.fromRGB(74, 40, 62),
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(2, 2),
		ZIndex = 20,
		Parent = self.frame,
	})
	TweenService:Create(overlay, theme.tween.normal, { BackgroundTransparency = 0.5 }):Play()
	local card: Frame = ui.card(overlay)
	card.AnchorPoint = Vector2.new(0.5, 0.5)
	card.Position = UDim2.fromScale(0.5, 0.5)
	card.Size = UDim2.new(0.43, 0, 0, 0) -- 86% of the screen (the overlay is 2x)
	ui.create("UISizeConstraint", { MaxSize = Vector2.new(380, math.huge), Parent = card })
	self._overlay = overlay
	build(card)
	Effects.pop(card, 0.6)
	return card
end

function GameShell._buttons(self: GameShell, card: Frame, order: number, opts: any)
	local ui = self.app.ui
	for i, key in { "primary", "secondary" } do
		local b = opts[key]
		if type(b) == "table" and type(b.text) == "string" then
			ui.button({
				text = b.text,
				style = if i == 1 then "primary" else "secondary",
				layoutOrder = order + i,
				parent = card,
				onClick = function()
					self:hideOverlay()
					if type(b.onClick) == "function" then
						b.onClick()
					end
				end,
			})
		end
	end
end

function GameShell.showWin(self: GameShell, opts: WinOptions)
	local app = self.app
	local ui = app.ui
	local theme = app.theme
	local colors = theme.colors
	local create = ui.create
	self:setTimerRunning(false)
	self:showCoach(nil)
	self:_showOverlay(function(card: Frame)
		if opts.image then
			local holder: Frame = create("Frame", {
				BackgroundTransparency = 1,
				Size = UDim2.new(1, 0, 0, 92),
				LayoutOrder = 1,
				Parent = card,
			})
			local sticker: ImageLabel = create("ImageLabel", {
				BackgroundTransparency = 1,
				Image = opts.image,
				ScaleType = Enum.ScaleType.Fit,
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromScale(0.5, 0.5),
				Size = UDim2.fromOffset(88, 88),
				Parent = holder,
			})
			Effects.pop(sticker, 0.3)
			Effects.idleBob(sticker, 5)
		end
		ui.label({
			text = opts.title or "Solved!",
			font = theme.fonts.title,
			size = theme.textSize.title,
			color = colors.primary,
			height = 54,
			wrap = true,
			layoutOrder = 2,
			parent = card,
		})
		local lines: { string } = if type(opts.lines) == "table" then opts.lines else {}
		for i, line in lines do
			ui.label({
				text = line,
				font = if i == 1 then theme.fonts.heading else theme.fonts.body,
				size = if i == 1 then 30 else theme.textSize.body,
				color = if i == 1 then colors.text else colors.textMuted,
				wrap = true,
				layoutOrder = 2 + i,
				parent = card,
			})
		end
		if opts.partnerLine then
			local row: Frame = create("Frame", {
				BackgroundTransparency = 1,
				Size = UDim2.new(1, 0, 0, 0),
				AutomaticSize = Enum.AutomaticSize.Y,
				LayoutOrder = 50,
				Parent = card,
			})
			ui.list(row, 8, true)
			local partnerId = app.config.partnerOf(Players.LocalPlayer.UserId)
			local avatar: ImageLabel = create("ImageLabel", {
				BackgroundColor3 = colors.backgroundAccent,
				Image = headshot(partnerId),
				ScaleType = Enum.ScaleType.Crop,
				Size = UDim2.fromOffset(32, 32),
				LayoutOrder = 1,
				Parent = row,
			})
			ui.corner(avatar, UDim.new(1, 0))
			create("TextLabel", {
				BackgroundTransparency = 1,
				Text = opts.partnerLine,
				FontFace = theme.fonts.body,
				TextSize = theme.textSize.body,
				TextColor3 = colors.text,
				TextWrapped = true,
				TextXAlignment = Enum.TextXAlignment.Left,
				Size = UDim2.new(1, -40, 0, 0),
				AutomaticSize = Enum.AutomaticSize.Y,
				LayoutOrder = 2,
				Parent = row,
			})
		end
		self:_buttons(card, 60, opts)
	end)
	-- On the dim layer (the card has a list layout). It is 2x the screen, centered on it.
	local overlay = self._overlay
	if overlay then
		Effects.heartBurst(overlay, UDim2.fromScale(0.5, 0.42), 18, 170)
	end
end

function GameShell.showMessage(self: GameShell, opts: MessageOptions)
	local app = self.app
	local ui = app.ui
	local theme = app.theme
	self:_showOverlay(function(card: Frame)
		ui.label({
			text = opts.title or "",
			font = theme.fonts.title,
			size = 32,
			wrap = true,
			layoutOrder = 1,
			parent = card,
		})
		if opts.body then
			ui.label({
				text = opts.body,
				color = theme.colors.textMuted,
				wrap = true,
				layoutOrder = 2,
				parent = card,
			})
		end
		self:_buttons(card, 10, opts)
	end)
end

-- Review fix: true while the screen is hidden or a win / message overlay or how-to-play is up,
-- so screens can ignore physical keys then (they no longer rely on gameProcessedEvent).
function GameShell.isBlocked(self: GameShell): boolean
	return not self._shown or self._destroyed or self._overlay ~= nil or HowToPlay.isOpen()
end

------------------------------------------------------------------------------------------------
-- Lifecycle

function GameShell.onShow(self: GameShell)
	self._shown = true
	self:_syncHeartbeat()
end

function GameShell.onHide(self: GameShell)
	self._shown = false
	self:_syncHeartbeat()
end

function GameShell.destroy(self: GameShell)
	self._destroyed = true
	self:_syncHeartbeat()
	for _, c in self._connections do
		c:Disconnect()
	end
	table.clear(self._connections)
	self:hideOverlay()
	self.frame:Destroy()
end

return GameShell
