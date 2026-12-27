--!strict
-- Draws a board and runs it: tap / long-press / drag input, piece animations, conflict glow,
-- sounds and haptics. All game rules live in Session; this module only shows its state and
-- reacts to the Result tables Session returns.
--
-- Look ("soft outlines"): a board with rounded outer corners and a soft shadow, a soft mauve
-- outline, rounded region borders whose round caps overlap at every join, and short white
-- dashes between cells of the same region. Crosses are rounded Shapes.cross marks.
--
-- Layers (bottom to top), all the same size as the board:
--   Fills  region colors        } each inside a CanvasGroup with a UICorner, so the corner
--   Glows  red conflict pulse   } cells clip to the rounded board
--   Press  hold-progress highlight
--   Thin   soft white dashes between cells of one region
--   Thick  rounded region borders (one pill segment per cell edge), then on top of them the
--          board outline: one transparent frame with a UICorner and an outer UIStroke
--   Content  ✕ marks and pieces
--   Input  one invisible button that receives every press
-- Everything is laid out in whole pixels from the board's AbsoluteSize, so borders are exact.
-- Cells always use board (container) pixel coordinates; the frame inside each CanvasGroup is
-- shifted back by the group's offset so that stays true.

local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local GuiService = game:GetService("GuiService")
local ContentProvider = game:GetService("ContentProvider")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = Shared:WaitForChild("Config")
local Theme = require(Config:WaitForChild("Theme") :: ModuleScript)
local GameConfig = require(Config:WaitForChild("Game") :: ModuleScript)

local Session = require(script.Parent.Session)
local Effects = require(script.Parent.Effects)
local Shapes = require(script.Parent.Parent.UI.Shapes)

type Session = Session.Session
type Result = Session.Result

export type Options = {
	onAction: ((Result) -> ())?, -- called after every action that changed something
	idleBob: boolean?, -- default true
}

type Cell = {
	r: number,
	c: number,
	region: number,
	fill: Frame,
	glow: Frame,
	content: Frame,
	cross: Frame, -- Shapes.cross (FadeParts: fade with Shapes.setTransparency / Effects)
	holder: Frame,
	piece: ImageLabel,
	mark: string,
	token: number,
	bobStop: (() -> ())?,
	glowStop: (() -> ())?,
}

type Edge = { frame: Frame, thick: boolean, vertical: boolean, k: number, i: number }

-- A rounded clip around a layer: the CanvasGroup, its corner, and the frame the cells live in.
type Clip = { group: CanvasGroup, corner: UICorner, inner: Frame }

type Press = {
	input: InputObject,
	kind: Enum.UserInputType,
	start: Vector2,
	r: number,
	c: number,
	lastR: number,
	lastC: number,
	moved: boolean,
	held: boolean,
	paint: string?, -- "x" paints crosses, "." erases them, nil = drag does nothing
	holdThread: thread?,
}

local BoardView = {}
BoardView.__index = BoardView

type ViewData = {
	app: any,
	session: Session,
	characters: { string },
	opts: Options,
	size: number,
	container: Frame,
	shadow: Frame,
	shadowCorner: UICorner,
	-- Frames the cells, lines and content are parented to. Fills and Glows are the inner
	-- frames of the rounded clips below, not direct children of the container.
	layers: { [string]: Frame },
	clips: { Clip },
	outline: Frame,
	outlineCorner: UICorner,
	outlineStroke: UIStroke,
	pressRing: Frame,
	cells: { Cell },
	edges: { Edge },
	connections: { RBXScriptConnection },
	press: Press?,
	enabled: boolean,
	destroyed: boolean,
	-- current layout, in pixels
	margin: number,
	inner: number,
	lastPaintSound: number,
}

export type BoardView = typeof(setmetatable({} :: ViewData, BoardView))

local HIDE_PIECE = TweenInfo.new(0.14, Enum.EasingStyle.Back, Enum.EasingDirection.In)
local HOLD_RING = TweenInfo.new(GameConfig.longPressSeconds, Enum.EasingStyle.Linear)
local AUTO_X_STAGGER = 0.025
local REJECT_SECONDS = 0.9 -- how long a refused piece's cell blinks red
local PAINT_SOUND_GAP = 0.05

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

