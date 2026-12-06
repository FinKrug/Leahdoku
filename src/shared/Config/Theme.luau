--!strict
-- Look and feel. Pastel, soft, sticker-book.

local Theme = {}

Theme.colors = {
	background = Color3.fromRGB(255, 244, 248), -- page
	backgroundAccent = Color3.fromRGB(255, 228, 238), -- soft blobs behind content
	surface = Color3.fromRGB(255, 255, 255), -- cards, bars
	surfaceMuted = Color3.fromRGB(247, 238, 243),
	text = Color3.fromRGB(74, 52, 66),
	textMuted = Color3.fromRGB(150, 124, 140),
	primary = Color3.fromRGB(255, 122, 167), -- main buttons
	primaryText = Color3.fromRGB(255, 255, 255),
	secondary = Color3.fromRGB(122, 180, 255),
	good = Color3.fromRGB(92, 196, 130),
	bad = Color3.fromRGB(240, 84, 96),
	heart = Color3.fromRGB(255, 92, 132),
	heartEmpty = Color3.fromRGB(232, 214, 224), -- a lost heart (Shapes.setHeartColor)
	gridLine = Color3.fromRGB(255, 255, 255),
	regionBorder = Color3.fromRGB(178, 132, 158), -- soft mauve outlines
	cross = Color3.fromRGB(120, 96, 112),
	shadow = Color3.fromRGB(196, 150, 176),
}

-- One color per region, soft and clearly different from each other (10 for 10x10).
Theme.regions = {
	Color3.fromRGB(255, 196, 214), -- pink
	Color3.fromRGB(190, 226, 255), -- sky
	Color3.fromRGB(205, 240, 196), -- mint
	Color3.fromRGB(255, 232, 170), -- butter
	Color3.fromRGB(222, 206, 255), -- lilac
	Color3.fromRGB(255, 210, 178), -- peach
	Color3.fromRGB(178, 236, 226), -- aqua
	Color3.fromRGB(246, 196, 240), -- orchid
	Color3.fromRGB(226, 226, 196), -- sage-sand
	Color3.fromRGB(200, 214, 250), -- periwinkle
}

Theme.fonts = {
	title = Font.fromEnum(Enum.Font.FredokaOne),
	heading = Font.fromEnum(Enum.Font.FredokaOne),
	body = Font.new("rbxasset://fonts/families/GothamSSm.json", Enum.FontWeight.Medium),
	bold = Font.new("rbxasset://fonts/families/GothamSSm.json", Enum.FontWeight.Bold),
}

Theme.textSize = {
	title = 44,
	heading = 28,
	body = 18,
	small = 14,
}

Theme.radius = UDim.new(0, 16)
Theme.radiusSmall = UDim.new(0, 10)
Theme.padding = 16
Theme.minTouch = 44 -- every tappable thing is at least this tall on phones

Theme.tween = {
	fast = TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
	normal = TweenInfo.new(0.25, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
	pop = TweenInfo.new(0.32, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
	slow = TweenInfo.new(0.6, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut),
}

return Theme
