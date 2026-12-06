--!strict
-- Small, reusable animations. Every effect only tweens cheap properties (transform, position,
-- size, transparency, color), cleans up the instances it makes, and never leaves connections
-- behind. Looping effects return a stop function.
--
-- Scale-based effects use the object's UIScale (made if missing) and idleBob also uses
-- Rotation, so put pop/shake on a holder frame and idleBob/wave on the image inside it.
--
-- fadeIn / fadeOut also work on Shapes (a CanvasGroup heart fades with GroupTransparency, a
-- FadeParts cross fades each of its bars).

local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Theme = require(Shared:WaitForChild("Config"):WaitForChild("Theme") :: ModuleScript)

local Shapes = require(script.Parent.Parent.UI.Shapes)

local Effects = {}

local function tween(inst: Instance, info: TweenInfo, goal: { [string]: any }): Tween
	local t = TweenService:Create(inst, info, goal)
	t:Play()
	return t
end

-- Resting values captured the first time an effect touches an object, so overlapping effects
-- always return it to the same place instead of drifting.
local basePosition: { [GuiObject]: UDim2 } = setmetatable({}, { __mode = "k" }) :: any
local baseColor: { [GuiObject]: Color3 } = setmetatable({}, { __mode = "k" }) :: any

local function scaleOf(gui: GuiObject): UIScale
	local s = gui:FindFirstChildOfClass("UIScale")
	if s then
		return s
	end
	local made = Instance.new("UIScale")
	made.Parent = gui
	return made
end
Effects.scaleOf = scaleOf

local function restPosition(gui: GuiObject): UDim2
	local p = basePosition[gui]
	if not p then
		p = gui.Position
		basePosition[gui] = p
	end
	return p
end

-- Tells the effects where an object rests (call after moving it yourself, e.g. on relayout).
function Effects.setRestPosition(gui: GuiObject, position: UDim2)
	basePosition[gui] = position
end

-- Scales in from `from` (default 0) with a springy Back ease.
function Effects.pop(gui: GuiObject, from: number?, info: TweenInfo?): Tween
	local s = scaleOf(gui)
	s.Scale = from or 0
	return tween(s, info or Theme.tween.pop, { Scale = 1 })
end

-- Quick squish and spring back, for a press or a bump.
function Effects.squish(gui: GuiObject, amount: number?)
	local s = scaleOf(gui)
	local t = tween(s, TweenInfo.new(0.07, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Scale = amount or 0.85,
	})
	t.Completed:Once(function(state)
		if state == Enum.PlaybackState.Completed then
			tween(s, Theme.tween.pop, { Scale = 1 })
		end
	end)
end

local function transparencyKey(gui: GuiObject): string
	if gui:IsA("TextLabel") or gui:IsA("TextButton") or gui:IsA("TextBox") then
		return "TextTransparency"
	elseif gui:IsA("ImageLabel") or gui:IsA("ImageButton") then
		return "ImageTransparency"
	elseif gui:IsA("CanvasGroup") then
		return "GroupTransparency"
	end
	return "BackgroundTransparency"
end

-- Tweens every bar of a FadeParts shape (Shapes.cross) to `target`. The returned tween runs
-- on the transparent container with the same timing, so callers can wait on its Completed.
local function tweenParts(
	gui: GuiObject,
	parts: { GuiObject },
	info: TweenInfo,
	target: number
): Tween
	for _, p in parts do
		tween(p, info, { BackgroundTransparency = target })
	end
	return tween(gui, info, { BackgroundTransparency = gui.BackgroundTransparency })
end

-- Fades the object's main content (text, image, group, shape bars or background) to `target`
-- (default 0).
function Effects.fadeIn(gui: GuiObject, info: TweenInfo?, target: number?): Tween
	local parts = Shapes.fadeParts(gui)
	if parts then
		Shapes.setTransparency(gui, 1)
		return tweenParts(gui, parts, info or Theme.tween.normal, target or 0)
	end
	local key = transparencyKey(gui);
	(gui :: any)[key] = 1
	return tween(gui, info or Theme.tween.normal, { [key] = target or 0 })
end

-- Fades out; destroys the object afterwards when `destroy` is true.
function Effects.fadeOut(gui: GuiObject, info: TweenInfo?, destroy: boolean?): Tween
	local parts = Shapes.fadeParts(gui)
	local t = if parts
		then tweenParts(gui, parts, info or Theme.tween.fast, 1)
		else tween(gui, info or Theme.tween.fast, { [transparencyKey(gui)] = 1 })
	if destroy then
		t.Completed:Once(function()
			gui:Destroy()
		end)
	end
	return t
end

local SHAKE = { 7, -6, 5, -4, 2, 0 }

-- Quick horizontal jiggle, then back to rest.
function Effects.shake(gui: GuiObject, strength: number?)
	local rest = restPosition(gui)
	local k = strength or 1
	task.spawn(function()
		for _, dx in SHAKE do
			if not gui.Parent then
				return
			end
			local t = tween(gui, TweenInfo.new(0.045, Enum.EasingStyle.Sine), {
				Position = rest + UDim2.fromOffset(dx * k, 0),
			})
			t.Completed:Wait()
		end
		gui.Position = basePosition[gui] or rest
	end)
end