local LAYER_NAMES: { string } = { "Fills", "Glows", "Press", "Thin", "Thick", "Content", "Input" }
local CLIPPED_LAYERS: { [string]: boolean } = { Fills = true, Glows = true }

-- A layer whose cells are clipped to the rounded board: a CanvasGroup (sized in _layout) with
-- a UICorner, holding a plain frame the cells are parented to.
local function clipLayer(name: string, parent: Instance, z: number): Clip
	local group = Instance.new("CanvasGroup")
	group.Name = name
	group.BackgroundTransparency = 1
	group.BorderSizePixel = 0
	group.Size = UDim2.fromOffset(0, 0)
	group.ZIndex = z
	local corner = Instance.new("UICorner")
	corner.Parent = group
	local inner = frame("Cells", group, 1)
	group.Parent = parent
	return { group = group, corner = corner, inner = inner }
end

function BoardView.new(
	app: any,
	parent: GuiObject,
	session: Session,
	characters: { string },
	opts: Options?
): BoardView
	local n = session.size
	local container = Instance.new("Frame")
	container.Name = "BoardView"
	container.BackgroundTransparency = 1
	container.AnchorPoint = Vector2.new(0.5, 0.5)
	container.Position = UDim2.fromScale(0.5, 0.5)
	container.Size = UDim2.fromScale(1, 1)
	local aspect = Instance.new("UIAspectRatioConstraint")
	aspect.AspectRatio = 1
	aspect.AspectType = Enum.AspectType.FitWithinMaxSize
	aspect.DominantAxis = Enum.DominantAxis.Width
	aspect.Parent = container

	local shadow = frame("Shadow", container, 0)
	shadow.BackgroundColor3 = Theme.colors.shadow
	shadow.BackgroundTransparency = 0.55
	shadow.Size = UDim2.fromOffset(0, 0)
	local shadowCorner = Instance.new("UICorner")
	shadowCorner.CornerRadius = UDim.new(0, 6)
	shadowCorner.Parent = shadow

	local layers: { [string]: Frame } = {}
	local clips: { Clip } = {}
	for i, name in LAYER_NAMES do
		if CLIPPED_LAYERS[name] then
			local clip = clipLayer(name, container, i)
			layers[name] = clip.inner
			table.insert(clips, clip)
		else
			layers[name] = frame(name, container, i)
		end
	end

	-- The board outline, above the region borders. UIStroke's default BorderStrokePosition
	-- (Outer) draws it just outside this frame; _layout sizes the frame for that.
	local outline = frame("Outline", layers.Thick, 2)
	outline.Size = UDim2.fromOffset(0, 0)
	local outlineCorner = Instance.new("UICorner")
	outlineCorner.Parent = outline
	local outlineStroke = Instance.new("UIStroke")
	outlineStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	outlineStroke.LineJoinMode = Enum.LineJoinMode.Round
	outlineStroke.Color = Theme.colors.regionBorder
	outlineStroke.Thickness = 2
	outlineStroke.Parent = outline

	local self: ViewData = {
		app = app,
		session = session,
		characters = characters,
		opts = opts or {},
		size = n,
		container = container,
		shadow = shadow,
		shadowCorner = shadowCorner,
		layers = layers,
		clips = clips,
		outline = outline,
		outlineCorner = outlineCorner,
		outlineStroke = outlineStroke,
		pressRing = frame("PressRing", layers.Press, 1),
		cells = {},
		edges = {},
		connections = {},
		press = nil,
		enabled = true,
		destroyed = false,
		margin = 0,
		inner = 0,
		lastPaintSound = 0,
	}
	local view = setmetatable(self, BoardView)

	local ring = view.pressRing
	ring.BackgroundColor3 = Color3.new(1, 1, 1)
	ring.BackgroundTransparency = 0.45
	ring.Visible = false
	local ringCorner = Instance.new("UICorner")
	ringCorner.CornerRadius = UDim.new(0.22, 0)
	ringCorner.Parent = ring
	Effects.scaleOf(ring)

	view:_build()
	view:_bindInput()
	container.Parent = parent

	table.insert(
		view.connections,
		container:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
			view:_layout()
		end)
	)
	view:_layout()
	view:refresh()
	view:_preload()
	return view
