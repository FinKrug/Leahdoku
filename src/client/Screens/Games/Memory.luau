--!strict
-- Memory match: flip cards to find pairs of her favorite stickers.
--
-- params: { daily = true }      today's shared board (same layout for both players)
--         { unlimited = true }  a fresh board (difficulty from settings; her first 3 are Easy)
--         { resume = true }     continues data.games.memory.current
--         { practice = true }   a tiny 3×2 board with coach bubbles (not recorded or saved)
--
-- Rules live in Shared/Games/Memory/MemoryRules (pure); the deal in MemoryDeal. This module
-- only draws the cards, animates them and talks to GameShell / DataClient.
--
-- Each card is a little stack of frames:
--   holder  (placed on the board in pixels; the tap button is its child)
--     hopper  (Position: hop, shake and win wave)
--       bob     (UIScale: deal-in pop, lift while flipping)
--         flipper (Size.X squashes to 0 and back: the flip)
--           shadow, back (pattern), front (sticker)
-- Every size inside a card is a scale of the card, and the sticker is sized to be square at
-- rest, so squashing the flipper's width squashes the whole face like a real card turning.

local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Schema = require(Shared:WaitForChild("Save"):WaitForChild("Schema") :: ModuleScript)
local Characters = require(Shared:WaitForChild("Config"):WaitForChild("Characters") :: ModuleScript)
local MemoryFolder = Shared:WaitForChild("Games"):WaitForChild("Memory")
local MemoryDeal = require(MemoryFolder:WaitForChild("MemoryDeal") :: ModuleScript)
local MemoryRules = require(MemoryFolder:WaitForChild("MemoryRules") :: ModuleScript)
local MemorySave = require(MemoryFolder:WaitForChild("MemorySave") :: ModuleScript)

local Client = script.Parent.Parent.Parent
local GameShell = require(Client.UI.GameShell)
local HowToPlay = require(Client.UI.HowToPlay)
local Effects = require(Client.Game.Effects)

type RulesState = MemoryRules.State
type Result = MemoryRules.Result

local GAME_ID = "memory"
local CARD_ASPECT = 0.8 -- card width / height
local STICKER = 0.8 -- sticker width as a share of the card width
local FLIP_HALF = 0.1
local MISMATCH_LOOK = 0.85 -- seconds a mismatched pair stays up before turning back
local PEEK_SECONDS = 1.1
local DEAL_STAGGER = 0.035
local PRACTICE_SEED = 20261225

local BACK_TOP = Color3.fromRGB(255, 160, 196)
local BACK_BOTTOM = Color3.fromRGB(206, 176, 255)
local PEEK_GLOW = Color3.fromRGB(255, 226, 140)

