--!strict
-- Home is the Today hub: title, a warning if progress can't be saved this session, the Us card
-- (both avatars, how many of today's puzzles each has done), then one card per game in
-- Config/Games order (sticker, name, my result today, the other player's result today with their
-- avatar, and that game's together streak), then Characters and Settings. Tapping a card opens
-- the game's lobby. Everything refreshes on every show; the other player's progress is fetched
-- in the background. Cards slide in one after another.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Schema = require(Shared:WaitForChild("Save"):WaitForChild("Schema") :: ModuleScript)
local Games = require(Shared:WaitForChild("Config"):WaitForChild("Games") :: ModuleScript)

local GameShell = require(script.Parent.Parent.UI.GameShell)
local Shapes = require(script.Parent.Parent.UI.Shapes)
local Effects = require(script.Parent.Parent.Game.Effects)

local Home = {}

local CARD_HEIGHT = 128
local PARTNER_MAX_AGE = 10 -- seconds a fetched partner answer is reused
local STAGGER = 0.05

-- "just now", "5m ago", "3h ago", "2d ago"
local function ago(seconds: number): string
	local s = math.max(0, math.floor(seconds))
	if s < 90 then
		return "just now"
	elseif s < 3600 then
		return `{s // 60}m ago`
	elseif s < 86400 then
		return `{s // 3600}h ago`
	end
	return `{s // 86400}d ago`
end

-- "Friday, December 25" for a day key.
local function longDate(key: string): string
	local t = Schema.dayNumber(key) * 86400
	local day = tonumber(string.sub(key, 9, 10)) or 1
	return `{os.date("!%A", t)}, {os.date("!%B", t)} {day}`
end

-- Is today's daily in progress? Leahdoku's board has `daily`; other games' blobs are game-owned,
-- so this checks the usual names (`daily`, or `day` without an "unlimited" mode).
local function playingToday(id: string, data: any, today: string): boolean
	if id == "leahdoku" then
		return data.current ~= nil and data.current.daily == today
	end
	local g = data.games[id]
	local current = if g then g.current else nil
	if type(current) ~= "table" or current.mode == "unlimited" or current.practice == true then
		return false
	end
	return current.daily == today or current.day == today
end

-- A day's result in a few characters: "1:42", "42 points", "18 moves".
type DayResult = { time: number, won: boolean, score: number? }
local function short(def: Games.GameDef, result: DayResult): string
	if not result.won then
		return "tried"
	end
	if def.timeless and result.score == nil then
		return "played"
	end
	if def.scoreLabel and result.score ~= nil then
		-- Review fix: the shared plural helper ("1 guess", "4 guesses", "1 move", "2 points").
		return Games.countText(result.score, def.scoreLabel)
	end
	return Games.formatTime(result.time)
end

function Home.new(app: any)
	local ui = app.ui
	local theme = app.theme
	local colors = theme.colors
	local config = app.config
	local create = ui.create

	local frame: Frame = create("Frame", {
		Name = "Home",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
	})
	local scroll, column = ui.page(frame, 480)

	-- Title with a sticker bobbing on each side.
	local titleRow: Frame = create("Frame", {
		Name = "Title",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 92),
		LayoutOrder = 1,
		Parent = column,
	})
	local title: TextLabel = create("TextLabel", {
		BackgroundTransparency = 1,
		Text = "Leahdoku",
		FontFace = theme.fonts.title,
		TextSize = 50,
		TextColor3 = colors.primary,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.new(1, -120, 1, 0),
		Parent = titleRow,
	})
	create("UIStroke", {
		Color = colors.surface,
		Thickness = 4,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual,
		Parent = title,
	})

	local bobTweens: { Tween } = {}
	local stickers: { ImageLabel } = {}
	for i, x in { 0.07, 0.93 } do
		local sticker: ImageLabel = create("ImageLabel", {
			BackgroundTransparency = 1,
			ScaleType = Enum.ScaleType.Fit,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(x, 0.5),
			Size = UDim2.fromOffset(58, 58),
			Rotation = if i == 1 then -8 else 8,
			Parent = titleRow,
		})
		local info = TweenInfo.new(
			1.4 + i * 0.25,
			Enum.EasingStyle.Sine,
			Enum.EasingDirection.InOut,
			-1,
			true,
			i * 0.3
		)
		table.insert(
			bobTweens,
			TweenService:Create(sticker, info, {
				Position = UDim2.new(x, 0, 0.5, -8),
				Rotation = if i == 1 then 6 else -6,
			})
		)
		stickers[i] = sticker
	end

	ui.label({
		text = "a puzzle book made for Leah",
		size = theme.textSize.small,
		color = colors.textMuted,
		parent = column,
		layoutOrder = 2,
	})

	-- Shown when this session can't save (the save didn't load): better to say so than to let
	-- her think her progress was wiped.
	local saveWarning = ui.label({
		text = "Your progress couldn't load, so nothing will be saved right now. "
			.. "Close the game and open it again to fix it.",
		size = theme.textSize.small,
		color = colors.bad,
		wrap = true,
		parent = column,
		layoutOrder = 3,
	})

	------------------------------------------------------------------------------------------
	-- Us: both players side by side.

	local usCard = ui.card(column, 4)
	ui.label({
		text = "Us ♥",
		font = theme.fonts.heading,
		size = 24,
		align = Enum.TextXAlignment.Left,
		parent = usCard,
		layoutOrder = 1,
	})
	local usRow: Frame = create("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		LayoutOrder = 2,
		Parent = usCard,
	})
	ui.list(usRow, 12, true)

	type Side = { avatar: ImageLabel, name: TextLabel, lines: TextLabel }
	local function makeSide(order: number): Side
		local col: Frame = create("Frame", {
			BackgroundTransparency = 1,
			Size = UDim2.new(0.5, -6, 0, 0),
			AutomaticSize = Enum.AutomaticSize.Y,
			LayoutOrder = order,
			Parent = usRow,
		})
		ui.list(col, 4)
		local avatar: ImageLabel = create("ImageLabel", {
			BackgroundColor3 = colors.backgroundAccent,
			Size = UDim2.fromOffset(64, 64),
			ScaleType = Enum.ScaleType.Crop,
			LayoutOrder = 1,
			Parent = col,
		})
		ui.corner(avatar, UDim.new(1, 0))
		ui.stroke(avatar, colors.primary, 2)
		local name = ui.label({
			text = "",
			font = theme.fonts.heading,
			size = 20,
			parent = col,
			layoutOrder = 2,
		})
		local lines = ui.label({
			text = "",
			size = theme.textSize.small,
			color = colors.textMuted,
			wrap = true,
			parent = col,
			layoutOrder = 3,
		})
		return { avatar = avatar, name = name, lines = lines }
	end
	local meSide = makeSide(1)
	local partnerSide = makeSide(2)

	------------------------------------------------------------------------------------------
	-- Today: one card per game.

	local todayHeader: Frame = create("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		LayoutOrder = 5,
		Parent = column,
	})
	ui.list(todayHeader, 0)
	local todayLabel = ui.label({
		text = "Today",
		font = theme.fonts.heading,
		size = 26,
		align = Enum.TextXAlignment.Left,
		parent = todayHeader,
		layoutOrder = 1,
	})
	ui.label({
		text = "Fresh puzzles every midnight (Central time), the same for both of you",
		size = theme.textSize.small,
		color = colors.textMuted,
		align = Enum.TextXAlignment.Left,
		wrap = true,
		parent = todayHeader,
		layoutOrder = 2,
	})

	type GameCard = {
		def: Games.GameDef,
		holder: Frame,
		card: TextButton,
		scale: UIScale,
		stroke: UIStroke,
		sticker: ImageLabel,
		doneBadge: Frame,
		myCheck: Frame,
		myText: TextLabel,
		partnerAvatar: ImageLabel,
		partnerCheck: Frame,
		partnerText: TextLabel,
		streak: TextLabel,
		wasDone: boolean?,
	}

	local function smallCheck(parent: Instance, order: number, size: number): Frame
		local dot: Frame = create("Frame", {
			BackgroundColor3 = colors.good,
			Size = UDim2.fromOffset(size, size),
			LayoutOrder = order,
			Parent = parent,
		})
		ui.corner(dot, UDim.new(1, 0))
		local check = Shapes.check(colors.primaryText)
		check.Size = UDim2.fromScale(0.82, 0.82)
		check.Parent = dot
		return dot
	end

	local function statusText(parent: Instance, order: number): TextLabel
		return create("TextLabel", {
			BackgroundTransparency = 1,
			Text = "",
			FontFace = theme.fonts.bold,
			TextSize = theme.textSize.small,
			TextColor3 = colors.text,
			Size = UDim2.fromOffset(0, 24),
			AutomaticSize = Enum.AutomaticSize.X,
			LayoutOrder = order,
			Parent = parent,
		})
	end

	local cards: { GameCard } = {}
	for i, def in Games.list do
		local holder: Frame = create("Frame", {
			Name = "Game_" .. def.id,
			BackgroundTransparency = 1,
			Size = UDim2.new(1, 0, 0, CARD_HEIGHT),
			LayoutOrder = 10 + i,
			Parent = column,
		})
		local card: TextButton = create("TextButton", {
			Name = "Card",
			AutoButtonColor = false,
			Text = "",
			BackgroundColor3 = colors.surface,
			Size = UDim2.fromScale(1, 1),
			Parent = holder,
		})
		ui.corner(card)
		local accent = GameShell.accent(app, def.id)
		local stroke = ui.stroke(card, accent, 2)
		local scale: UIScale = create("UIScale", { Parent = card })
		ui.addPressEffect(card)

		local badge, sticker = GameShell.iconBadge(app, def.id, 64)
		badge.Position = UDim2.fromOffset(14, 14)
		badge.Parent = card

		create("TextLabel", {
			BackgroundTransparency = 1,
			Text = def.name,
			FontFace = theme.fonts.heading,
			TextSize = 22,
			TextColor3 = colors.text,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Position = UDim2.fromOffset(92, 12),
			Size = UDim2.new(1, -140, 0, 26),
			Parent = card,
		})
		create("TextLabel", {
			BackgroundTransparency = 1,
			Text = def.blurb,
			FontFace = theme.fonts.body,
			TextSize = theme.textSize.small,
			TextColor3 = colors.textMuted,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Position = UDim2.fromOffset(92, 38),
			Size = UDim2.new(1, -104, 0, 18),
			Parent = card,
		})

		local doneBadge = smallCheck(card, 0, 30)
		doneBadge.AnchorPoint = Vector2.new(1, 0)
		doneBadge.Position = UDim2.new(1, -12, 0, 12)

		local status: Frame = create("Frame", {
			BackgroundTransparency = 1,
			Position = UDim2.fromOffset(92, 62),
			Size = UDim2.new(1, -104, 0, 26),
			Parent = card,
		})
		create("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			VerticalAlignment = Enum.VerticalAlignment.Center,
			Padding = UDim.new(0, 5),
			SortOrder = Enum.SortOrder.LayoutOrder,
			Parent = status,
		})
		local myCheck = smallCheck(status, 1, 18)
		local myText = statusText(status, 2)
		create("Frame", {
			BackgroundTransparency = 1,
			Size = UDim2.fromOffset(8, 1),
			LayoutOrder = 3,
			Parent = status,
		})
		local partnerAvatar: ImageLabel = create("ImageLabel", {
			BackgroundColor3 = colors.backgroundAccent,
			ScaleType = Enum.ScaleType.Crop,
			Size = UDim2.fromOffset(24, 24),
			LayoutOrder = 4,
			Parent = status,
		})
		ui.corner(partnerAvatar, UDim.new(1, 0))
		ui.stroke(partnerAvatar, accent, 1)
		local partnerCheck = smallCheck(status, 5, 18)
		local partnerText = statusText(status, 6)

		local streak: TextLabel = create("TextLabel", {
			BackgroundTransparency = 1,
			Text = "",
			FontFace = theme.fonts.bold,
			TextSize = theme.textSize.small,
			TextColor3 = colors.primary,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Position = UDim2.fromOffset(92, 94),
			Size = UDim2.new(1, -104, 0, 20),
			Parent = card,
		})

		card.Activated:Connect(function()
			app.audio:play("button")
			app.haptics:tap()
			app.router:show(def.lobby or "GameLobby", { game = def.id })
		end)

		table.insert(cards, {
			def = def,
			holder = holder,
			card = card,
			scale = scale,
			stroke = stroke,
			sticker = sticker,
			doneBadge = doneBadge,
			myCheck = myCheck,
			myText = myText,
			partnerAvatar = partnerAvatar,
			partnerCheck = partnerCheck,
			partnerText = partnerText,
			streak = streak,
			wasDone = nil,
		})
	end

	------------------------------------------------------------------------------------------
	-- Characters / Settings.

	local navRow: Frame = create("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 52),
		LayoutOrder = 100,
		Parent = column,
	})
	ui.list(navRow, 12, true)
	ui.button({
		text = "Characters",
		style = "secondary",
		width = UDim.new(0.5, -6),
		layoutOrder = 1,
		parent = navRow,
		onClick = function()
			app.router:show("Characters")
		end,
	})
	ui.button({
		text = "Settings",
		style = "secondary",
		width = UDim.new(0.5, -6),
		layoutOrder = 2,
		parent = navRow,
		onClick = function()
			app.router:show("Settings")
		end,
	})

	------------------------------------------------------------------------------------------
	-- Refresh

	local partner: any = nil -- the last answer from app.data:getPartner()
	local partnerLoading = false

	local function pickStickers()
		local ids = app.characters:enabledIds()
		local first = ids[math.random(1, #ids)]
		local second = first
		if #ids > 1 then
			while second == first do
				second = ids[math.random(1, #ids)]
			end
		end
		stickers[1].Image = app.characters:imageFor(first)
		stickers[2].Image = app.characters:imageFor(second)
	end

	-- Today's result for a game from a save (mine) or a summary (theirs). Leahdoku stores only a
	-- time per day; the other games store a Result.
	local function todaysResult(id: string, source: any, today: string): DayResult?
		if source == nil then
			return nil
		end
		if id == "leahdoku" then
			local time = source.daily[today]
			return if time then { time = time, won = true, score = nil } else nil
		end
		local g = source.games[id]
		return if g then g.daily[today] else nil
	end

	local function countDone(source: any, today: string): number
		local n = 0
		for _, def in Games.list do
			if todaysResult(def.id, source, today) ~= nil then
				n += 1
			end
		end
		return n
	end

	local function refreshUs(today: string)
		local data = app.data.data
		local localPlayer = Players.LocalPlayer
		local total = #Games.list
		meSide.avatar.Image = GameShell.headshot(localPlayer.UserId)
		meSide.name.Text = config.names[localPlayer.UserId] or "You"
		local mine = countDone(data, today)
		meSide.lines.Text = if mine == total
			then `All {total} done today! ♥`
			else `{mine} of {total} done today`

		local partnerId = config.partnerOf(localPlayer.UserId)
		partnerSide.avatar.Image = GameShell.headshot(partnerId)
		partnerSide.name.Text = config.names[partnerId] or "Your person"
		if partner == nil then
			partnerSide.lines.Text = if partnerLoading then "Loading…" else "Can't see right now"
			return
		end
		local lines = {}
		local summary = partner.summary
		if summary then
			local theirs = countDone(summary, today)
			table.insert(
				lines,
				if theirs == total
					then `All {total} done today! ♥`
					else `{theirs} of {total} done today`
			)
		else
			table.insert(lines, "Nothing played yet")
		end
		if partner.online then
			table.insert(lines, "Playing now ♥")
		elseif partner.savedAt > 0 then
			table.insert(lines, "Here " .. ago(os.time() - partner.savedAt))
		end
		partnerSide.lines.Text = table.concat(lines, "\n")
	end

	local function refreshCard(c: GameCard, today: string)
		local def = c.def
		local id = def.id
		local data = app.data.data
		local summary = if partner then partner.summary else nil
		local mine = todaysResult(id, data, today)
		local theirs = todaysResult(id, summary, today)
		local accent = GameShell.accent(app, id)
		local done = mine ~= nil

		c.card.BackgroundColor3 = if done
			then accent:Lerp(colors.surface, 0.72)
			else colors.surface
		c.stroke.Color = if done then accent:Lerp(colors.good, 0.35) else accent
		c.stroke.Thickness = if done then 3 else 2
		c.doneBadge.Visible = done
		if done and c.wasDone == false then
			Effects.pop(c.doneBadge, 0.2) -- just finished since the last visit
		end
		c.wasDone = done

		c.myCheck.Visible = mine ~= nil and mine.won
		c.myText.Text = if mine
			then `You {short(def, mine)}`
			elseif playingToday(id, data, today) then "You: playing…"
			else "You: not yet"
		c.myText.TextColor3 = if mine then colors.text else colors.textMuted

		local localPlayer = Players.LocalPlayer
		local partnerId = config.partnerOf(localPlayer.UserId)
		c.partnerAvatar.Image = GameShell.headshot(partnerId)
		c.partnerCheck.Visible = theirs ~= nil and theirs.won
		c.partnerText.Text = if theirs
			then short(def, theirs)
			elseif partner then "not yet"
			else "…"
		c.partnerText.TextColor3 = if theirs then colors.text else colors.textMuted

		-- That game's together streak (unlimited: from the stored runs, see Schema "Runs").
		if summary == nil then
			c.streak.Text = ""
			return
		end
		local streak, both
		if id == "leahdoku" then
			streak, both = Schema.togetherStreakFor(data, summary, today)
		else
			local myGame = data.games[id]
			local theirGame = summary.games[id]
			if myGame == nil or theirGame == nil then
				c.streak.Text = ""
				return
			end
			streak, both = Schema.togetherGameStreakFor(myGame, theirGame, today)
		end
		if streak == 0 then
			c.streak.Text = "Play together to start a streak ♥"
			c.streak.TextColor3 = colors.textMuted
		else
			local days = if streak == 1 then "1 day" else `{streak} days`
			c.streak.Text = if both
				then `{days} together ♥`
				else `{days} together ♥ · keep it going!`
			c.streak.TextColor3 = colors.primary
		end
	end

	local function refresh()
		local today = Schema.dayKey(os.time())
		saveWarning.Visible = not app.data.canSave
		todayLabel.Text = "Today · " .. longDate(today)
		refreshUs(today)
		for _, c in cards do
			refreshCard(c, today)
		end
	end

	-- Cards slide up and pop in, one after another.
	local entranceToken = 0
	local function playEntrance()
		entranceToken += 1
		local token = entranceToken
		for i, c in cards do
			c.card.Position = UDim2.fromOffset(0, 22)
			c.scale.Scale = 0.94
			task.delay((i - 1) * STAGGER, function()
				if token ~= entranceToken then
					return
				end
				TweenService:Create(c.card, theme.tween.pop, { Position = UDim2.fromOffset(0, 0) })
					:Play()
				TweenService:Create(c.scale, theme.tween.pop, { Scale = 1 }):Play()
			end)
		end
	end

	local screen = { frame = frame, shown = false }

	local function fetchPartner(maxAge: number?)
		if partnerLoading then
			return
		end
		partnerLoading = true
		if partner == nil then
			refresh()
		end
		task.spawn(function()
			local answer = app.data:getPartner(maxAge)
			partnerLoading = false
			if answer then
				partner = answer
			end
			if screen.shown then
				refresh()
			end
		end)
	end

	-- The other player just finished something: show it right away.
	app.data:onPartnerSolved(function()
		if screen.shown then
			task.delay(2, fetchPartner, nil) -- give their server a moment to record it
		end
	end)

	function screen.onShow(_self: any, _params: any?)
		screen.shown = true
		refresh()
		fetchPartner(PARTNER_MAX_AGE)
		pickStickers()
		scroll.CanvasPosition = Vector2.zero
		for _, t in bobTweens do
			t:Play()
		end
		playEntrance()
	end

	function screen.onHide(_self: any)
		screen.shown = false
		entranceToken += 1
		for _, t in bobTweens do
			t:Pause()
		end
		for _, c in cards do
			c.card.Position = UDim2.fromOffset(0, 0)
			c.scale.Scale = 1
		end
	end

	return screen
end

return Home
