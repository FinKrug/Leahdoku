--!strict
-- Same Brain: a two-player twist on Krillion. Both players get the same 10 prompts each day
-- ("Name a fruit"), 25 seconds each, one answer per prompt. Once both have played, the answers
-- are revealed side by side, one prompt at a time: matching answers are "Same brain!" (3 points
-- each), an answer the other didn't match is 1 point for its owner unless the other vetoed it.
--
-- Views: intro -> countdown -> play (x10) -> waiting (partner hasn't played) or reveal -> summary.
-- Params: { daily = true }, { resume = true }, { practice = true } (2 prompts vs a sample
-- brain, coach bubbles, nothing saved). Daily only, no unlimited mode.
--
-- Saving: the round in progress is `current` (SameBrainSave.sanitizeCurrent) so leaving and
-- coming back resumes; a prompt whose 25 s ran out while away counts as skipped. A finished
-- round goes into `extra.rounds[day]` (saveGameExtra) and recordGameResult announces it.
-- The partner's answers arrive through getPartner() -> summary.games.samebrain.public, already
-- run through Roblox's text filter by the server (SameBrainServer.preparePublic), with `matched`:
-- the prompts where the server's rules or AI judge say both answers mean the same thing.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Schema = require(Shared.Save.Schema)
local Logic = require(Shared.Games.SameBrain.SameBrainLogic)
local Prompts = require(Shared.Games.SameBrain.SameBrainPrompts)
local Save = require(Shared.Games.SameBrain.SameBrainSave)

local Client = script.Parent.Parent.Parent
local GameShell = require(Client:WaitForChild("UI"):WaitForChild("GameShell")) :: any
local Effects = require(Client.Game.Effects)
local Shapes = require(Client.UI.Shapes)

local GAME_ID = "samebrain"
local SECONDS = Logic.SECONDS
local WAIT_POLL_SECONDS = 10
local SUMMARY_POLL_SECONDS = 15
local HISTORY_DAYS = 7

local SameBrain = {}

----------------------------------------------------------------------------------------------
-- Small helpers

local function tween(inst: Instance, info: TweenInfo, goal: { [string]: any }): Tween
	local t = TweenService:Create(inst, info, goal)
	t:Play()
	return t
end

local function headshot(userId: number): string
	return "rbxthumb://type=AvatarHeadShot&id=" .. string.format("%d", userId) .. "&w=150&h=150"
end

local function today(): string
	return Schema.dayKey(os.time())
end

local function dailyPrompts(day: string): { string }
	local special = Prompts.special[day]
	if special then
		return table.clone(special)
	end
	return Logic.roundPrompts(day, Prompts.all(), Prompts.playful, Schema.gameDaySeed)
end

local function shortDate(day: string, todayKey: string): string
	local n = Logic.dayNumber(day)
	local diff = Logic.dayNumber(todayKey) - n
	if diff == 0 then
		return "Today"
	elseif diff == 1 then
		return "Yesterday"
	end
	local month = os.date("!%a, %b ", n * 86400) :: string
	return month .. tostring(tonumber(os.date("!%d", n * 86400) :: string))
end

local function syncLine(matches: number, count: number, practice: boolean): string
	if practice then
		return `{matches} of {count} the same`
	end
	local share = matches / count
	if matches == 0 then
		return "Opposites attract!"
	elseif matches == count then
		return "ONE SHARED BRAIN!"
	elseif share <= 0.2 then
		return "A tiny spark of sync"
	elseif share <= 0.4 then
		return "Getting in sync!"
	elseif share <= 0.6 then
		return "Pretty in sync!"
	elseif share < 0.9 then
		return "Almost the same brain!"
	end
	return "One thought away!"
end

-- Caps a TextBox at Logic.MAX_CHARS characters as she types.
local function capTextBox(box: TextBox)
	box:GetPropertyChangedSignal("Text"):Connect(function()
		local text = box.Text
		local n = utf8.len(text)
		if n and n > Logic.MAX_CHARS then
			local cut = utf8.offset(text, Logic.MAX_CHARS + 1)
			if cut then
				box.Text = string.sub(text, 1, cut - 1)
			end
		elseif n == nil then
			box.Text = (string.gsub(text, "[\128-\255]", ""))
		end
	end)
end

----------------------------------------------------------------------------------------------
-- The countdown ring: a full disc drawn as two halves whose gradients sweep, with a hole in
-- the middle for the seconds. set(fraction) shows `fraction` of the ring, clockwise from 12.

type Ring = {
	frame: Frame,
	label: TextLabel,
	set: (fraction: number) -> (),
	setColor: (color: Color3) -> (),
}

local function makeRing(app: any, size: number, thickness: number): Ring
	local create = app.ui.create
	local colors = app.theme.colors
	local holder: Frame = create("Frame", {
		Name = "Ring",
		BackgroundTransparency = 1,
		Size = UDim2.fromOffset(size, size),
	})
	local track: Frame = create("Frame", {
		BackgroundColor3 = colors.surfaceMuted,
		Size = UDim2.fromScale(1, 1),
		Parent = holder,
	})
	app.ui.corner(track, UDim.new(1, 0))
	local discs: { Frame } = {}
	local grads: { UIGradient } = {}
	for i, side in { "right", "left" } do
		local clip: Frame = create("Frame", {
			BackgroundTransparency = 1,
			ClipsDescendants = true,
			Position = if side == "right" then UDim2.fromScale(0.5, 0) else UDim2.fromScale(0, 0),
			Size = UDim2.fromScale(0.5, 1),
			Parent = holder,
		})
		local disc: Frame = create("Frame", {
			BackgroundColor3 = colors.primary,
			BorderSizePixel = 0,
			Position = if side == "right" then UDim2.fromScale(-1, 0) else UDim2.fromScale(0, 0),
			Size = UDim2.fromScale(2, 1),
			Parent = clip,
		})
		app.ui.corner(disc, UDim.new(1, 0))
		-- Opaque on one side of a line through the center; rotating it sweeps the edge.
		grads[i] = create("UIGradient", {
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 0),
				NumberSequenceKeypoint.new(0.5, 0),
				NumberSequenceKeypoint.new(0.501, 1),
				NumberSequenceKeypoint.new(1, 1),
			}),
			Parent = disc,
		})
		discs[i] = disc
	end
	local hole: Frame = create("Frame", {
		BackgroundColor3 = colors.surface,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(size - thickness * 2, size - thickness * 2),
		ZIndex = 3,
		Parent = holder,
	})
	app.ui.corner(hole, UDim.new(1, 0))
	local label: TextLabel = create("TextLabel", {
		BackgroundTransparency = 1,
		Text = tostring(SECONDS),
		FontFace = app.theme.fonts.title,
		TextSize = math.floor(size * 0.36),
		TextColor3 = colors.text,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 4,
		Parent = hole,
	})
	local function set(fraction: number)
		local a = math.clamp(fraction, 0, 1) * 360
		grads[1].Rotation = math.clamp(a, 0, 180)
		grads[2].Rotation = math.clamp(a, 180, 360)
	end
	set(1)
	return {
		frame = holder,
		label = label,
		set = set,
		setColor = function(color: Color3)
			for _, d in discs do
				d.BackgroundColor3 = color
			end
		end,
	}
end

----------------------------------------------------------------------------------------------
-- How to play (GameLobby and the ? button use this)

local function demoBubble(app: any, parent: Instance, text: string, pos: UDim2, w: number): Frame
	local create = app.ui.create
	local colors = app.theme.colors
	local b: Frame = create("Frame", {
		BackgroundColor3 = colors.surface,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = pos,
		Size = UDim2.fromOffset(w, 40),
		Parent = parent,
	})
	app.ui.corner(b, UDim.new(0, 14))
	app.ui.stroke(b, colors.primary, 2)
	create("TextLabel", {
		Name = "Text",
		BackgroundTransparency = 1,
		Text = text,
		FontFace = app.theme.fonts.heading,
		TextSize = 20,
		TextColor3 = colors.text,
		Size = UDim2.fromScale(1, 1),
		Parent = b,
	})
	return b
end