local WIN_TITLES = {
	"All pairs found!",
	"Perfect memory!",
	"You found them all!",
	"Twins everywhere!",
	"So clever!",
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

local function plural(n: number, word: string): string
	return `{n} {word}{if n == 1 then "" else "s"}`
end

local function capitalize(text: string): string
	return string.upper(string.sub(text, 1, 1)) .. string.sub(text, 2)
end

local function frame(parent: Instance?, props: { [string]: any }?): Frame
	local f = Instance.new("Frame")
	f.BackgroundTransparency = 1
	f.BorderSizePixel = 0
	f.Size = UDim2.fromScale(1, 1)
	if props then
		for k, v in props do
			(f :: any)[k] = v
		end
	end
	f.Parent = parent
	return f
end

local function corner(parent: Instance, radius: UDim)
	local c = Instance.new("UICorner")
	c.CornerRadius = radius
	c.Parent = parent
end

-- A soft pastel per sticker (for matched cards), stable across sessions.
local function tintFor(theme: any, face: string): Color3
	local h = 0
	for i = 1, #face do
		h = (h * 31 + string.byte(face, i)) % 1000003
	end
	local regions = theme.regions
	return regions[h % #regions + 1]
end

-- A heart made of plain frames (a turned square and two circles), no CanvasGroup, so a board
-- of cards stays cheap. Centered at (cx, cy) in `parent` and `w` wide, all by scale, so it
-- squashes with the card; it is square when `parent` has the card's aspect.
local function frameHeart(
	parent: Instance,
	color: Color3,
	cx: number,
	cy: number,
	w: number
): Frame
	local h = w * CARD_ASPECT -- square on a CARD_ASPECT card
	local holder = frame(parent, {
		Name = "Heart",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(cx, cy),
		Size = UDim2.fromScale(w, h),
	})
	local square = frame(holder, {
		Name = "Point",
		BackgroundTransparency = 0,
		BackgroundColor3 = color,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.537),
		Size = UDim2.fromScale(0.5, 0.5),
		Rotation = 45,
	})
	corner(square, UDim.new(0.12, 0))
	for _, x in { 0.323, 0.677 } do
		local lobe = frame(holder, {
			Name = "Lobe",
			BackgroundTransparency = 0,
			BackgroundColor3 = color,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(x, 0.36),
			Size = UDim2.fromScale(0.5, 0.5),
		})
		corner(lobe, UDim.new(1, 0))
	end
	return holder
end

---------------------------------------------------------------------------------------------
-- Cards (shared by the board and the how-to demos)

type Card = {
	index: number,
	face: string,
	holder: Frame,
	hopper: Frame,
	bob: Frame,
	flipper: Frame,
	back: Frame,
	front: Frame,
	frontStroke: UIStroke,
	sticker: ImageLabel,
	glow: Frame,
	badge: Frame,
	button: TextButton,
	up: boolean,
	matched: boolean,
	flipToken: number,
	bobStop: (() -> ())?,
}

local function makeCard(app: any, face: string, index: number, parent: Instance): Card
	local theme = app.theme
	local colors = theme.colors
	local radius = UDim.new(0.14, 0)

	local holder = frame(nil, { Name = "Card" .. index, Size = UDim2.fromOffset(60, 75) })
	local hopper = frame(holder, { Name = "Hopper" })
	local bob = frame(hopper, {
		Name = "Bob",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
	})
	Effects.scaleOf(bob)
	local flipper = frame(bob, {
		Name = "Flipper",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
	})

	local shadow = frame(flipper, {
		Name = "Shadow",
		BackgroundTransparency = 0.55,
		BackgroundColor3 = colors.shadow,
		Position = UDim2.new(0, 0, 0.035, 0),
		ZIndex = 1,
	})
	corner(shadow, radius)

	-- Back: pink-to-lilac gradient, a white stitched border, polka dots and a heart.
	local back = frame(flipper, {
		Name = "Back",
		BackgroundTransparency = 0,
		BackgroundColor3 = Color3.new(1, 1, 1),
		ZIndex = 2,
	})
	corner(back, radius)
	local gradient = Instance.new("UIGradient")
	gradient.Color = ColorSequence.new(BACK_TOP, BACK_BOTTOM)
	gradient.Rotation = 60
	gradient.Parent = back
	local stitch = frame(back, {
		Name = "Stitch",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.82, 0.86),
	})
	corner(stitch, UDim.new(0.1, 0))
	local stitchStroke = Instance.new("UIStroke")
	stitchStroke.Color = Color3.new(1, 1, 1)
	stitchStroke.Transparency = 0.35
	stitchStroke.Thickness = 1.5
	stitchStroke.Parent = stitch
	local dotW = 0.1
	local dots = { { 0.27, 0.2 }, { 0.73, 0.2 }, { 0.27, 0.8 }, { 0.73, 0.8 }, { 0.5, 0.12 }, { 0.5, 0.88 } }
	for _, p in dots do
		local dot = frame(back, {
			Name = "Dot",
			BackgroundTransparency = 0.55,
			BackgroundColor3 = Color3.new(1, 1, 1),
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(p[1], p[2]),
			Size = UDim2.fromScale(dotW, dotW * CARD_ASPECT),
		})
		corner(dot, UDim.new(1, 0))
	end
	frameHeart(back, Color3.new(1, 1, 1), 0.5, 0.5, 0.42)

	-- Front: a soft white card with the sticker.
	local front = frame(flipper, {
		Name = "Front",
		BackgroundTransparency = 0,
		BackgroundColor3 = colors.surface,
		Visible = false,
		ZIndex = 2,
	})
	corner(front, radius)
	local frontStroke = Instance.new("UIStroke")
	frontStroke.Color = colors.backgroundAccent
	frontStroke.Thickness = 2
	frontStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	frontStroke.Parent = front
	local sticker = Instance.new("ImageLabel")
	sticker.Name = "Sticker"
	sticker.BackgroundTransparency = 1
	sticker.AnchorPoint = Vector2.new(0.5, 0.5)
	sticker.Position = UDim2.fromScale(0.5, 0.5)
	sticker.Size = UDim2.fromScale(STICKER, STICKER * CARD_ASPECT) -- square at rest
	sticker.ScaleType = Enum.ScaleType.Stretch -- so it squashes with the flip
	sticker.Image = app.characters:imageFor(face)
	sticker.ZIndex = 2
	sticker.Parent = front
	local glow = frame(front, {
		Name = "Glow",
		BackgroundTransparency = 1,
		BackgroundColor3 = Color3.new(1, 1, 1),
		ZIndex = 3,
	})
	corner(glow, radius)
	local badge = frameHeart(front, colors.heart, 0.84, 0.12, 0.2)
	badge.Visible = false
	badge.ZIndex = 4
	Effects.scaleOf(badge)

	local button = Instance.new("TextButton")
	button.Name = "Tap"
	button.BackgroundTransparency = 1
	button.Text = ""
	button.AutoButtonColor = false
	button.Size = UDim2.fromScale(1, 1)
	button.ZIndex = 10
	button.Parent = holder

	holder.Parent = parent
	return {
		index = index,
		face = face,
		holder = holder,
		hopper = hopper,
		bob = bob,
		flipper = flipper,
		back = back,
		front = front,
		frontStroke = frontStroke,
		sticker = sticker,
		glow = glow,
		badge = badge,
		button = button,
		up = false,
		matched = false,
		flipToken = 0,
		bobStop = nil,
	}
end

-- Shows a side at once, without animation.
local function setFace(card: Card, up: boolean)
	card.flipToken += 1
	card.up = up
	card.back.Visible = not up
	card.front.Visible = up
	card.flipper.Size = UDim2.fromScale(1, 1)
	Effects.scaleOf(card.bob).Scale = 1
end

