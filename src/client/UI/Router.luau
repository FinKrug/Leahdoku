--!strict
-- Screen switching. Screens are created lazily the first time they are shown.
-- A transition dips to the plain backdrop (a copy of the page background drawn above
-- everything) for ~0.2 s, swaps screens underneath, then lifts while the new screen slides up.
-- Calls to show() during a transition are not dropped: the latest one runs right after.

local TweenService = game:GetService("TweenService")

export type Screen = {
	frame: GuiObject,
	onShow: (self: any, params: any?) -> (),
	onHide: (self: any) -> (),
}

export type ScreenModule = { new: (app: any) -> any }

local FADE_IN = TweenInfo.new(0.08, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local FADE_OUT = TweenInfo.new(0.14, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local SLIDE = TweenInfo.new(0.22, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
local SLIDE_OFFSET = 18

type CoverPart = { inst: GuiObject, prop: string, value: number }

local Router = {}
Router.__index = Router

export type Router = typeof(setmetatable(
	{} :: {
		app: any,
		modules: { [string]: ScreenModule },
		screens: { [string]: Screen },
		current: string?,
		busy: boolean,
		queued: { name: string, params: any? }?,
		cover: ScreenGui?,
		coverParts: { CoverPart },
	},
	Router
))

function Router.new(app: any): Router
	local self = setmetatable({
		app = app,
		modules = {},
		screens = {},
		current = nil :: string?,
		busy = false,
		queued = nil :: { name: string, params: any? }?,
		cover = nil :: ScreenGui?,
		coverParts = {},
	}, Router)
	self:_buildCover()
	return self
end

-- The cover is its own ScreenGui above the app so it also hides the area under the top bar,
-- and it is a copy of the app's "Backdrop" so the dip shows the page background, not a flash.
function Router._buildCover(self: Router)
	local app = self.app
	local playerGui = app.gui and app.gui.Parent
	if not playerGui then
		return
	end
	local cover = Instance.new("ScreenGui")
	cover.Name = "LeahdokuCover"
	cover.ResetOnSpawn = false
	cover.IgnoreGuiInset = true
	cover.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	cover.DisplayOrder = (app.gui.DisplayOrder :: number) + 10
	cover.Enabled = false
	pcall(function()
		(cover :: any).ScreenInsets = Enum.ScreenInsets.None
	end)

	local source = app.backdrop
	local body: Frame
	if source then
		body = source:Clone()
		body.Position = UDim2.fromScale(0, 0)
	else
		body = Instance.new("Frame")
		body.BorderSizePixel = 0
		body.BackgroundColor3 = app.theme.colors.background
	end
	body.Name = "Cover"
	body.Size = UDim2.fromScale(1, 1)
	body.Active = true -- swallow taps for the instant the cover is up
	body.Parent = cover

	local parts: { CoverPart } = {}
	local function track(inst: Instance)
		if inst:IsA("GuiObject") then
			table.insert(parts, {
				inst = inst,
				prop = "BackgroundTransparency",
				value = inst.BackgroundTransparency,
			})
			inst.BackgroundTransparency = 1
		end
		if inst:IsA("ImageLabel") then
			table.insert(
				parts,
				{ inst = inst, prop = "ImageTransparency", value = inst.ImageTransparency }
			)
			inst.ImageTransparency = 1
		end
	end
	track(body)
	for _, d in body:GetDescendants() do
		track(d)
	end

	cover.Parent = playerGui
	self.cover = cover
	self.coverParts = parts
end

-- Tweens every cover part to its resting look (`shown`) or to fully clear.
function Router._fadeCover(self: Router, shown: boolean, info: TweenInfo): Tween?
	local last: Tween? = nil
	for _, part in self.coverParts do
		local target = if shown then part.value else 1
		local t = TweenService:Create(part.inst, info, { [part.prop] = target })
		t:Play()
		last = t
	end
	return last
end

function Router.register(self: Router, name: string, screenModule: ScreenModule)
	self.modules[name] = screenModule
end

function Router._get(self: Router, name: string): Screen?
	local existing = self.screens[name]
	if existing then
		return existing
	end
	local module = self.modules[name]
	if not module then
		warn("[Router] unknown screen: " .. name)
		return nil
	end
	local ok, screenOrErr = pcall(module.new, self.app)
	if not ok then
		warn("[Router] could not build screen " .. name .. ": " .. tostring(screenOrErr))
		return nil
	end
	local screen = screenOrErr :: Screen
	screen.frame.Visible = false
	screen.frame.Parent = self.app.root
	self.screens[name] = screen
	return screen
end

local function waitFor(tween: Tween?, seconds: number)
	if tween and tween.PlaybackState == Enum.PlaybackState.Playing then
		local done = false
		local conn = tween.Completed:Connect(function()
			done = true
		end)
		local start = os.clock()
		while not done and os.clock() - start < seconds + 0.1 do
			task.wait()
		end
		conn:Disconnect()
	end
end

function Router._swap(self: Router, name: string, params: any?)
	local nextScreen = self:_get(name)
	if not nextScreen then
		return
	end
	local oldName = self.current
	if oldName then
		local old = self.screens[oldName]
		if old then
			local ok, err = pcall(old.onHide, old)
			if not ok then
				warn("[Router] " .. oldName .. ":onHide failed: " .. tostring(err))
			end
			old.frame.Visible = false
		end
	end
	self.current = name
	local frame = nextScreen.frame
	local rest = UDim2.fromScale(0, 0)
	frame.Position = UDim2.new(0, 0, 0, SLIDE_OFFSET)
	frame.Visible = true
	local ok, err = pcall(nextScreen.onShow, nextScreen, params)
	if not ok then
		warn("[Router] " .. name .. ":onShow failed: " .. tostring(err))
	end
	TweenService:Create(frame, SLIDE, { Position = rest }):Play()
end

function Router.show(self: Router, name: string, params: any?)
	if self.busy then
		self.queued = { name = name, params = params }
		return
	end
	self.busy = true
	task.spawn(function()
		local nextName: string? = name
		local nextParams: any? = params
		while nextName do
			local cover = self.cover
			local firstShow = self.current == nil
			if cover and not firstShow then
				cover.Enabled = true
				waitFor(self:_fadeCover(true, FADE_IN), FADE_IN.Time)
			end
			self:_swap(nextName, nextParams)
			if cover then
				if firstShow then
					cover.Enabled = false
				else
					waitFor(self:_fadeCover(false, FADE_OUT), FADE_OUT.Time)
					cover.Enabled = false
				end
			end
			local q = self.queued
			self.queued = nil
			if q then
				nextName, nextParams = q.name, q.params
			else
				nextName = nil
			end
		end
		self.busy = false
	end)
end

return Router
