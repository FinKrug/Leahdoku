--!strict
-- A grid you draw lines on, shared by Zip and Connect the pairs. It draws rounded cells, thick
-- rounded lines between cell centers, numbers, stickers and walls, and turns touch / mouse
-- drags into "move the line's end to this cell" calls. It knows no game rules: the screen
-- gives it a Handler (backed by ZipRules / PairsRules) and tells it what to show.
--
-- Input:
--   * Finger down on a cell → handler.press(cell). If it returns true, the drag follows.
--   * While dragging, the finger's movement is sampled every ~1/5 cell, so a fast swipe still
--     visits every cell it passes over. A cell only counts once the finger is well inside it
--     (not in the outer ~14% band), so wobbling on a border doesn't flicker the line.
--   * Each new cell under the finger is reached from the line's end (handler.head()) through
--     ZipGrid.route: straight gaps are filled; a diagonal jump is filled only when exactly one
--     corner is open (handler.canEnter); otherwise the cell is offered as is (handler.step
--     can still retract to it when it's on the line).
--   * Finger up → handler.release(tapped) (tapped = the finger never reached another cell).
--   Presses that land just outside the grid snap to the nearest edge cell.
--
-- Drawing:
--   setLine(id, cells, color, { knob? })  a line through cells; extends with a quick grow
--                                          tween, retracts instantly; knob = a dot on its end
--   setCellTint(cell, color?)             tints a cell (tweened); nil = back to plain
--   setNumber(cell, k)  setSticker(cell, image, color)  setWalls({ {a, b} })
--   bounce(cell)  shake(cell)  flash(cell, color)  highlight(cells, color) -> clear
--   celebrate(order) -> seconds            win wave along `order`, glowing lines, hearts
--
-- Layers (bottom to top): shadow, board, cells, walls, lines, content, marks, input. Everything
-- is laid out in whole pixels from the container's AbsoluteSize, like BoardView.

local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local GuiService = game:GetService("GuiService")
local ContentProvider = game:GetService("ContentProvider")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Theme = require(Shared:WaitForChild("Config"):WaitForChild("Theme") :: ModuleScript)
local ZipGrid = require(
	Shared:WaitForChild("Games"):WaitForChild("Zip"):WaitForChild("ZipGrid") :: ModuleScript
)

local Effects = require(script.Parent.Effects)

export type Handler = {
	press: (cell: number) -> boolean, -- true = the drag now moves a line's end
	head: () -> number?, -- the end being dragged
	step: (cell: number) -> boolean, -- try to move the end there; false stops a route
	canEnter: (from: number, to: number) -> boolean, -- for diagonal gap filling
	release: (tapped: boolean) -> (),
}

export type Options = {
	size: number,
	handler: Handler?, -- nil = display only (how-to demos)
	lineWidth: number?, -- line thickness as a share of a cell (default 0.36)
	maxSize: number?, -- largest board side in px (default 600)
}

export type LineOptions = { knob: boolean? }

type Seg = { frame: Frame, a: number, b: number }

type Line = {
	color: Color3,
	cells: { number },
	segs: { Seg },
	knob: Frame,
	showKnob: boolean,
}

type CellView = {
	frame: Frame, -- the rounded cell
	content: Frame, -- same rect as the cell, in the content layer
	holder: Frame, -- centered in content; numbers and stickers live here (pop/shake this)
	base: Color3,
}

type Press = {
	input: InputObject,
	kind: Enum.UserInputType,
	cell: number,
	pointerCell: number,
	lastPoint: Vector2,
	moved: boolean,
}

local PathBoard = {}
PathBoard.__index = PathBoard

type BoardData = {
	app: any,
	n: number,
	opts: Options,
	handler: Handler?,
	container: Frame,
	shadow: Frame,
	board: Frame,
	layers: { [string]: Frame },
	cells: { CellView },
	walls: { { frame: Frame, a: number, b: number } },
	lines: { [string]: Line },
	numberLabels: { [number]: TextLabel },
	connections: { RBXScriptConnection },
	press: Press?,
	enabled: boolean,
	destroyed: boolean,
	-- layout, in px
	pad: number,
	inner: number,
	cellPx: number,
	lineWidth: number,
}

export type PathBoard = typeof(setmetatable({} :: BoardData, PathBoard))

local GROW = TweenInfo.new(0.07, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local KNOB_MOVE = TweenInfo.new(0.06, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local TINT = TweenInfo.new(0.16, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local DEAD_BAND = 0.14 -- share of a cell near its border where the finger doesn't switch cells
local SAMPLE = 0.2 -- drag sampling step, in cells
local PRESS_SLACK = 0.45 -- presses this far (in cells) outside the grid snap to it

local CELL_COLOR = Theme.colors.surfaceMuted
local WALL_COLOR = Theme.colors.text
local NUMBER_COLOR = Theme.colors.text

local function frame(name: string, parent: Instance, z: number): Frame
	local f = Instance.new("Frame")
	f.Name = name
	f.BackgroundTransparency = 1
	f.BorderSizePixel = 0
	f.Size = UDim2.fromScale(1, 1)
	f.ZIndex = z
	f.Parent = parent
	return f
end

local function round(parent: Instance, radius: UDim?)
	local c = Instance.new("UICorner")
	c.CornerRadius = radius or UDim.new(1, 0)
	c.Parent = parent
end

local LAYERS = { "Cells", "Walls", "Lines", "Content", "Marks", "Input" }

function PathBoard.new(app: any, parent: GuiObject, opts: Options): PathBoard
	local n = math.clamp(math.floor(opts.size), 2, ZipGrid.MAX_SIZE)
	local container = Instance.new("Frame")
	container.Name = "PathBoard"
	container.BackgroundTransparency = 1
	container.AnchorPoint = Vector2.new(0.5, 0.5)
	container.Position = UDim2.fromScale(0.5, 0.5)
	container.Size = UDim2.fromScale(1, 1)
	local aspect = Instance.new("UIAspectRatioConstraint")
	aspect.AspectRatio = 1
	aspect.AspectType = Enum.AspectType.FitWithinMaxSize
	aspect.DominantAxis = Enum.DominantAxis.Width
	aspect.Parent = container
	local maxSize = opts.maxSize or 600
	local limit = Instance.new("UISizeConstraint")
	limit.MaxSize = Vector2.new(maxSize, maxSize)
	limit.Parent = container

	local shadow = frame("Shadow", container, 0)
	shadow.BackgroundColor3 = Theme.colors.shadow
	shadow.BackgroundTransparency = 0.6
	round(shadow, UDim.new(0, 14))

	local board = frame("Board", container, 1)
	board.BackgroundColor3 = Theme.colors.surface
	board.BackgroundTransparency = 0
	round(board, UDim.new(0, 14))
	local stroke = Instance.new("UIStroke")
	stroke.Color = Theme.colors.backgroundAccent
	stroke.Thickness = 2
	stroke.Parent = board

	local layers: { [string]: Frame } = {}
	for i, name in LAYERS do
		layers[name] = frame(name, container, i + 1)
	end

	local self: BoardData = {
		app = app,
		n = n,
		opts = opts,
		handler = opts.handler,
		container = container,
		shadow = shadow,
		board = board,
		layers = layers,
		cells = {},
		walls = {},
		lines = {},
		numberLabels = {},
		connections = {},
		press = nil,
		enabled = opts.handler ~= nil,
		destroyed = false,
		pad = 0,
		inner = 0,
		cellPx = 0,
		lineWidth = 0,
	}
	local view = setmetatable(self, PathBoard)
	view:_build()
	if opts.handler then
		view:_bindInput()
	end
	container.Parent = parent
	table.insert(
		view.connections,
		container:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
			view:_layout()
		end)
	)
	view:_layout()
	return view
end

---------------------------------------------------------------------------------------------
-- Building and layout

function PathBoard._build(self: PathBoard)
	for i = 1, self.n * self.n do
		local cell = frame(`Cell{i}`, self.layers.Cells, 1)
		cell.BackgroundTransparency = 0
		cell.BackgroundColor3 = CELL_COLOR
		round(cell, UDim.new(0.22, 0))
		local content = frame(`Content{i}`, self.layers.Content, 1)
		local holder = frame("Holder", content, 1)
		holder.AnchorPoint = Vector2.new(0.5, 0.5)
		holder.Position = UDim2.fromScale(0.5, 0.5)
		Effects.scaleOf(holder)
		self.cells[i] = { frame = cell, content = content, holder = holder, base = CELL_COLOR }
	end
end

-- Pixel edge of grid line k (0..n).
function PathBoard._at(self: PathBoard, k: number): number
	return self.pad + math.floor(k * self.inner / self.n + 0.5)
end

function PathBoard._center(self: PathBoard, cell: number): Vector2
	local r, c = ZipGrid.rc(self.n, cell)
	return Vector2.new(
		(self:_at(c - 1) + self:_at(c)) / 2,
		(self:_at(r - 1) + self:_at(r)) / 2
	)
end

-- Position and size of a pill running from cell a's center to cell b's (round caps on both).
function PathBoard._segRect(self: PathBoard, a: number, b: number): (UDim2, UDim2)
	local t = self.lineWidth
	local pa, pb = self:_center(a), self:_center(b)
	local x0 = math.min(pa.X, pb.X) - t / 2
	local y0 = math.min(pa.Y, pb.Y) - t / 2
	local w = math.abs(pa.X - pb.X) + t
	local h = math.abs(pa.Y - pb.Y) + t
	return UDim2.fromOffset(math.floor(x0 + 0.5), math.floor(y0 + 0.5)),
		UDim2.fromOffset(math.floor(w + 0.5), math.floor(h + 0.5))
end

function PathBoard._capRect(self: PathBoard, cell: number, scale: number): (UDim2, UDim2)
	local d = math.floor(self.lineWidth * scale + 0.5)
	local p = self:_center(cell)
	return UDim2.fromOffset(math.floor(p.X - d / 2 + 0.5), math.floor(p.Y - d / 2 + 0.5)),
		UDim2.fromOffset(d, d)
end

function PathBoard._layout(self: PathBoard)
	if self.destroyed then
		return
	end
	local abs = self.container.AbsoluteSize
	local total = math.floor(math.min(abs.X, abs.Y))
	if total <= 0 then
		return
	end
	local n = self.n
	self.pad = math.max(4, math.floor(total * 0.025))
	self.inner = total - self.pad * 2
	self.cellPx = self.inner / n
	self.lineWidth = math.max(6, math.floor(self.cellPx * (self.opts.lineWidth or 0.36) + 0.5))
	local gap = math.max(2, math.floor(self.cellPx * 0.07 + 0.5))
	local half = gap // 2

	self.board.Size = UDim2.fromOffset(total, total)
	self.shadow.Position = UDim2.fromOffset(0, math.max(3, math.floor(total * 0.012)))
	self.shadow.Size = UDim2.fromOffset(total, total)

	for i, view in self.cells do
		local r, c = ZipGrid.rc(n, i)
		local x0, x1, y0, y1 = self:_at(c - 1), self:_at(c), self:_at(r - 1), self:_at(r)
		view.frame.Position = UDim2.fromOffset(x0 + half, y0 + half)
		view.frame.Size = UDim2.fromOffset(x1 - x0 - gap, y1 - y0 - gap)
		view.content.Position = UDim2.fromOffset(x0, y0)
		view.content.Size = UDim2.fromOffset(x1 - x0, y1 - y0)
	end
	local textSize = math.max(12, math.floor(self.cellPx * 0.36))
	for _, label in self.numberLabels do
		label.TextSize = textSize
	end

	local wallThick = math.max(4, math.floor(self.cellPx * 0.12 + 0.5))
	for _, w in self.walls do
		local pa, pb = self:_center(w.a), self:_center(w.b)
		local mid = (pa + pb) / 2
		local len = math.floor(self.cellPx * 0.94 + 0.5)
		if math.abs(pa.X - pb.X) > 0.5 then -- side by side: a vertical bar between them
			w.frame.Size = UDim2.fromOffset(wallThick, len)
		else
			w.frame.Size = UDim2.fromOffset(len, wallThick)
		end
		w.frame.Position = UDim2.fromOffset(math.floor(mid.X + 0.5), math.floor(mid.Y + 0.5))
	end

	for _, line in self.lines do
		for _, seg in line.segs do
			local pos, size = self:_segRect(seg.a, seg.b)
			seg.frame.Position = pos
			seg.frame.Size = size
		end
		local head = line.cells[#line.cells]
		if head then
			local pos, size = self:_capRect(head, 1.35)
			line.knob.Position = pos
			line.knob.Size = size
		end
	end
end

---------------------------------------------------------------------------------------------
-- Cells, numbers, stickers, walls

function PathBoard.setCellTint(self: PathBoard, cell: number, color: Color3?)
	local view = self.cells[cell]
	if not view then
		return
	end
	local goal = color or view.base
	TweenService:Create(view.frame, TINT, { BackgroundColor3 = goal }):Play()
	Effects.setRestColor(view.frame, goal)
end

function PathBoard._clearHolder(self: PathBoard, cell: number): Frame?
	local view = self.cells[cell]
	if not view then
		return nil
	end
	for _, child in view.holder:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
	self.numberLabels[cell] = nil
	return view.holder
end

-- A dark round badge with the checkpoint number (like LinkedIn's Zip).
function PathBoard.setNumber(self: PathBoard, cell: number, k: number)
	local holder = self:_clearHolder(cell)
	if not holder then
		return
	end
	local badge = Instance.new("TextLabel")
	badge.Name = "Number"
	badge.BackgroundColor3 = NUMBER_COLOR
	badge.BorderSizePixel = 0
	badge.AnchorPoint = Vector2.new(0.5, 0.5)
	badge.Position = UDim2.fromScale(0.5, 0.5)
	badge.Size = UDim2.fromScale(0.64, 0.64)
	badge.Text = tostring(k)
	badge.TextColor3 = Theme.colors.primaryText
	badge.FontFace = Theme.fonts.heading
	badge.TextSize = math.max(12, math.floor(self.cellPx * 0.36))
	badge.ZIndex = 2
	round(badge)
	local ring = Instance.new("UIStroke")
	ring.Color = Theme.colors.surface
	ring.Thickness = 2
	ring.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	ring.Parent = badge
	badge.Parent = holder
	self.numberLabels[cell] = badge
end

-- A colored disc with a sticker on it (a plain white dot when there's no image).
function PathBoard.setSticker(self: PathBoard, cell: number, image: string?, color: Color3)
	local holder = self:_clearHolder(cell)
	if not holder then
		return
	end
	local disc = frame("Sticker", holder, 2)
	disc.AnchorPoint = Vector2.new(0.5, 0.5)
	disc.Position = UDim2.fromScale(0.5, 0.5)
	disc.Size = UDim2.fromScale(0.82, 0.82)
	disc.BackgroundTransparency = 0
	disc.BackgroundColor3 = color
	round(disc)
	local ring = Instance.new("UIStroke")
	ring.Color = Theme.colors.surface
	ring.Thickness = 2
	ring.Parent = disc
	if image and image ~= "" then
		local img = Instance.new("ImageLabel")
		img.Name = "Image"
		img.BackgroundTransparency = 1
		img.AnchorPoint = Vector2.new(0.5, 0.5)
		img.Position = UDim2.fromScale(0.5, 0.5)
		img.Size = UDim2.fromScale(1.08, 1.08) -- stickers overflow the disc a little: cuter
		img.ScaleType = Enum.ScaleType.Fit
		img.Image = image
		img.ZIndex = 3
		img.Parent = disc
		task.spawn(function()
			pcall(function()
				ContentProvider:PreloadAsync({ img })
			end)
		end)
	else
		local dot = frame("Dot", disc, 3)
		dot.AnchorPoint = Vector2.new(0.5, 0.5)
		dot.Position = UDim2.fromScale(0.5, 0.5)
		dot.Size = UDim2.fromScale(0.36, 0.36)
		dot.BackgroundTransparency = 0.1
		dot.BackgroundColor3 = Theme.colors.surface
		round(dot)
	end
end

function PathBoard.clearContent(self: PathBoard, cell: number)
	self:_clearHolder(cell)
end

-- Walls between neighboring cells ({ { a, b }, ... }); replaces any earlier walls.
function PathBoard.setWalls(self: PathBoard, walls: { { number } })
	for _, w in self.walls do
		w.frame:Destroy()
	end
	table.clear(self.walls)
	for _, pair in walls do
		local a, b = pair[1], pair[2]
		local n = self.n
		if ZipGrid.isCell(n, a) and ZipGrid.isCell(n, b) and ZipGrid.adjacent(n, a, b) then
			local f = frame("Wall", self.layers.Walls, 1)
			f.AnchorPoint = Vector2.new(0.5, 0.5)
			f.BackgroundTransparency = 0
			f.BackgroundColor3 = WALL_COLOR
			round(f)
			table.insert(self.walls, { frame = f, a = a, b = b })
		end
	end
	self:_layout()
end

---------------------------------------------------------------------------------------------
-- Lines

function PathBoard._newSeg(self: PathBoard, line: Line, a: number, b: number, animate: boolean)
	local f = frame("Seg", self.layers.Lines, 1)
	f.BackgroundTransparency = 0
	f.BackgroundColor3 = line.color
	round(f) -- pill: the round caps overlap at every joint, so turns are round too
	local pos, size = self:_segRect(a, b)
	if animate then
		local capPos, capSize = self:_capRect(a, 1)
		f.Position = capPos
		f.Size = capSize
		TweenService:Create(f, GROW, { Position = pos, Size = size }):Play()
	else
		f.Position = pos
		f.Size = size
	end
	table.insert(line.segs, { frame = f, a = a, b = b })
end

-- Shows a line through `cells` (in order) in `color`, under id `id`. Only what changed is
-- redrawn: new segments grow in (when it grew by a little), removed ones vanish.
function PathBoard.setLine(
	self: PathBoard,
	id: string,
	cells: { number },
	color: Color3,
	opts: LineOptions?
)
	if self.destroyed then
		return
	end
	local line = self.lines[id]
	if not line then
		local knob = frame("Knob", self.layers.Lines, 2)
		knob.BackgroundTransparency = 0
		knob.Visible = false
		round(knob)
		local ring = Instance.new("UIStroke")
		ring.Color = Theme.colors.surface
		ring.Thickness = 2
		ring.Parent = knob
		line = { color = color, cells = {}, segs = {}, knob = knob, showKnob = false }
		self.lines[id] = line
	end
	local l = line :: Line
	if l.color ~= color then
		l.color = color
		for _, seg in l.segs do
			seg.frame.BackgroundColor3 = color
		end
	end
	l.knob.BackgroundColor3 = color:Lerp(Color3.new(0, 0, 0), 0.12)

	local old = l.cells
	local common = 0
	while common < #old and common < #cells and old[common + 1] == cells[common + 1] do
		common += 1
	end
	-- Segment i joins cells[i] and cells[i + 1]: keep those whose both ends survived.
	local keepSegs = math.max(0, common - 1)
	for i = #l.segs, keepSegs + 1, -1 do
		l.segs[i].frame:Destroy()
		l.segs[i] = nil
	end
	local animate = #cells - #old <= 3 and common > 0
	for i = keepSegs + 1, #cells - 1 do
		self:_newSeg(l, cells[i], cells[i + 1], animate)
	end
	l.cells = table.clone(cells)

	l.showKnob = opts ~= nil and opts.knob == true
	local head = cells[#cells]
	if head and l.showKnob then
		local pos, size = self:_capRect(head, 1.35)
		if l.knob.Visible and animate then
			TweenService:Create(l.knob, KNOB_MOVE, { Position = pos, Size = size }):Play()
		else
			l.knob.Position = pos
			l.knob.Size = size
		end
		l.knob.Visible = true
	else
		l.knob.Visible = false
	end
end

function PathBoard.clearLine(self: PathBoard, id: string)
	local line = self.lines[id]
	if not line then
		return
	end
	for _, seg in line.segs do
		seg.frame:Destroy()
	end
	line.knob:Destroy()
	self.lines[id] = nil
end

function PathBoard.clearLines(self: PathBoard)
	local ids: { string } = {}
	for id in self.lines do
		table.insert(ids, id)
	end
	for _, id in ids do
		self:clearLine(id)
	end
end

---------------------------------------------------------------------------------------------
-- Effects

function PathBoard.bounce(self: PathBoard, cell: number)
	local view = self.cells[cell]
	if view then
		Effects.pop(view.holder, 0.7)
	end
end

function PathBoard.shake(self: PathBoard, cell: number)
	local view = self.cells[cell]
	if view then
		Effects.shake(view.holder, 0.8)
	end
end

local function ring(parent: Instance, color: Color3): Frame
	local f = Instance.new("Frame")
	f.Name = "Mark"
	f.BorderSizePixel = 0
	f.BackgroundColor3 = color
	f.BackgroundTransparency = 0.75
	f.AnchorPoint = Vector2.new(0.5, 0.5)
	f.Position = UDim2.fromScale(0.5, 0.5)
	f.Size = UDim2.new(1, -2, 1, -2)
	f.ZIndex = 1
	round(f, UDim.new(0.24, 0))
	local stroke = Instance.new("UIStroke")
	stroke.Color = color
	stroke.Thickness = 3
	stroke.Parent = f
	f.Parent = parent
	return f
end

-- A ring that blinks three times on a cell, then goes away.
function PathBoard.flash(self: PathBoard, cell: number, color: Color3)
	local view = self.cells[cell]
	if not view then
		return
	end
	local holder = frame(`Flash{cell}`, self.layers.Marks, 1)
	holder.Position = view.content.Position
	holder.Size = view.content.Size
	local f = ring(holder, color)
	local stroke = f:FindFirstChildOfClass("UIStroke") :: UIStroke
	local blink = TweenService:Create(
		stroke,
		TweenInfo.new(0.22, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, 5, true),
		{ Transparency = 0.85 }
	)
	TweenService:Create(
		f,
		TweenInfo.new(0.22, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, 5, true),
		{ BackgroundTransparency = 0.95 }
	):Play()
	blink:Play()
	Effects.pop(f, 0.6)
	task.delay(1.4, function()
		holder:Destroy()
	end)
end

-- A soft pulsing ring on each cell until the returned function is called.
function PathBoard.highlight(self: PathBoard, cells: { number }, color: Color3): () -> ()
	local made: { Frame } = {}
	for _, cell in cells do
		local view = self.cells[cell]
		if view then
			local holder = frame(`Highlight{cell}`, self.layers.Marks, 1)
			holder.Position = view.content.Position
			holder.Size = view.content.Size
			local f = ring(holder, color)
			TweenService:Create(
				f,
				TweenInfo.new(0.6, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
				{ BackgroundTransparency = 0.45 }
			):Play()
			Effects.pop(f, 0.6)
			table.insert(made, holder)
		end
	end
	local cleared = false
	return function()
		if cleared then
			return
		end
		cleared = true
		for _, f in made do
			f:Destroy()
		end
	end
end

-- Win: a wave runs along `order` (cells light up and their stickers/numbers hop), every line
-- brightens and settles, and hearts burst out. Turns input off. Returns about how long it
-- takes, in seconds.
function PathBoard.celebrate(self: PathBoard, order: { number }): number
	self:setInputEnabled(false)
	local step = math.clamp(0.9 / math.max(1, #order), 0.012, 0.05)
	for i, cell in order do
		local view = self.cells[cell]
		if view then
			task.delay((i - 1) * step, function()
				if self.destroyed then
					return
				end
				local base = view.frame.BackgroundColor3
				local up = TweenService:Create(
					view.frame,
					TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
					{ BackgroundColor3 = base:Lerp(Color3.new(1, 1, 1), 0.6) }
				)
				up.Completed:Once(function()
					if view.frame.Parent then
						TweenService:Create(
							view.frame,
							TweenInfo.new(0.4, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
							{ BackgroundColor3 = base }
						):Play()
					end
				end)
				up:Play()
				if #view.holder:GetChildren() > 1 then
					Effects.pop(view.holder, 0.6)
				end
			end)
		end
	end
	for _, line in self.lines do
		for i, seg in line.segs do
			task.delay(i * step, function()
				if not seg.frame.Parent then
					return
				end
				local glow = TweenService:Create(
					seg.frame,
					TweenInfo.new(0.15, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
					{ BackgroundColor3 = line.color:Lerp(Color3.new(1, 1, 1), 0.45) }
				)
				glow.Completed:Once(function()
					if seg.frame.Parent then
						TweenService:Create(
							seg.frame,
							TweenInfo.new(0.5, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
							{ BackgroundColor3 = line.color }
						):Play()
					end
				end)
				glow:Play()
			end)
		end
		line.knob.Visible = false
	end
	local burst = math.max(120, self.container.AbsoluteSize.X * 0.65)
	local wave = #order * step
	task.delay(wave * 0.6, function()
		if not self.destroyed then
			Effects.heartBurst(self.container, UDim2.fromScale(0.5, 0.5), 18, burst)
		end
	end)
	return math.max(1.1, wave + 0.6)
end

---------------------------------------------------------------------------------------------
-- Input

function PathBoard.setInputEnabled(self: PathBoard, on: boolean)
	self.enabled = on and self.handler ~= nil
	if not self.enabled then
		self:_endPress(false)
	end
end

function PathBoard._point(self: PathBoard, input: InputObject): Vector2
	local p = Vector2.new(input.Position.X, input.Position.Y)
	local gui = self.app.gui
	if gui and gui:IsA("ScreenGui") and gui.IgnoreGuiInset then
		p += GuiService:GetGuiInset()
	end
	return p
end

-- The point relative to the grid's top-left corner, in px.
function PathBoard._rel(self: PathBoard, point: Vector2): Vector2
	return point - self.container.AbsolutePosition - Vector2.new(self.pad, self.pad)
end

-- Cell under a point. `slack` (in cells) lets points just outside the grid snap to it.
function PathBoard._cellAt(self: PathBoard, point: Vector2, slack: number): number?
	if self.cellPx <= 0 then
		return nil
	end
	local rel = self:_rel(point)
	local n = self.n
	local px = self.cellPx
	local fx, fy = rel.X / px, rel.Y / px
	if fx < -slack or fy < -slack or fx > n + slack or fy > n + slack then
		return nil
	end
	local c = math.clamp(math.floor(fx) + 1, 1, n)
	local r = math.clamp(math.floor(fy) + 1, 1, n)
	return ZipGrid.index(n, r, c)
end

-- The cell under a dragging finger, only when it's well inside it (outside the dead band).
function PathBoard._dragCellAt(self: PathBoard, point: Vector2): number?
	local px = self.cellPx
	if px <= 0 then
		return nil
	end
	local rel = self:_rel(point)
	local n = self.n
	local fx, fy = rel.X / px, rel.Y / px
	if fx < 0 or fy < 0 or fx >= n or fy >= n then
		return nil
	end
	local c, r = math.floor(fx) + 1, math.floor(fy) + 1
	local dx, dy = math.abs(fx - (c - 0.5)), math.abs(fy - (r - 0.5))
	if math.max(dx, dy) > 0.5 - DEAD_BAND then
		return nil
	end
	return ZipGrid.index(n, r, c)
end

function PathBoard._routeTo(self: PathBoard, target: number)
	local handler = self.handler
	if not handler then
		return
	end
	local head = handler.head()
	if not head or head == target then
		return
	end
	local route = ZipGrid.route(self.n, head, target, handler.canEnter)
	if route then
		for _, cell in route do
			if not handler.step(cell) then
				break
			end
		end
	else
		handler.step(target)
	end
end

function PathBoard._feed(self: PathBoard, press: Press, point: Vector2)
	local from = press.lastPoint
	press.lastPoint = point
	local dist = (point - from).Magnitude
	local stepPx = math.max(2, self.cellPx * SAMPLE)
	local steps = math.clamp(math.ceil(dist / stepPx), 1, 400)
	for i = 1, steps do
		if self.press ~= press then
			return -- the handler ended the press (e.g. solved)
		end
		local cell = self:_dragCellAt(from:Lerp(point, i / steps))
		if cell and cell ~= press.pointerCell then
			press.pointerCell = cell
			if cell ~= press.cell then
				press.moved = true
			end
			self:_routeTo(cell)
		end
	end
end

function PathBoard._endPress(self: PathBoard, notify: boolean)
	local press = self.press
	if not press then
		return
	end
	self.press = nil
	local handler = self.handler
	if handler then
		-- A cancelled press (input turned off, window lost focus) never counts as a tap.
		handler.release(notify and not press.moved)
	end
end

function PathBoard._onBegan(self: PathBoard, input: InputObject)
	if not self.enabled or self.destroyed or self.press then
		return
	end
	local t = input.UserInputType
	if t ~= Enum.UserInputType.MouseButton1 and t ~= Enum.UserInputType.Touch then
		return
	end
	local handler = self.handler
	if not handler then
		return
	end
	local point = self:_point(input)
	local cell = self:_cellAt(point, PRESS_SLACK)
	if not cell then
		return
	end
	local press: Press = {
		input = input,
		kind = t,
		cell = cell,
		pointerCell = cell,
		lastPoint = point,
		moved = false,
	}
	self.press = press
	if not handler.press(cell) then
		-- Not a line end: nothing to drag. Still end the stroke the handler began.
		self.press = nil
		handler.release(true)
	end
end

function PathBoard._onChanged(self: PathBoard, input: InputObject)
	local press = self.press
	if not press then
		return
	end
	if press.kind == Enum.UserInputType.Touch then
		if input ~= press.input then
			return
		end
	elseif input.UserInputType ~= Enum.UserInputType.MouseMovement then
		return
	end
	if not self.enabled then
		self:_endPress(false)
		return
	end
	self:_feed(press, self:_point(input))
end

function PathBoard._onEnded(self: PathBoard, input: InputObject)
	local press = self.press
	if not press then
		return
	end
	if press.kind == Enum.UserInputType.Touch then
		if input ~= press.input then
			return
		end
	elseif input.UserInputType ~= Enum.UserInputType.MouseButton1 then
		return
	end
	self:_endPress(true)
end

function PathBoard._bindInput(self: PathBoard)
	local button = Instance.new("TextButton")
	button.Name = "InputCatcher"
	button.BackgroundTransparency = 1
	button.Text = ""
	button.AutoButtonColor = false
	button.Selectable = false
	-- A little bigger than the board, so presses just outside the edge still land.
	button.AnchorPoint = Vector2.new(0.5, 0.5)
	button.Position = UDim2.fromScale(0.5, 0.5)
	button.Size = UDim2.new(1, 24, 1, 24)
	button.ZIndex = 1
	button.Parent = self.layers.Input

	local conns = self.connections
	table.insert(
		conns,
		button.InputBegan:Connect(function(input)
			self:_onBegan(input)
		end)
	)
	table.insert(
		conns,
		UserInputService.InputChanged:Connect(function(input)
			self:_onChanged(input)
		end)
	)
	table.insert(
		conns,
		UserInputService.InputEnded:Connect(function(input)
			self:_onEnded(input)
		end)
	)
	-- A finger lifted outside the game window never sends InputEnded; end the press then.
	table.insert(
		conns,
		UserInputService.WindowFocusReleased:Connect(function()
			self:_endPress(false)
		end)
	)
end

-- Ends a drag in progress (e.g. before undo), telling the handler.
function PathBoard.cancelPress(self: PathBoard)
	self:_endPress(false)
end

function PathBoard.destroy(self: PathBoard)
	if self.destroyed then
		return
	end
	self:_endPress(false)
	self.destroyed = true
	for _, conn in self.connections do
		conn:Disconnect()
	end
	table.clear(self.connections)
	self.container:Destroy()
end

return PathBoard
