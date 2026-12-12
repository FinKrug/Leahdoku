--!strict
-- First launch: a note from Finley, then three how-to-play cards with tiny example boards.
-- Settings reopens it with { fromSettings = true }: it starts at the rules and returns there.
-- { fromSettings = true, returnTo = "LeahdokuLobby" } does the same but returns to that screen.

local TweenService = game:GetService("TweenService")

local Shapes = require(script.Parent.Parent.UI.Shapes)

local Welcome = {}

-- The example board: 4×4, four color regions, one valid solution.
local LAYOUT = { "AABB", "ACBB", "CCDD", "CDDD" }
local REGION_INDEX = { A = 1, B = 2, C = 3, D = 4 }
local SOLUTION = { { 1, 2 }, { 2, 4 }, { 3, 1 }, { 4, 3 } }
local PAGE_COUNT = 4
local STAGE_IDS = { "chiikawa", "hachiware", "leah", "usagi", "finley" }
local BOARD_IDS = { "chiikawa", "hachiware", "usagi", "leah" }

type Cell = { frame: Frame, cross: Frame, piece: ImageLabel, scale: UIScale }
type MiniBoard = { frame: Frame, cells: { { Cell } } }

local function regionAt(r: number, c: number): number
	return REGION_INDEX[string.sub(LAYOUT[r], c, c)]
end