end

---------------------------------------------------------------------------------------------
-- Building and layout

function BoardView._build(self: BoardView)
	local n = self.size
	local session = self.session
	local layers = self.layers
	for r = 1, n do
		for c = 1, n do
			local region = session:regionOf(r, c)

			local fill = frame(`Cell{r}_{c}`, layers.Fills, 1)
			fill.BackgroundTransparency = 0
			fill.BackgroundColor3 = Theme.regions[region] or Theme.colors.surfaceMuted

			local glow = frame(`Glow{r}_{c}`, layers.Glows, 1)
			glow.Visible = false

			local content = frame(`Content{r}_{c}`, layers.Content, 1)

			local cross = Shapes.cross(Theme.colors.cross) -- centered, fills the cell
			Shapes.setTransparency(cross, 1)
			cross.Parent = content
			Effects.scaleOf(cross)

			local holder = frame("Holder", content, 2)
			holder.AnchorPoint = Vector2.new(0.5, 0.5)
			holder.Position = UDim2.fromScale(0.5, 0.5)
			holder.Visible = false
			Effects.scaleOf(holder)

			local piece = Instance.new("ImageLabel")
			piece.Name = "Piece"
			piece.BackgroundTransparency = 1
			piece.AnchorPoint = Vector2.new(0.5, 0.5)
			piece.Position = UDim2.fromScale(0.5, 0.5)
			piece.Size = UDim2.fromScale(0.84, 0.84) -- ~8% padding on each side
			piece.ScaleType = Enum.ScaleType.Fit
			piece.Image = self.app.characters:imageFor(self.characters[region] or "chiikawa")
			piece.Parent = holder
			Effects.scaleOf(piece)

			table.insert(self.cells, {
				r = r,
				c = c,
				region = region,
				fill = fill,
				glow = glow,
				content = content,
				cross = cross,
				holder = holder,
				piece = piece,
				mark = ".",
				token = 0,
				bobStop = nil,
				glowStop = nil,
			})
		end
	end

	-- Inner vertical boundaries k = 1..n-1 between columns k and k+1, one segment per row;
	-- horizontal ones the same way. A region border where the regions differ, a soft dash
	-- where they match. The board edge is the single outline frame made in new().
	for k = 1, n - 1 do
		for i = 1, n do
			for _, vertical in { true, false } do
				local thick
				if vertical then
					thick = session:regionOf(i, k) ~= session:regionOf(i, k + 1)
				else
					thick = session:regionOf(k, i) ~= session:regionOf(k + 1, i)
				end
				local f = frame(
					if thick then "Border" else "Line",
					if thick then layers.Thick else layers.Thin,
					1
				)
				f.BackgroundTransparency = if thick then 0 else 0.2
				f.BackgroundColor3 = if thick
					then Theme.colors.regionBorder
					else Theme.colors.gridLine
				local roundEnds = Instance.new("UICorner")
				roundEnds.CornerRadius = UDim.new(1, 0) -- pill: fully round caps
				roundEnds.Parent = f
				table.insert(
					self.edges,
					{ frame = f, thick = thick, vertical = vertical, k = k, i = i }
				)
			end
		end
	end
end

