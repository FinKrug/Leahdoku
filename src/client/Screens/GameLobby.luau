--!strict
-- The lobby for one hub game (params: { game = id }): the game's sticker and name, Continue
-- (when a game is in progress), today's puzzle with both players' results, Unlimited, How to
-- play, Practice, and stats (played, won, best, my streak, our together streak).
--
-- It opens the game's screen (Config/Games `screen`) with { daily = true }, { unlimited = true },
-- { resume = true } or { practice = true }. The first visit opens How to play by itself, then
-- offers a practice round (if the game has one) and marks the help as seen.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Schema = require(Shared:WaitForChild("Save"):WaitForChild("Schema") :: ModuleScript)
local Games = require(Shared:WaitForChild("Config"):WaitForChild("Games") :: ModuleScript)

local GameShell = require(script.Parent.Parent.UI.GameShell)
local Shapes = require(script.Parent.Parent.UI.Shapes)
local Effects = require(script.Parent.Parent.Game.Effects)

local GameLobby = {}

local PARTNER_MAX_AGE = 15 -- seconds a fetched partner answer is reused

-- Does this saved game look like today's daily? Game blobs are game-owned, so this checks the
-- usual field names: `daily` (a day key) or `day` with a mode that isn't "unlimited".
local function isTodaysDaily(current: any, today: string): boolean
	if type(current) ~= "table" or current.mode == "unlimited" or current.practice == true then
		return false
	end
	return current.daily == today or current.day == today
end

