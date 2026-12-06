--!strict
-- Small UI kit so every screen looks and feels the same. Build UI only through these helpers
-- (or `create`) so styling stays consistent.

local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Theme = require(ReplicatedStorage.Shared.Config.Theme)

local Components = {}

-- Optional hooks set by App so buttons can click and buzz.
local hooks: { onPress: (() -> ())? } = {}
function Components.setPressHook(fn: () -> ())
	hooks.onPress = fn
end

-- create("Frame", { Size = ..., Parent = ... }, { child1, child2 })
-- Parent is applied last so the instance is fully set up before it appears.
function Components.create(className: string, props: { [string]: any }?, children: { Instance }?): any
	local inst = Instance.new(className)
	local parent = nil
	if props then
		for k, v in props do
			if k == "Parent" then
				parent = v
			else
				(inst :: any)[k] = v
			end
		end
	end
	if children then
		for _, child in children do
			child.Parent = inst
		end
	end
	if parent then
		inst.Parent = parent
	end
	return inst
end

local create = Components.create

function Components.corner(parent: Instance, radius: UDim?): UICorner
	return create("UICorner", { CornerRadius = radius or Theme.radius, Parent = parent })
end

function Components.padding(parent: Instance, px: number?): UIPadding
	local p = UDim.new(0, px or Theme.padding)
	return create("UIPadding", {
		PaddingTop = p,
		PaddingBottom = p,
		PaddingLeft = p,
		PaddingRight = p,
		Parent = parent,
	})
end

function Components.stroke(parent: Instance, color: Color3?, thickness: number?): UIStroke
	return create("UIStroke", {
		Color = color or Theme.colors.shadow,
		Thickness = thickness or 2,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		Parent = parent,
	})
end

-- Vertical (default) or horizontal list with spacing.
function Components.list(parent: Instance, spacing: number?, horizontal: boolean?, align: Enum.HorizontalAlignment?): UIListLayout
	return create("UIListLayout", {
		FillDirection = if horizontal then Enum.FillDirection.Horizontal else Enum.FillDirection.Vertical,
		Padding = UDim.new(0, spacing or 12),
		SortOrder = Enum.SortOrder.LayoutOrder,
		HorizontalAlignment = align or Enum.HorizontalAlignment.Center,
		VerticalAlignment = Enum.VerticalAlignment.Center,
		Parent = parent,
	})
end

export type LabelProps = {
	text: string,
	font: Font?,
	size: number?,
	color: Color3?,
	align: Enum.TextXAlignment?,
	wrap: boolean?,
	height: number?, -- px; defaults to text size + 8
	layoutOrder: number?,
	parent: Instance?,
}

function Components.label(p: LabelProps): TextLabel
	local size = p.size or Theme.textSize.body
	return create("TextLabel", {
		BackgroundTransparency = 1,
		Text = p.text,
		FontFace = p.font or Theme.fonts.body,
		TextSize = size,
		TextColor3 = p.color or Theme.colors.text,
		TextXAlignment = p.align or Enum.TextXAlignment.Center,
		TextWrapped = p.wrap == true,
		Size = UDim2.new(1, 0, 0, p.height or (size + 8)),
		AutomaticSize = if p.wrap then Enum.AutomaticSize.Y else Enum.AutomaticSize.None,
		LayoutOrder = p.layoutOrder or 0,
		Parent = p.parent,
	})
end

-- Squishes a GuiObject on press for tactile feedback.
function Components.addPressEffect(target: GuiButton)
	local scale = target:FindFirstChildOfClass("UIScale") or create("UIScale", { Parent = target })
	target.MouseButton1Down:Connect(function()
		TweenService:Create(scale, Theme.tween.fast, { Scale = 0.94 }):Play()
	end)
	local function release()
		TweenService:Create(scale, Theme.tween.pop, { Scale = 1 }):Play()
	end
	target.MouseButton1Up:Connect(release)
	target.MouseLeave:Connect(release)
end

export type ButtonProps = {
	text: string,
	style: string?, -- "primary" | "secondary" | "ghost" | "danger"
	onClick: () -> (),
	width: UDim?, -- default full width
	height: number?, -- px, default 52
	textSize: number?,
	layoutOrder: number?,
	parent: Instance?,
}

local STYLES = {
	primary = { bg = Theme.colors.primary, fg = Theme.colors.primaryText, stroke = nil },
	secondary = { bg = Theme.colors.surface, fg = Theme.colors.text, stroke = Theme.colors.primary },
	ghost = { bg = Theme.colors.surfaceMuted, fg = Theme.colors.text, stroke = nil },
	danger = { bg = Theme.colors.bad, fg = Theme.colors.primaryText, stroke = nil },
}