-- Pulses an overlay's background in `color` until the returned function is called.
function Effects.glow(overlay: GuiObject, color: Color3?, strongest: number?): () -> ()
	overlay.BackgroundColor3 = color or Theme.colors.bad
	overlay.BackgroundTransparency = 0.85
	overlay.Visible = true
	local pulse = tween(
		overlay,
		TweenInfo.new(0.55, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
		{ BackgroundTransparency = strongest or 0.45 }
	)
	local stopped = false
	return function()
		if stopped then
			return
		end
		stopped = true
		pulse:Cancel()
		if overlay.Parent then
			tween(overlay, Theme.tween.fast, { BackgroundTransparency = 1 })
		end
	end
end

-- A very subtle endless wobble (rotation plus a hint of breathing scale) with a random phase,
-- so a board full of pieces looks alive without moving in lockstep.
function Effects.idleBob(gui: GuiObject, amount: number?): () -> ()
	local amp = amount or 2.5
	local period = 1.6 + math.random() * 0.8
	local s = scaleOf(gui)
	local rot: Tween? = nil
	local breathe: Tween? = nil
	local stopped = false
	local starter = task.delay(math.random() * period, function()
		if stopped or not gui.Parent then
			return
		end
		gui.Rotation = -amp
		rot = tween(
			gui,
			TweenInfo.new(period, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
			{ Rotation = amp }
		)
		breathe = tween(
			s,
			TweenInfo.new(
				period * 0.75,
				Enum.EasingStyle.Sine,
				Enum.EasingDirection.InOut,
				-1,
				true
			),
			{ Scale = 1.035 }
		)
	end)
	return function()
		if stopped then
			return
		end
		stopped = true
		if coroutine.status(starter) == "suspended" then
			task.cancel(starter)
		end
		if rot then
			rot:Cancel()
		end
		if breathe then
			breathe:Cancel()
		end
		gui.Rotation = 0
		s.Scale = 1
	end
end

export type WaveItem = { gui: GuiObject, distance: number }

-- Win celebration: every item hops up and lands with a bounce, staggered by distance.
-- Returns roughly how long the whole wave takes, in seconds.
function Effects.wave(items: { WaveItem }, stagger: number?, height: number?): number
	local step = stagger or 0.07
	local lift = height or 0.32
	local longest = 0
	for _, item in items do
		local gui = item.gui
		local rest = restPosition(gui)
		local delay = item.distance * step
		longest = math.max(longest, delay)
		task.delay(delay, function()
			if not gui.Parent then
				return
			end
			local up =
				tween(gui, TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
					Position = rest - UDim2.fromScale(0, lift),
				})
			up.Completed:Once(function(state)
				if state == Enum.PlaybackState.Completed and gui.Parent then
					tween(
						gui,
						TweenInfo.new(0.45, Enum.EasingStyle.Bounce, Enum.EasingDirection.Out),
						{
							Position = rest,
						}
					)
				end
			end)
		end)
	end
	return longest + 0.65
end

local HEART_COLORS = { Theme.colors.heart, Theme.colors.primary, Color3.fromRGB(255, 170, 200) }

-- Little hearts fly out from `center` (a position inside `parent`) and fade away.
function Effects.heartBurst(parent: GuiObject, center: UDim2, count: number?, reach: number?)
	local n = count or 16
	local dist = reach or 160
	for i = 1, n do
		local angle = (i / n) * math.pi * 2 + (math.random() - 0.5) * 0.5
		local r = dist * (0.55 + math.random() * 0.55)
		local size = math.random(18, 34)
		local heart = Shapes.heart(HEART_COLORS[(i % #HEART_COLORS) + 1])
		heart.Name = "BurstHeart"
		heart.AnchorPoint = Vector2.new(0.5, 0.5)
		heart.Size = UDim2.fromOffset(size, size)
		heart.Position = center
		heart.Rotation = math.random(-25, 25)
		heart.ZIndex = 50
		heart.Parent = parent
		local duration = 0.7 + math.random() * 0.4
		local info = TweenInfo.new(duration, Enum.EasingStyle.Quart, Enum.EasingDirection.Out)
		tween(heart, info, {
			Position = center + UDim2.fromOffset(math.cos(angle) * r, math.sin(angle) * r),
			Rotation = heart.Rotation + math.random(-40, 40),
		})
		local fade = tween(
			heart,
			TweenInfo.new(
				duration * 0.6,
				Enum.EasingStyle.Quad,
				Enum.EasingDirection.In,
				0,
				false,
				duration * 0.4
			),
			{ GroupTransparency = 1 }
		)
		fade.Completed:Once(function()
			heart:Destroy()
		end)
	end
end

-- Brightens each cell toward white and back, one after another, like light passing over.
function Effects.regionShimmer(cells: { GuiObject }, stagger: number?)
	local step = stagger or 0.035
	for i, cell in cells do
		local base = baseColor[cell]
		if not base then
			base = cell.BackgroundColor3
			baseColor[cell] = base
		end
		task.delay((i - 1) * step, function()
			if not cell.Parent then
				return
			end
			local up =
				tween(cell, TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
					BackgroundColor3 = base:Lerp(Color3.new(1, 1, 1), 0.55),
				})
			up.Completed:Once(function()
				if cell.Parent then
					tween(
						cell,
						TweenInfo.new(0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
						{
							BackgroundColor3 = base,
						}
					)
				end
			end)
		end)
	end
end

-- Tells regionShimmer a cell's resting color (call when you recolor a cell yourself).
function Effects.setRestColor(cell: GuiObject, color: Color3)
	baseColor[cell] = color
end

return Effects