function BoardView._layout(self: BoardView)
	if self.destroyed then
		return
	end
	local n = self.size
	local abs = self.container.AbsoluteSize
	local total = math.floor(math.min(abs.X, abs.Y))
	if total <= 0 then
		return
	end
	local thick = math.clamp(math.floor(total / 105 + 0.5), 2, 5)
	local half = math.floor(thick / 2)
	local margin = math.ceil(thick / 2)
	local inner = total - margin * 2
	local thin = math.max(1, math.floor(thick / 2))
	local thinHalf = math.floor(thin / 2)
	local radius = math.floor(total * 0.06 + 0.5) -- outer corner of the board
	self.margin = margin
	self.inner = inner

	local function at(k: number): number
		return margin + math.floor(k * inner / n + 0.5)
	end

	for _, cell in self.cells do
		local x0, x1, y0, y1 = at(cell.c - 1), at(cell.c), at(cell.r - 1), at(cell.r)
		local pos = UDim2.fromOffset(x0, y0)
		local size = UDim2.fromOffset(x1 - x0, y1 - y0)
		cell.fill.Position = pos
		cell.fill.Size = size
		cell.glow.Position = pos
		cell.glow.Size = size
		cell.content.Position = pos
		cell.content.Size = size
	end

	for _, e in self.edges do
		local f = e.frame
		local b = at(e.k)
		local s0, s1 = at(e.i - 1), at(e.i)
		if e.thick then
			-- Centered on the boundary and longer than the cell edge by `thick` (half at each
			-- end), so each round cap is a circle centered on the join: neighbors and
			-- crossing borders overlap into smooth, rounded corners.
			if e.vertical then
				f.Position = UDim2.fromOffset(b - half, s0 - half)
				f.Size = UDim2.fromOffset(thick, s1 - s0 + thick)
			else
				f.Position = UDim2.fromOffset(s0 - half, b - half)
				f.Size = UDim2.fromOffset(s1 - s0 + thick, thick)
			end
		else
			-- A soft dash: inset ~18% from each end of the cell edge.
			local inset = math.floor((s1 - s0) * 0.18 + 0.5)
			local length = math.max(1, s1 - s0 - inset * 2)
			if e.vertical then
				f.Position = UDim2.fromOffset(b - thinHalf, s0 + inset)
				f.Size = UDim2.fromOffset(thin, length)
			else
				f.Position = UDim2.fromOffset(s0 + inset, b - thinHalf)
				f.Size = UDim2.fromOffset(length, thin)
			end
		end
	end

	-- The outline's stroke covers [edge0, edge0 + thick] on every side, the same pixels the
	-- old edge segments did; the outline frame is the inside of that ring.
	local edge0 = margin - half
	local outer = total - edge0 -- = inner + thick
	local ringIn = edge0 + thick
	local insideSize = math.max(0, outer - thick * 2)
	local insideRadius = math.max(0, radius - thick) -- stroke adds `thick` to the outer corner
	self.outline.Position = UDim2.fromOffset(ringIn, ringIn)
	self.outline.Size = UDim2.fromOffset(insideSize, insideSize)
	self.outlineCorner.CornerRadius = UDim.new(0, insideRadius)
	self.outlineStroke.Thickness = thick

	-- Clip fills and glows halfway into the stroke, so their rounded edge hides under it.
	local clipAt = ringIn - half
	local clipSize = insideSize + half * 2
	for _, clip in self.clips do
		clip.group.Position = UDim2.fromOffset(clipAt, clipAt)
		clip.group.Size = UDim2.fromOffset(clipSize, clipSize)
		clip.corner.CornerRadius = UDim.new(0, insideRadius + half)
		clip.inner.Position = UDim2.fromOffset(-clipAt, -clipAt)
		clip.inner.Size = UDim2.fromOffset(total, total)
	end

	self.shadow.Position = UDim2.fromOffset(edge0, edge0 + math.max(3, thick))
	self.shadow.Size = UDim2.fromOffset(outer, outer)
	self.shadowCorner.CornerRadius = UDim.new(0, radius)
end

-- Loads the piece images up front so the first piece of each character appears instantly.
function BoardView._preload(self: BoardView)
	local seen: { [string]: boolean } = {}
	local images: { Instance } = {}
	for _, cell in self.cells do
		local id = cell.piece.Image
		if id ~= "" and not seen[id] then
			seen[id] = true
			table.insert(images, cell.piece)
		end
	end
	task.spawn(function()
		pcall(function()
			ContentProvider:PreloadAsync(images)
		end)
	end)
end

---------------------------------------------------------------------------------------------
-- Cell state

function BoardView._cell(self: BoardView, r: number, c: number): Cell
	return self.cells[(r - 1) * self.size + c]
end