function Components.button(p: ButtonProps): TextButton
	local style = STYLES[p.style or "primary"] or STYLES.primary
	local btn: TextButton = create("TextButton", {
		AutoButtonColor = false,
		BackgroundColor3 = style.bg,
		Text = p.text,
		FontFace = Theme.fonts.heading,
		TextSize = p.textSize or 22,
		TextColor3 = style.fg,
		Size = UDim2.new(p.width or UDim.new(1, 0), UDim.new(0, math.max(p.height or 52, Theme.minTouch))),
		LayoutOrder = p.layoutOrder or 0,
		Parent = p.parent,
	})
	Components.corner(btn)
	if style.stroke then
		Components.stroke(btn, style.stroke, 2)
	end
	Components.addPressEffect(btn)
	btn.Activated:Connect(function()
		if hooks.onPress then
			hooks.onPress()
		end
		p.onClick()
	end)
	return btn
end

-- White rounded panel with padding and a vertical list layout.
function Components.card(parent: Instance?, layoutOrder: number?): Frame
	local f: Frame = create("Frame", {
		BackgroundColor3 = Theme.colors.surface,
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		LayoutOrder = layoutOrder or 0,
		Parent = parent,
	})
	Components.corner(f)
	Components.stroke(f, Theme.colors.backgroundAccent, 2)
	Components.padding(f, 16)
	Components.list(f, 10)
	return f
end

export type Chip = { button: TextButton, setSelected: (boolean) -> () }

-- Pill toggle used for size pickers and segmented choices.
function Components.chip(text: string, onClick: () -> (), parent: Instance?, width: number?): Chip
	local btn: TextButton = create("TextButton", {
		AutoButtonColor = false,
		Text = text,
		FontFace = Theme.fonts.heading,
		TextSize = 20,
		Size = UDim2.new(0, width or 56, 0, Theme.minTouch),
		Parent = parent,
	})
	Components.corner(btn, UDim.new(1, 0))
	local stroke = Components.stroke(btn, Theme.colors.primary, 2)
	Components.addPressEffect(btn)
	local function setSelected(on: boolean)
		btn.BackgroundColor3 = if on then Theme.colors.primary else Theme.colors.surface
		btn.TextColor3 = if on then Theme.colors.primaryText else Theme.colors.text
		stroke.Transparency = if on then 1 else 0
	end
	setSelected(false)
	btn.Activated:Connect(function()
		if hooks.onPress then
			hooks.onPress()
		end
		onClick()
	end)
	return { button = btn, setSelected = setSelected }
end

export type Toggle = { frame: Frame, set: (boolean) -> () }

-- A settings row: label on the left, switch on the right.
function Components.toggle(text: string, value: boolean, onChange: (boolean) -> (), parent: Instance?, layoutOrder: number?): Toggle
	local row: Frame = create("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, Theme.minTouch + 4),
		LayoutOrder = layoutOrder or 0,
		Parent = parent,
	})
	create("TextLabel", {
		BackgroundTransparency = 1,
		Text = text,
		FontFace = Theme.fonts.body,
		TextSize = Theme.textSize.body,
		TextColor3 = Theme.colors.text,
		TextXAlignment = Enum.TextXAlignment.Left,
		Size = UDim2.new(1, -80, 1, 0),
		Parent = row,
	})
	local track: TextButton = create("TextButton", {
		AutoButtonColor = false,
		Text = "",
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, 0, 0.5, 0),
		Size = UDim2.new(0, 64, 0, 36),
		Parent = row,
	})
	Components.corner(track, UDim.new(1, 0))
	local knob: Frame = create("Frame", {
		BackgroundColor3 = Theme.colors.surface,
		AnchorPoint = Vector2.new(0, 0.5),
		Size = UDim2.new(0, 28, 0, 28),
		Parent = track,
	})
	Components.corner(knob, UDim.new(1, 0))
	local current = value
	local function set(on: boolean, animate: boolean?)
		current = on
		local info = if animate then Theme.tween.normal else TweenInfo.new(0)
		TweenService:Create(track, info, {
			BackgroundColor3 = if on then Theme.colors.good else Theme.colors.surfaceMuted,
		}):Play()
		TweenService:Create(knob, info, {
			Position = if on then UDim2.new(1, -32, 0.5, 0) else UDim2.new(0, 4, 0.5, 0),
		}):Play()
	end
	set(value, false)
	track.Activated:Connect(function()
		if hooks.onPress then
			hooks.onPress()
		end
		set(not current, true)
		onChange(current)
	end)
	return {
		frame = row,
		set = function(on: boolean)
			set(on, false)
		end,
	}
end

-- Full-screen scrolling column used by most screens; returns the content frame to fill.
function Components.page(parent: Instance, maxWidth: number?): (ScrollingFrame, Frame)
	local scroll: ScrollingFrame = create("ScrollingFrame", {
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(1, 1),
		CanvasSize = UDim2.new(0, 0, 0, 0),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollBarThickness = 4,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		Parent = parent,
	})
	local column: Frame = create("Frame", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 0),
		Size = UDim2.new(1, -32, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		Parent = scroll,
	})
	create("UISizeConstraint", { MaxSize = Vector2.new(maxWidth or 520, math.huge), Parent = column })
	create("UIPadding", {
		PaddingTop = UDim.new(0, 24),
		PaddingBottom = UDim.new(0, 32),
		Parent = column,
	})
	Components.list(column, 14)
	return scroll, column
end

return Components
