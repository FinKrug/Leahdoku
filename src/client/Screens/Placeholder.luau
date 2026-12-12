--!strict
-- "Coming soon": stands in for a game screen whose module is missing or failed to load, so the
-- hub never breaks. App registers one per missing game (Placeholder.forGame(id)); the generic
-- screen (`Placeholder.new`) reads params.game.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Games = require(
	ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"):WaitForChild("Games") :: ModuleScript
)

local GameShell = require(script.Parent.Parent.UI.GameShell)
local Effects = require(script.Parent.Parent.Game.Effects)

local Placeholder = {}

-- Builds the screen. `fixedId` pins it to one game; otherwise onShow's params.game decides.
-- `why` (a load error) is only printed to the output, never shown to her.
function Placeholder.build(app: any, fixedId: string?, why: string?)
	local ui = app.ui
	local theme = app.theme
	local colors = theme.colors
	local create = ui.create
	if why then
		warn(`[Placeholder] {fixedId or "?"}: {why}`)
	end

	local frame: Frame = create("Frame", {
		Name = "Placeholder",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
	})
	local _, column = ui.page(frame, 440)
	local card = ui.card(column, 1)

	local iconHolder: Frame = create("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 104),
		LayoutOrder = 1,
		Parent = card,
	})
	local nameLabel = ui.label({
		text = "",
		font = theme.fonts.title,
		size = 34,
		color = colors.primary,
		wrap = true,
		parent = card,
		layoutOrder = 2,
	})
	ui.label({
		text = "Coming soon",
		font = theme.fonts.heading,
		size = 24,
		parent = card,
		layoutOrder = 3,
	})
	local blurb = ui.label({
		text = "",
		color = colors.textMuted,
		wrap = true,
		parent = card,
		layoutOrder = 4,
	})
	ui.label({
		text = "This one is still being made, just for you ♥",
		size = theme.textSize.small,
		color = colors.textMuted,
		wrap = true,
		parent = card,
		layoutOrder = 5,
	})

	local currentId: string? = fixedId
	ui.button({
		text = "Back",
		style = "secondary",
		layoutOrder = 6,
		parent = card,
		onClick = function()
			local def = if currentId then Games.byId[currentId] else nil
			if def then
				app.router:show(def.lobby or "GameLobby", { game = def.id })
			else
				app.router:show("Home")
			end
		end,
	})

	local icon: Frame? = nil
	local stopBob: (() -> ())? = nil

	local screen = { frame = frame }

	function screen.onShow(_self: any, params: any?)
		local p = if type(params) == "table" then params else {}
		currentId = fixedId or (if type(p.game) == "string" then p.game else nil)
		local def = if currentId then Games.byId[currentId] else nil
		nameLabel.Text = if def then def.name else "A new game"
		blurb.Text = if def then def.blurb else ""
		if icon then
			icon:Destroy()
		end
		if stopBob then
			stopBob()
		end
		local circle, image = GameShell.iconBadge(app, currentId or "leahdoku", 96)
		circle.AnchorPoint = Vector2.new(0.5, 0.5)
		circle.Position = UDim2.fromScale(0.5, 0.5)
		circle.Parent = iconHolder
		icon = circle
		Effects.pop(circle, 0.5)
		stopBob = Effects.idleBob(image, 6)
	end

	function screen.onHide(_self: any)
		if stopBob then
			stopBob()
			stopBob = nil
		end
	end

	return screen
end

function Placeholder.new(app: any)
	return Placeholder.build(app, nil, nil)
end

-- A screen module for one game (what App registers when the game's module can't be used).
function Placeholder.forGame(id: string, why: string?)
	return {
		new = function(app: any)
			return Placeholder.build(app, id, why)
		end,
	}
end

return Placeholder