-- The flip: squash the width to nothing (lifting the card a little), swap sides, spring back.
local function flipCard(card: Card, up: boolean)
	if card.up == up then
		return
	end
	card.up = up
	card.flipToken += 1
	local token = card.flipToken
	local scale = Effects.scaleOf(card.bob)
	tween(scale, TweenInfo.new(FLIP_HALF, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Scale = 1.08,
	})
	local squash = tween(
		card.flipper,
		TweenInfo.new(FLIP_HALF, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
		{ Size = UDim2.fromScale(0, 1) }
	)
	squash.Completed:Once(function()
		if card.flipToken ~= token or not card.holder.Parent then
			return
		end
		card.back.Visible = not up
		card.front.Visible = up
		tween(
			card.flipper,
			TweenInfo.new(FLIP_HALF * 1.6, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
			{ Size = UDim2.fromScale(1, 1) }
		)
		tween(
			scale,
			TweenInfo.new(FLIP_HALF * 1.6, Enum.EasingStyle.Quad, Enum.EasingDirection.InOut),
			{ Scale = 1 }
		)
	end)
end

-- Matched look: a pastel card, a pink outline, a little heart badge and a gently bobbing sticker.
local function setMatched(app: any, card: Card, animate: boolean)
	if card.matched then
		return
	end
	card.matched = true
	local tint = tintFor(app.theme, card.face):Lerp(Color3.new(1, 1, 1), 0.35)
	local info = if animate then app.theme.tween.normal else TweenInfo.new(0)
	tween(card.front, info, { BackgroundColor3 = tint })
	tween(card.frontStroke, info, { Color = app.theme.colors.primary })
	card.badge.Visible = true
	if animate then
		Effects.pop(card.badge)
	end
	card.bobStop = Effects.idleBob(card.sticker, 3)
end

-- A soft flash over the face, then fade.
local function flash(card: Card, color: Color3, strength: number?)
	card.glow.BackgroundColor3 = color
	card.glow.BackgroundTransparency = strength or 0.25
	tween(card.glow, TweenInfo.new(0.5, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		BackgroundTransparency = 1,
	})
end

-- A ring that grows out from the card and fades (the "sparkle" around a match).
local function ring(card: Card, color: Color3)
	local r = frame(card.holder, {
		Name = "Ring",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		ZIndex = 5,
	})
	corner(r, UDim.new(0.18, 0))
	local stroke = Instance.new("UIStroke")
	stroke.Color = color
	stroke.Thickness = 3
	stroke.Parent = r
	local info = TweenInfo.new(0.5, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	tween(r, info, { Size = UDim2.fromScale(1.35, 1.3) })
	tween(stroke, info, { Transparency = 1 }).Completed:Once(function()
		r:Destroy()
	end)
end

-- Little four-point twinkles that pop out around a card and fade.
local function twinkles(board: Instance, center: Vector2, reach: number)
	for i = 1, 5 do
		local angle = (i / 5) * math.pi * 2 + math.random() * 0.6
		local size = math.random(8, 13)
		local star = frame(board, {
			Name = "Twinkle",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromOffset(center.X, center.Y),
			Size = UDim2.fromOffset(size, size),
			ZIndex = 40,
		})
		for _, rot in { 0, 90 } do
			local bar = frame(star, {
				BackgroundTransparency = 0,
				BackgroundColor3 = if i % 2 == 0
					then Color3.fromRGB(255, 236, 150)
					else Color3.new(1, 1, 1),
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromScale(0.5, 0.5),
				Size = UDim2.fromScale(0.3, 1),
				Rotation = rot,
			})
			corner(bar, UDim.new(1, 0))
		end
		local r = reach * (0.7 + math.random() * 0.4)
		local info = TweenInfo.new(0.55, Enum.EasingStyle.Quart, Enum.EasingDirection.Out)
		tween(star, info, {
			Position = UDim2.fromOffset(
				center.X + math.cos(angle) * r,
				center.Y + math.sin(angle) * r
			),
			Rotation = math.random(-90, 90),
		})
		task.delay(0.3, function()
			if star.Parent then
				tween(star, TweenInfo.new(0.25), { Size = UDim2.fromOffset(0, 0) }).Completed:Once(
					function()
						star:Destroy()
					end
				)
			end
		end)
	end
end

local function hop(card: Card)
	Effects.wave({ { gui = card.hopper, distance = 0 } }, 0, 0.16)
end

local function stopCard(card: Card)
	if card.bobStop then
		card.bobStop()
		card.bobStop = nil
	end
end

---------------------------------------------------------------------------------------------
-- How to play (3 cards with tiny animated demos)

local MemoryScreen = {}

-- A row of mini cards centered in `parent`, laid out by scale. Returns the cards and the stage.
local function demoCards(app: any, parent: Frame, faces: { string }, cols: number): { Card }
	local rows = math.ceil(#faces / cols)
	local gap = 0.12 -- in card widths
	local stageW = cols + (cols - 1) * gap
	local stageH = rows / CARD_ASPECT + (rows - 1) * gap
	local stage = frame(parent, {
		Name = "Stage",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.92, 0.92),
	})
	local aspect = Instance.new("UIAspectRatioConstraint")
	aspect.AspectRatio = stageW / stageH
	aspect.Parent = stage
	local cards: { Card } = {}
	for i, face in faces do
		local card = makeCard(app, face, i, stage)
		local c = (i - 1) % cols
		local r = (i - 1) // cols
		card.holder.Size = UDim2.fromScale(1 / stageW, (1 / CARD_ASPECT) / stageH)
		card.holder.Position = UDim2.fromScale(
			c * (1 + gap) / stageW,
			r * (1 / CARD_ASPECT + gap) / stageH
		)
		card.button.Visible = false
		cards[i] = card
	end
	return cards
end

-- A fingertip dot that taps a card.
local function tapDot(card: Card)
	local dot = frame(card.holder, {
		Name = "TapDot",
		BackgroundTransparency = 0.25,
		BackgroundColor3 = Color3.new(1, 1, 1),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.62, 0.68),
		Size = UDim2.fromScale(0.42, 0.42 * CARD_ASPECT),
		ZIndex = 20,
	})
	corner(dot, UDim.new(1, 0))
	local stroke = Instance.new("UIStroke")
	stroke.Color = Color3.fromRGB(178, 132, 158)
	stroke.Thickness = 2
	stroke.Parent = dot
	local s = Effects.scaleOf(dot)
	s.Scale = 1.5
	tween(s, TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Scale = 1 })
	task.delay(0.3, function()
		if dot.Parent then
			tween(dot, TweenInfo.new(0.2), { BackgroundTransparency = 1 })
			tween(stroke, TweenInfo.new(0.2), { Transparency = 1 }).Completed:Once(function()
				dot:Destroy()
			end)
		end
	end)
end

-- Runs `body(alive)` again and again while `parent` is on screen; `alive(t)` waits t seconds
-- and says whether to keep going.
local function demoLoop(parent: Frame, body: ((number) -> boolean) -> boolean)
	task.spawn(function()
		local function alive(t: number): boolean
			task.wait(t)
			return parent.Parent ~= nil
		end
		while parent.Parent ~= nil do
			if not body(alive) then
				return
			end
		end
	end)
end

-- Three sticker ids for the demos (her enabled characters when possible).
local function demoFaces(app: any): { string }
	local ok, ids = pcall(function()
		return app.characters:enabledIds()
	end)
	local list: { string } = if ok and type(ids) == "table" and #ids > 0 then ids else {}
	local out: { string } = {}
	for _, id in { "chiikawa", "hachiware", "usagi" } do
		if table.find(list, id) then
			table.insert(out, id)
		end
	end
	for _, id in list do
		if #out >= 3 then
			break
		end
		if not table.find(out, id) then
			table.insert(out, id)
		end
	end
	while #out < 3 do
		table.insert(out, Characters.list[#out + 1].id)
	end
	return out
end

function MemoryScreen.howToCards(app: any): { any }
	local f = demoFaces(app)
	return {
		{
			title = "Flip two",
			body = "Tap a card to flip it over, then tap another one. Two flips make one move.",
			demo = function(parent: Frame)
				local cards = demoCards(app, parent, { f[1], f[2] }, 2)
				demoLoop(parent, function(alive)
					if not alive(0.5) then
						return false
					end
					tapDot(cards[1])
					flipCard(cards[1], true)
					if not alive(0.7) then
						return false
					end
					tapDot(cards[2])
					flipCard(cards[2], true)
					if not alive(1.2) then
						return false
					end
					flipCard(cards[1], false)
					flipCard(cards[2], false)
					return alive(0.6)
				end)
			end,
		},
		{
			title = "Find the twins",
			body = "A match stays face up. If they're different they flip back, "
				.. "so remember where they were!",
			demo = function(parent: Frame)
				local cards = demoCards(app, parent, { f[1], f[2], f[2], f[1] }, 2)
				demoLoop(parent, function(alive)
					for _, c in cards do
						stopCard(c)
						c.matched = false
						c.front.BackgroundColor3 = app.theme.colors.surface
						c.frontStroke.Color = app.theme.colors.backgroundAccent
						c.badge.Visible = false
						setFace(c, false)
					end
					if not alive(0.5) then
						return false
					end
					-- Different: a little shake, then they turn back.
					tapDot(cards[1])
					flipCard(cards[1], true)
					if not alive(0.5) then
						return false
					end
					tapDot(cards[2])
					flipCard(cards[2], true)
					if not alive(0.35) then
						return false
					end
					Effects.shake(cards[1].hopper, 0.5)
					Effects.shake(cards[2].hopper, 0.5)
					if not alive(0.7) then
						return false
					end
					flipCard(cards[1], false)
					flipCard(cards[2], false)
					if not alive(0.6) then
						return false
					end
					-- Twins: they hop and stay.
					tapDot(cards[1])
					flipCard(cards[1], true)
					if not alive(0.5) then
						return false
					end
					tapDot(cards[4])
					flipCard(cards[4], true)
					if not alive(0.3) then
						return false
					end
					for _, i in { 1, 4 } do
						hop(cards[i])
						flash(cards[i], Color3.new(1, 1, 1))
						ring(cards[i], app.theme.colors.primary)
						setMatched(app, cards[i], true)
					end
					return alive(1.8)
				end)
			end,
		},
		{
			title = "Quick and clever",
			body = "Match every pair to finish. Fewer moves and a faster time are your best "
				.. "scores, and you can compare today's board with each other.",
			demo = function(parent: Frame)
				local faces = { f[1], f[2], f[3], f[3], f[1], f[2] }
				local cards = demoCards(app, parent, faces, 3)
				demoLoop(parent, function(alive)
					for _, c in cards do
						stopCard(c)
						c.matched = false
						c.front.BackgroundColor3 = app.theme.colors.surface
						c.frontStroke.Color = app.theme.colors.backgroundAccent
						c.badge.Visible = false
						setFace(c, false)
					end
					if not alive(0.4) then
						return false
					end
					for i, c in cards do
						task.delay((i - 1) * 0.08, function()
							if c.holder.Parent then
								flipCard(c, true)
							end
						end)
					end
					if not alive(0.7) then
						return false
					end
					local items: { Effects.WaveItem } = {}
					for i, c in cards do
						setMatched(app, c, true)
						local col = (i - 1) % 3
						local row = (i - 1) // 3
						table.insert(items, { gui = c.hopper :: GuiObject, distance = col + row })
					end
					Effects.wave(items, 0.08, 0.2)
					return alive(2.2)
				end)
			end,
		},
	}
end

---------------------------------------------------------------------------------------------
-- Screen

type Mode = string -- "daily" | "unlimited" | "practice"

function MemoryScreen.new(app: any)
	local theme = app.theme
	local colors = theme.colors
	local ui = app.ui
	local create = ui.create

	local state = {
		shown = false,
		token = 0, -- bumped on every new board / hide; delayed callbacks check it
		rules = nil :: RulesState?,
		cards = {} :: { Card },
		mode = "unlimited" :: Mode,
		seed = 0,
		difficulty = "medium",
		daily = nil :: string?,
		started = false, -- timer starts on the first flip
		busy = false, -- deal-in, hint peek or win: taps are ignored
		mismatchThread = nil :: thread?,
		coachStage = 0,
		layoutCols = 0,
	}

	local screen: any = {}
	local startUnlimited: () -> ()
	local clearParked: () -> () -- Review fix: set below, used by the win
	local startPractice: () -> ()
	local updateBottom: () -> ()

	local function goLobby()
		app.router:show("GameLobby", { game = GAME_ID })
	end

	local function gameSave(): any
		local ok, save = pcall(function()
			return app.data:gameSave(GAME_ID)
		end)
		return if ok and type(save) == "table" then save else {}
	end

	local function save()
		local rules = state.rules
		if not rules or state.mode == "practice" or rules.won or not app.data.saveGameCurrent then
			return
		end
		if rules.moves == 0 and rules.hints == 0 and not state.started then
			return -- nothing to keep yet
		end
		local saved = MemoryRules.serialize(rules)
		local current = MemorySave.sanitizeCurrent({
			seed = state.seed,
			pairs = MemoryRules.pairCount(rules),
			faces = rules.faces,
			matched = saved.matched,
			moves = saved.moves,
			hints = saved.hints,
			elapsed = math.floor(screen.shell:getElapsed()),
			mode = state.mode,
			difficulty = state.difficulty,
			daily = state.daily,
		})
		if current then
			pcall(function()
				app.data:saveGameCurrent(GAME_ID, current)
			end)
		end
	end

	local function showHelp()
		HowToPlay.show(app, {
			title = "How to play Memory match",
			cards = MemoryScreen.howToCards(app),
		})
	end

	local onHint: () -> ()

	local shell = GameShell.new(app, {
		id = GAME_ID,
		title = "Memory match",
		showTimer = true,
		onBack = function()
			save()
			goLobby()
		end,
		onHelp = showHelp,
		onHint = function()
			onHint()
		end,
	})
	screen.shell = shell
	screen.frame = shell.frame

	-------------------------------------------------------------------------------------------
	-- Bottom bar: pairs found, moves, and New board (unlimited) / Skip practice. Kept down
	-- here (not above the board) so small phones have more room for the cards.

	local bottomRow: Frame = create("Frame", {
		Name = "MemoryBar",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Parent = shell.bottom,
	})
	ui.list(bottomRow, 8, true)

	local function pill(order: number, width: number): (Frame, TextLabel)
		local p: Frame = create("Frame", {
			BackgroundColor3 = colors.surface,
			Size = UDim2.fromOffset(width, 44),
			LayoutOrder = order,
			Parent = bottomRow,
		})
		ui.corner(p, UDim.new(1, 0))
		ui.stroke(p, colors.backgroundAccent, 2)
		local label: TextLabel = create("TextLabel", {
			BackgroundTransparency = 1,
			Text = "",
			FontFace = theme.fonts.heading,
			TextSize = 19,
			TextColor3 = colors.text,
			Size = UDim2.new(1, -12, 1, 0),
			Position = UDim2.fromOffset(12, 0),
			Parent = p,
		})
		return p, label
	end

	local pairsPill, pairsLabel = pill(1, 96)
	pairsLabel.Size = UDim2.new(1, -40, 1, 0)
	pairsLabel.Position = UDim2.fromOffset(34, 0)
	pairsLabel.TextXAlignment = Enum.TextXAlignment.Left
	local pairsHeartBox = frame(pairsPill, {
		Name = "HeartBox",
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 10, 0.5, 0),
		Size = UDim2.fromOffset(20, 25), -- CARD_ASPECT box so frameHeart is square
	})
	local pairsHeart = frameHeart(pairsHeartBox, colors.heart, 0.5, 0.5, 1)
	Effects.scaleOf(pairsHeart)
	local _, movesLabel = pill(2, 104)

	local function updateStatus(bump: boolean?)
		local rules = state.rules
		if not rules then
			pairsLabel.Text = ""
			movesLabel.Text = ""
			return
		end
		pairsLabel.Text = `{MemoryRules.pairsFound(rules)} / {MemoryRules.pairCount(rules)}`
		movesLabel.Text = plural(rules.moves, "move")
		if bump then
			Effects.pop(pairsHeart, 0.6)
		end
	end

	-------------------------------------------------------------------------------------------
	-- Board

	local board: Frame = create("Frame", {
		Name = "Board",
		BackgroundTransparency = 1,
		ClipsDescendants = false,
		-- Review fix: without a Size the Frame keeps Roblox's default 100x100 px, and layout()
		-- (which reads board.AbsoluteSize) would squeeze every card into that corner.
		Size = UDim2.fromScale(1, 1),
		Parent = shell.content,
	})
	local grid = frame(board, { Name = "Grid" })

	local function layout()
		local count = #state.cards
		if count == 0 then
			return
		end
		local size = board.AbsoluteSize
		local gap = if app.isPhone then 8 else 12
		local maxW = if app.isPhone then 130 else 150
		-- Leave room for the hop and the win wave above the top row.
		local l = MemoryDeal.layout(count, size.X - 8, size.Y - 16, gap, CARD_ASPECT, maxW)
		local cardW = math.floor(l.cardW)
		local cardH = math.floor(cardW / CARD_ASPECT)
		local gridW = l.cols * cardW + (l.cols - 1) * gap
		local gridH = l.rows * cardH + (l.rows - 1) * gap
		local x0 = math.floor((size.X - gridW) / 2)
		local y0 = math.floor((size.Y - gridH) / 2)
		state.layoutCols = l.cols
		for i, card in state.cards do
			local c = (i - 1) % l.cols
			local r = (i - 1) // l.cols
			-- A ragged last row is centered.
			local inRow = if r == l.rows - 1 then count - r * l.cols else l.cols
			local rowShift = (l.cols - inRow) * (cardW + gap) / 2
			card.holder.Size = UDim2.fromOffset(cardW, cardH)
			card.holder.Position =
				UDim2.fromOffset(x0 + rowShift + c * (cardW + gap), y0 + r * (cardH + gap))
		end
	end
	board:GetPropertyChangedSignal("AbsoluteSize"):Connect(layout)

	local function cardCenter(card: Card): Vector2
		local p = card.holder.AbsolutePosition - board.AbsolutePosition
		return p + card.holder.AbsoluteSize / 2
	end

	local function clearBoard()
		state.token += 1
		if state.mismatchThread then
			pcall(task.cancel, state.mismatchThread)
			state.mismatchThread = nil
		end
		for _, card in state.cards do
			stopCard(card)
			card.holder:Destroy()
		end
		state.cards = {}
		state.rules = nil
		state.busy = false
	end

	-------------------------------------------------------------------------------------------
	-- Practice coach

	local function coach(stage: number, text: string?)
		if state.mode ~= "practice" or state.coachStage >= stage then
			return
		end
		state.coachStage = stage
		shell:showCoach(text)
	end

	-------------------------------------------------------------------------------------------
	-- Winning

	local function partnerLine(day: string, time: number, moves: number): string?
		local ok, partner = pcall(function()
			return app.data:getPartner()
		end)
		if not ok or type(partner) ~= "table" then
			return nil
		end
		local name = if type(partner.name) == "string" then partner.name else "Your person"
		local summary = partner.summary
		local games = if type(summary) == "table" then summary.games else nil
		local theirGame = if type(games) == "table" then games[GAME_ID] else nil
		local daily = if type(theirGame) == "table" then theirGame.daily else nil
		local theirs = if type(daily) == "table" then daily[day] else nil
		if type(theirs) ~= "table" or type(theirs.time) ~= "number" then
			return `{name} hasn't played today's yet ♥`
		end
		local theirMoves = if type(theirs.score) == "number" then theirs.score else nil
		local line = `{name}: {formatTime(theirs.time)}`
		if theirMoves then
			line ..= ` · {plural(theirMoves, "move")}`
		end
		local note
		if theirMoves and theirMoves ~= moves then
			note = if moves < theirMoves then "fewer moves for you!" else `{name} used fewer moves!`
		elseif theirs.time ~= time then
			note = if time < theirs.time then "you were faster!" else `{name} was faster!`
		else
			note = "a perfect tie!"
		end
		return `{line}\n{note}`
	end

	local function onWin(lastFace: string)
		local rules = state.rules
		if not rules then
			return
		end
		local token = state.token
		state.busy = true
		shell:setTimerRunning(false)
		shell:setHintEnabled(false)
		local time = math.floor(shell:getElapsed())
		local moves = rules.moves
		local mode = state.mode
		local day = state.daily

		-- Celebrate: every card hops in a wave from the top-left, with hearts from the middle.
		local items: { Effects.WaveItem } = {}
		local cols = math.max(1, state.layoutCols)
		for i, card in state.cards do
			table.insert(items, {
				gui = card.hopper :: GuiObject,
				distance = (i - 1) % cols + (i - 1) // cols,
			})
			task.delay(((i - 1) % cols + (i - 1) // cols) * 0.06, function()
				if state.token == token then
					flash(card, Color3.new(1, 1, 1), 0.35)
				end
			end)
		end
		local duration = Effects.wave(items, 0.06, 0.22)
		task.delay(0.25, function()
			if state.token == token then
				Effects.heartBurst(board, UDim2.fromScale(0.5, 0.5), 18, 200)
			end
		end)
		app.audio:play("solved")
		app.haptics:celebrate()

		if mode == "practice" then
			coach(99, nil)
			task.delay(duration, function()
				if state.token ~= token or not state.shown then
					return
				end
				shell:showWin({
					title = "You've got it!",
					lines = { "That's all there is to it.", "Now try a real board ♥" },
					image = app.characters:imageFor(lastFace),
					primary = {
						text = "Done",
						onClick = function()
							shell:hideOverlay()
							goLobby()
						end,
					},
					secondary = {
						text = "Practice again",
						onClick = function()
							shell:hideOverlay()
							startPractice()
						end,
					},
				})
			end)
			return
		end

		-- Clear the saved board first so a pending debounced save can't bring it back.
		pcall(function()
			app.data:saveGameCurrent(GAME_ID, false)
		end)
		-- Best time before this game (recordGameResult's answer is about moves only).
		local before = gameSave().stats
		local oldBestTime = if type(before) == "table" and type(before.bestTime) == "number"
			then before.bestTime
			else nil
		local timeBest = oldBestTime ~= nil and time < oldBestTime
		local ok, best = pcall(function()
			return app.data:recordGameResult(GAME_ID, {
				daily = day,
				time = time,
				won = true,
				score = moves,
			})
		end)
		local isBest = ok and best == true
		if day then
			clearParked() -- Review fix: today's daily is recorded; nothing left to restore
		end

		-- Ask how the other player did while the cards dance.
		local partnerText: string? = nil
		local partnerDone = day == nil
		if day then
			task.spawn(function()
				partnerText = partnerLine(day, time, moves)
				partnerDone = true
			end)
		end

		task.spawn(function()
			task.wait(duration)
			local waited = 0
			while not partnerDone and waited < 3 do
				waited += task.wait(0.1)
			end
			if state.token ~= token or not state.shown then
				return
			end
			local lines = {
				`Time {formatTime(time)}`,
				`{capitalize(plural(moves, "move"))}{if rules.hints > 0
					then ` (incl. {plural(rules.hints, "hint")})`
					else ""}`,
			}
			local stats = gameSave().stats
			if isBest and timeBest then
				table.insert(lines, "New best moves and time! ♥")
			elseif isBest then
				table.insert(lines, "New best: fewest moves! ♥")
			elseif timeBest then
				table.insert(lines, "New best time! ♥")
			elseif type(stats) == "table" then
				local parts = {}
				if type(stats.bestTime) == "number" then
					table.insert(parts, formatTime(stats.bestTime))
				end
				if type(stats.bestScore) == "number" then
					table.insert(parts, plural(stats.bestScore, "move"))
				end
				if #parts > 0 then
					table.insert(lines, "Best " .. table.concat(parts, " · "))
				end
			end
			local title = WIN_TITLES[math.random(1, #WIN_TITLES)]
			if mode == "daily" then
				shell:showWin({
					title = title,
					lines = lines,
					partnerLine = partnerText,
					image = app.characters:imageFor(lastFace),
					primary = {
						text = "Done",
						onClick = function()
							shell:hideOverlay()
							goLobby()
						end,
					},
					secondary = {
						text = "Play unlimited",
						onClick = function()
							shell:hideOverlay()
							startUnlimited()
						end,
					},
				})
			else
				shell:showWin({
					title = title,
					lines = lines,
					image = app.characters:imageFor(lastFace),
					primary = {
						text = "Play again",
						onClick = function()
							shell:hideOverlay()
							startUnlimited()
						end,
					},
					secondary = {
						text = "Done",
						onClick = function()
							shell:hideOverlay()
							goLobby()
						end,
					},
				})
			end
		end)
	end

	-------------------------------------------------------------------------------------------
	-- Playing

	local function startTimer()
		if not state.started then
			state.started = true
			shell:setTimerRunning(true)
		end
	end

	local function hidePair(pair: { number }?)
		if not pair then
			return
		end
		for _, i in pair do
			local card = state.cards[i]
			if card and not card.matched then
				flipCard(card, false)
			end
		end
	end

	local function onMatch(result: Result)
		local pair = result.pair :: { number }
		local token = state.token
		task.delay(FLIP_HALF * 2, function()
			if state.token ~= token then
				return
			end
			for _, i in pair do
				local card = state.cards[i]
				if card then
					hop(card)
					flash(card, Color3.new(1, 1, 1))
					ring(card, colors.primary)
					setMatched(app, card, true)
					twinkles(board, cardCenter(card), card.holder.AbsoluteSize.X * 0.75)
				end
			end
			Effects.heartBurst(
				board,
				UDim2.fromOffset(
					(cardCenter(state.cards[pair[1]]).X + cardCenter(state.cards[pair[2]]).X) / 2,
					(cardCenter(state.cards[pair[1]]).Y + cardCenter(state.cards[pair[2]]).Y) / 2
				),
				6,
				60
			)
			updateStatus(true)
		end)
		app.audio:play("regionFilled")
		app.haptics:thud()
	end

	local function onMismatch(result: Result)
		local pair = result.pair :: { number }
		local token = state.token
		app.audio:play("mark")
		task.delay(FLIP_HALF * 2, function()
			if state.token ~= token then
				return
			end
			for _, i in pair do
				local card = state.cards[i]
				if card and card.up then
					Effects.shake(card.hopper, 0.6)
				end
			end
		end)
		local thread: thread
		thread = task.delay(MISMATCH_LOOK, function()
			if state.token ~= token or state.mismatchThread ~= thread then
				return
			end
			state.mismatchThread = nil
			local rules = state.rules
			if rules then
				hidePair(MemoryRules.resolve(rules))
			end
		end)
		state.mismatchThread = thread
	end

	local function onTap(index: number)
		local rules = state.rules
		if not rules or state.busy or rules.won then
			return
		end
		local result = MemoryRules.flip(rules, index)
		local card = state.cards[index]
		if result.kind == "invalid" then
			if card and (result.reason == "matched" or result.reason == "faceUp") then
				Effects.squish(card.bob, 0.94)
			end
			return
		end
		startTimer()
		if result.hidden then
			-- A tap during the mismatch look turns the old pair back down right away.
			state.mismatchThread = nil
			hidePair(result.hidden)
		end
		flipCard(card, true)
		app.audio:play("place")
		app.haptics:tap()

		if result.kind == "flip" then
			coach(2, "Now tap another card. Can you find its twin?")
		elseif result.kind == "mismatch" then
			coach(3, "Not twins! They'll flip back, so try to remember where they were.")
			onMismatch(result)
		elseif result.kind == "match" then
			coach(4, "A pair! Matched cards stay face up. Find the rest!")
			onMatch(result)
		elseif result.kind == "win" then
			onMatch(result)
			local token = state.token
			task.delay(FLIP_HALF * 2 + 0.35, function()
				if state.token == token then
					onWin(card.face)
				end
			end)
		end
		updateStatus()
		if result.kind ~= "flip" then
			save()
		end
	end

	-- Hint: briefly peek one unmatched pair (costs MemoryRules.HINT_COST moves).
	onHint = function()
		local rules = state.rules
		if not rules or state.busy or rules.won then
			return
		end
		if MemoryRules.hasPending(rules) then
			state.mismatchThread = nil
			hidePair(MemoryRules.resolve(rules))
		end
		local pair = MemoryRules.hint(rules)
		if not pair then
			return
		end
		startTimer()
		state.busy = true
		local token = state.token
		app.audio:play("clear")
		app.haptics:tap()
		updateStatus()
		save()
		task.delay(FLIP_HALF * 2.5, function()
			if state.token ~= token then
				return
			end
			for _, i in pair do
				local card = state.cards[i]
				flipCard(card, true)
				task.delay(FLIP_HALF * 2, function()
					if state.token == token then
						flash(card, PEEK_GLOW, 0.35)
						ring(card, PEEK_GLOW)
					end
				end)
			end
			task.delay(PEEK_SECONDS, function()
				if state.token ~= token then
					return
				end
				local r = state.rules
				for _, i in pair do
					-- A card that is up for real (the one she already turned) stays up.
					if r and not MemoryRules.isFaceUp(r, i) then
						flipCard(state.cards[i], false)
					end
				end
				state.busy = false
			end)
		end)
	end

	-------------------------------------------------------------------------------------------
	-- Starting boards

	-- Builds the cards for `rules` and deals them in with a little stagger.
	local function attach(rules: RulesState)
		clearBoard()
		state.rules = rules
		state.started = false
		state.coachStage = 0
		local token = state.token
		for i, face in rules.faces do
			local card = makeCard(app, face, i, grid)
			card.button.Activated:Connect(function()
				onTap(i)
			end)
			if rules.matched[i] then
				setFace(card, true)
				setMatched(app, card, false)
			end
			state.cards[i] = card
		end
		layout()
		updateStatus()
		shell:setHintEnabled(true)

		-- Deal-in: each card drops in and pops up, one after another.
		state.busy = true
		local cols = math.max(1, state.layoutCols)
		local last = 0
		for i, card in state.cards do
			local s = Effects.scaleOf(card.bob)
			s.Scale = 0
			card.bob.Rotation = math.random(-10, 10)
			card.hopper.Position = UDim2.fromOffset(0, -18)
			local delay = ((i - 1) % cols + (i - 1) // cols) * DEAL_STAGGER + (i - 1) * 0.006
			last = math.max(last, delay)
			task.delay(delay, function()
				if state.token ~= token then
					return
				end
				Effects.pop(card.bob)
				tween(card.bob, theme.tween.pop, { Rotation = 0 })
				tween(card.hopper, theme.tween.pop, { Position = UDim2.fromOffset(0, 0) })
			end)
		end
		task.delay(last + 0.35, function()
			if state.token == token then
				state.busy = false
				for _, card in state.cards do
					card.bob.Rotation = 0
					card.hopper.Position = UDim2.fromOffset(0, 0)
				end
			end
		end)
		app.audio:play("clear")
	end

	local function titleFor(mode: Mode, difficulty: string): string
		if mode == "daily" then
			return "Daily Memory"
		elseif mode == "practice" then
			return "Practice"
		end
		return `Memory · {capitalize(difficulty)}`
	end

	local function begin(
		mode: Mode,
		seed: number,
		difficulty: string,
		day: string?,
		rules: RulesState,
		elapsed: number
	)
		shell:hideOverlay()
		shell:showCoach(nil)
		state.mode = mode
		state.seed = seed
		state.difficulty = difficulty
		state.daily = day
		shell:setTitle(titleFor(mode, difficulty))
		shell:setTimerRunning(false)
		shell:setElapsed(elapsed)
		attach(rules)
		updateBottom()
	end

	local function allIds(): { string }
		local ids: { string } = {}
		for _, c in Characters.list do
			table.insert(ids, c.id)
		end
		return ids
	end


	local function resume(saved: MemorySave.Current)
		-- Review fix: a daily left from an earlier day comes back as an unlimited board, so it
		-- never records as a late daily.
		local current = MemorySave.forResume(saved, Schema.dayKey(os.time()))
		local rules = MemoryRules.restore(current.faces, current)
		begin(current.mode, current.seed, current.difficulty, current.daily, rules, current.elapsed)
	end

	local function savedCurrent(): MemorySave.Current?
		return MemorySave.sanitizeCurrent(gameSave().current)
	end

	-- Review fix: today's unrecorded daily is parked in `extra` before an unlimited board can
	-- replace `current` (her first move would overwrite it), and restored by startDaily.
	local function parkDaily()
		local g = gameSave()
		local today = Schema.dayKey(os.time())
		if type(g.daily) == "table" and g.daily[today] ~= nil then
			return
		end
		local extra = MemorySave.park(g.extra, g.current, today)
		if extra then
			pcall(function()
				app.data:saveGameExtra(GAME_ID, extra)
			end)
		end
	end

	-- Review fix: drops the parked daily (restored, recorded, superseded or from a past day).
	clearParked = function()
		local extra = MemorySave.unpark(gameSave().extra)
		if extra then
			pcall(function()
				app.data:saveGameExtra(GAME_ID, extra)
			end)
		end
	end

	local function startDaily()
		local day = Schema.dayKey(os.time())
		local current = savedCurrent()
		-- Review fix: bring back today's daily if it was parked while she played unlimited.
		local parked = MemorySave.parkedFor(gameSave().extra, day)
		if parked and not (current and current.mode == "daily" and current.daily == day) then
			pcall(function()
				app.data:saveGameCurrent(GAME_ID, parked)
			end)
			current = parked
		end
		clearParked()
		if current and current.mode == "daily" and current.daily == day then
			resume(current)
			return
		end
		local seed = Schema.gameDaySeed(GAME_ID, day)
		local faces = MemoryDeal.daily(seed, allIds())
		begin("daily", seed, MemoryDeal.DAILY_DIFFICULTY, day, MemoryRules.new(faces), 0)
	end

	startUnlimited = function()
		parkDaily() -- Review fix: keep today's daily safe
		local settings = app.data.data.settings
		local difficulty: string = settings and settings.difficulty or "medium"
		local stats = gameSave().stats
		if type(stats) == "table" and type(stats.played) == "number" and stats.played < 3 then
			difficulty = "easy" -- her first boards are small
		end
		if not MemoryDeal.SIZES[difficulty] then
			difficulty = "medium"
		end
		local seed = Random.new():NextInteger(1, 2147483646)
		local enabled = app.characters:enabledIds()
		local faces = MemoryDeal.unlimited(seed, difficulty, enabled, allIds())
		begin("unlimited", seed, difficulty, nil, MemoryRules.new(faces), 0)
	end

	startPractice = function()
		local faces = MemoryDeal.build({
			mode = "practice",
			seed = PRACTICE_SEED,
			enabled = app.characters:enabledIds(),
			all = allIds(),
		})
		begin("practice", PRACTICE_SEED, "easy", nil, MemoryRules.new(faces), 0)
		shell:setHintEnabled(false)
		coach(1, "Tap any card to flip it over.")
	end

	-------------------------------------------------------------------------------------------
	-- Bottom bar buttons

	local newBoard = ui.button({
		text = "New board",
		style = "secondary",
		width = UDim.new(0, 124),
		height = 44,
		textSize = 18,
		layoutOrder = 3,
		parent = bottomRow,
		onClick = function()
			local rules = state.rules
			if not rules or rules.won then
				return
			end
			if rules.moves == 0 then
				startUnlimited()
				return
			end
			shell:showMessage({
				title = "Start a new board?",
				body = "This board's pairs and moves will be lost.",
				primary = {
					text = "New board",
					onClick = function()
						shell:hideOverlay()
						pcall(function()
							app.data:saveGameCurrent(GAME_ID, false)
						end)
						startUnlimited()
					end,
				},
				secondary = {
					text = "Keep playing",
					onClick = function()
						shell:hideOverlay()
					end,
				},
			})
		end,
	})

	local skip = ui.button({
		text = "Skip",
		style = "secondary",
		width = UDim.new(0, 96),
		height = 44,
		textSize = 18,
		layoutOrder = 3,
		parent = bottomRow,
		onClick = function()
			shell:showCoach(nil)
			goLobby()
		end,
	})

	updateBottom = function()
		newBoard.Visible = state.mode == "unlimited"
		skip.Visible = state.mode == "practice"
	end

	-------------------------------------------------------------------------------------------
	-- Screen contract

	function screen.onShow(_self: any, params: any?)
		state.shown = true
		shell:onShow()
		local p = if type(params) == "table" then params else {}
		if p.practice then
			startPractice()
		elseif p.daily then
			startDaily()
		elseif p.resume then
			local current = savedCurrent()
			if current then
				resume(current)
			else
				startUnlimited()
			end
		else
			startUnlimited()
		end
	end

	function screen.onHide(_self: any)
		save()
		state.shown = false
		shell:onHide()
		shell:showCoach(nil)
		shell:hideOverlay()
		clearBoard()
	end

	return screen
end

return MemoryScreen
