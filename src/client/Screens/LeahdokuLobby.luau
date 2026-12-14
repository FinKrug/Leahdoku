--!strict
-- Leahdoku's lobby (what Home used to be for Leahdoku): Continue (when a board is in progress),
-- the daily puzzle with both players' times and Leahdoku's together streak, new puzzle (size and
-- difficulty chips), How to play, and a stats line. The Game screen's back / home buttons come
-- back here. Everything refreshes on every show; the other player's progress is fetched in the
-- background.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Schema = require(
	ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Save"):WaitForChild("Schema") :: ModuleScript
)

local Effects = require(script.Parent.Parent.Game.Effects)

local LeahdokuLobby = {}

local PARTNER_MAX_AGE = 15 -- seconds a fetched partner answer is reused

local function formatTime(seconds: number): string
	local s = math.max(0, math.floor(seconds))
	local h = s // 3600
	local m = (s % 3600) // 60
	local sec = s % 60
	if h > 0 then
		return string.format("%d:%02d:%02d", h, m, sec)
	end
	return string.format("%d:%02d", m, sec)
end

local function sizeName(n: number): string
	return string.format("%d×%d", n, n)
end

local DIFFICULTY_NAMES = { easy = "Easy", medium = "Medium", hard = "Hard" }

function LeahdokuLobby.new(app: any)
	local ui = app.ui
	local theme = app.theme
	local colors = theme.colors
	local config = app.config
	local create = ui.create

	local frame: Frame = create("Frame", {
		Name = "LeahdokuLobby",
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

	-- Title with two of her stickers bobbing on each side.
	local titleRow: Frame = create("Frame", {
		Name = "Title",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 84),
		LayoutOrder = 2,
		Parent = column,
	})
	local title: TextLabel = create("TextLabel", {
		BackgroundTransparency = 1,
		Text = "Leahdoku",
		FontFace = theme.fonts.title,
		TextSize = 46,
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
	local stickers: { ImageLabel } = {}
	local stopBobs: { () -> () } = {}
	for i, x in { 0.08, 0.92 } do
		local sticker: ImageLabel = create("ImageLabel", {
			BackgroundTransparency = 1,
			ScaleType = Enum.ScaleType.Fit,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(x, 0.5),
			Size = UDim2.fromOffset(54, 54),
			Rotation = if i == 1 then -8 else 8,
			Parent = titleRow,
		})
		stickers[i] = sticker
	end

	ui.label({
		text = "One piece in every row, column and color",
		size = theme.textSize.small,
		color = colors.textMuted,
		wrap = true,
		parent = column,
		layoutOrder = 3,
	})

	-- Continue.
	local continueButton = ui.button({
		text = "",
		height = 76,
		layoutOrder = 4,
		parent = column,
		onClick = function()
			app.router:show("Game", { resume = true })
		end,
	})
	create("TextLabel", {
		BackgroundTransparency = 1,
		Text = "Continue",
		FontFace = theme.fonts.heading,
		TextSize = 26,
		TextColor3 = colors.primaryText,
		Position = UDim2.fromOffset(0, 10),
		Size = UDim2.new(1, 0, 0, 30),
		Parent = continueButton,
	})
	local continueInfo: TextLabel = create("TextLabel", {
		BackgroundTransparency = 1,
		Text = "",
		FontFace = theme.fonts.bold,
		TextSize = theme.textSize.small + 1,
		TextColor3 = colors.primaryText,
		TextTransparency = 0.1,
		Position = UDim2.fromOffset(0, 42),
		Size = UDim2.new(1, 0, 0, 20),
		Parent = continueButton,
	})

	-- Daily puzzle: the same board for both players each day.
	local dailyCard = ui.card(column, 5)
	ui.label({
		text = "Daily puzzle",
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
	local dailyResult = ui.label({
		text = "",
		font = theme.fonts.heading,
		size = 20,
		align = Enum.TextXAlignment.Left,
		wrap = true,
		parent = dailyCard,
		layoutOrder = 3,
	})
	local dailyButton = ui.button({
		text = "Play today's puzzle",
		layoutOrder = 4,
		parent = dailyCard,
		onClick = function()
			local current = app.data.data.current
			if current and current.daily == Schema.dayKey(os.time()) then
				app.router:show("Game", { resume = true })
			else
				app.router:show("Game", { daily = true })
			end
		end,
	})
	local dailyStreak = ui.label({
		text = "",
		font = theme.fonts.bold,
		size = theme.textSize.small + 1,
		color = colors.primary,
		align = Enum.TextXAlignment.Left,
		wrap = true,
		parent = dailyCard,
		layoutOrder = 5,
	})

	-- New puzzle.
	local newCard = ui.card(column, 6)
	ui.label({
		text = "New puzzle",
		font = theme.fonts.heading,
		size = 24,
		align = Enum.TextXAlignment.Left,
		parent = newCard,
		layoutOrder = 1,
	})
	ui.label({
		text = "Board size",
		size = theme.textSize.small,
		color = colors.textMuted,
		align = Enum.TextXAlignment.Left,
		parent = newCard,
		layoutOrder = 2,
	})
	local chipRow: Frame = create("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 48),
		LayoutOrder = 3,
		Parent = newCard,
	})
	local gap = 6
	ui.list(chipRow, gap, true)
	local sizeCount = config.maxSize - config.minSize + 1
	local chipOffset = -math.ceil(gap * (sizeCount - 1) / sizeCount)

	local chips: { [number]: any } = {}
	local selected = config.defaultSize
	local replaceNote: TextLabel
	local startButton: TextButton
	local statsLabel: TextLabel
	local refresh: () -> ()

	for n = config.minSize, config.maxSize do
		local chip = ui.chip(tostring(n), function()
			selected = n
			app.data:setSettings({ lastSize = n })
			refresh()
		end, chipRow)
		chip.button.Size = UDim2.new(1 / sizeCount, chipOffset, 0, 48)
		chip.button.LayoutOrder = n
		chips[n] = chip
	end

	ui.label({
		text = "Difficulty",
		size = theme.textSize.small,
		color = colors.textMuted,
		align = Enum.TextXAlignment.Left,
		parent = newCard,
		layoutOrder = 4,
	})
	local difficultyRow: Frame = create("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 48),
		LayoutOrder = 5,
		Parent = newCard,
	})
	ui.list(difficultyRow, gap, true)
	local difficultyChips: { [string]: any } = {}
	for i, d in Schema.DIFFICULTIES do
		local chip = ui.chip(DIFFICULTY_NAMES[d] or d, function()
			app.data:setSettings({ difficulty = d })
			refresh()
		end, difficultyRow)
		chip.button.Size = UDim2.new(1 / 3, -math.ceil(gap * 2 / 3), 0, 48)
		chip.button.LayoutOrder = i
		difficultyChips[d] = chip
	end

	replaceNote = ui.label({
		text = "This replaces your current puzzle.",
		size = theme.textSize.small,
		color = colors.textMuted,
		wrap = true,
		parent = newCard,
		layoutOrder = 6,
	})
	startButton = ui.button({
		text = "Start",
		layoutOrder = 7,
		parent = newCard,
		onClick = function()
			app.router:show(
				"Game",
				{ size = selected, difficulty = app.data.data.settings.difficulty }
			)
		end,
	})

	ui.button({
		text = "How to play",
		style = "ghost",
		layoutOrder = 7,
		parent = column,
		onClick = function()
			app.router:show("Welcome", { fromSettings = true, returnTo = "LeahdokuLobby" })
		end,
	})

	statsLabel = ui.label({
		text = "",
		size = theme.textSize.small,
		color = colors.textMuted,
		wrap = true,
		parent = column,
		layoutOrder = 8,
	})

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

	local function refreshDaily()
		local data = app.data.data
		local today = Schema.dayKey(os.time())
		local partnerName = if partner then partner.name else "your person"
		dailyInfo.Text =
			`Today's {sizeName(config.dailySize)}, the same one for you and {partnerName}.`
		local mine = data.daily[today]
		local theirs = if partner and partner.summary then partner.summary.daily[today] else nil
		local current = data.current
		local inProgress = current ~= nil and current.daily == today

		-- Leahdoku's together streak: days in a row you've both solved the daily (unlimited:
		-- from the stored dailyRun, see Schema "Runs").
		if partner and partner.summary then
			local streak, bothToday = Schema.togetherStreakFor(data, partner.summary, today)
			dailyStreak.Visible = true
			if streak == 0 then
				dailyStreak.Text = "Both solve it today to start a together streak ♥"
			elseif bothToday then
				dailyStreak.Text =
					`Together streak: {streak} {if streak == 1 then "day" else "days"} ♥`
			else
				local plural = if streak == 1 then "day" else "days"
				dailyStreak.Text =
					`Together streak: {streak} {plural} ♥ Solve today's to keep it going!`
			end
		else
			dailyStreak.Visible = false
		end
		if mine then
			dailyButton.Visible = false
			local text = `You: {formatTime(mine)}`
			if partner then
				text ..= if theirs
					then `  ·  {partner.name}: {formatTime(theirs)}`
					else `  ·  {partner.name}: not yet`
			end
			dailyResult.Text = text
			dailyResult.Visible = true
			dailyInfo.Text = "Done for today! A new one comes at midnight (Central time)."
		else
			dailyButton.Visible = true
			dailyButton.Text = if inProgress
				then "Continue today's puzzle"
				else "Play today's puzzle"
			if current ~= nil and not inProgress then
				dailyInfo.Text ..= " Starting it replaces your current puzzle."
			end
			dailyResult.Visible = theirs ~= nil
			if theirs and partner then
				dailyResult.Text = `{partner.name} did it in {formatTime(theirs)}. Your turn!`
			end
		end
	end

	function refresh()
		local data = app.data.data
		local current = data.current
		continueButton.Visible = current ~= nil
		if current then
			local what = if current.daily
				then "Daily " .. sizeName(current.size)
				else sizeName(current.size)
			continueInfo.Text = what .. " · " .. formatTime(current.elapsed)
		end
		replaceNote.Visible = current ~= nil

		for n, chip in chips do
			chip.setSelected(n == selected)
		end
		for d, chip in difficultyChips do
			chip.setSelected(d == data.settings.difficulty)
		end
		startButton.Text = "Start " .. sizeName(selected)
		refreshDaily()

		local stats = data.stats
		local best = stats.bestTimes[tostring(selected)]
		local bestText = if best
			then "best " .. sizeName(selected) .. ": " .. formatTime(best)
			else "no " .. sizeName(selected) .. " solves yet"
		if stats.solved == 0 then
			statsLabel.Text = "No puzzles solved yet. Your first one is waiting!"
		else
			local plural = if stats.solved == 1 then " puzzle solved · " else " puzzles solved · "
			statsLabel.Text = tostring(stats.solved) .. plural .. bestText
		end
	end

	local screen = { frame = frame, shown = false }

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

	-- The other player just solved a Leahdoku puzzle: show it right away.
	app.data:onPartnerSolved(function(info: any)
		local game = if type(info) == "table" then info.game else nil
		if screen.shown and (game == nil or game == "leahdoku") then
			task.delay(2, fetchPartner, nil) -- give their server a moment to record it
		end
	end)

	function screen.onShow(_self: any, _params: any?)
		screen.shown = true
		local last = app.data.data.settings.lastSize
		selected = math.clamp(last, config.minSize, config.maxSize)
		refresh()
		fetchPartner(PARTNER_MAX_AGE)
		pickStickers()
		scroll.CanvasPosition = Vector2.zero
		for i, sticker in stickers do
			Effects.pop(sticker, 0.5)
			table.insert(stopBobs, Effects.idleBob(sticker, if i == 1 then 7 else 6))
		end
	end

	function screen.onHide(_self: any)
		screen.shown = false
		for _, stop in stopBobs do
			stop()
		end
		table.clear(stopBobs)
	end

	return screen
end

return LeahdokuLobby
