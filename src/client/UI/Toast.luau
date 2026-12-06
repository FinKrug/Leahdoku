--!strict
-- A small card that slides down from the top of the screen for a few seconds, over whatever
-- screen is showing. Used for "Leah just solved a 7×7!" pop-ups. Tap it to dismiss early.
--
-- Toast.show(app, { image = "rbxthumb://...", text = "..." })

local TweenService = game:GetService("TweenService")

local Toast = {}

local SHOW_SECONDS = 5
local current: GuiObject? = nil

function Toast.show(app: any, p: { image: string?, text: string })
	local ui = app.ui
	local theme = app.theme
	local colors = theme.colors
	local create = ui.create

	if current then
		current:Destroy()
		current = nil
	end

	local card: TextButton = create("TextButton", {
		Name = "Toast",
		AutoButtonColor = false,
		Text = "",
		BackgroundColor3 = colors.surface,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, -120),
		Size = UDim2.new(1, -32, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		ZIndex = 100,
		Parent = app.root,
	})
	current = card
	create("UISizeConstraint", { MaxSize = Vector2.new(420, math.huge), Parent = card })
	ui.corner(card, UDim.new(0, 18))
	ui.stroke(card, colors.primary, 2)
	ui.padding(card, 12)
	create("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		VerticalAlignment = Enum.VerticalAlignment.Center,
		Padding = UDim.new(0, 12),
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = card,
	})
	if p.image then
		local avatar: ImageLabel = create("ImageLabel", {
			BackgroundColor3 = colors.backgroundAccent,
			Image = p.image,
			Size = UDim2.fromOffset(48, 48),
			ScaleType = Enum.ScaleType.Crop,
			LayoutOrder = 1,
			ZIndex = 101,
			Parent = card,
		})
		ui.corner(avatar, UDim.new(1, 0))
	end
	create("TextLabel", {
		BackgroundTransparency = 1,
		Text = p.text,
		FontFace = theme.fonts.bold,
		TextSize = theme.textSize.body,
		TextColor3 = colors.text,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		Size = UDim2.new(1, if p.image then -60 else 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		LayoutOrder = 2,
		ZIndex = 101,
		Parent = card,
	})

	local function hide()
		if current ~= card then
			return
		end
		current = nil
		local t =
			TweenService:Create(card, theme.tween.normal, { Position = UDim2.new(0.5, 0, 0, -160) })
		t:Play()
		t.Completed:Once(function()
			card:Destroy()
		end)
	end

	TweenService:Create(card, theme.tween.pop, { Position = UDim2.new(0.5, 0, 0, 10) }):Play()
	card.Activated:Connect(hide)
	task.delay(SHOW_SECONDS, hide)
end

return Toast
