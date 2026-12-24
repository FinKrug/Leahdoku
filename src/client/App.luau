--!strict
-- Builds the shared `app` object (see docs/ARCHITECTURE.md) and the root ScreenGui.
-- The page background lives in its own ScreenGui that ignores the top bar inset so the whole
-- screen is pastel; the app itself respects Roblox's top bar.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Theme = require(Shared:WaitForChild("Config"):WaitForChild("Theme"))
local GameConfig = require(Shared:WaitForChild("Config"):WaitForChild("Game"))
local Games = require(Shared:WaitForChild("Config"):WaitForChild("Games"))

local Client = script.Parent
local Components = require(Client:WaitForChild("UI"):WaitForChild("Components"))
local Router = require(Client.UI:WaitForChild("Router"))
local Toast = require(Client.UI:WaitForChild("Toast"))
local DataClient = require(Client:WaitForChild("Services"):WaitForChild("DataClient"))
local CharacterService = require(Client.Services:WaitForChild("CharacterService"))
local Audio = require(Client.Services:WaitForChild("Audio"))
local Haptics = require(Client.Services:WaitForChild("Haptics"))
local Screens = Client:WaitForChild("Screens")

local create = Components.create

export type App = {
	gui: ScreenGui,
	root: Frame,
	backdrop: Frame, -- the page background (Router copies it for transitions)
	theme: typeof(Theme),
	config: typeof(GameConfig),
	ui: typeof(Components),
	router: Router.Router,
	data: DataClient.DataClient,
	characters: CharacterService.CharacterService,
	audio: Audio.Audio,
	haptics: Haptics.Haptics,
	isPhone: boolean,
	games: typeof(Games), -- the hub's game registry (Config/Games)
	gameModule: (id: string) -> any?, -- a game's screen module (Screens/Games/<screen>), or nil
}

local App = {}

-- Soft glowing circle: three stacked discs, more transparent toward the edge.
local function blob(
	parent: Instance,
	color: Color3,
	center: UDim2,
	size: number,
	drift: Vector2,
	seconds: number
)
	local holder: Frame = create("Frame", {
		Name = "Blob",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = center,
		Size = UDim2.fromScale(size, size),
		SizeConstraint = Enum.SizeConstraint.RelativeYY,
		Parent = parent,
	})
	for i, layer in { { 1, 0.78 }, { 0.78, 0.62 }, { 0.56, 0.48 } } do
		local disc = create("Frame", {
			Name = "Layer" .. i,
			BackgroundColor3 = color,
			BackgroundTransparency = layer[2],
			BorderSizePixel = 0,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromScale(layer[1], layer[1]),
			Parent = holder,
		})
		Components.corner(disc, UDim.new(1, 0))
	end
	local info = TweenInfo.new(seconds, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true)
	local target = center + UDim2.fromScale(drift.X, drift.Y)
	TweenService:Create(holder, info, { Position = target }):Play()
end

local function buildBackdrop(parent: Instance): Frame
	local frame: Frame = create("Frame", {
		Name = "Backdrop",
		BackgroundColor3 = Theme.colors.background,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(1, 1),
		ClipsDescendants = true,
		Parent = parent,
	})
	local accent = Theme.colors.backgroundAccent
	local lilac = Theme.regions[5]:Lerp(Theme.colors.background, 0.45)
	local sky = Theme.regions[2]:Lerp(Theme.colors.background, 0.5)
	blob(frame, accent, UDim2.fromScale(0.05, 0.08), 0.62, Vector2.new(0.04, 0.03), 9)
	blob(frame, lilac, UDim2.fromScale(1.0, 0.42), 0.55, Vector2.new(-0.05, 0.04), 11)
	blob(frame, accent, UDim2.fromScale(0.15, 0.95), 0.7, Vector2.new(0.05, -0.03), 13)
	blob(frame, sky, UDim2.fromScale(0.9, 0.02), 0.32, Vector2.new(-0.03, 0.03), 8)
	return frame
end