local function stopBob(cell: Cell)
	if cell.bobStop then
		cell.bobStop()
		cell.bobStop = nil
	end
end

function BoardView._startBob(self: BoardView, cell: Cell)
	if self.opts.idleBob ~= false and not cell.bobStop then
		cell.bobStop = Effects.idleBob(cell.piece, 2.5)
	end
end

-- Brings one cell's visuals in line with the session. `delay` staggers the ✕ fade-in.
function BoardView._sync(self: BoardView, r: number, c: number, animate: boolean, delay: number?)
	local cell = self:_cell(r, c)
	local mark = self.session.marks[r][c]
	local prev = cell.mark
	if prev == mark then
		return
	end
	cell.mark = mark
	cell.token += 1
	local token = cell.token

	local crossScale = Effects.scaleOf(cell.cross)
	if mark == "x" then
		if animate then
			Shapes.setTransparency(cell.cross, 1)
			local function show()
				if cell.token == token and not self.destroyed then
					Effects.fadeIn(cell.cross, Theme.tween.fast)
					Effects.pop(cell.cross, 0.4)
				end
			end
			if delay and delay > 0 then
				task.delay(delay, show)
			else
				show()
			end
		else
			Shapes.setTransparency(cell.cross, 0)
			crossScale.Scale = 1
		end
	elseif prev == "x" then
		if animate then
			Effects.fadeOut(cell.cross, Theme.tween.fast)
		else
			Shapes.setTransparency(cell.cross, 1)
		end
	end

	local holderScale = Effects.scaleOf(cell.holder)
	if mark == "p" then
		cell.holder.Visible = true
		cell.holder.Position = UDim2.fromScale(0.5, 0.5)
		cell.piece.Position = UDim2.fromScale(0.5, 0.5)
		if animate then
			Effects.pop(cell.holder)
		else
			holderScale.Scale = 1
		end
		self:_startBob(cell)
	elseif prev == "p" then
		stopBob(cell)
		if animate then
			local t = TweenService:Create(holderScale, HIDE_PIECE, { Scale = 0 })
			t.Completed:Once(function()
				if cell.token == token then
					cell.holder.Visible = false
				end
			end)
			t:Play()
		else
			holderScale.Scale = 0
			cell.holder.Visible = false
		end
	end
end

-- Red glow on every piece that breaks a rule; a shake when it starts breaking one.
function BoardView._syncConflicts(self: BoardView, animate: boolean)
	local bad = self.session:conflicts()
	for i, cell in self.cells do
		local want = cell.mark == "p" and bad[i] == true
		if want and not cell.glowStop then
			cell.glowStop = Effects.glow(cell.glow, Theme.colors.bad)
			if animate then
				Effects.shake(cell.holder)
			end
		elseif not want and cell.glowStop then
			cell.glowStop()
			cell.glowStop = nil
		end
	end
end

-- Redraws every cell from the session without animation (after restart, resume, ...).
function BoardView.refresh(self: BoardView)
	for _, cell in self.cells do
		self:_sync(cell.r, cell.c, false)
	end
	self:_syncConflicts(false)
end

---------------------------------------------------------------------------------------------
-- Reacting to actions

function BoardView._sound(self: BoardView, name: string)
	self.app.audio:play(name)
end

function BoardView._regionFills(self: BoardView, region: number): { GuiObject }
	local out: { GuiObject } = {}
	for _, cell in self.cells do
		if cell.region == region then
			table.insert(out, cell.fill)
		end
	end
	return out
end

