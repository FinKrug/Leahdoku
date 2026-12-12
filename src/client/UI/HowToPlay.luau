--!strict
-- How-to-play cards for any game, shown over whatever screen is up (see docs/GAMES.md).
--
-- local handle = HowToPlay.show(app, {
-- 	title = "How to play Zip",
-- 	cards = { { title = "One line", body = "...", demo = function(frame: Frame) end? }, ... },
-- 	onDone = function() end?,  -- after the last card's "Got it!" (or Skip / close)
-- })
-- handle.close()  -- closes it early (onDone still runs once)
--
-- `demo(frame)` draws a tiny animated example in an empty 1:1-ish Frame (about 200 x 150 px). It
-- runs in its own thread each time its card is shown, and the frame is destroyed when the card
-- changes, so loop with `while frame.Parent do ... task.wait() end`. Errors are caught.
-- Only one HowToPlay is open at a time; opening another closes the first.

local TweenService = game:GetService("TweenService")

local HowToPlay = {}

export type Card = { title: string, body: string, demo: ((Frame) -> ())? }
export type Options = { title: string, cards: { Card }, onDone: (() -> ())? }
export type Handle = { close: () -> () }

local DEMO_HEIGHT = 150
local openHandle: Handle? = nil

function HowToPlay.show(app: any, opts: Options): Handle
	if openHandle then
		openHandle.close()
	end
	local ui = app.ui
	local theme = app.theme
	local colors = theme.colors
	local create = ui.create

	local cards: { Card } = {}
	for _, c in (if type(opts.cards) == "table" then opts.cards else {}) :: { any } do
		if type(c) == "table" and type(c.title) == "string" and type(c.body) == "string" then
			table.insert(cards, c :: Card)
		end
	end
	if #cards == 0 then
		cards = { { title = "Have fun!", body = "Tap around and see what happens ♥" } }
	end

	-- Dim layer: twice the screen's size and centered, so it also covers the top bar strip.
	local overlay: TextButton = create("TextButton", {
		Name = "HowToPlay",
		AutoButtonColor = false,
		Text = "",
		BackgroundColor3 = Color3.fromRGB(74, 40, 62),
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(2, 2),
		ZIndex = 60,
		Parent = app.root,
	})
	TweenService:Create(overlay, theme.tween.normal, { BackgroundTransparency = 0.5 }):Play()

	local card: Frame = ui.card(overlay)
	card.AnchorPoint = Vector2.new(0.5, 0.5)
	card.Position = UDim2.fromScale(0.5, 0.5)
	card.Size = UDim2.new(0.44, 0, 0, 0) -- 88% of the screen (the overlay is 2x)
	create("UISizeConstraint", { MaxSize = Vector2.new(400, math.huge), Parent = card })
	local cardScale: UIScale = create("UIScale", { Parent = card })

	ui.label({
		text = opts.title or "How to play",
		font = theme.fonts.title,
		size = 30,
		color = colors.primary,
		wrap = true,
		parent = card,
		layoutOrder = 1,
	})

	local stepLabel = ui.label({
		text = "",
		size = theme.textSize.small,
		color = colors.textMuted,
		parent = card,
		layoutOrder = 2,
	})

	local cardTitle = ui.label({
		text = "",
		font = theme.fonts.heading,
		size = 24,
		wrap = true,
		parent = card,
		layoutOrder = 3,
	})

	local demoHolder: Frame = create("Frame", {
		Name = "Demo",
		BackgroundColor3 = colors.surfaceMuted,
		Size = UDim2.new(1, 0, 0, DEMO_HEIGHT),
		ClipsDescendants = true,
		LayoutOrder = 4,
		Parent = card,
	})
	ui.corner(demoHolder, theme.radiusSmall)

	local cardBody = ui.label({
		text = "",
		wrap = true,
		parent = card,
		layoutOrder = 5,
	})

	local dotsRow: Frame = create("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 14),
		LayoutOrder = 6,
		Parent = card,
	})
	ui.list(dotsRow, 8, true)
	local dots: { Frame } = {}
	for i = 1, #cards do
		local dot: Frame = create("Frame", {
			BackgroundColor3 = colors.shadow,
			Size = UDim2.fromOffset(10, 10),
			LayoutOrder = i,
			Parent = dotsRow,
		})
		ui.corner(dot, UDim.new(1, 0))
		dots[i] = dot
	end
	dotsRow.Visible = #cards > 1

	local navRow: Frame = create("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 52),
		LayoutOrder = 7,
		Parent = card,
	})
	ui.list(navRow, 12, true)

	local index = 1
	local closed = false
	local demoFrame: Frame? = nil

	local function close()
		if closed then
			return
		end
		closed = true
		if openHandle and openHandle.close == close then
			openHandle = nil
		end
		if demoFrame then
			demoFrame:Destroy()
			demoFrame = nil
		end
		local fade = TweenService:Create(overlay, theme.tween.fast, { BackgroundTransparency = 1 })
		card.Visible = false
		fade:Play()
		fade.Completed:Once(function()
			overlay:Destroy()
		end)
		if opts.onDone then
			task.spawn(opts.onDone)
		end
	end

	local showCard: (number) -> ()

	local backButton = ui.button({
		text = "Skip",
		style = "ghost",
		width = UDim.new(0.35, -6),
		layoutOrder = 1,
		parent = navRow,
		onClick = function()
			if index > 1 then
				showCard(index - 1)
			else
				close()
			end
		end,
	})
	local nextButton = ui.button({
		text = "Next",
		width = UDim.new(0.65, -6),
		layoutOrder = 2,
		parent = navRow,
		onClick = function()
			if index < #cards then
				showCard(index + 1)
			else
				close()
			end
		end,
	})

	function showCard(i: number)
		index = math.clamp(i, 1, #cards)
		local c = cards[index]
		stepLabel.Text = if #cards > 1 then `{index} of {#cards}` else ""
		stepLabel.Visible = #cards > 1
		cardTitle.Text = c.title
		cardBody.Text = c.body
		for d, dot in dots do
			local on = d == index
			TweenService:Create(dot, theme.tween.normal, {
				Size = UDim2.fromOffset(if on then 26 else 10, 10),
				BackgroundColor3 = if on then colors.primary else colors.shadow,
			}):Play()
		end
		backButton.Text = if index == 1 then "Skip" else "Back"
		nextButton.Text = if index < #cards then "Next" else "Got it!"

		if demoFrame then
			demoFrame:Destroy()
			demoFrame = nil
		end
		local demo = c.demo
		demoHolder.Visible = type(demo) == "function"
		if type(demo) == "function" then
			local f: Frame = create("Frame", {
				Name = "DemoCanvas",
				BackgroundTransparency = 1,
				Size = UDim2.fromScale(1, 1),
				Parent = demoHolder,
			})
			demoFrame = f
			task.spawn(function()
				local ok, err = pcall(function(): any
					demo(f)
					return nil
				end)
				if not ok then
					warn("[HowToPlay] demo failed: " .. tostring(err))
				end
			end)
		end
		cardScale.Scale = 0.96
		TweenService:Create(cardScale, theme.tween.pop, { Scale = 1 }):Play()
	end

	showCard(1)
	cardScale.Scale = 0.6
	TweenService:Create(cardScale, theme.tween.pop, { Scale = 1 }):Play()

	local handle: Handle = { close = close }
	openHandle = handle
	return handle
end

-- True while a HowToPlay is open (GameShell pauses its timer then).
function HowToPlay.isOpen(): boolean
	return openHandle ~= nil
end

return HowToPlay