function SameBrain.howToCards(app: any): { any }
	local colors = app.theme.colors
	local create = app.ui.create
	local me = Players.LocalPlayer and Players.LocalPlayer.UserId or 0
	local partner = app.config.names[app.config.partnerOf(me)] or "your person"
	return {
		{
			title = "Same prompts, 25 seconds",
			body = `You and {partner} get the same {Logic.countFor(today())} prompts every day, like "Name a fruit". `
				.. "Type the first answer that pops into your head before the ring runs out.",
			demo = function(frame: Frame)
				local ring = makeRing(app, 64, 9)
				ring.frame.AnchorPoint = Vector2.new(0.5, 0.5)
				ring.frame.Position = UDim2.fromScale(0.25, 0.5)
				ring.frame.Parent = frame
				local bubble = demoBubble(app, frame, "", UDim2.fromScale(0.68, 0.5), 130)
				local text = bubble:FindFirstChild("Text") :: TextLabel
				task.spawn(function()
					while frame.Parent do
						local word = "banana"
						for t = 0, 30 do
							if not frame.Parent then
								return
							end
							ring.set(1 - t / 30)
							ring.label.Text = tostring(math.ceil(SECONDS * (1 - t / 30)))
							local n = math.clamp(math.floor(t / 3), 0, #word)
							text.Text = string.sub(word, 1, n)
							task.wait(0.06)
						end
						Effects.squish(bubble, 1.12)
						task.wait(1.2)
					end
				end)
			end,
		},
		{
			title = "Think alike",
			body = "When you've both played, your answers are revealed side by side. "
				.. "The same answer is Same brain! and 3 points each. Typos and other names for "
				.. "the same thing count too. An AI checks the tricky ones, so it can slip up.",
			demo = function(frame: Frame)
				local left = demoBubble(app, frame, "Coke", UDim2.fromScale(0.27, 0.6), 120)
				local right = demoBubble(app, frame, "coca-cola", UDim2.fromScale(0.73, 0.6), 120)
				local burst: TextLabel = create("TextLabel", {
					BackgroundTransparency = 1,
					Text = "Same brain!",
					FontFace = app.theme.fonts.title,
					TextSize = 24,
					TextColor3 = colors.primary,
					AnchorPoint = Vector2.new(0.5, 0.5),
					Position = UDim2.fromScale(0.5, 0.2),
					Size = UDim2.fromOffset(200, 30),
					Rotation = -5,
					TextTransparency = 1,
					Parent = frame,
				})
				task.spawn(function()
					while frame.Parent do
						burst.TextTransparency = 1
						left.Visible, right.Visible = false, false
						task.wait(0.4)
						left.Visible = true
						Effects.pop(left)
						task.wait(0.5)
						if not frame.Parent then
							return
						end
						right.Visible = true
						Effects.pop(right)
						task.wait(0.5)
						if not frame.Parent then
							return
						end
						burst.TextTransparency = 0
						Effects.pop(burst)
						Effects.heartBurst(frame, UDim2.fromScale(0.5, 0.55), 10, 70)
						task.wait(2)
					end
				end)
			end,
		},
		{
			title = "Bonus and veto",
			body = "A different answer still earns its owner 1 point. If one of theirs doesn't "
				.. "fit the prompt, tap veto and it won't count. Silly answers are allowed!",
			demo = function(frame: Frame)
				create("TextLabel", {
					BackgroundTransparency = 1,
					Text = "Something at a beach",
					FontFace = app.theme.fonts.bold,
					TextSize = 15,
					TextColor3 = colors.textMuted,
					AnchorPoint = Vector2.new(0.5, 0),
					Position = UDim2.new(0.5, 0, 0, 2),
					Size = UDim2.new(1, 0, 0, 18),
					Parent = frame,
				})
				local bubble = demoBubble(app, frame, "Spaceship", UDim2.fromScale(0.38, 0.6), 130)
				local text = bubble:FindFirstChild("Text") :: TextLabel
				local plus: TextLabel = create("TextLabel", {
					BackgroundTransparency = 1,
					Text = "+1",
					FontFace = app.theme.fonts.heading,
					TextSize = 20,
					TextColor3 = colors.good,
					AnchorPoint = Vector2.new(0.5, 0.5),
					Position = UDim2.new(0.38, 80, 0.6, 0),
					Size = UDim2.fromOffset(40, 24),
					Parent = frame,
				})
				local pill: TextLabel = create("TextLabel", {
					BackgroundColor3 = colors.surfaceMuted,
					Text = "veto",
					FontFace = app.theme.fonts.bold,
					TextSize = 16,
					TextColor3 = colors.textMuted,
					AnchorPoint = Vector2.new(0.5, 0.5),
					Position = UDim2.fromScale(0.84, 0.6),
					Size = UDim2.fromOffset(70, 34),
					Parent = frame,
				})
				app.ui.corner(pill, UDim.new(1, 0))
				task.spawn(function()
					while frame.Parent do
						pill.BackgroundColor3 = colors.surfaceMuted
						pill.TextColor3 = colors.textMuted
						pill.Text = "veto"
						text.TextTransparency = 0
						plus.TextTransparency = 0
						task.wait(1.4)
						if not frame.Parent then
							return
						end
						Effects.squish(pill)
						pill.BackgroundColor3 = colors.bad
						pill.TextColor3 = colors.primaryText
						pill.Text = "vetoed"
						text.TextTransparency = 0.55
						tween(plus, app.theme.tween.normal, { TextTransparency = 1 })
						task.wait(1.8)
					end
				end)
			end,
		},
	}
end

----------------------------------------------------------------------------------------------
-- The screen

type Round = {
	day: string,
	practice: boolean,
	prompts: { string },
	count: number,
	index: number, -- prompt being answered (count + 1 = done)
	answers: { string },
	startedAt: number, -- os.time() the current prompt's timer began (0 = not shown yet)
	time: number, -- seconds used on finished prompts
}

type RevealData = {
	day: string?,
	practice: boolean,
	count: number,
	prompts: { string },
	theirPrompts: { string }?,
	mine: { string },
	theirs: { string },
	myVetoes: { number },
	theirVetoes: { number },
	matched: { number }?, -- from the server (nil in practice)
}

function SameBrain.new(app: any)
	local ui = app.ui
	local theme = app.theme
	local colors = theme.colors
	local create = ui.create
	local isPhone = app.isPhone == true

	local localPlayer = Players.LocalPlayer
	local myId: number = if localPlayer then localPlayer.UserId else 0
	local partnerId: number = app.config.partnerOf(myId)
	local partnerName: string = app.config.names[partnerId] or "your person"
	local partnerPublic: Save.Extra = { rounds = {} }
	local partnerKnown = false -- true once the server has answered with their rounds

	local visible = false
	local state = "idle"
	-- Review fix: the day of the round on the waiting screen (the one she submitted / is
	-- viewing), so a partner refresh checks that day even after midnight.
	local waitingDay: string? = nil
	local round: Round? = nil
	local revealed: { [string]: boolean } = {} -- days already revealed this session
	local practiceSample: { string } = {}

	local screen: any = {}

	local function goBack()
		app.router:show("GameLobby", { game = GAME_ID })
	end

	local function showHelp()
		local ok, HowToPlay = pcall(function()
			return require(Client:WaitForChild("UI"):WaitForChild("HowToPlay", 5) :: any) :: any
		end)
		if ok and HowToPlay then
			HowToPlay.show(app, {
				title = "How to play Same Brain",
				cards = SameBrain.howToCards(app),
			})
		end
	end

	local shell = GameShell.new(app, {
		id = GAME_ID,
		title = "Same Brain",
		showTimer = false,
		onBack = goBack,
		onHelp = showHelp,
	})
	screen.frame = shell.frame
	shell.bottom.Visible = false -- every button lives in the content area

	local stage: Frame = create("Frame", {
		Name = "SameBrainStage",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		ClipsDescendants = true,
		Parent = shell.content,
	})

	------------------------------------------------------------------------------------------
	-- Data

	local function gameSave(): any
		return app.data:gameSave(GAME_ID)
	end

	-- Rounds submitted (or re-vetoed) in this session. They win over the save's copy, so the
	-- screen never depends on how quickly the local save reflects saveGameExtra.
	local localRounds: { [string]: Save.Round } = {}

	local function myExtra(): Save.Extra
		local extra = Save.sanitizeExtra(gameSave().extra) or { rounds = {} }
		for day, r in localRounds do
			extra.rounds[day] = r
		end
		return extra
	end

	local function storeExtra(extra: Save.Extra, day: string)
		local r = extra.rounds[day]
		if r then
			localRounds[day] = r
		end
		app.data:saveGameExtra(GAME_ID, extra)
	end

	local function myRound(day: string): Save.Round?
		local r = myExtra().rounds[day]
		if r and r.submittedAt > 0 then
			return r
		end
		return nil
	end

	-- Asks the server for the partner's progress (yields). Returns true if it answered.
	local function fetchPartner(): boolean
		local ok, p = pcall(function()
			return app.data:getPartner()
		end)
		if not ok or type(p) ~= "table" then
			return false
		end
		if type(p.userId) == "number" then
			partnerId = p.userId
		end
		if type(p.name) == "string" then
			partnerName = p.name
		end
		local summary = p.summary
		local games = if type(summary) == "table" then summary.games else nil
		local g = if type(games) == "table" then games[GAME_ID] else nil
		partnerPublic = Save.sanitizePublic(if type(g) == "table" then g.public else nil)
		partnerKnown = true
		return true
	end

	local function saveCurrent()
		local r = round
		if r == nil or r.practice then
			return
		end
		app.data:saveGameCurrent(GAME_ID, {
			day = r.day,
			index = r.index,
			answers = table.clone(r.answers),
			startedAt = r.startedAt,
			time = r.time,
		})
	end

	------------------------------------------------------------------------------------------
	-- Views

	local viewToken = 0
	local viewConns: { RBXScriptConnection } = {}

	local function clearView(): number
		viewToken += 1
		for _, c in viewConns do
			c:Disconnect()
		end
		table.clear(viewConns)
		for _, child in stage:GetChildren() do
			child:Destroy()
		end
		return viewToken
	end

	local function alive(token: number): boolean
		return token == viewToken and visible
	end

	local function every(token: number, seconds: number, fn: () -> ())
		task.spawn(function()
			while true do
				task.wait(seconds)
				if not alive(token) then
					return
				end
				fn()
			end
		end)
	end

	local function coach(text: string?)
		pcall(function()
			shell:showCoach(text)
		end)
	end

	-- A fixed (non-scrolling) column at the top of the stage.
	local function topColumn(spacing: number?): Frame
		local col: Frame = create("Frame", {
			Name = "Column",
			BackgroundTransparency = 1,
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, 0, 0, 10),
			Size = UDim2.new(1, -32, 1, -10),
			Parent = stage,
		})
		create("UISizeConstraint", { MaxSize = Vector2.new(480, math.huge), Parent = col })
		create("UIListLayout", {
			Padding = UDim.new(0, spacing or 12),
			SortOrder = Enum.SortOrder.LayoutOrder,
			HorizontalAlignment = Enum.HorizontalAlignment.Center,
			VerticalAlignment = Enum.VerticalAlignment.Top,
			Parent = col,
		})
		return col
	end

	type TextOpts = { size: number?, font: Font?, color: Color3?, align: Enum.TextXAlignment? }
	local function text(parent: Instance, value: string, order: number, opts: TextOpts?): TextLabel
		local o: TextOpts = opts or ({} :: TextOpts)
		return ui.label({
			text = value,
			size = o.size or theme.textSize.body,
			font = o.font,
			color = o.color,
			align = o.align,
			wrap = true,
			parent = parent,
			layoutOrder = order,
		})
	end

	local function avatar(parent: Instance, image: string, size: number, order: number?): ImageLabel
		local img: ImageLabel = create("ImageLabel", {
			BackgroundColor3 = colors.backgroundAccent,
			Image = image,
			ScaleType = Enum.ScaleType.Crop,
			Size = UDim2.fromOffset(size, size),
			LayoutOrder = order or 0,
			Parent = parent,
		})
		ui.corner(img, UDim.new(1, 0))
		ui.stroke(img, colors.surface, 3)
		return img
	end

	local function practiceImage(): string
		local ok, image = pcall(function()
			local ids = app.characters:enabledIds()
			return app.characters:imageFor(ids[1] or "usagi")
		end)
		return if ok and type(image) == "string" then image else ""
	end

	local function revealDataFor(day: string): RevealData?
		local mine = myRound(day)
		local theirs = partnerPublic.rounds[day]
		if not mine or not theirs then
			return nil
		end
		return {
			day = day,
			practice = false,
			count = Logic.countFor(day),
			prompts = mine.prompts or dailyPrompts(day),
			theirPrompts = theirs.prompts,
			mine = mine.answers,
			theirs = theirs.answers,
			myVetoes = mine.vetoes,
			theirVetoes = theirs.vetoes,
			matched = theirs.matched,
		}
	end

	-- Forward declarations.
	local showIntro: () -> ()
	local showWaiting: (day: string) -> ()
	local showReveal: (data: RevealData) -> ()
	local showSummary: (data: RevealData) -> ()
	local afterSubmit: (day: string) -> ()
	local playPrompt: () -> ()
	local enterDaily: () -> ()
	local startPractice: () -> ()

	-- Past rounds: the last HISTORY_DAYS days before today, tap a finished one to look again.
	-- Returns the card, so a screen that opens before the partner's rounds arrive can redraw it.
	local function historyCard(parent: Instance, order: number): Frame
		local card = ui.card(parent, order)
		text(card, "Past rounds", 1, {
			font = theme.fonts.heading,
			size = 22,
			align = Enum.TextXAlignment.Left,
		})
		local todayKey = today()
		local base = Logic.dayNumber(todayKey)
		local extra = myExtra()
		local shown = 0
		for d = 1, HISTORY_DAYS do
			local key = Logic.dayKeyFromNumber(base - d)
			local saved = extra.rounds[key]
			local mine: Save.Round? = if saved and saved.submittedAt > 0 then saved else nil
			local theirs = partnerPublic.rounds[key]
			if mine or theirs then
				shown += 1
				local status: string
				local sync: number? = nil
				if mine and theirs then
					local how = { matched = theirs.matched, prompts = mine.prompts }
					local s =
						Logic.score(mine.answers, theirs.answers, mine.vetoes, theirs.vetoes, how)
					sync = s.sync
					status = `{s.sync}% in sync`
				elseif mine then
					status = if partnerKnown then `{partnerName} missed it` else "…"
				else
					status = "You missed this one"
				end
				local row: TextButton = create("TextButton", {
					AutoButtonColor = false,
					BackgroundColor3 = colors.surfaceMuted,
					Text = "",
					Size = UDim2.new(1, 0, 0, theme.minTouch + 4),
					LayoutOrder = 1 + d,
					Parent = card,
				})
				ui.corner(row, theme.radiusSmall)
				create("TextLabel", {
					BackgroundTransparency = 1,
					Text = shortDate(key, todayKey),
					FontFace = theme.fonts.bold,
					TextSize = theme.textSize.small + 1,
					TextColor3 = colors.text,
					TextXAlignment = Enum.TextXAlignment.Left,
					Position = UDim2.fromOffset(12, 0),
					Size = UDim2.new(0.45, -12, 1, 0),
					Parent = row,
				})
				if sync then
					local bar: Frame = create("Frame", {
						BackgroundColor3 = colors.surface,
						AnchorPoint = Vector2.new(0, 0.5),
						Position = UDim2.new(0.45, 0, 0.5, 0),
						Size = UDim2.new(0.2, 0, 0, 10),
						Parent = row,
					})
					ui.corner(bar, UDim.new(1, 0))
					local fill: Frame = create("Frame", {
						BackgroundColor3 = colors.primary,
						Size = UDim2.fromScale(math.max(sync / 100, 0.04), 1),
						Parent = bar,
					})
					ui.corner(fill, UDim.new(1, 0))
				end
				create("TextLabel", {
					BackgroundTransparency = 1,
					Text = status,
					FontFace = theme.fonts.body,
					TextSize = theme.textSize.small,
					TextColor3 = if sync then colors.text else colors.textMuted,
					TextXAlignment = Enum.TextXAlignment.Right,
					AnchorPoint = Vector2.new(1, 0),
					Position = UDim2.new(1, -12, 0, 0),
					Size = UDim2.new(0.33, 0, 1, 0),
					Parent = row,
				})
				if sync then
					ui.addPressEffect(row)
					row.Activated:Connect(function()
						local data = revealDataFor(key)
						if data then
							app.audio:play("button")
							app.haptics:tap()
							showSummary(data)
						end
					end)
				end
			end
		end
		if shown == 0 then
			text(card, "Your past rounds will show up here.", 2, {
				size = theme.textSize.small,
				color = colors.textMuted,
				align = Enum.TextXAlignment.Left,
			})
		end
		return card
	end

	------------------------------------------------------------------------------------------
	-- Intro

	showIntro = function()
		state = "intro"
		local token = clearView()
		local _, column = ui.page(stage, 480)
		local hero = ui.card(column, 1)
		text(hero, "Today's Same Brain", 1, {
			font = theme.fonts.title,
			size = 34,
			color = colors.primary,
		})
		local pair: Frame = create("Frame", {
			BackgroundTransparency = 1,
			Size = UDim2.new(1, 0, 0, 84),
			LayoutOrder = 2,
			Parent = hero,
		})
		ui.list(pair, 14, true)
		local meImg = avatar(pair, headshot(myId), 72, 1)
		local mid: TextLabel = create("TextLabel", {
			BackgroundTransparency = 1,
			Text = "?",
			FontFace = theme.fonts.title,
			TextSize = 40,
			TextColor3 = colors.primary,
			Size = UDim2.fromOffset(40, 72),
			LayoutOrder = 2,
			Parent = pair,
		})
		local themImg = avatar(pair, headshot(partnerId), 72, 3)
		-- (The tweens die with the instances when the view is cleared.)
		Effects.idleBob(meImg, 4)
		Effects.idleBob(themImg, 4)
		Effects.idleBob(mid, 8)
		text(
			hero,
			`{Logic.countFor(today())} prompts, 25 seconds each, one answer per prompt. Type the first thing that pops `
				.. `into your head. The more you think like {partnerName}, the more points `
				.. "you both get!",
			3,
			{ size = theme.textSize.body - 1, color = colors.textMuted }
		)
		local status = text(hero, "", 4, {
			size = theme.textSize.small + 1,
			font = theme.fonts.bold,
			color = colors.primary,
		})
		ui.button({
			text = "I'm ready!",
			height = 60,
			layoutOrder = 5,
			parent = hero,
			onClick = function()
				local day = today()
				round = {
					day = day,
					practice = false,
					prompts = dailyPrompts(day),
					count = Logic.countFor(day),
					index = 1,
					answers = {},
					startedAt = 0,
					time = 0,
				}
				saveCurrent()
				-- 3, 2, 1...
				state = "countdown"
				local t = clearView()
				local big: TextLabel = create("TextLabel", {
					BackgroundTransparency = 1,
					Text = "",
					FontFace = theme.fonts.title,
					TextSize = 110,
					TextColor3 = colors.primary,
					AnchorPoint = Vector2.new(0.5, 0.5),
					Position = UDim2.fromScale(0.5, 0.38),
					Size = UDim2.fromOffset(300, 140),
					Parent = stage,
				})
				create("UIStroke", { Color = colors.surface, Thickness = 5, Parent = big })
				task.spawn(function()
					for _, word in { "3", "2", "1", "Go!" } do
						if not alive(t) then
							return
						end
						big.Text = word
						Effects.pop(big)
						app.audio:play("mark")
						app.haptics:tap()
						task.wait(if word == "Go!" then 0.5 else 0.7)
					end
					if alive(t) then
						playPrompt()
					end
				end)
			end,
		})
		local history = historyCard(column, 2)
		task.spawn(function()
			status.Text = `Checking on {partnerName}…`
			fetchPartner()
			if not alive(token) then
				return
			end
			history:Destroy()
			historyCard(column, 2) -- now with their answers, so past rounds can be opened
			if partnerPublic.rounds[today()] then
				status.Text = `{partnerName} already played today. Their answers are waiting!`
			else
				status.Text = `{partnerName} hasn't played today yet.`
			end
		end)
	end

	------------------------------------------------------------------------------------------
	-- Play one prompt

	local function finishRound()
		local r = round :: Round
		if r.practice then
			local theirs: { string } = {}
			for i = 1, r.count do
				theirs[i] = practiceSample[i] or ""
			end
			-- The sample brain "thought of" her fruit when it's one of its favorites.
			local first = Prompts.practice[1]
			for _, option in first.answers do
				if Logic.isMatch(option, r.answers[1]) then
					theirs[1] = option
					break
				end
			end
			showReveal({
				day = nil,
				practice = true,
				count = r.count,
				prompts = r.prompts,
				theirPrompts = nil,
				mine = r.answers,
				theirs = theirs,
				myVetoes = {},
				theirVetoes = {},
			})
			return
		end
		local answers: { string } = {}
		for i = 1, r.count do
			answers[i] = r.answers[i] or ""
		end
		local extra = Save.withRound(myExtra(), r.day, {
			answers = answers,
			vetoes = {},
			submittedAt = os.time(),
			prompts = r.prompts,
		})
		storeExtra(extra, r.day)
		-- Score is left out on purpose: it depends on the partner's answers and on vetoes that
		-- can change later, so it isn't known (or final) yet. Time = seconds spent answering.
		app.data:recordGameResult(GAME_ID, { daily = r.day, time = math.floor(r.time), won = true })
		round = nil
		app.audio:play("solved")
		app.haptics:celebrate()

		state = "sent"
		local token = clearView()
		local col = topColumn(10)
		local spacer: Frame = create("Frame", {
			BackgroundTransparency = 1,
			Size = UDim2.new(1, 0, 0, 60),
			Parent = col,
		})
		spacer.LayoutOrder = 0
		local title = text(col, "Answers locked in!", 1, {
			font = theme.fonts.title,
			size = 36,
			color = colors.primary,
		})
		Effects.pop(title)
		text(col, `Let's see what {partnerName}'s brain says…`, 2, { color = colors.textMuted })
		Effects.heartBurst(stage, UDim2.fromScale(0.5, 0.25), 18, 150)
		task.delay(1.6, function()
			if alive(token) then
				afterSubmit(r.day)
			end
		end)
	end

	-- Records the answer for the current prompt and moves on.
	local function nextPrompt(answer: string, used: number, timedOut: boolean)
		local r = round :: Round
		r.answers[r.index] = Logic.cleanAnswer(answer)
		r.time += math.clamp(math.floor(used + 0.5), 0, SECONDS)
		r.index += 1
		r.startedAt = 0
		if r.index <= r.count then
			-- (Not after the last answer: finishRound records the result, which clears
			-- `current`, and a late debounced save must not bring the round back.)
			saveCurrent()
		end
		local given = r.answers[r.index - 1]
		if given ~= "" then
			app.audio:play("place")
			app.haptics:tap()
		else
			app.audio:play("clear")
		end
		-- A little pill with the answer floats up.
		local pill: TextLabel = create("TextLabel", {
			BackgroundColor3 = if given ~= "" then colors.primary else colors.surfaceMuted,
			Text = if given ~= "" then given elseif timedOut then "Time's up!" else "Skipped",
			FontFace = theme.fonts.heading,
			TextSize = 26,
			TextColor3 = if given ~= "" then colors.primaryText else colors.textMuted,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.42),
			Size = UDim2.fromOffset(0, 54),
			AutomaticSize = Enum.AutomaticSize.X,
			ZIndex = 20,
			Parent = stage,
		})
		ui.corner(pill, UDim.new(1, 0))
		create("UIPadding", {
			PaddingLeft = UDim.new(0, 22),
			PaddingRight = UDim.new(0, 22),
			Parent = pill,
		})
		Effects.pop(pill)
		local token = viewToken
		task.delay(0.55, function()
			if not pill.Parent then
				return
			end
			tween(pill, TweenInfo.new(0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
				Position = UDim2.fromScale(0.5, 0.12),
				BackgroundTransparency = 1,
				TextTransparency = 1,
			})
		end)
		task.delay(0.95, function()
			if not alive(token) then
				return
			end
			if r.index > r.count then
				finishRound()
			else
				playPrompt()
			end
		end)
	end

	playPrompt = function()
		local r = round :: Round
		state = "play"
		local token = clearView()
		if r.startedAt == 0 then
			r.startedAt = os.time()
			saveCurrent()
		end
		-- Where the clock stands now (a resumed prompt keeps the time already used).
		local already = math.clamp(os.time() - r.startedAt, 0, SECONDS)
		local clockStart = os.clock() - already

		local col = topColumn(if isPhone then 10 else 14)

		-- Progress dots.
		local dots: Frame = create("Frame", {
			BackgroundTransparency = 1,
			Size = UDim2.new(1, 0, 0, 18),
			LayoutOrder = 1,
			Parent = col,
		})
		ui.list(dots, 10, true)
		for i = 1, r.count do
			local done = i < r.index
			local dot: Frame = create("Frame", {
				BackgroundColor3 = if done and r.answers[i] ~= ""
					then colors.primary
					elseif done then colors.heartEmpty
					elseif i == r.index then colors.surface
					else colors.surfaceMuted,
				Size = if i == r.index then UDim2.fromOffset(18, 18) else UDim2.fromOffset(14, 14),
				LayoutOrder = i,
				Parent = dots,
			})
			ui.corner(dot, UDim.new(1, 0))
			if i == r.index then
				ui.stroke(dot, colors.primary, 3)
			end
		end

		local ringSize = if isPhone then 112 else 150
		local ring = makeRing(app, ringSize, if isPhone then 13 else 16)
		ring.frame.LayoutOrder = 2
		ring.frame.Parent = col
		Effects.pop(ring.frame, 0.6)

		local kind = if r.practice then "Practice" else "Prompt"
		text(col, `{kind} {r.index} of {r.count}`, 3, {
			size = theme.textSize.small + 1,
			font = theme.fonts.bold,
			color = colors.textMuted,
		})
		local promptLabel = text(col, r.prompts[r.index] or "", 4, {
			font = theme.fonts.title,
			size = if isPhone then 30 else 36,
			color = colors.text,
		})
		Effects.pop(promptLabel, 0.7)

		local inputRow: Frame = create("Frame", {
			BackgroundTransparency = 1,
			Size = UDim2.new(1, 0, 0, 56),
			LayoutOrder = 5,
			Parent = col,
		})
		local box: TextBox = create("TextBox", {
			BackgroundColor3 = colors.surface,
			ClearTextOnFocus = false,
			Text = "",
			PlaceholderText = "Type your answer…",
			PlaceholderColor3 = colors.textMuted,
			FontFace = theme.fonts.bold,
			TextSize = 22,
			TextColor3 = colors.text,
			TextXAlignment = Enum.TextXAlignment.Left,
			ClipsDescendants = true,
			Size = UDim2.new(1, -110, 1, 0),
			Parent = inputRow,
		})
		ui.corner(box)
		ui.stroke(box, colors.primary, 2)
		create("UIPadding", {
			PaddingLeft = UDim.new(0, 14),
			PaddingRight = UDim.new(0, 14),
			Parent = box,
		})
		capTextBox(box)

		local submitted = false
		local function submit(answer: string, timedOut: boolean)
			if submitted or not alive(token) then
				return
			end
			submitted = true
			local used = os.clock() - clockStart
			pcall(function()
				box:ReleaseFocus()
			end)
			nextPrompt(answer, used, timedOut)
		end

		local send = ui.button({
			text = "Send",
			width = UDim.new(0, 100),
			height = 56,
			parent = inputRow,
			onClick = function()
				submit(box.Text, false)
			end,
		})
		send.AnchorPoint = Vector2.new(1, 0)
		send.Position = UDim2.fromScale(1, 0)

		ui.button({
			text = "Skip",
			style = "ghost",
			width = UDim.new(0.45, 0),
			height = 44,
			textSize = 18,
			layoutOrder = 6,
			parent = col,
			onClick = function()
				submit("", false)
			end,
		})

		table.insert(
			viewConns,
			box.FocusLost:Connect(function(enterPressed: boolean)
				if enterPressed and Logic.cleanAnswer(box.Text) ~= "" then
					submit(box.Text, false)
				end
			end)
		)

		-- Coach bubbles for practice.
		if r.practice then
			if r.index == 1 then
				coach(
					"Type the first fruit that pops into your head, then tap Send (or press Enter)."
				)
			else
				coach(
					"Watch the ring: when it runs out, whatever you typed is sent. Stuck? Tap Skip."
				)
			end
		end

		-- The timer.
		local lastWhole = -1
		-- Review fix: the 25 s clock pauses while How to play (or another shell overlay) is open.
		-- Paused time moves the clock's start forward, and whole seconds move the saved
		-- `startedAt` too, so leaving and coming back doesn't count the pause.
		local pausedFor = 0
		local pauseDirty = false
		table.insert(
			viewConns,
			RunService.Heartbeat:Connect(function(dt: number)
				if shell:isBlocked() then
					clockStart += dt
					pausedFor += dt
					if pausedFor >= 1 and not r.practice then
						local whole = math.floor(pausedFor)
						pausedFor -= whole
						r.startedAt += whole
						pauseDirty = true
					end
					return
				end
				if pauseDirty then
					pauseDirty = false
					saveCurrent()
				end
				local left = SECONDS - (os.clock() - clockStart)
				ring.set(left / SECONDS)
				local whole = math.max(0, math.ceil(left))
				if whole ~= lastWhole then
					lastWhole = whole
					ring.label.Text = tostring(whole)
					if whole <= 5 and whole > 0 then
						ring.setColor(colors.bad)
						ring.label.TextColor3 = colors.bad
						Effects.squish(ring.frame, 1.08)
						app.audio:play("mark")
					end
				end
				if left <= 0 then
					submit(box.Text, true)
				end
			end)
		)

		-- Open the keyboard (phones) / focus the box (PC) once the prompt has popped in.
		task.delay(0.25, function()
			if alive(token) and not submitted then
				pcall(function()
					box:CaptureFocus()
				end)
			end
		end)
	end

	------------------------------------------------------------------------------------------
	-- Resume

	-- Continues a saved round. A prompt whose 25 s ran out while she was away counts as
	-- skipped; a prompt she hadn't seen yet starts fresh once she taps Keep going.
	local function resume(saved: Save.Current)
		local r: Round = {
			day = saved.day,
			practice = false,
			prompts = dailyPrompts(saved.day),
			count = Logic.countFor(saved.day),
			index = saved.index,
			answers = table.clone(saved.answers),
			startedAt = saved.startedAt,
			time = saved.time,
		}
		round = r
		local note: string? = nil
		if r.index <= r.count and r.startedAt > 0 then
			local away = os.time() - r.startedAt
			if away >= SECONDS or away < -60 then
				r.answers[r.index] = ""
				r.time += SECONDS
				r.index += 1
				r.startedAt = 0
				if r.index <= r.count then
					saveCurrent()
				end
				note = "Time ran out on that prompt while you were away, so it counts as skipped."
			else
				playPrompt() -- still ticking: jump straight back in
				return
			end
		end
		if r.index > r.count then
			finishRound()
			return
		end
		state = "resume"
		clearView()
		local col = topColumn(14)
		create("Frame", {
			BackgroundTransparency = 1,
			Size = UDim2.new(1, 0, 0, 40),
			LayoutOrder = 0,
			Parent = col,
		})
		text(col, "Welcome back!", 1, {
			font = theme.fonts.title,
			size = 36,
			color = colors.primary,
		})
		text(col, `Prompt {r.index} of {r.count} is next. The timer starts when you tap.`, 2, {
			color = colors.textMuted,
		})
		if note then
			text(col, note, 3, { size = theme.textSize.small + 1, color = colors.textMuted })
		end
		ui.button({
			text = "Keep going",
			height = 60,
			layoutOrder = 4,
			parent = col,
			onClick = function()
				playPrompt()
			end,
		})
	end

	------------------------------------------------------------------------------------------
	-- After submitting: waiting or reveal

	afterSubmit = function(day: string)
		state = "checking"
		local token = clearView()
		local col = topColumn(10)
		create("Frame", {
			BackgroundTransparency = 1,
			Size = UDim2.new(1, 0, 0, 80),
			LayoutOrder = 0,
			Parent = col,
		})
		local label = text(col, `Peeking into {partnerName}'s brain…`, 1, {
			font = theme.fonts.heading,
			size = 24,
			color = colors.textMuted,
		})
		local breathe =
			TweenInfo.new(0.7, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true)
		tween(label, breathe, {
			TextTransparency = 0.5,
		})
		task.spawn(function()
			fetchPartner()
			if not alive(token) then
				return
			end
			local data = revealDataFor(day)
			if data then
				if revealed[day] then
					showSummary(data)
				else
					showReveal(data)
				end
			else
				showWaiting(day)
			end
		end)
	end

	showWaiting = function(day: string)
		state = "waiting"
		waitingDay = day -- Review fix
		local token = clearView()
		local _, column = ui.page(stage, 480)
		local card = ui.card(column, 1)
		local holder: Frame = create("Frame", {
			BackgroundTransparency = 1,
			Size = UDim2.new(1, 0, 0, 120),
			LayoutOrder = 1,
			Parent = card,
		})
		local img = avatar(holder, headshot(partnerId), 96)
		img.AnchorPoint = Vector2.new(0.5, 0.5)
		img.Position = UDim2.fromScale(0.5, 0.55)
		Effects.idleBob(img, 5)
		-- Thought bubble with bouncing dots.
		local bubble: Frame = create("Frame", {
			BackgroundColor3 = colors.surface,
			AnchorPoint = Vector2.new(0, 0.5),
			Position = UDim2.new(0.5, 44, 0.2, 0),
			Size = UDim2.fromOffset(70, 34),
			Parent = holder,
		})
		ui.corner(bubble, UDim.new(1, 0))
		ui.stroke(bubble, colors.backgroundAccent, 2)
		ui.list(bubble, 6, true)
		local dotsList: { Frame } = {}
		for i = 1, 3 do
			local d: Frame = create("Frame", {
				BackgroundColor3 = colors.primary,
				Size = UDim2.fromOffset(10, 10),
				LayoutOrder = i,
				Parent = bubble,
			})
			ui.corner(d, UDim.new(1, 0))
			dotsList[i] = d
		end
		task.spawn(function()
			local step = 0
			while alive(token) do
				step += 1
				for i, d in dotsList do
					d.BackgroundTransparency = if (step % 3) + 1 == i then 0 else 0.6
				end
				task.wait(0.35)
			end
		end)
		text(card, `Waiting for {partnerName}'s brain…`, 2, {
			font = theme.fonts.title,
			size = 28,
			color = colors.primary,
		})
		text(
			card,
			`Your answers are locked in! You'll get a pop-up when {partnerName} is done, `
				.. "then open Same Brain again to compare.",
			3,
			{ color = colors.textMuted }
		)
		local checkButton: TextButton
		checkButton = ui.button({
			text = "Check now",
			style = "secondary",
			height = 48,
			layoutOrder = 4,
			parent = card,
			onClick = function()
				if checkButton.Active == false then
					return
				end
				checkButton.Active = false
				checkButton.Text = "Checking…"
				task.spawn(function()
					fetchPartner()
					if not alive(token) then
						return
					end
					if revealDataFor(day) then
						afterSubmit(day)
						return
					end
					checkButton.Text = "Not yet!"
					task.wait(4)
					if alive(token) then
						checkButton.Active = true
						checkButton.Text = "Check now"
					end
				end)
			end,
		})

		-- Her own answers, so she can smile at them while waiting.
		local mine = myRound(day)
		if mine then
			local list = ui.card(column, 2)
			text(list, "Your answers", 1, {
				font = theme.fonts.heading,
				size = 22,
				align = Enum.TextXAlignment.Left,
			})
			local prompts = mine.prompts or dailyPrompts(day)
			for i, answer in mine.answers do
				local shown = if answer ~= "" then answer else "(skipped)"
				text(list, `{prompts[i] or ""}:  {shown}`, 1 + i, {
					size = theme.textSize.small + 1,
					align = Enum.TextXAlignment.Left,
					color = if answer ~= "" then colors.text else colors.textMuted,
				})
			end
		end
		historyCard(column, 3)

		every(token, WAIT_POLL_SECONDS, function()
			fetchPartner()
			if alive(token) and revealDataFor(day) then
				app.audio:play("regionFilled")
				app.haptics:tap()
				afterSubmit(day)
			end
		end)
	end

	------------------------------------------------------------------------------------------
	-- Reveal, one prompt at a time

	type Bubble = { column: Frame, card: Frame, label: TextLabel, tag: TextLabel }

	local function answerColumn(
		parent: Instance,
		name: string,
		image: string,
		order: number
	): Bubble
		local column: Frame = create("Frame", {
			BackgroundTransparency = 1,
			Size = UDim2.new(0.5, -8, 0, 0),
			AutomaticSize = Enum.AutomaticSize.Y,
			LayoutOrder = order,
			Parent = parent,
		})
		ui.list(column, 6)
		avatar(column, image, if isPhone then 52 else 64, 1)
		text(column, name, 2, {
			font = theme.fonts.bold,
			size = theme.textSize.small + 1,
			color = colors.textMuted,
		})
		local card: Frame = create("Frame", {
			BackgroundColor3 = colors.surface,
			Size = UDim2.new(1, 0, 0, 0),
			AutomaticSize = Enum.AutomaticSize.Y,
			LayoutOrder = 3,
			Visible = false,
			Parent = column,
		})
		ui.corner(card, UDim.new(0, 18))
		ui.stroke(card, colors.backgroundAccent, 3)
		ui.padding(card, 12)
		create("UISizeConstraint", { MinSize = Vector2.new(0, 72), Parent = card })
		local label: TextLabel = create("TextLabel", {
			BackgroundTransparency = 1,
			Text = "",
			FontFace = theme.fonts.heading,
			TextSize = if isPhone then 22 else 26,
			TextColor3 = colors.text,
			TextWrapped = true,
			Size = UDim2.new(1, 0, 0, 0),
			AutomaticSize = Enum.AutomaticSize.Y,
			Parent = card,
		})
		local tag = text(column, "", 4, {
			font = theme.fonts.heading,
			size = 20,
			color = colors.good,
		})
		tag.TextTransparency = 1
		return { column = column, card = card, label = label, tag = tag }
	end

	local function setAnswerText(label: TextLabel, answer: string)
		if Logic.isHidden(answer) then
			-- Not censored, just not ready: see SameBrainServer.shareAnswers.
			label.Text = `(shows up after {partnerName} opens the game again)`
			label.TextColor3 = colors.textMuted
		elseif answer == "" then
			label.Text = "(skipped)"
			label.TextColor3 = colors.textMuted
		else
			label.Text = answer
			label.TextColor3 = colors.text
		end
	end

	showReveal = function(data: RevealData)
		state = "reveal"
		clearView()
		local theirName = if data.practice then "Sample brain" else partnerName
		local theirImage = if data.practice then practiceImage() else headshot(partnerId)
		if data.practice then
			coach("Now the fun part: your answers next to theirs. Tap to see each one.")
		end
		local score = Logic.score(data.mine, data.theirs, data.myVetoes, data.theirVetoes, {
			matched = data.matched,
			prompts = data.prompts,
		})
		local index = 0
		local step: () -> ()

		step = function()
			index += 1
			if index > data.count then
				if data.day then
					revealed[data.day] = true
				end
				showSummary(data)
				return
			end
			local token = clearView()
			local i = index
			local col = topColumn(if isPhone then 10 else 14)
			text(col, `{i} / {data.count}`, 1, {
				font = theme.fonts.bold,
				size = theme.textSize.small + 1,
				color = colors.textMuted,
			})
			local promptCard = ui.card(col, 2)
			text(promptCard, data.prompts[i] or "", 1, {
				font = theme.fonts.title,
				size = if isPhone then 26 else 32,
			})
			Effects.pop(promptCard, 0.8)

			local row: Frame = create("Frame", {
				BackgroundTransparency = 1,
				Size = UDim2.new(1, 0, 0, 0),
				AutomaticSize = Enum.AutomaticSize.Y,
				LayoutOrder = 3,
				Parent = col,
			})
			create("UIListLayout", {
				FillDirection = Enum.FillDirection.Horizontal,
				Padding = UDim.new(0, 16),
				SortOrder = Enum.SortOrder.LayoutOrder,
				HorizontalAlignment = Enum.HorizontalAlignment.Center,
				VerticalAlignment = Enum.VerticalAlignment.Top,
				Parent = row,
			})
			local mine = answerColumn(row, "You", headshot(myId), 1)
			local theirs = answerColumn(row, theirName, theirImage, 2)
			setAnswerText(mine.label, data.mine[i] or "")
			setAnswerText(theirs.label, data.theirs[i] or "")
			local other = data.theirPrompts and data.theirPrompts[i]
			if other and other ~= data.prompts[i] then
				text(theirs.column, `(they got: {other})`, 5, {
					size = theme.textSize.small,
					color = colors.textMuted,
				})
			end

			local result = text(col, "", 4, {
				font = theme.fonts.heading,
				size = 22,
				color = colors.textMuted,
			})
			local hint = text(col, "Tap to continue", 5, {
				size = theme.textSize.small,
				color = colors.textMuted,
			})
			hint.TextTransparency = 1

			local match = score.matches[i]
			local finished = false
			local function finish()
				if finished then
					return
				end
				finished = true
				mine.card.Visible = true
				theirs.card.Visible = true
				if match then
					local tint = theme.regions[3]
					mine.card.BackgroundColor3 = tint
					theirs.card.BackgroundColor3 = tint
					mine.tag.Text = "+3"
					theirs.tag.Text = "+3"
					result.Text = "You both said it!"
					result.TextColor3 = colors.good
				else
					mine.tag.Text = if score.bonusA[i] then "+1" else ""
					theirs.tag.Text = if score.bonusB[i] then "+1" else ""
					local a, b = Logic.isAnswered(data.mine[i]), Logic.isAnswered(data.theirs[i])
					result.Text = if a and b
						then "Different brains on this one"
						elseif a or b then "Only one of you answered"
						else "You both skipped it!"
				end
				mine.tag.TextTransparency = 0
				theirs.tag.TextTransparency = 0
				tween(hint, theme.tween.slow, { TextTransparency = 0.2 })
			end

			-- The animated version: mine, a drumroll wobble, theirs, then the verdict.
			task.spawn(function()
				task.wait(0.35)
				if not alive(token) or finished then
					return
				end
				mine.card.Visible = true
				Effects.pop(mine.card)
				app.audio:play("place")
				task.wait(0.55)
				if not alive(token) or finished then
					return
				end
				Effects.squish(theirs.column, 0.9) -- drumroll...
				task.wait(0.35)
				if not alive(token) or finished then
					return
				end
				theirs.card.Visible = true
				Effects.pop(theirs.card)
				task.wait(0.35)
				if not alive(token) or finished then
					return
				end
				finish()
				if match then
					app.audio:play("regionFilled")
					app.haptics:celebrate()
					local burst: TextLabel = create("TextLabel", {
						BackgroundTransparency = 1,
						Text = "Same brain!",
						FontFace = theme.fonts.title,
						TextSize = if isPhone then 46 else 56,
						TextColor3 = colors.primary,
						AnchorPoint = Vector2.new(0.5, 0.5),
						Position = UDim2.fromScale(0.5, 0.55),
						Size = UDim2.fromOffset(360, 70),
						Rotation = -6,
						ZIndex = 30,
						Parent = stage,
					})
					local burstStroke: UIStroke =
						create("UIStroke", { Color = colors.surface, Thickness = 5, Parent = burst })
					Effects.pop(burst)
					local y = row.AbsolutePosition.Y + row.AbsoluteSize.Y * 0.6
						- stage.AbsolutePosition.Y
					Effects.heartBurst(stage, UDim2.new(0.5, 0, 0, y), 22, 170)
					Effects.pop(mine.tag)
					Effects.pop(theirs.tag)
					task.delay(1.1, function()
						if burst.Parent then
							-- The outline doesn't fade with the text: fade it too, or it stays behind
							-- as a white blob over the answers.
							tween(burstStroke, theme.tween.slow, { Transparency = 1 })
							tween(burst, theme.tween.slow, { TextTransparency = 1, Rotation = 4 }).Completed:Once(function()
								burst:Destroy()
							end)
						end
					end)
					if data.practice then
						coach("Same answer = Same brain! That's 3 points for each of you.")
					end
				else
					app.audio:play("clear")
					if data.practice then
						coach("Different answers still get 1 point each, so any real answer helps.")
					end
				end
			end)

			-- Tap anywhere (or press Next) to finish the animation, then to go on.
			local catcher: TextButton = create("TextButton", {
				BackgroundTransparency = 1,
				Text = "",
				Size = UDim2.fromScale(1, 1),
				ZIndex = 25,
				Parent = stage,
			})
			table.insert(
				viewConns,
				catcher.Activated:Connect(function()
					if not finished then
						finish()
					else
						app.audio:play("button")
						app.haptics:tap()
						step()
					end
				end)
			)
		end

		step()
	end

	------------------------------------------------------------------------------------------
	-- Summary: sync, points, every answer with veto toggles

	showSummary = function(data: RevealData)
		state = "summary"
		local token = clearView()
		local theirName = if data.practice then "Sample brain" else partnerName
		local myVetoes = table.clone(data.myVetoes)
		local theirVetoes = table.clone(data.theirVetoes)
		local theirs = data.theirs
		local matched = data.matched

		local _, column = ui.page(stage, 480)

		local head = ui.card(column, 1)
		text(head, if data.practice then "Practice done!" else "Brain sync", 1, {
			font = theme.fonts.heading,
			size = 22,
			color = colors.textMuted,
		})
		local big = text(head, "0%", 2, {
			font = theme.fonts.title,
			size = 64,
			color = colors.primary,
		})
		local tier = text(head, "", 3, { font = theme.fonts.heading, size = 22 })
		local scoreRow: Frame = create("Frame", {
			BackgroundTransparency = 1,
			Size = UDim2.new(1, 0, 0, 48),
			LayoutOrder = 4,
			Parent = head,
		})
		ui.list(scoreRow, 10, true)
		avatar(scoreRow, headshot(myId), 40, 1)
		local scoreText: TextLabel = create("TextLabel", {
			BackgroundTransparency = 1,
			Text = "",
			FontFace = theme.fonts.heading,
			TextSize = 20,
			TextColor3 = colors.text,
			Size = UDim2.fromOffset(0, 40),
			AutomaticSize = Enum.AutomaticSize.X,
			LayoutOrder = 2,
			Parent = scoreRow,
		})
		avatar(scoreRow, if data.practice then practiceImage() else headshot(partnerId), 40, 3)
		if data.day and data.day ~= today() then
			text(head, shortDate(data.day, today()), 5, {
				size = theme.textSize.small,
				color = colors.textMuted,
			})
		end

		type RowRefs = {
			myTag: TextLabel,
			theirTag: TextLabel,
			theirLabel: TextLabel,
			veto: TextButton?,
			heart: GuiObject?,
		}
		local rows: { RowRefs } = {}
		local render: (animate: boolean) -> ()

		local function saveVetoes()
			if data.practice or not data.day then
				return
			end
			local extra = Save.withVetoes(myExtra(), data.day, myVetoes)
			storeExtra(extra, data.day)
		end

		for i = 1, data.count do
			local card = ui.card(column, 10 + i)
			local header: Frame = create("Frame", {
				BackgroundTransparency = 1,
				Size = UDim2.new(1, 0, 0, 0),
				AutomaticSize = Enum.AutomaticSize.Y,
				LayoutOrder = 1,
				Parent = card,
			})
			local promptText = text(header, `{i}. {data.prompts[i] or ""}`, 0, {
				font = theme.fonts.bold,
				size = theme.textSize.small + 1,
				color = colors.textMuted,
				align = Enum.TextXAlignment.Left,
			})
			promptText.Size = UDim2.new(1, -36, 0, 0)
			local pair: Frame = create("Frame", {
				BackgroundTransparency = 1,
				Size = UDim2.new(1, 0, 0, 0),
				AutomaticSize = Enum.AutomaticSize.Y,
				LayoutOrder = 2,
				Parent = card,
			})
			create("UIListLayout", {
				FillDirection = Enum.FillDirection.Horizontal,
				Padding = UDim.new(0, 10),
				SortOrder = Enum.SortOrder.LayoutOrder,
				VerticalAlignment = Enum.VerticalAlignment.Top,
				Parent = pair,
			})
			local function side(
				order: number,
				who: string,
				answer: string
			): (Frame, TextLabel, TextLabel)
				local f: Frame = create("Frame", {
					BackgroundTransparency = 1,
					Size = UDim2.new(0.5, -5, 0, 0),
					AutomaticSize = Enum.AutomaticSize.Y,
					LayoutOrder = order,
					Parent = pair,
				})
				create("UIListLayout", {
					Padding = UDim.new(0, 2),
					SortOrder = Enum.SortOrder.LayoutOrder,
					Parent = f,
				})
				text(f, who, 1, {
					size = theme.textSize.small - 1,
					color = colors.textMuted,
					align = Enum.TextXAlignment.Left,
				})
				local l = text(f, "", 2, {
					font = theme.fonts.heading,
					size = 22,
					align = Enum.TextXAlignment.Left,
				})
				setAnswerText(l, answer)
				local tag = text(f, "", 3, {
					font = theme.fonts.bold,
					size = theme.textSize.small,
					align = Enum.TextXAlignment.Left,
				})
				return f, l, tag
			end
			local _, _, myTag = side(1, "You", data.mine[i] or "")
			local theirFrame, theirLabel, theirTag = side(2, theirName, theirs[i] or "")
			local other = data.theirPrompts and data.theirPrompts[i]
			if other and other ~= data.prompts[i] then
				text(theirFrame, `(they got: {other})`, 5, {
					size = theme.textSize.small - 1,
					color = colors.textMuted,
					align = Enum.TextXAlignment.Left,
				})
			end
			local refs: RowRefs = { myTag = myTag, theirTag = theirTag, theirLabel = theirLabel }
			local heart = Shapes.heart(colors.heart)
			heart.AnchorPoint = Vector2.new(1, 0.5)
			heart.Position = UDim2.new(1, 0, 0, 10)
			heart.Size = UDim2.fromOffset(28, 28)
			heart.Visible = false
			heart.ZIndex = 5
			heart.Parent = header
			refs.heart = heart
			if Logic.isAnswered(theirs[i]) then
				local veto: TextButton = create("TextButton", {
					AutoButtonColor = false,
					Text = "veto",
					FontFace = theme.fonts.bold,
					TextSize = 16,
					Size = UDim2.fromOffset(84, theme.minTouch),
					LayoutOrder = 4,
					Parent = theirFrame,
				})
				ui.corner(veto, UDim.new(1, 0))
				ui.addPressEffect(veto)
				veto.Activated:Connect(function()
					local found = table.find(myVetoes, i)
					if found then
						table.remove(myVetoes, found)
						app.audio:play("button")
					else
						table.insert(myVetoes, i)
						table.sort(myVetoes)
						app.audio:play("mark")
					end
					app.haptics:tap()
					saveVetoes()
					render(true)
				end)
				refs.veto = veto
			end
			rows[i] = refs
		end

		local function scoreNow(): Logic.Score
			return Logic.score(data.mine, theirs, myVetoes, theirVetoes, {
				matched = matched,
				prompts = data.prompts,
			})
		end
		local current = scoreNow()
		render = function(animate: boolean)
			local s = scoreNow()
			local before = current
			current = s
			scoreText.Text = `You {s.scoreA}  ·  {theirName} {s.scoreB}`
			tier.Text = syncLine(s.matchCount, data.count, data.practice)
			if not data.practice then
				big.Text = `{s.sync}%`
			else
				big.Text = `{s.matchCount}/{data.count}`
			end
			if animate and (before.scoreA ~= s.scoreA or before.scoreB ~= s.scoreB) then
				Effects.squish(scoreRow, 1.08)
			end
			for i, refs in rows do
				local function tagFor(
					label: TextLabel,
					matched: boolean,
					bonus: boolean,
					vetoed: boolean,
					by: string
				)
					if matched then
						label.Text = "+3 same brain!"
						label.TextColor3 = colors.good
					elseif vetoed then
						label.Text = `vetoed by {by}`
						label.TextColor3 = colors.bad
					elseif bonus then
						label.Text = "+1"
						label.TextColor3 = colors.good
					else
						label.Text = ""
					end
				end
				tagFor(refs.myTag, s.matches[i], s.bonusA[i], s.vetoedA[i], theirName)
				tagFor(refs.theirTag, s.matches[i], s.bonusB[i], s.vetoedB[i], "you")
				refs.theirLabel.TextTransparency = if s.vetoedB[i] then 0.55 else 0
				if refs.heart then
					refs.heart.Visible = s.matches[i]
				end
				local veto = refs.veto
				if veto then
					veto.Visible = not s.matches[i]
					local on = table.find(myVetoes, i) ~= nil
					veto.Text = if on then "vetoed" else "veto"
					veto.BackgroundColor3 = if on then colors.bad else colors.surfaceMuted
					veto.TextColor3 = if on then colors.primaryText else colors.textMuted
				end
			end
		end
		render(false)

		-- Count the big number up for a little drama.
		if not data.practice then
			task.spawn(function()
				local target = current.sync
				for t = 0, 20 do
					if not alive(token) then
						return
					end
					local s = current
					if s.sync ~= target then
						break -- a veto/update already redrew it
					end
					big.Text = `{math.floor(target * t / 20 + 0.5)}%`
					task.wait(0.03)
				end
				if alive(token) then
					big.Text = `{current.sync}%`
					Effects.squish(big, 1.12)
				end
			end)
		end
		if current.matchCount > 0 then
			app.audio:play("solved")
			app.haptics:celebrate()
			task.delay(0.4, function()
				if alive(token) and big.Parent then
					local y = big.AbsolutePosition.Y + big.AbsoluteSize.Y / 2
						- stage.AbsolutePosition.Y
					local count = 14 + current.matchCount * 4
					Effects.heartBurst(stage, UDim2.new(0.5, 0, 0, y), count, 160)
				end
			end)
		end

		local buttons: Frame = create("Frame", {
			BackgroundTransparency = 1,
			Size = UDim2.new(1, 0, 0, 0),
			AutomaticSize = Enum.AutomaticSize.Y,
			LayoutOrder = 30,
			Parent = column,
		})
		ui.list(buttons, 10)
		if data.practice then
			coach(
				"Tap veto on any of their answers that doesn't fit; it loses its point. "
					.. "Ready for the real thing?"
			)
			ui.button({
				text = "Play today's round",
				layoutOrder = 1,
				parent = buttons,
				onClick = function()
					coach(nil)
					enterDaily()
				end,
			})
			ui.button({
				text = "Back",
				style = "secondary",
				layoutOrder = 2,
				parent = buttons,
				onClick = function()
					coach(nil)
					goBack()
				end,
			})
		else
			ui.button({
				text = "Replay the reveal",
				style = "secondary",
				layoutOrder = 1,
				parent = buttons,
				onClick = function()
					showReveal({
						day = data.day,
						practice = false,
						count = data.count,
						prompts = data.prompts,
						theirPrompts = data.theirPrompts,
						mine = data.mine,
						theirs = theirs,
						myVetoes = myVetoes,
						theirVetoes = theirVetoes,
						matched = matched,
					})
				end,
			})
			ui.button({
				text = "Done",
				layoutOrder = 2,
				parent = buttons,
				onClick = goBack,
			})
			historyCard(column, 40)
			text(
				column,
				"Roblox's AI helps spot answers that mean the same thing. It can make mistakes.",
				50,
				{ size = theme.textSize.small - 1, color = colors.textMuted }
			)

			-- The partner's vetoes, the filtered answers and the AI's verdict can change after the
			-- reveal.
			local day = data.day :: string
			every(token, SUMMARY_POLL_SECONDS, function()
				fetchPartner()
				if not alive(token) then
					return
				end
				local fresh = partnerPublic.rounds[day]
				if fresh then
					theirVetoes = fresh.vetoes
					theirs = fresh.answers
					matched = fresh.matched or matched
					for i, refs in rows do
						setAnswerText(refs.theirLabel, theirs[i] or "")
					end
					render(true)
				end
			end)
		end
	end

	------------------------------------------------------------------------------------------
	-- Entry points

	enterDaily = function()
		coach(nil)
		local day = today()
		if myRound(day) then
			if gameSave().current ~= nil then
				app.data:saveGameCurrent(GAME_ID, false) -- leftover from a finished round
			end
			round = nil
			afterSubmit(day)
			return
		end
		local r = round
		if r and not r.practice and r.day == day then
			-- Same session: carry on from memory (it's always at least as new as the save).
			resume({
				day = r.day,
				index = r.index,
				answers = r.answers,
				startedAt = r.startedAt,
				time = r.time,
			})
			return
		end
		local saved = Save.sanitizeCurrent(gameSave().current)
		if saved and saved.day == day then
			resume(saved)
			return
		end
		if saved then
			app.data:saveGameCurrent(GAME_ID, false) -- an unfinished round from an earlier day
		end
		round = nil
		showIntro()
	end

	startPractice = function()
		local list = Prompts.practice
		local prompts: { string } = {}
		practiceSample = {}
		for i, item in list do
			prompts[i] = item.prompt
			practiceSample[i] = item.answers[1]
		end
		round = {
			day = today(),
			practice = true,
			prompts = prompts,
			count = #prompts,
			index = 1,
			answers = {},
			startedAt = 0,
			time = 0,
		}
		state = "practiceIntro"
		clearView()
		coach("This is a practice round against a sample brain. Nothing here is saved!")
		local col = topColumn(14)
		create("Frame", {
			BackgroundTransparency = 1,
			Size = UDim2.new(1, 0, 0, 40),
			LayoutOrder = 0,
			Parent = col,
		})
		text(col, "Practice round", 1, {
			font = theme.fonts.title,
			size = 36,
			color = colors.primary,
		})
		text(col, "Two prompts, 25 seconds each. Then see if you match the sample brain.", 2, {
			color = colors.textMuted,
		})
		ui.button({
			text = "Start practice",
			height = 60,
			layoutOrder = 3,
			parent = col,
			onClick = function()
				playPrompt()
			end,
		})
	end

	app.data:onPartnerSolved(function(info: any)
		if type(info) ~= "table" or info.game ~= GAME_ID then
			return
		end
		-- Their round just came in: refresh the waiting screen (give the save a moment).
		if visible and state == "waiting" then
			local token = viewToken
			-- Review fix: check the round she is waiting on, not today() (a submission just
			-- before midnight would otherwise look up the new day).
			local day = waitingDay or today()
			task.delay(3, function()
				if alive(token) and state == "waiting" then
					afterSubmit(day)
				end
			end)
		end
	end)

	function screen.onShow(_self: any, params: any?)
		visible = true
		shell:onShow()
		local p = if type(params) == "table" then params else {}
		if p.practice then
			startPractice()
		else
			enterDaily()
		end
	end

	function screen.onHide(_self: any)
		visible = false
		shell:onHide()
		coach(nil)
		local r = round
		if r and r.practice then
			round = nil
		elseif r then
			saveCurrent() -- a prompt left mid-timer keeps ticking; see resume()
		end
		state = "idle"
		clearView()
	end

	return screen
end

return SameBrain