-- Shows a Session result: animates changed cells, glows conflicts, plays sound and haptics,
-- then calls opts.onAction. Use it for results you get from the session yourself (undo, ...).
function BoardView.react(self: BoardView, result: Result)
	if self.destroyed or result.kind == "none" then
		return
	end
	local animate = result.kind ~= "restart"
	local crossed: { [number]: number } = {}
	local placed = result.placed
	if placed then
		for _, p in result.autoCrossed do
			local d = math.max(math.abs(p[1] - placed[1]), math.abs(p[2] - placed[2]))
			crossed[(p[1] - 1) * self.size + p[2]] = d * AUTO_X_STAGGER
		end
	end
	for _, p in result.changed do
		self:_sync(p[1], p[2], animate, crossed[(p[1] - 1) * self.size + p[2]])
	end
	self:_syncConflicts(animate)
	local rejected = result.rejected
	if rejected then
		-- A refused piece: the cell blinks red and its × shakes.
		local clear = self:highlight({ rejected }, Theme.colors.bad)
		task.delay(REJECT_SECONDS, clear)
		Effects.shake(self:_cell(rejected[1], rejected[2]).cross)
	end

	local app = self.app
	local kind = result.kind
	if kind == "undo" or kind == "restart" then
		self:_sound("clear")
	elseif result.lost then
		self:_sound("outOfHearts")
		app.haptics:thud()
	elseif result.heartLost or #result.newConflicts > 0 then
		self:_sound("ruleBreak")
		app.haptics:thud()
	elseif result.solved then
		-- The screen calls celebrate(), which has its own sound and buzz.
	elseif result.regionFilled then
		self:_sound("regionFilled")
		app.haptics:tap()
		for _, g in result.regionsFilled do
			Effects.regionShimmer(self:_regionFills(g))
		end
	elseif result.placed then
		self:_sound("place")
		app.haptics:tap()
	elseif kind == "paint" then
		local now = os.clock()
		if now - self.lastPaintSound >= PAINT_SOUND_GAP then
			self.lastPaintSound = now
			local p = result.changed[1]
			self:_sound(if p and self.session.marks[p[1]][p[2]] == "x" then "mark" else "clear")
		end
	elseif kind == "mark" then
		self:_sound("mark")
	else
		self:_sound("clear")
	end

	local cb = self.opts.onAction
	if cb then
		cb(result)
	end
end