local function detectPhone(): boolean
	local camera = workspace.CurrentCamera
	local start = os.clock()
	while (not camera or camera.ViewportSize.X <= 1) and os.clock() - start < 3 do
		task.wait()
		camera = workspace.CurrentCamera
	end
	local width = if camera then camera.ViewportSize.X else 1000
	return width < 700 or (UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled)
end

-- Shown while the save loads (usually a moment; up to ~25 s if the server is slow).
local function loadingLabel(parent: Instance): TextLabel
	local label = Components.label({
		text = "Loading your puzzles…",
		font = Theme.fonts.heading,
		size = Theme.textSize.heading,
		color = Theme.colors.textMuted,
		parent = parent,
	})
	label.AnchorPoint = Vector2.new(0.5, 0.5)
	label.Position = UDim2.fromScale(0.5, 0.5)
	local info = TweenInfo.new(0.9, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true)
	TweenService:Create(label, info, { TextTransparency = 0.6 }):Play()
	return label
end

-- "Leah finished today's Zip in 1:42! ♥": the pop-up text for a partner's result.
local function partnerToastText(info: any): string
	local name = if type(info.name) == "string" then info.name else "Your person"
	local time = if type(info.time) == "number" then math.max(0, math.floor(info.time)) else nil
	local timeText = if time then " in " .. Games.formatTime(time) else ""
	local def = if type(info.game) == "string" then Games.byId[info.game] else nil
	if def and def.id ~= "leahdoku" then
		local which = if type(info.daily) == "string"
			then `today's {def.name}`
			else `a round of {def.name}`
		if def.id == "samebrain" then
			-- No solve time here: it's about comparing answers.
			return `{name} played {which}. Compare your brains! ♥`
		end
		if info.won == false then
			return `{name} gave {which} a try ♥`
		end
		if def.scoreLabel and type(info.score) == "number" then
			local result = Games.describeResult(def, {
				time = time or 0,
				won = true,
				score = math.floor(info.score),
			})
			return `{name} finished {which}: {result} ♥`
		end
		return `{name} finished {which}{timeText}! ♥`
	end
	-- Leahdoku (game nil or "leahdoku"): the original messages.
	local size = if type(info.size) == "number" then info.size else nil
	if type(info.daily) == "string" then
		return `{name} just finished today's daily puzzle{timeText}! ♥`
	elseif size then
		local level = if type(info.difficulty) == "string" then ` ({info.difficulty})` else ""
		return `{name} just solved a {size}×{size}{level}{timeText} ♥`
	end
	return `{name} just solved a puzzle ♥`
end

-- Used only if Screens/Game fails to load, so the menus still work and explain why.
local function brokenGameScreen(message: string)
	return {
		new = function(app: any)
			local frame: Frame = create("Frame", {
				Name = "GameUnavailable",
				BackgroundTransparency = 1,
				Size = UDim2.fromScale(1, 1),
			})
			local _, column = Components.page(frame)
			local card = Components.card(column, 1)
			Components.label({
				text = "The puzzle board couldn't load",
				font = Theme.fonts.heading,
				size = Theme.textSize.heading,
				wrap = true,
				parent = card,
				layoutOrder = 1,
			})
			Components.label({
				text = message,
				size = Theme.textSize.small,
				color = Theme.colors.textMuted,
				wrap = true,
				parent = card,
				layoutOrder = 2,
			})
			Components.button({
				text = "Back",
				onClick = function()
					app.router:show("LeahdokuLobby")
				end,
				parent = card,
				layoutOrder = 3,
			})
			return {
				frame = frame,
				onShow = function() end,
				onHide = function() end,
			}
		end,
	}
end

