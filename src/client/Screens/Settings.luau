--!strict
-- Settings: Leahdoku's play style and auto-cross, sound, music, haptics (all games), and a way back to
-- Leahdoku's how-to-play cards. (Each hub game has its own How to play in its lobby.)

local Settings = {}

type Row = { set: (boolean) -> () }

function Settings.new(app: any)
	local ui = app.ui
	local theme = app.theme
	local colors = theme.colors
	local create = ui.create

	local frame: Frame = create("Frame", {
		Name = "Settings",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
	})
	local scroll, column = ui.page(frame, 480)

	-- Top bar.
	local topBar: Frame = create("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 52),
		LayoutOrder = 1,
		Parent = column,
	})
	create("TextLabel", {
		BackgroundTransparency = 1,
		Text = "Settings",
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

	local function note(text: string, parent: Instance, order: number)
		ui.label({
			text = text,
			size = theme.textSize.small,
			color = colors.textMuted,
			align = Enum.TextXAlignment.Left,
			wrap = true,
			parent = parent,
			layoutOrder = order,
		})
	end

	-- A toggle whose whole row is tappable (the switch alone is shorter than a finger).
	local function row(
		text: string,
		parent: Instance,
		order: number,
		onChange: (boolean) -> ()
	): Row
		local value = false
		local toggle = ui.toggle(text, value, function(on: boolean)
			value = on
			onChange(on)
		end, parent, order)
		local hit: TextButton = create("TextButton", {
			Name = "RowHit",
			AutoButtonColor = false,
			BackgroundTransparency = 1,
			Text = "",
			Size = UDim2.new(1, -72, 1, 0),
			ZIndex = 2,
			Parent = toggle.frame,
		})
		hit.Activated:Connect(function()
			app.audio:play("button")
			app.haptics:tap()
			value = not value
			toggle.set(value)
			onChange(value)
		end)
		return {
			set = function(on: boolean)
				value = on
				toggle.set(on)
			end,
		}
	end

	local playCard = ui.card(column, 2)
	ui.label({
		text = "Leahdoku",
		font = theme.fonts.heading,
		size = 22,
		align = Enum.TextXAlignment.Left,
		parent = playCard,
		layoutOrder = 1,
	})
	local classicRow = row("Classic mode (3 hearts)", playCard, 2, function(on: boolean)
		app.data:setSettings({ playStyle = if on then "classic" else "relaxed" })
	end)
	note(
		"Off is relaxed: no hearts, mistakes just glow red. Changes apply to your next puzzle.",
		playCard,
		3
	)
	local autoXRow = row("Auto-cross ×", playCard, 4, function(on: boolean)
		app.data:setSettings({ autoX = on })
	end)
	note("Placing a piece crosses out every cell it rules out.", playCard, 5)

	local feelCard = ui.card(column, 3)
	ui.label({
		text = "Feel",
		font = theme.fonts.heading,
		size = 22,
		align = Enum.TextXAlignment.Left,
		parent = feelCard,
		layoutOrder = 1,
	})
	local soundRow = row("Sound", feelCard, 2, function(on: boolean)
		app.data:setSettings({ sound = on })
		if on then
			app.audio:play("button")
		end
	end)
	local musicRow = row("Music", feelCard, 3, function(on: boolean)
		app.data:setSettings({ music = on }) -- Audio listens and fades it in or out
	end)
	local hapticsRow = row("Haptics", feelCard, 4, function(on: boolean)
		app.data:setSettings({ haptics = on })
		if on then
			app.haptics:tap()
		end
	end)

	ui.button({
		text = "How to play Leahdoku",
		style = "secondary",
		layoutOrder = 4,
		parent = column,
		onClick = function()
			app.router:show("Welcome", { fromSettings = true })
		end,
	})

	ui.label({
		text = "Made with love by Finley ♥",
		size = theme.textSize.small,
		color = colors.textMuted,
		parent = column,
		layoutOrder = 5,
	})

	local screen = { frame = frame }

	function screen.onShow(_self: any, _params: any?)
		local s = app.data.data.settings
		classicRow.set(s.playStyle == "classic")
		autoXRow.set(s.autoX)
		soundRow.set(s.sound)
		musicRow.set(s.music)
		hapticsRow.set(s.haptics)
		scroll.CanvasPosition = Vector2.zero
	end

	function screen.onHide(_self: any) end

	return screen
end

return Settings