-- Win animation: pieces hop in a diagonal wave, the board shimmers, hearts burst out.
-- Turns input off. Returns about how long it takes, in seconds.
function BoardView.celebrate(self: BoardView): number
	self:setInputEnabled(false)
	local items: { Effects.WaveItem } = {}
	local fills: { GuiObject } = {}
	local cellsByDiagonal = table.clone(self.cells)
	table.sort(cellsByDiagonal, function(a, b)
		return a.r + a.c < b.r + b.c
	end)
	for _, cell in cellsByDiagonal do
		if cell.glowStop then
			cell.glowStop()
			cell.glowStop = nil
		end
		table.insert(fills, cell.fill)
		if cell.mark == "p" then
			table.insert(items, { gui = cell.piece, distance = cell.r + cell.c - 2 })
		end
	end
	local duration = Effects.wave(items, 0.08)
	Effects.regionShimmer(fills, 0.6 / #fills)
	local burst = math.max(120, self.container.AbsoluteSize.X * 0.65)
	Effects.heartBurst(self.container, UDim2.fromScale(0.5, 0.5), 18, burst)
	task.delay(0.35, function()
		if not self.destroyed then
			Effects.heartBurst(self.container, UDim2.fromScale(0.5, 0.5), 12, burst * 0.7)
		end
	end)
	self.app.haptics:celebrate()
	self:_sound("solved")
	return math.max(duration, 1.1)
end

-- Hint highlight: a soft pulsing rounded square behind the content of each given cell
-- ({ { row, col }, ... }). Returns a function that removes it. Sits inside each cell's content
-- frame, so it follows relayouts and stays under the pieces and ×s.
function BoardView.highlight(self: BoardView, cells: { { number } }, color: Color3): () -> ()
	local made: { GuiObject } = {}
	local tweens: { Tween } = {}
	for _, pos in cells do
		local cell = self.cells[(pos[1] - 1) * self.size + pos[2]]
		if cell then
			local f = Instance.new("Frame")
			f.Name = "HintGlow"
			f.BorderSizePixel = 0
			f.BackgroundColor3 = color
			f.BackgroundTransparency = 1
			f.AnchorPoint = Vector2.new(0.5, 0.5)
			f.Position = UDim2.fromScale(0.5, 0.5)
			f.Size = UDim2.new(1, -4, 1, -4)
			f.ZIndex = 0
			local corner = Instance.new("UICorner")
			corner.CornerRadius = UDim.new(0.22, 0)
			corner.Parent = f
			local stroke = Instance.new("UIStroke")
			stroke.Color = color
			stroke.Thickness = 2.5
			stroke.Transparency = 0.1
			stroke.Parent = f
			f.Parent = cell.content
			table.insert(made, f)
			local pulse = TweenService:Create(
				f,
				TweenInfo.new(0.7, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
				{ BackgroundTransparency = 0.45 }
			)
			pulse:Play()
			table.insert(tweens, pulse)
		end
	end
	local cleared = false
	return function()
		if cleared then
			return
		end
		cleared = true
		for _, t in tweens do
			t:Cancel()
		end
		for _, f in made do
			f:Destroy()
		end
	end
end

---------------------------------------------------------------------------------------------
-- Input

function BoardView.setInputEnabled(self: BoardView, enabled: boolean)
	self.enabled = enabled
	if not enabled then
		self:_cancelPress()
	end
end

function BoardView._acceptsInput(self: BoardView): boolean
	return self.enabled and not self.destroyed and not self.session.solved and not self.session.lost
end

-- Screen position of an input in the same space as AbsolutePosition.
function BoardView._point(self: BoardView, input: InputObject): Vector2
	local p = Vector2.new(input.Position.X, input.Position.Y)
	local gui = self.app.gui
	if gui and gui:IsA("ScreenGui") and gui.IgnoreGuiInset then
		local inset = GuiService:GetGuiInset()
		p += inset
	end
	return p
end

function BoardView._cellAt(self: BoardView, point: Vector2): (number?, number?)
	if self.inner <= 0 then
		return nil, nil
	end
	local rel = point - self.container.AbsolutePosition - Vector2.new(self.margin, self.margin)
	local cellPx = self.inner / self.size
	local c = math.floor(rel.X / cellPx) + 1
	local r = math.floor(rel.Y / cellPx) + 1
	if r < 1 or r > self.size or c < 1 or c > self.size then
		return nil, nil
	end
	return r, c
end

function BoardView._showRing(self: BoardView, r: number, c: number)
	local cell = self:_cell(r, c)
	local ring = self.pressRing
	local pos, size = cell.content.Position, cell.content.Size
	ring.AnchorPoint = Vector2.new(0.5, 0.5)
	ring.Position =
		UDim2.fromOffset(pos.X.Offset + size.X.Offset / 2, pos.Y.Offset + size.Y.Offset / 2)
	ring.Size = size
	ring.BackgroundTransparency = 0.6
	ring.Visible = true
	local s = Effects.scaleOf(ring)
	s.Scale = 0.35
	TweenService:Create(s, HOLD_RING, { Scale = 1 }):Play()
end

function BoardView._hideRing(self: BoardView)
	local ring = self.pressRing
	if ring.Visible then
		ring.Visible = false
		Effects.scaleOf(ring).Scale = 0.35
	end
end

function BoardView._cancelPress(self: BoardView)
	local press = self.press
	if not press then
		return
	end
	self.press = nil
	if press.holdThread and coroutine.status(press.holdThread) == "suspended" then
		task.cancel(press.holdThread)
	end
	if press.moved then
		self.session:endStroke()
	end
	self:_hideRing()
end

-- Paints every cell on a straight line from the last cell to (r, c), so fast swipes never
-- skip cells.
function BoardView._paintTo(self: BoardView, press: Press, r: number, c: number)
	local mark = press.paint
	if not mark then
		return
	end
	local dr, dc = r - press.lastR, c - press.lastC
	local steps = math.max(math.abs(dr), math.abs(dc))
	for i = 1, steps do
		local rr = press.lastR + math.floor(dr * i / steps + 0.5)
		local cc = press.lastC + math.floor(dc * i / steps + 0.5)
		self:react(self.session:paint(rr, cc, mark))
	end
	press.lastR, press.lastC = r, c
end

function BoardView._beginDrag(self: BoardView, press: Press)
	press.moved = true
	if press.holdThread and coroutine.status(press.holdThread) == "suspended" then
		task.cancel(press.holdThread)
	end
	press.holdThread = nil
	self:_hideRing()
	local m = self.session.marks[press.r][press.c]
	press.paint = if m == "." then "x" elseif m == "x" then "." else nil
	self.session:beginStroke()
	if press.paint then
		self:react(self.session:paint(press.r, press.c, press.paint))
	end
end

function BoardView._onBegan(self: BoardView, input: InputObject)
	if not self:_acceptsInput() then
		return
	end
	local t = input.UserInputType
	local r, c = self:_cellAt(self:_point(input))
	if not r or not c then
		return
	end
	if t == Enum.UserInputType.MouseButton2 then
		if not self.press then
			self:react(self.session:togglePiece(r, c))
		end
		return
	end
	if t ~= Enum.UserInputType.MouseButton1 and t ~= Enum.UserInputType.Touch then
		return
	end
	if self.press then
		return -- one finger at a time
	end
	local press: Press = {
		input = input,
		kind = t,
		start = self:_point(input),
		r = r,
		c = c,
		lastR = r,
		lastC = c,
		moved = false,
		held = false,
		paint = nil,
		holdThread = nil,
	}
	self.press = press
	self:_showRing(r, c)
	press.holdThread = task.delay(GameConfig.longPressSeconds, function()
		if self.press ~= press or press.moved or not self:_acceptsInput() then
			return
		end
		press.held = true
		press.holdThread = nil
		self:_hideRing()
		self.app.haptics:tap()
		self:react(self.session:togglePiece(r, c))
	end)
end

function BoardView._onChanged(self: BoardView, input: InputObject)
	local press = self.press
	if not press or press.held then
		return
	end
	if press.kind == Enum.UserInputType.Touch then
		if input ~= press.input then
			return
		end
	elseif input.UserInputType ~= Enum.UserInputType.MouseMovement then
		return
	end
	if not self:_acceptsInput() then
		self:_cancelPress()
		return
	end
	local point = self:_point(input)
	local r, c = self:_cellAt(point)
	if not press.moved then
		local cellPx = if self.inner > 0 then self.inner / self.size else 40
		local far = (point - press.start).Magnitude > math.max(8, cellPx * 0.3)
		local otherCell = r ~= nil and (r ~= press.r or c ~= press.c)
		if not far and not otherCell then
			return
		end
		self:_beginDrag(press)
	end
	if r and c then
		self:_paintTo(press, r, c)
	end
end

function BoardView._onEnded(self: BoardView, input: InputObject)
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
	local tap = not press.moved and not press.held
	self:_cancelPress()
	if tap and self:_acceptsInput() then
		self:react(self.session:cycle(press.r, press.c))
	end
end

function BoardView._bindInput(self: BoardView)
	local button = Instance.new("TextButton")
	button.Name = "InputCatcher"
	button.BackgroundTransparency = 1
	button.Text = ""
	button.AutoButtonColor = false
	button.Selectable = false
	button.Size = UDim2.fromScale(1, 1)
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
	-- A finger lifted outside the game window never sends InputEnded; drop the press then.
	table.insert(
		conns,
		UserInputService.WindowFocusReleased:Connect(function()
			self:_cancelPress()
		end)
	)
end

---------------------------------------------------------------------------------------------
-- Convenience for the screen

function BoardView.undo(self: BoardView): Result
	self:_cancelPress()
	local result = self.session:undo()
	self:react(result)
	return result
end

function BoardView.restart(self: BoardView): Result
	self:_cancelPress()
	local result = self.session:restart()
	self:react(result)
	self:refresh()
	self.enabled = true
	return result
end

function BoardView.destroy(self: BoardView)
	if self.destroyed then
		return
	end
	self:_cancelPress()
	self.destroyed = true
	for _, conn in self.connections do
		conn:Disconnect()
	end
	table.clear(self.connections)
	for _, cell in self.cells do
		stopBob(cell)
		if cell.glowStop then
			cell.glowStop()
			cell.glowStop = nil
		end
	end
	self.container:Destroy()
end

return BoardView