-- Review fix: a game blob that starting Unlimited won't lose: today's daily, or a recorded daily
-- she keeps playing (Hive's "extra", its day in `of`). Each game parks those in
-- `extra.parkedDaily` before an unlimited board replaces them.
local function isKeptByParking(current: any, today: string): boolean
	return isTodaysDaily(current, today) or (type(current) == "table" and current.of == today)
end

-- Review fix: today's daily set aside while she played unlimited. Every game parks it in
-- `extra.parkedDaily` (its day under the game's usual field, `daily` or `day`).
local function hasParkedDaily(extra: any, today: string): boolean
	return type(extra) == "table" and isTodaysDaily(extra.parkedDaily, today)
end

local function plural(n: number, one: string, many: string): string
	return `{n} {if n == 1 then one else many}`
end

function GameLobby.new(app: any)
	local ui = app.ui
	local theme = app.theme
	local colors = theme.colors
	local config = app.config
	local create = ui.create

	local frame: Frame = create("Frame", {
		Name = "GameLobby",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
	})
	local scroll, column = ui.page(frame, 480)

	-- Top bar.
	local topBar: Frame = create("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 52),
		LayoutOrder = 1,
		Parent = column,
	})
	local back = ui.button({
		text = "Back",
		style = "ghost",
		width = UDim.new(0, 92),
		height = 48,
		textSize = 20,
		parent = topBar,
		onClick = function()
			app.router:show("Home")
		end,
	})
	back.AnchorPoint = Vector2.new(0, 0.5)
	back.Position = UDim2.fromScale(0, 0.5)

	-- Hero: sticker, name, blurb.
	local hero: Frame = ui.card(column, 2)
	local heroStroke = hero:FindFirstChildOfClass("UIStroke") :: UIStroke
	local iconHolder: Frame = create("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 100),
		LayoutOrder = 1,
		Parent = hero,
	})
	local nameLabel = ui.label({
		text = "",
		font = theme.fonts.title,
		size = 38,
		color = colors.primary,
		wrap = true,
		parent = hero,
		layoutOrder = 2,
	})
	create("UIStroke", {
		Color = colors.surface,
		Thickness = 3,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual,
		Parent = nameLabel,
	})
	local blurbLabel = ui.label({
		text = "",
		color = colors.textMuted,
		wrap = true,
		parent = hero,
		layoutOrder = 3,
	})

	-- Continue.
	local continueButton = ui.button({
		text = "Continue",
		height = 64,
		layoutOrder = 3,
		parent = column,
		onClick = function() end,
	})

	-- Today's puzzle.
	local dailyCard = ui.card(column, 4)
	ui.label({
		text = "Today's puzzle",
		font = theme.fonts.heading,
		size = 24,
		align = Enum.TextXAlignment.Left,
		parent = dailyCard,
		layoutOrder = 1,
	})
	local dailyInfo = ui.label({
		text = "",
		size = theme.textSize.small,
		color = colors.textMuted,
		align = Enum.TextXAlignment.Left,
		wrap = true,
		parent = dailyCard,
		layoutOrder = 2,
	})

	type ResultRow = {
		frame: Frame,
		avatar: ImageLabel,
		name: TextLabel,
		value: TextLabel,
		check: Frame,
	}
	local function resultRow(order: number): ResultRow
		local row: Frame = create("Frame", {
			BackgroundColor3 = colors.surfaceMuted,
			Size = UDim2.new(1, 0, 0, 52),
			LayoutOrder = order,
			Parent = dailyCard,
		})
		ui.corner(row, theme.radiusSmall)
		local avatar: ImageLabel = create("ImageLabel", {
			BackgroundColor3 = colors.backgroundAccent,
			ScaleType = Enum.ScaleType.Crop,
			AnchorPoint = Vector2.new(0, 0.5),
			Position = UDim2.new(0, 8, 0.5, 0),
			Size = UDim2.fromOffset(38, 38),
			Parent = row,
		})
		ui.corner(avatar, UDim.new(1, 0))
		ui.stroke(avatar, colors.surface, 2)
		local name: TextLabel = create("TextLabel", {
			BackgroundTransparency = 1,
			Text = "",
			FontFace = theme.fonts.heading,
			TextSize = 20,
			TextColor3 = colors.text,
			TextXAlignment = Enum.TextXAlignment.Left,
			Position = UDim2.fromOffset(56, 0),
			Size = UDim2.new(0.5, -56, 1, 0),
			Parent = row,
		})
		local value: TextLabel = create("TextLabel", {
			BackgroundTransparency = 1,
			Text = "",
			FontFace = theme.fonts.bold,
			TextSize = theme.textSize.body,
			TextColor3 = colors.text,
			TextXAlignment = Enum.TextXAlignment.Right,
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -44, 0, 0),
			Size = UDim2.new(0.5, -44, 1, 0),
			Parent = row,
		})
		local checkHolder: Frame = create("Frame", {
			BackgroundColor3 = colors.good,
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -8, 0.5, 0),
			Size = UDim2.fromOffset(28, 28),
			Parent = row,
		})
		ui.corner(checkHolder, UDim.new(1, 0))
		local check = Shapes.check(colors.primaryText)
		check.Size = UDim2.fromScale(0.8, 0.8)
		check.Parent = checkHolder
		return { frame = row, avatar = avatar, name = name, value = value, check = checkHolder }
	end
	local myRow = resultRow(3)
	local partnerRow = resultRow(4)

	local dailyButton = ui.button({
		text = "Play today's puzzle",
		layoutOrder = 5,
		parent = dailyCard,
		onClick = function() end,
	})
	local streakLabel = ui.label({
		text = "",
		font = theme.fonts.bold,
		size = theme.textSize.small + 1,
		color = colors.primary,
		align = Enum.TextXAlignment.Left,
		wrap = true,
		parent = dailyCard,
		layoutOrder = 6,
	})

	-- More ways to play.
	local unlimitedButton = ui.button({
		text = "Unlimited",
		style = "secondary",
		layoutOrder = 5,
		parent = column,
		onClick = function() end,
	})
	-- Review fix: today's daily is parked (never lost) when Unlimited starts, so this only warns
	-- about an unfinished unlimited game (shown under Continue).
	local replaceNote = ui.label({
		text = "Unlimited replaces the unfinished game under Continue.",
		size = theme.textSize.small,
		color = colors.textMuted,
		wrap = true,
		parent = column,
		layoutOrder = 6,
	})
	local helpRow: Frame = create("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 52),
		LayoutOrder = 7,
		Parent = column,
	})
	ui.list(helpRow, 12, true)
	local howButton = ui.button({
		text = "How to play",
		style = "ghost",
		width = UDim.new(0.5, -6),
		layoutOrder = 1,
		parent = helpRow,
		onClick = function() end,
	})
	local practiceButton = ui.button({
		text = "Practice",
		style = "ghost",
		width = UDim.new(0.5, -6),
		layoutOrder = 2,
		parent = helpRow,
		onClick = function() end,
	})

	-- Stats.
	local statsCard = ui.card(column, 8)
	ui.label({
		text = "Stats",
		font = theme.fonts.heading,
		size = 22,
		align = Enum.TextXAlignment.Left,
		parent = statsCard,
		layoutOrder = 1,
	})
	local tilesFrame: Frame = create("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		LayoutOrder = 2,
		Parent = statsCard,
	})
	create("UIGridLayout", {
		CellSize = UDim2.new(1 / 3, -6, 0, 66),
		CellPadding = UDim2.fromOffset(8, 8),
		SortOrder = Enum.SortOrder.LayoutOrder,
		HorizontalAlignment = Enum.HorizontalAlignment.Center,
		Parent = tilesFrame,
	})
	type Tile = { value: TextLabel, caption: TextLabel }
	local function tile(order: number): Tile
		local t: Frame = create("Frame", {
			BackgroundColor3 = colors.surfaceMuted,
			LayoutOrder = order,
			Parent = tilesFrame,
		})
		ui.corner(t, theme.radiusSmall)
		local value: TextLabel = create("TextLabel", {
			BackgroundTransparency = 1,
			Text = "",
			FontFace = theme.fonts.heading,
			TextSize = 24,
			TextColor3 = colors.text,
			Position = UDim2.fromOffset(0, 8),
			Size = UDim2.new(1, 0, 0, 28),
			Parent = t,
		})
		local caption: TextLabel = create("TextLabel", {
			BackgroundTransparency = 1,
			Text = "",
			FontFace = theme.fonts.body,
			TextSize = theme.textSize.small - 1,
			TextColor3 = colors.textMuted,
			Position = UDim2.fromOffset(0, 38),
			Size = UDim2.new(1, 0, 0, 18),
			Parent = t,
		})
		return { value = value, caption = caption }
	end
	local tiles = {
		played = tile(1),
		won = tile(2),
		best = tile(3),
		streak = tile(4),
		together = tile(5),
	}

	------------------------------------------------------------------------------------------
	-- State

	local gameId = "zip"
	local partner: any = nil
	local partnerLoading = false
	local icon: Frame? = nil
	local stopBob: (() -> ())? = nil
	local screen = { frame = frame, shown = false }

	local function def(): Games.GameDef
		return Games.byId[gameId]
	end

	local function open(params: { [string]: any })
		app.router:show(def().screen, params)
	end

	continueButton.Activated:Connect(function()
		open({ resume = true })
	end)
	unlimitedButton.Activated:Connect(function()
		open({ unlimited = true })
	end)
	practiceButton.Activated:Connect(function()
		open({ practice = true })
	end)
	dailyButton.Activated:Connect(function()
		local today = Schema.dayKey(os.time())
		local g = app.data:gameSave(gameId)
		if isTodaysDaily(g.current, today) then
			open({ resume = true })
		else
			open({ daily = true })
		end
	end)

	-- After the first how-to-play: offer a practice round.
	local offer: GuiObject? = nil
	local function closeOffer()
		if offer then
			offer:Destroy()
			offer = nil
		end
	end
	local function offerPractice()
		closeOffer()
		local layer: TextButton = create("TextButton", {
			Name = "PracticeOffer",
			AutoButtonColor = false,
			Text = "",
			BackgroundColor3 = Color3.fromRGB(74, 40, 62),
			BackgroundTransparency = 0.5,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromScale(2, 2),
			ZIndex = 20,
			Parent = frame,
		})
		offer = layer
		local card: Frame = ui.card(layer)
		card.AnchorPoint = Vector2.new(0.5, 0.5)
		card.Position = UDim2.fromScale(0.5, 0.5)
		card.Size = UDim2.new(0.43, 0, 0, 0)
		create("UISizeConstraint", { MaxSize = Vector2.new(360, math.huge), Parent = card })
		local holder: Frame = create("Frame", {
			BackgroundTransparency = 1,
			Size = UDim2.new(1, 0, 0, 80),
			LayoutOrder = 1,
			Parent = card,
		})
		local circle = GameShell.iconBadge(app, gameId, 72)
		circle.AnchorPoint = Vector2.new(0.5, 0.5)
		circle.Position = UDim2.fromScale(0.5, 0.5)
		circle.Parent = holder
		ui.label({
			text = "Want a practice round?",
			font = theme.fonts.heading,
			size = 26,
			wrap = true,
			parent = card,
			layoutOrder = 2,
		})
		ui.label({
			text = "A tiny guided one, just to get the feel. It doesn't count for anything.",
			color = colors.textMuted,
			wrap = true,
			parent = card,
			layoutOrder = 3,
		})
		ui.button({
			text = "Let's practice",
			layoutOrder = 4,
			parent = card,
			onClick = function()
				closeOffer()
				open({ practice = true })
			end,
		})
		ui.button({
			text = "Maybe later",
			style = "ghost",
			layoutOrder = 5,
			parent = card,
			onClick = closeOffer,
		})
		Effects.pop(card, 0.6)
	end

	local function showHowTo(first: boolean)
		GameShell.showHowTo(app, gameId, function()
			if first then
				app.data:markGameHelpSeen(gameId)
				if def().hasPractice and screen.shown then
					offerPractice()
				end
			end
		end)
	end
	howButton.Activated:Connect(function()
		showHowTo(false)
	end)

	------------------------------------------------------------------------------------------
	-- Refresh

	local function refresh()
		local d = def()
		local g = app.data:gameSave(gameId)
		local today = Schema.dayKey(os.time())
		local localPlayer = Players.LocalPlayer
		local partnerId = config.partnerOf(localPlayer.UserId)
		local partnerName = if partner then partner.name else (config.names[partnerId] or "Your person")
		local theirGame = if partner and partner.summary then partner.summary.games[gameId] else nil
		local accent = GameShell.accent(app, gameId)

		nameLabel.Text = d.name
		blurbLabel.Text = d.blurb
		heroStroke.Color = accent

		local current = g.current
		local currentIsDaily = isTodaysDaily(current, today)
		-- Review fix: a daily parked in extra while she plays unlimited is still in progress.
		local dailyInProgress = currentIsDaily or hasParkedDaily(g.extra, today)
		local mine = g.daily[today]
		-- Continue whenever something is saved (even after today's result is in, e.g. Hive keeps
		-- finding words), except when the daily button below already says "Continue today's".
		continueButton.Visible = current ~= nil and not (currentIsDaily and mine == nil)

		-- Today's puzzle.
		local theirs = if theirGame then theirGame.daily[today] else nil
		myRow.avatar.Image = GameShell.headshot(localPlayer.UserId)
		myRow.name.Text = config.names[localPlayer.UserId] or "You"
		partnerRow.avatar.Image = GameShell.headshot(partnerId)
		partnerRow.name.Text = partnerName
		local function paint(row: ResultRow, result: Schema.GameResult?, waiting: string)
			row.check.Visible = result ~= nil and result.won
			if result then
				row.value.Text = if result.won
					then Games.describeResult(d, result)
					else "Not this time"
				row.value.TextColor3 = colors.text
			else
				row.value.Text = waiting
				row.value.TextColor3 = colors.textMuted
			end
		end
		paint(myRow, mine, if dailyInProgress then "playing…" else "not yet")
		paint(partnerRow, theirs, if partner then "not yet" else (if partnerLoading then "…" else "?"))
		myRow.frame.Visible = mine ~= nil or theirs ~= nil
		partnerRow.frame.Visible = mine ~= nil or theirs ~= nil

		if mine and d.reviewDaily then
			-- Finished, but there's more to see: her answers, then the comparison once both played.
			dailyButton.Visible = true
			dailyButton.Text = if theirs then "See how you compare" else "See your answers"
			dailyInfo.Text = if theirs
				then "You've both played today. Did you think alike?"
				else `Done for today! You can compare once {partnerName} has played.`
		elseif mine then
			dailyButton.Visible = false
			dailyInfo.Text = "Done for today! A new one comes at midnight (Central time)."
		else
			dailyButton.Visible = true
			dailyButton.Text = if dailyInProgress
				then "Continue today's puzzle"
				else "Play today's puzzle"
			dailyInfo.Text = if theirs
				then `{partnerName} already played. Your turn!`
				else `The same puzzle for you and {partnerName} today.`
		end

		-- Together streak for this game (unlimited: from the stored runs, see Schema "Runs").
		local together, bothToday = 0, false
		if theirGame then
			together, bothToday = Schema.togetherGameStreakFor(g, theirGame, today)
			if together == 0 then
				streakLabel.Text = "Both play today to start a together streak ♥"
			elseif bothToday then
				streakLabel.Text = `Together streak: {plural(together, "day", "days")} ♥`
			else
				streakLabel.Text =
					`Together streak: {plural(together, "day", "days")} ♥ Play today's to keep it!`
			end
			streakLabel.Visible = true
		else
			streakLabel.Visible = false
		end

		-- Buttons.
		unlimitedButton.Visible = d.hasUnlimited
		replaceNote.Visible = current ~= nil
			and d.hasUnlimited
			and not isKeptByParking(current, today) -- Review fix
		practiceButton.Visible = d.hasPractice
		howButton.Size = if d.hasPractice
			then UDim2.new(0.5, -6, 0, 52)
			else UDim2.new(1, 0, 0, 52)

		-- Stats.
		local stats = g.stats
		tiles.played.value.Text = tostring(stats.played)
		tiles.played.caption.Text = "Played"
		tiles.won.value.Text = tostring(stats.won)
		tiles.won.caption.Text = if d.id == "samebrain" then "Finished" else "Won"
		if d.timeless then
			local days = 0
			for _ in g.daily do
				days += 1
			end
			tiles.best.value.Text = tostring(days)
			tiles.best.caption.Text = "Days played"
		elseif d.scoreLabel then
			tiles.best.value.Text = if stats.bestScore then tostring(stats.bestScore) else "–"
			tiles.best.caption.Text = (if d.lowerScoreIsBetter then "Fewest " else "Best ")
				.. d.scoreLabel
		else
			tiles.best.value.Text = if stats.bestTime then Games.formatTime(stats.bestTime) else "–"
			tiles.best.caption.Text = "Best time"
		end
		local streak = Schema.gameStreakFor(g, today) -- unlimited (runs), not capped at 60
		tiles.streak.value.Text = tostring(streak)
		tiles.streak.caption.Text = "My streak"
		tiles.together.value.Text = if theirGame then tostring(together) else "–"
		tiles.together.caption.Text = "Together ♥"
	end

	local function fetchPartner(maxAge: number?)
		if partnerLoading then
			return
		end
		partnerLoading = true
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

	app.data:onPartnerSolved(function(info: any)
		if screen.shown and type(info) == "table" and info.game == gameId then
			task.delay(2, fetchPartner, nil)
		end
	end)

	function screen.onShow(_self: any, params: any?)
		local p = if type(params) == "table" then params else {}
		local id = p.game
		if not Games.byId[id] then
			task.defer(function()
				app.router:show("Home")
			end)
			return
		end
		local d = Games.byId[id]
		if d.lobby and d.lobby ~= "GameLobby" then
			task.defer(function()
				app.router:show(d.lobby :: string, p)
			end)
			return
		end
		screen.shown = true
		gameId = id
		closeOffer()
		scroll.CanvasPosition = Vector2.zero

		if icon then
			icon:Destroy()
		end
		if stopBob then
			stopBob()
		end
		local circle, image = GameShell.iconBadge(app, gameId, 92)
		circle.AnchorPoint = Vector2.new(0.5, 0.5)
		circle.Position = UDim2.fromScale(0.5, 0.5)
		circle.Parent = iconHolder
		icon = circle
		Effects.pop(circle, 0.4)
		stopBob = Effects.idleBob(image, 5)

		refresh()
		fetchPartner(PARTNER_MAX_AGE)

		if not app.data:gameSave(gameId).seenHelp then
			local shownFor = gameId
			task.delay(0.45, function()
				if screen.shown and gameId == shownFor then
					showHowTo(true)
				end
			end)
		end
	end

	function screen.onHide(_self: any)
		screen.shown = false
		closeOffer()
		if stopBob then
			stopBob()
			stopBob = nil
		end
	end

	return screen
end

return GameLobby
