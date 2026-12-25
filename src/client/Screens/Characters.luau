--!strict
-- Characters: choose how pieces are picked (Mix / One per board / Favorite) and which
-- characters are switched on. In Favorite mode a tap picks the favorite instead.

local TweenService = game:GetService("TweenService")

local Characters = {}

local MODES = {
	{ id = "mixPieces", text = "Mix", hint = "Every color on the board gets its own character." },
	{
		id = "mixBoards",
		text = "One per board",
		hint = "Each puzzle picks one character for every piece.",
	},
	{ id = "favorite", text = "Favorite", hint = "Tap a character to use it on every puzzle." },
}
local GROUP_TITLES = { Us = "Us ♥" }
local TILE_W, TILE_H = 96, 120
local STAR_COLOR = Color3.fromRGB(255, 190, 60)

type Tile = {
	id: string,
	button: TextButton,
	image: ImageLabel,
	name: TextLabel,
	stroke: UIStroke,
	offBadge: Frame,
	star: TextLabel,
}

function Characters.new(app: any)
	local ui = app.ui
	local theme = app.theme
	local colors = theme.colors
	local create = ui.create

	local frame: Frame = create("Frame", {
		Name = "Characters",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
	})
	local scroll, column = ui.page(frame, 580)

	-- Top bar.
	local topBar: Frame = create("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 52),
		LayoutOrder = 1,
		Parent = column,
	})
	create("TextLabel", {
		BackgroundTransparency = 1,
		Text = "Characters",
		FontFace = theme.fonts.heading,
		TextSize = theme.textSize.heading,
		TextColor3 = colors.text,
		Size = UDim2.fromScale(1, 1),
		Parent = topBar,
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
	back.ZIndex = 2

	-- Piece mode.
	local modeCard = ui.card(column, 2)
	ui.label({
		text = "Pieces",
		font = theme.fonts.heading,
		size = 22,
		align = Enum.TextXAlignment.Left,
		parent = modeCard,
		layoutOrder = 1,
	})
	local modeRow: Frame = create("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 48),
		LayoutOrder = 2,
		Parent = modeCard,
	})
	ui.list(modeRow, 8, true)
	local modeHint = ui.label({
		text = "",
		size = theme.textSize.small,
		color = colors.textMuted,
		wrap = true,
		parent = modeCard,
		layoutOrder = 3,
	})

	-- All on / All off.
	local bulkRow: Frame = create("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 48),
		LayoutOrder = 3,
		Parent = column,
	})
	ui.list(bulkRow, 12, true)

	local toast = ui.label({
		text = "",
		font = theme.fonts.bold,
		size = theme.textSize.small,
		color = colors.bad,
		wrap = true,
		parent = column,
		layoutOrder = 4,
	})
	toast.Visible = false

	local modeChips: { [string]: any } = {}
	local tiles: { Tile } = {}
	local refresh: () -> ()
	local toastToken = 0

	local function settings()
		return app.data.data.settings
	end

	local function showToast(text: string)
		toastToken += 1
		local token = toastToken
		toast.Text = text
		toast.Visible = true
		task.delay(2.5, function()
			if token == toastToken then
				toast.Visible = false
			end
		end)
	end

	local function allIds(): { string }
		local ids = {}
		for _, e in app.characters:all() do
			table.insert(ids, e.id)
		end
		return ids
	end

	local function onSet(): { [string]: boolean }
		local on = {}
		for _, id in app.characters:enabledIds() do
			on[id] = true
		end
		return on
	end

	local function saveOnSet(on: { [string]: boolean })
		local disabled = {}
		for _, id in allIds() do
			if not on[id] then
				table.insert(disabled, id)
			end
		end
		app.data:setSettings({ disabled = disabled })
	end

	local function shake(inst: GuiObject)
		local info = TweenInfo.new(0.05, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, 3, true)
		inst.Rotation = 0
		local t = TweenService:Create(inst, info, { Rotation = 6 })
		t.Completed:Connect(function()
			inst.Rotation = 0
		end)
		t:Play()
	end

	local function pop(inst: GuiObject)
		local scale = inst:FindFirstChildOfClass("UIScale")
		if scale then
			scale.Scale = 0.85
			TweenService:Create(scale, theme.tween.pop, { Scale = 1 }):Play()
		end
	end

	for i, mode in MODES do
		local chip = ui.chip(mode.text, function()
			app.data:setSettings({ pieceMode = mode.id })
			refresh()
		end, modeRow)
		chip.button.Size = UDim2.new(1 / #MODES, -6, 0, 48)
		chip.button.LayoutOrder = i
		chip.button.TextSize = 17
		chip.button.TextWrapped = true
		modeChips[mode.id] = chip
	end

	ui.button({
		text = "All on",
		style = "secondary",
		width = UDim.new(0.5, -6),
		height = 48,
		textSize = 20,
		layoutOrder = 1,
		parent = bulkRow,
		onClick = function()
			app.data:setSettings({ disabled = {} })
			refresh()
		end,
	})
	ui.button({
		text = "All off",
		style = "secondary",
		width = UDim.new(0.5, -6),
		height = 48,
		textSize = 20,
		layoutOrder = 2,
		parent = bulkRow,
		onClick = function()
			local fav = settings().favorite
			local keep = app.characters:get(fav).id
			saveOnSet({ [keep] = true })
			showToast("Kept " .. app.characters:get(keep).name .. " on. You need at least one!")
			refresh()
		end,
	})

	local function onTileTap(tile: Tile)
		app.audio:play("button")
		app.haptics:tap()
		if settings().pieceMode == "favorite" then
			app.data:setSettings({ favorite = tile.id })
			pop(tile.button)
			refresh()
			return
		end
		local on = onSet()
		if on[tile.id] then
			local count = 0
			for _ in on do
				count += 1
			end
			if count <= 1 then
				shake(tile.button)
				showToast("Keep at least one character on.")
				return
			end
			on[tile.id] = nil
		else
			on[tile.id] = true
		end
		saveOnSet(on)
		pop(tile.button)
		refresh()
	end

	local function makeTile(entry: any, parent: Instance, order: number): Tile
		local button: TextButton = create("TextButton", {
			Name = entry.id,
			AutoButtonColor = false,
			Text = "",
			BackgroundColor3 = colors.surface,
			LayoutOrder = order,
			Parent = parent,
		})
		ui.corner(button)
		local stroke = ui.stroke(button, colors.backgroundAccent, 2)
		ui.addPressEffect(button)
		local image: ImageLabel = create("ImageLabel", {
			BackgroundTransparency = 1,
			Image = entry.image,
			ScaleType = Enum.ScaleType.Fit,
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, 0, 0, 10),
			Size = UDim2.fromOffset(70, 70),
			Parent = button,
		})
		local name: TextLabel = create("TextLabel", {
			BackgroundTransparency = 1,
			Text = entry.name,
			FontFace = theme.fonts.bold,
			TextScaled = true,
			TextWrapped = true, -- long names like "Mable's pearly whites" go to two lines
			TextColor3 = colors.text,
			AnchorPoint = Vector2.new(0.5, 1),
			Position = UDim2.new(0.5, 0, 1, -6),
			Size = UDim2.new(1, -10, 0, 28),
			Parent = button,
		})
		create("UITextSizeConstraint", { MaxTextSize = 14, MinTextSize = 9, Parent = name })
		local offBadge: Frame = create("Frame", {
			BackgroundColor3 = colors.textMuted,
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -6, 0, 6),
			Size = UDim2.fromOffset(30, 18),
			Visible = false,
			Parent = button,
		}, {
			create("TextLabel", {
				BackgroundTransparency = 1,
				Text = "off",
				FontFace = theme.fonts.bold,
				TextSize = 12,
				TextColor3 = colors.primaryText,
				Size = UDim2.fromScale(1, 1),
			}),
		})
		ui.corner(offBadge, UDim.new(1, 0))
		local star: TextLabel = create("TextLabel", {
			BackgroundTransparency = 1,
			Text = "★",
			FontFace = theme.fonts.bold,
			TextSize = 22,
			TextColor3 = STAR_COLOR,
			Position = UDim2.fromOffset(4, 2),
			Size = UDim2.fromOffset(26, 26),
			Visible = false,
			Parent = button,
		})
		local tile: Tile = {
			id = entry.id,
			button = button,
			image = image,
			name = name,
			stroke = stroke,
			offBadge = offBadge,
			star = star,
		}
		button.Activated:Connect(function()
			onTileTap(tile)
		end)
		return tile
	end

	-- Groups.
	local entries = app.characters:all()
	local groups: { string } = {}
	local seenGroup: { [string]: boolean } = {}
	for _, e in entries do
		if not seenGroup[e.group] then
			seenGroup[e.group] = true
			table.insert(groups, e.group)
		end
	end
	for gi, group in groups do
		ui.label({
			text = GROUP_TITLES[group] or group,
			font = theme.fonts.heading,
			size = 22,
			align = Enum.TextXAlignment.Left,
			parent = column,
			layoutOrder = 10 + gi * 2,
		})
		local grid: Frame = create("Frame", {
			Name = "Grid_" .. group,
			BackgroundTransparency = 1,
			Size = UDim2.new(1, 0, 0, 0),
			AutomaticSize = Enum.AutomaticSize.Y,
			LayoutOrder = 11 + gi * 2,
			Parent = column,
		})
		create("UIGridLayout", {
			CellSize = UDim2.fromOffset(TILE_W, TILE_H),
			CellPadding = UDim2.fromOffset(10, 10),
			HorizontalAlignment = Enum.HorizontalAlignment.Center,
			SortOrder = Enum.SortOrder.LayoutOrder,
			Parent = grid,
		})
		for i, e in entries do
			if e.group == group then
				table.insert(tiles, makeTile(e, grid, i))
			end
		end
	end

	function refresh()
		local s = settings()
		local mode = s.pieceMode
		for _, m in MODES do
			modeChips[m.id].setSelected(m.id == mode)
			if m.id == mode then
				modeHint.Text = m.hint
			end
		end
		local favoriteMode = mode == "favorite"
		bulkRow.Visible = not favoriteMode
		local favorite = app.characters:get(s.favorite).id
		local on = onSet()
		for _, tile in tiles do
			local faded = not favoriteMode and not on[tile.id]
			local isFav = favoriteMode and tile.id == favorite
			tile.button.BackgroundColor3 = if faded then colors.surfaceMuted else colors.surface
			tile.image.ImageTransparency = if faded then 0.6 else 0
			tile.name.TextColor3 = if faded then colors.textMuted else colors.text
			tile.offBadge.Visible = faded
			tile.star.Visible = isFav
			tile.stroke.Color = if isFav then colors.primary else colors.backgroundAccent
			tile.stroke.Thickness = if isFav then 3 else 2
		end
	end

	local screen = { frame = frame }

	function screen.onShow(_self: any, _params: any?)
		toast.Visible = false
		scroll.CanvasPosition = Vector2.zero
		refresh()
	end

	function screen.onHide(_self: any) end

	return screen
end

return Characters
