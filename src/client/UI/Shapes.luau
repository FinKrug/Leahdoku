--!strict
-- Soft, cute shapes built from Frames and UICorner (Roblox UI has no paths, and our fonts draw
-- ✕ and ♥ as plain or missing glyphs). Every part uses Scale sizes, so a shape grows and shrinks
-- with whatever box you give it; a UIAspectRatioConstraint keeps it square.
--
-- Shapes.heart(color: Color3): CanvasGroup
--   A puffy heart that fills its box. Size 1x1 (scale), AnchorPoint and Position 0.5 by
--   default; the caller sets Size / Position / AnchorPoint / LayoutOrder / ZIndex / Parent,
--   e.g. heart.Size = UDim2.fromOffset(26, 26). The heart itself spans about 85% of the box.
--   It is a CanvasGroup, so fade it as one piece with GroupTransparency (no seams where the
--   parts overlap) and tween Rotation / Position / UIScale on it like any GuiObject.
--
-- Shapes.setHeartColor(heart: CanvasGroup, color: Color3, info: TweenInfo?)
--   Recolors the heart's body (the white highlight stays white). With `info` it tweens.
--   A muted, low-saturation color (e.g. Theme.colors.heartEmpty or textMuted, for a lost
--   heart) also dims the highlight so an empty heart looks flat instead of shiny.
--
-- Shapes.cross(color: Color3): Frame
--   A rounded ✕: two pill bars rotated +45 / -45 degrees in a transparent, square container
--   (Size 1x1 scale, AnchorPoint and Position 0.5, so it fills and centers in its parent).
--   The container has attribute FadeParts = true: its transparency lives on the bars.
--
-- Shapes.check(color: Color3): Frame
--   A rounded ✓ built like the cross (two pill bars, FadeParts container that fills its parent).
--
-- Shapes.setTransparency(gui: GuiObject, t: number)
--   Sets how see-through a shape is: GroupTransparency for a CanvasGroup (heart), every bar's
--   BackgroundTransparency for a FadeParts container (cross). Other GuiObjects get their main
--   transparency (text, image or background).
--
-- Shapes.fadeParts(gui: GuiObject): { GuiObject }?
--   The parts that carry a FadeParts container's transparency, or nil for any other object.
--   Effects.fadeIn / fadeOut use it, so those work on crosses too.

local TweenService = game:GetService("TweenService")

local Shapes = {}

local BODY = "HeartBody" -- attribute on the colored parts of a heart
local HIGHLIGHT = "HeartHighlight"
local FADE_PARTS = "FadeParts"

local HIGHLIGHT_SHINY = 0.35
local HIGHLIGHT_FLAT = 0.72

local function part(name: string, parent: Instance, color: Color3): Frame
	local f = Instance.new("Frame")
	f.Name = name
	f.BackgroundColor3 = color
	f.BackgroundTransparency = 0
	f.BorderSizePixel = 0
	f.AnchorPoint = Vector2.new(0.5, 0.5)
	f.Parent = parent
	return f
end

local function corner(parent: Instance, radius: UDim)
	local c = Instance.new("UICorner")
	c.CornerRadius = radius
	c.Parent = parent
end

local function square(parent: Instance)
	local aspect = Instance.new("UIAspectRatioConstraint")
	aspect.AspectRatio = 1
	aspect.AspectType = Enum.AspectType.FitWithinMaxSize
	aspect.DominantAxis = Enum.DominantAxis.Width
	aspect.Parent = parent
end

local function highlightTransparency(color: Color3): number
	local _, saturation, _ = color:ToHSV()
	return if saturation < 0.3 then HIGHLIGHT_FLAT else HIGHLIGHT_SHINY
end

---------------------------------------------------------------------------------------------
-- Heart