function Welcome.new(app: any)
	local ui = app.ui
	local theme = app.theme
	local colors = theme.colors
	local create = ui.create

	local frame: Frame = create("Frame", {
		Name = "Welcome",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
	})
	local _, column = ui.page(frame, 460)

	local card = ui.card(column, 1)
	local cardScale: UIScale = create("UIScale", { Parent = card })

	local bobTweens: { Tween } = {}
	local fromSettings = false
	local returnTo = "Settings"
	local pageIndex = 1
	local demoToken = 0

	local function pieceImages(ids: { string }): { string }
		local out = {}
		for i, id in ids do
			out[i] = app.characters:imageFor(id)
		end
		return out
	end

	local function newPage(order: number): Frame
		local page: Frame = create("Frame", {
			Name = "Page" .. order,
			BackgroundTransparency = 1,
			Size = UDim2.new(1, 0, 0, 0),
			AutomaticSize = Enum.AutomaticSize.Y,
			LayoutOrder = order,
			Visible = false,
			Parent = card,
		})
		ui.list(page, 12)
		return page
	end

	local function heading(text: string, parent: Instance, order: number)
		ui.label({
			text = text,
			font = theme.fonts.heading,
			size = theme.textSize.heading,
			wrap = true,
			parent = parent,
			layoutOrder = order,
		})
	end

	local function body(text: string, parent: Instance, order: number): TextLabel
		return ui.label({
			text = text,
			wrap = true,
			parent = parent,
			layoutOrder = order,
		})
	end

	local function miniBoard(parent: Instance, order: number, images: { string }): MiniBoard
		local board: Frame = create("Frame", {
			Name = "MiniBoard",
			BackgroundColor3 = colors.gridLine,
			Size = UDim2.fromOffset(184, 184),
			LayoutOrder = order,
			Parent = parent,
		})
		ui.corner(board, theme.radiusSmall)
		ui.stroke(board, colors.regionBorder, 2)
		ui.padding(board, 3)
		create("UIGridLayout", {
			CellSize = UDim2.new(0.25, -3, 0.25, -3),
			CellPadding = UDim2.fromOffset(3, 3),
			SortOrder = Enum.SortOrder.LayoutOrder,
			Parent = board,
		})
		local cells: { { Cell } } = {}
		for r = 1, 4 do
			cells[r] = {}
			for c = 1, 4 do
				local region = regionAt(r, c)
				local cellFrame: Frame = create("Frame", {
					BackgroundColor3 = theme.regions[region],
					LayoutOrder = (r - 1) * 4 + c,
					Parent = board,
				})
				ui.corner(cellFrame, UDim.new(0, 6))
				local cross = Shapes.cross(colors.cross) -- centered, fills the cell
				cross.Visible = false
				cross.Parent = cellFrame
				local piece: ImageLabel = create("ImageLabel", {
					BackgroundTransparency = 1,
					Image = images[region] or "",
					ScaleType = Enum.ScaleType.Fit,
					AnchorPoint = Vector2.new(0.5, 0.5),
					Position = UDim2.fromScale(0.5, 0.5),
					Size = UDim2.fromScale(0.86, 0.86),
					Visible = false,
					Parent = cellFrame,
				})
				local scale: UIScale = create("UIScale", { Parent = piece })
				cells[r][c] = { frame = cellFrame, cross = cross, piece = piece, scale = scale }
			end
		end
		return { frame = board, cells = cells }
	end

	local function setMark(cell: Cell, mark: string, animate: boolean?)
		cell.cross.Visible = mark == "x"
		cell.piece.Visible = mark == "p"
		if animate and mark == "p" then
			cell.scale.Scale = 0.4
			TweenService:Create(cell.scale, theme.tween.pop, { Scale = 1 }):Play()
		end
	end

	local function bob(inst: GuiObject, amplitude: number, seconds: number, delay: number)
		local base = inst.Position
		inst.Rotation = -6
		local info = TweenInfo.new(
			seconds,
			Enum.EasingStyle.Sine,
			Enum.EasingDirection.InOut,
			-1,
			true,
			delay
		)
		table.insert(
			bobTweens,
			TweenService:Create(inst, info, {
				Position = base - UDim2.fromOffset(0, amplitude),
				Rotation = 6,
			})
		)
	end

	-- Page 1: the note.
	local page1 = newPage(1)
	local stage: Frame = create("Frame", {
		Name = "Stickers",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 104),
		LayoutOrder = 1,
		Parent = page1,
	})
	local stageImages = pieceImages(STAGE_IDS)
	local stageSizes = { 60, 70, 84, 70, 60 }
	local stageY = { 0.58, 0.42, 0.5, 0.42, 0.58 }
	for i, image in stageImages do
		local sticker: ImageLabel = create("ImageLabel", {
			BackgroundTransparency = 1,
			Image = image,
			ScaleType = Enum.ScaleType.Fit,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.1 + (i - 1) * 0.2, stageY[i]),
			Size = UDim2.fromOffset(stageSizes[i], stageSizes[i]),
			Parent = stage,
		})
		bob(sticker, 8, 1.3 + i * 0.17, i * 0.21)
	end
	ui.label({
		text = app.config.welcomeTitle,
		font = theme.fonts.title,
		size = 36,
		color = colors.primary,
		wrap = true,
		parent = page1,
		layoutOrder = 2,
	})
	body(app.config.welcomeNote, page1, 3)

	-- Page 2: one per row, column and color.
	local page2 = newPage(2)
	heading("One of each", page2, 1)
	local board2 = miniBoard(page2, 2, pieceImages(BOARD_IDS))
	for _, rc in SOLUTION do
		setMark(board2.cells[rc[1]][rc[2]], "p")
	end
	body("Place exactly one piece in every row, every column and every color.", page2, 3)

	-- Page 3: no touching.
	local page3 = newPage(3)
	heading("No touching", page3, 1)
	local board3 = miniBoard(page3, 2, pieceImages(BOARD_IDS))
	setMark(board3.cells[2][2], "p")
	for dr = -1, 1 do
		for dc = -1, 1 do
			if dr ~= 0 or dc ~= 0 then
				setMark(board3.cells[2 + dr][2 + dc], "x")
			end
		end
	end
	body("Pieces can't touch each other, not even diagonally.", page3, 3)

	-- Page 4: controls and hearts. One cell cycles empty → × → piece to show the tap.
	local page4 = newPage(4)
	heading("Tap, hold, drag", page4, 1)
	local board4 = miniBoard(page4, 2, pieceImages(BOARD_IDS))
	setMark(board4.cells[3][1], "p")
	for _, rc in { { 2, 1 }, { 2, 2 }, { 3, 2 }, { 4, 1 }, { 4, 2 }, { 3, 3 }, { 3, 4 } } do
		setMark(board4.cells[rc[1]][rc[2]], "x")
	end
	local demoCell = board4.cells[1][2]
	body(
		"Tap a cell: empty → × → piece.\nHold to place a piece.\nDrag to paint ×s.",
		page4,
		3
	)
	local heartsRow: Frame = create("Frame", {
		Name = "Hearts",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 34),
		LayoutOrder = 4,
		Parent = page4,
	})
	ui.list(heartsRow, 8, true)
	for i = 1, 3 do
		local heart = Shapes.heart(colors.heart)
		heart.Size = UDim2.fromOffset(26, 26)
		heart.LayoutOrder = i
		heart.Parent = heartsRow
	end
	ui.label({
		text = "Classic mode gives you 3 hearts. A piece that breaks a rule costs one.",
		size = theme.textSize.small,
		color = colors.textMuted,
		wrap = true,
		parent = page4,
		layoutOrder = 5,
	})

	local pages = { page1, page2, page3, page4 }

	-- Page dots.
	local dotsRow: Frame = create("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 14),
		LayoutOrder = 2,
		Parent = column,
	})
	ui.list(dotsRow, 8, true)
	local dots: { Frame } = {}
	for i = 1, PAGE_COUNT do
		local dot: Frame = create("Frame", {
			BackgroundColor3 = colors.shadow,
			Size = UDim2.fromOffset(10, 10),
			LayoutOrder = i,
			Parent = dotsRow,
		})
		ui.corner(dot, UDim.new(1, 0))
		dots[i] = dot
	end

	-- Back / Next.
	local navRow: Frame = create("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 52),
		LayoutOrder = 3,
		Parent = column,
	})
	ui.list(navRow, 12, true)

	local showPage: (number) -> ()

	local function finish()
		if fromSettings then
			app.router:show(returnTo)
		else
			app.data:markWelcomeSeen()
			app.router:show("Home")
		end
	end

	local backButton = ui.button({
		text = "Back",
		style = "ghost",
		width = UDim.new(0.35, -6),
		layoutOrder = 1,
		parent = navRow,
		onClick = function()
			if pageIndex > 1 then
				showPage(pageIndex - 1)
			elseif fromSettings then
				app.router:show(returnTo)
			end
		end,
	})
	local nextButton = ui.button({
		text = "Next",
		width = UDim.new(0.65, -6),
		layoutOrder = 2,
		parent = navRow,
		onClick = function()
			if pageIndex < PAGE_COUNT then
				showPage(pageIndex + 1)
			else
				finish()
			end
		end,
	})

	local function runDemo()
		demoToken += 1
		local token = demoToken
		task.spawn(function()
			local sequence = { "", "x", "p" }
			local step = 0
			while token == demoToken do
				step = step % #sequence + 1
				setMark(demoCell, sequence[step], true)
				task.wait(if sequence[step] == "p" then 1.2 else 0.8)
			end
		end)
	end

	function showPage(i: number)
		pageIndex = math.clamp(i, 1, PAGE_COUNT)
		for index, page in pages do
			page.Visible = index == pageIndex
		end
		for index, dot in dots do
			local on = index == pageIndex
			TweenService:Create(dot, theme.tween.normal, {
				Size = UDim2.fromOffset(if on then 26 else 10, 10),
				BackgroundColor3 = if on then colors.primary else colors.shadow,
			}):Play()
		end
		local showBack = pageIndex > 1 or fromSettings
		backButton.Visible = showBack
		backButton.Text = if pageIndex == 1 then "Close" else "Back"
		nextButton.Size =
			UDim2.new(if showBack then UDim.new(0.65, -6) else UDim.new(1, 0), UDim.new(0, 52))
		if pageIndex < PAGE_COUNT then
			nextButton.Text = "Next"
		else
			nextButton.Text = if fromSettings then "Got it!" else "Let's play!"
		end
		cardScale.Scale = 0.96
		TweenService:Create(cardScale, theme.tween.pop, { Scale = 1 }):Play()
		if pageIndex == 4 then
			runDemo()
		else
			demoToken += 1
		end
	end

	local screen = { frame = frame }

	function screen.onShow(_self: any, params: any?)
		fromSettings = type(params) == "table" and params.fromSettings == true
		returnTo = if type(params) == "table" and type(params.returnTo) == "string"
			then params.returnTo
			else "Settings"
		for _, t in bobTweens do
			t:Play()
		end
		showPage(if fromSettings then 2 else 1)
	end

	function screen.onHide(_self: any)
		demoToken += 1
		for _, t in bobTweens do
			t:Pause()
		end
	end

	return screen
end

return Welcome