function App.new(): App
	local player = Players.LocalPlayer
	local playerGui = player:WaitForChild("PlayerGui")

	local backGui: ScreenGui = create("ScreenGui", {
		Name = "LeahdokuBackdrop",
		ResetOnSpawn = false,
		IgnoreGuiInset = true,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = 0,
	})
	pcall(function()
		(backGui :: any).ScreenInsets = Enum.ScreenInsets.None
	end)
	local backdrop = buildBackdrop(backGui)
	backGui.Parent = playerGui

	local gui: ScreenGui = create("ScreenGui", {
		Name = "Leahdoku",
		ResetOnSpawn = false,
		IgnoreGuiInset = false,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = 1,
	})
	local root: Frame = create("Frame", {
		Name = "Root",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Parent = gui,
	})
	gui.Parent = playerGui

	local loading = loadingLabel(root)
	local isPhone = detectPhone()
	local data = DataClient.new()
	loading:Destroy()

	local app = {
		gui = gui,
		root = root,
		backdrop = backdrop,
		theme = Theme,
		config = GameConfig,
		ui = Components,
		data = data,
		isPhone = isPhone,
	} :: any

	app.characters = CharacterService.new(data)
	app.characters:preload()
	app.audio = Audio.new(app)
	app.audio:updateMusic()
	data:onSettingsChanged(function()
		app.audio:updateMusic()
	end)
	app.haptics = Haptics.new(app)
	Components.setPressHook(function()
		app.audio:play("button")
		app.haptics:tap()
	end)

	local router = Router.new(app)
	app.router = router
	app.games = Games
	router:register("Welcome", require(Screens:WaitForChild("Welcome")) :: any)
	router:register("Home", require(Screens:WaitForChild("Home")) :: any)
	router:register("Characters", require(Screens:WaitForChild("Characters")) :: any)
	router:register("Settings", require(Screens:WaitForChild("Settings")) :: any)
	router:register("LeahdokuLobby", require(Screens:WaitForChild("LeahdokuLobby")) :: any)
	router:register("GameLobby", require(Screens:WaitForChild("GameLobby")) :: any)
	local Placeholder = require(Screens:WaitForChild("Placeholder")) :: any
	router:register("Placeholder", Placeholder)

	-- Hub games: Screens/Games/<screen>.luau, required the first time it's needed (in a pcall,
	-- so a broken or missing game shows "Coming soon" instead of breaking the hub).
	local gamesFolder = Screens:WaitForChild("Games", 3)
	local gameModules: { [string]: any } = {} -- id -> module, or false
	function app.gameModule(id: string): any?
		local cached = gameModules[id]
		if cached ~= nil then
			return if cached then cached else nil
		end
		local def = Games.byId[id]
		local inst = if def and gamesFolder and id ~= "leahdoku"
			then gamesFolder:FindFirstChild(def.screen)
			else nil
		local module: any = false
		if inst and inst:IsA("ModuleScript") then
			local ok, result = pcall(require, inst)
			if ok and type(result) == "table" and type(result.new) == "function" then
				module = result
			else
				warn(`[App] game screen {def and def.screen} failed to load: {result}`)
			end
		end
		gameModules[id] = module
		return if module then module else nil
	end
	for _, def in Games.list do
		if def.id ~= "leahdoku" then
			local id = def.id
			router:register(def.screen, {
				new = function(a: any)
					local module = app.gameModule(id)
					if module == nil then
						return Placeholder.build(a, id, nil)
					end
					local ok, screen = pcall(module.new, a)
					if ok and type(screen) == "table" and typeof(screen.frame) == "Instance" then
						return screen
					end
					return Placeholder.build(a, id, `{def.screen}.new failed: {screen}`)
				end,
			})
		end
	end

	local gameModule = Screens:WaitForChild("Game", 10)
	local ok, gameScreen = false, nil :: any
	if gameModule then
		ok, gameScreen = pcall(require, gameModule)
	end
	if ok and type(gameScreen) == "table" then
		router:register("Game", gameScreen)
	else
		local why = if gameModule then tostring(gameScreen) else "Screens/Game is missing."
		warn("[App] Game screen failed to load: " .. why)
		router:register("Game", brokenGameScreen(why) :: any)
	end

	-- The other player finished something while we're both playing: a little pop-up, any screen.
	data:onPartnerSolved(function(info: any)
		local text = partnerToastText(info)
		local image = if type(info.userId) == "number"
			then "rbxthumb://type=AvatarHeadShot&id="
				.. string.format("%d", info.userId)
				.. "&w=150&h=150"
			else nil
		Toast.show(app, { image = image, text = text })
		app.haptics:tap()
	end)

	return app :: App
end

return App