-- Classic construction in a unit box: a rounded square turned 45 degrees for the point, and
-- two circles sitting on its upper sides (each centered on a side's midpoint, diameter equal
-- to the side) for the lobes.
function Shapes.heart(color: Color3): CanvasGroup
	local group = Instance.new("CanvasGroup")
	group.Name = "Heart"
	group.BackgroundTransparency = 1
	group.BorderSizePixel = 0
	group.AnchorPoint = Vector2.new(0.5, 0.5)
	group.Position = UDim2.fromScale(0.5, 0.5)
	group.Size = UDim2.fromScale(1, 1)
	group.GroupTransparency = 0
	square(group)

	local point = part("Point", group, color)
	point.Position = UDim2.fromScale(0.5, 0.536)
	point.Size = UDim2.fromScale(0.5, 0.5)
	point.Rotation = 45
	point:SetAttribute(BODY, true)
	corner(point, UDim.new(0.15, 0)) -- softens the bottom tip

	for _, x in { 0.323, 0.677 } do
		local lobe = part(if x < 0.5 then "LobeLeft" else "LobeRight", group, color)
		lobe.Position = UDim2.fromScale(x, 0.359)
		lobe.Size = UDim2.fromScale(0.5, 0.5)
		lobe:SetAttribute(BODY, true)
		corner(lobe, UDim.new(1, 0))
	end

	local shine = part("Highlight", group, Color3.new(1, 1, 1))
	shine.Position = UDim2.fromScale(0.31, 0.33)
	shine.Size = UDim2.fromScale(0.16, 0.09)
	shine.Rotation = -35
	shine.BackgroundTransparency = highlightTransparency(color)
	shine.ZIndex = 2
	shine:SetAttribute(HIGHLIGHT, true)
	corner(shine, UDim.new(1, 0))

	return group
end

function Shapes.setHeartColor(heart: CanvasGroup, color: Color3, info: TweenInfo?)
	for _, child in heart:GetChildren() do
		if not child:IsA("GuiObject") then
			continue
		end
		local goal: { [string]: any }? = nil
		if child:GetAttribute(BODY) then
			goal = { BackgroundColor3 = color }
		elseif child:GetAttribute(HIGHLIGHT) then
			goal = { BackgroundTransparency = highlightTransparency(color) }
		end
		if goal then
			if info then
				TweenService:Create(child, info, goal):Play()
			else
				for key, value in goal do
					(child :: any)[key] = value
				end
			end
		end
	end
end

---------------------------------------------------------------------------------------------
-- Cross

function Shapes.cross(color: Color3): Frame
	local box = Instance.new("Frame")
	box.Name = "Cross"
	box.BackgroundTransparency = 1
	box.BorderSizePixel = 0
	box.AnchorPoint = Vector2.new(0.5, 0.5)
	box.Position = UDim2.fromScale(0.5, 0.5)
	box.Size = UDim2.fromScale(1, 1)
	box:SetAttribute(FADE_PARTS, true)
	square(box)

	for _, angle in { 45, -45 } do
		local bar = part("Bar", box, color)
		bar.Position = UDim2.fromScale(0.5, 0.5)
		bar.Size = UDim2.fromScale(0.58, 0.12)
		bar.Rotation = angle
		corner(bar, UDim.new(1, 0))
	end

	return box
end

---------------------------------------------------------------------------------------------
-- Check

function Shapes.check(color: Color3): Frame
	local box = Instance.new("Frame")
	box.Name = "Check"
	box.BackgroundTransparency = 1
	box.BorderSizePixel = 0
	box.AnchorPoint = Vector2.new(0.5, 0.5)
	box.Position = UDim2.fromScale(0.5, 0.5)
	box.Size = UDim2.fromScale(1, 1)
	box:SetAttribute(FADE_PARTS, true)
	square(box)

	-- Short leg from (0.22, 0.53) down to the joint at (0.42, 0.72), long leg up to (0.79, 0.3).
	local short = part("Short", box, color)
	short.Position = UDim2.fromScale(0.32, 0.625)
	short.Size = UDim2.fromScale(0.34, 0.13)
	short.Rotation = 45
	corner(short, UDim.new(1, 0))

	local long = part("Long", box, color)
	long.Position = UDim2.fromScale(0.605, 0.51)
	long.Size = UDim2.fromScale(0.62, 0.13)
	long.Rotation = -48
	corner(long, UDim.new(1, 0))

	return box
end

---------------------------------------------------------------------------------------------
-- Transparency

function Shapes.fadeParts(gui: GuiObject): { GuiObject }?
	if not gui:GetAttribute(FADE_PARTS) then
		return nil
	end
	local parts: { GuiObject } = {}
	for _, child in gui:GetChildren() do
		if child:IsA("GuiObject") then
			table.insert(parts, child)
		end
	end
	return parts
end

function Shapes.setTransparency(gui: GuiObject, t: number)
	local parts = Shapes.fadeParts(gui)
	if parts then
		for _, p in parts do
			p.BackgroundTransparency = t
		end
	elseif gui:IsA("CanvasGroup") then
		gui.GroupTransparency = t
	elseif gui:IsA("TextLabel") or gui:IsA("TextButton") or gui:IsA("TextBox") then
		(gui :: any).TextTransparency = t
	elseif gui:IsA("ImageLabel") or gui:IsA("ImageButton") then
		(gui :: any).ImageTransparency = t
	else
		gui.BackgroundTransparency = t
	end
end

return Shapes
