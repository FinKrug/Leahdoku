--!strict
-- Home: title, a warning if progress can't be saved this session, Continue (when a board is in
-- progress), the daily puzzle, new puzzle (size and difficulty chips), Characters and Settings,
-- the Us card (both players' progress side by side), and a stats line. Everything refreshes on
-- every show; the other player's progress is fetched in the background.

local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Schema = require(
	ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Save"):WaitForChild("Schema") :: ModuleScript
)

local Home = {}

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

local DIFFICULTY_NAMES = { easy = "Easy", medium = "Medium", hard = "Hard" }

local function headshot(userId: number): string
	return "rbxthumb://type=AvatarHeadShot&id=" .. string.format("%d", userId) .. "&w=150&h=150"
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

	-- Characters / Settings.
	local navRow: Frame = create("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 52),
		LayoutOrder = 7,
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

	-- Us: both players side by side.
	local usCard = ui.card(column, 8)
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
	local partner: any = nil -- the last answer from app.data:getPartner()
	local partnerLoading = false

	statsLabel = ui.label({
		text = "",
		size = theme.textSize.small,
		color = colors.textMuted,
		wrap = true,
		parent = column,
		layoutOrder = 9,
	})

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

	-- One player's lines on the Us card.
	local function describe(summary: any?, lastSeen: string?): string
		if summary == nil or summary.solved == 0 then
			return "No puzzles yet" .. (if lastSeen then "\n" .. lastSeen else "")
		end
		local lines = { `{summary.solved} solved` }
		local best = summary.bestTimes[tostring(selected)]
		table.insert(
			lines,
			if best
				then `Best {sizeName(selected)}: {formatTime(best)}`
				else `No {sizeName(selected)} yet`
		)
		if lastSeen then
			table.insert(lines, lastSeen)
		end
		return table.concat(lines, "\n")
	end

	local function refreshUs()
		local data = app.data.data
		local localPlayer = game:GetService("Players").LocalPlayer
		meSide.avatar.Image = headshot(localPlayer.UserId)
		meSide.name.Text = config.names[localPlayer.UserId] or "You"
		local mine = Schema.summarize(data)
		meSide.lines.Text = describe(mine, nil)

		local partnerId = config.partnerOf(localPlayer.UserId)
		partnerSide.avatar.Image = headshot(partnerId)
		partnerSide.name.Text = config.names[partnerId] or "Your person"
		if partner == nil then
			partnerSide.lines.Text = if partnerLoading then "Loading…" else "Can't see right now"
			return
		end
		local seen: string? = nil
		if partner.online then
			seen = "Playing now ♥"
		elseif partner.summary and partner.summary.lastSolveAt > 0 then
			seen = "Last solve " .. ago(os.time() - partner.summary.lastSolveAt)
		end
		partnerSide.lines.Text = describe(partner.summary, seen)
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

		-- Together streak: days in a row you've both solved the daily.
		if partner and partner.summary then
			local streak, bothToday =
				Schema.togetherStreak(data.daily, partner.summary.daily, today)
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
		saveWarning.Visible = not app.data.canSave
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
		refreshUs()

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

	local function fetchPartner()
		if partnerLoading then
			return
		end
		partnerLoading = true
		if partner == nil then
			refreshUs()
		end
		task.spawn(function()
			local answer = app.data:getPartner()
			partnerLoading = false
			if answer then
				partner = answer
			end
			if screen.shown then
				refresh()
			end
		end)
	end

	-- The other player just solved something: show it right away.
	app.data:onPartnerSolved(function()
		if screen.shown then
			task.delay(2, fetchPartner) -- give their server a moment to record it
		end
	end)

	function screen.onShow(_self: any, _params: any?)
		screen.shown = true
		local last = app.data.data.settings.lastSize
		selected = math.clamp(last, config.minSize, config.maxSize)
		refresh()
		fetchPartner()
		pickStickers()
		scroll.CanvasPosition = Vector2.zero
		for _, t in bobTweens do
			t:Play()
		end
	end

	function screen.onHide(_self: any)
		screen.shown = false
		for _, t in bobTweens do
			t:Pause()
		end
	end

	return screen
end

return Home
