-- Colour and font sets for StatusMenu. Each theme is the same layout in a
-- different material; pick one with StatusMenu.new({ Theme = "Ember" }).
--
-- Fonts are Roblox built-ins only (no uploads needed). CJK stat glyphs fall
-- back to Roblox's own CJK font whatever the theme.

local function font(enum: Enum.Font, weight: Enum.FontWeight?): Font
	return Font.new(Font.fromEnum(enum).Family, weight or Enum.FontWeight.Regular)
end

export type Theme = {
	Name: string,
	Paper: Color3, -- panel ground
	Paper2: Color3, -- the stat well
	Paper3: Color3, -- the selected row
	Ink: Color3, -- main text
	Ink2: Color3, -- secondary text
	Muted: Color3, -- labels
	Faint: Color3, -- hints, disabled text
	Rule: Color3, -- hairlines (drawn with RuleTransparency)
	RuleTransparency: number,
	Accent: Color3, -- the one live button, the selected tab bar
	AccentInk: Color3, -- text on the accent
	Focus: Color3, -- gamepad selection ring
	Dim: Color3, -- screen dim behind the panel
	DimTransparency: number,
	PanelRadius: number,
	WellRadius: number,
	Ramp: { Color3 }, -- one colour per realm, Mortal to Transcendent
	Display: Font, -- realm name, figures
	Body: Font,
	BodyMedium: Font,
}

local Themes: { [string]: Theme } = {}

-- Ember: near-black, cream type, heat only where something is live.
-- The realm ramp runs ash to white heat.
Themes.Ember = {
	Name = "Ember",
	Paper = Color3.fromRGB(20, 14, 12),
	Paper2 = Color3.fromRGB(30, 23, 20),
	Paper3 = Color3.fromRGB(41, 32, 28),
	Ink = Color3.fromRGB(243, 235, 220),
	Ink2 = Color3.fromRGB(219, 207, 190),
	Muted = Color3.fromRGB(184, 167, 150),
	Faint = Color3.fromRGB(127, 112, 100),
	Rule = Color3.fromRGB(243, 235, 220),
	RuleTransparency = 0.88,
	Accent = Color3.fromRGB(255, 110, 24),
	AccentInk = Color3.fromRGB(22, 14, 10),
	Focus = Color3.fromRGB(246, 160, 60),
	Dim = Color3.fromRGB(8, 6, 5),
	DimTransparency = 0.45,
	PanelRadius = 28,
	WellRadius = 16,
	Ramp = {
		Color3.fromRGB(92, 22, 24),
		Color3.fromRGB(140, 30, 32),
		Color3.fromRGB(214, 62, 36),
		Color3.fromRGB(246, 150, 48),
		Color3.fromRGB(255, 214, 122),
		Color3.fromRGB(255, 248, 228),
	},
	Display = font(Enum.Font.Merriweather),
	Body = font(Enum.Font.BuilderSans),
	BodyMedium = font(Enum.Font.BuilderSans, Enum.FontWeight.Medium),
}

-- Plum: warm cellar black, one plum-blossom pink.
Themes.Plum = {
	Name = "Plum",
	Paper = Color3.fromRGB(24, 19, 15),
	Paper2 = Color3.fromRGB(31, 25, 20),
	Paper3 = Color3.fromRGB(43, 35, 29),
	Ink = Color3.fromRGB(243, 234, 218),
	Ink2 = Color3.fromRGB(219, 208, 190),
	Muted = Color3.fromRGB(165, 154, 140),
	Faint = Color3.fromRGB(120, 110, 99),
	Rule = Color3.fromRGB(66, 57, 49),
	RuleTransparency = 0,
	Accent = Color3.fromRGB(232, 160, 148),
	AccentInk = Color3.fromRGB(24, 19, 15),
	Focus = Color3.fromRGB(246, 200, 190),
	Dim = Color3.fromRGB(8, 6, 5),
	DimTransparency = 0.45,
	PanelRadius = 14,
	WellRadius = 12,
	Ramp = {
		Color3.fromRGB(110, 70, 66),
		Color3.fromRGB(150, 96, 90),
		Color3.fromRGB(190, 124, 116),
		Color3.fromRGB(232, 160, 148),
		Color3.fromRGB(242, 196, 186),
		Color3.fromRGB(250, 230, 224),
	},
	Display = font(Enum.Font.Merriweather, Enum.FontWeight.Bold),
	Body = font(Enum.Font.BuilderSans),
	BodyMedium = font(Enum.Font.BuilderSans, Enum.FontWeight.SemiBold),
}

-- Sheet: light paper, umber ink, one terracotta.
Themes.Sheet = {
	Name = "Sheet",
	Paper = Color3.fromRGB(249, 245, 239),
	Paper2 = Color3.fromRGB(242, 236, 228),
	Paper3 = Color3.fromRGB(232, 224, 213),
	Ink = Color3.fromRGB(43, 30, 24),
	Ink2 = Color3.fromRGB(66, 50, 42),
	Muted = Color3.fromRGB(118, 104, 94),
	Faint = Color3.fromRGB(160, 148, 138),
	Rule = Color3.fromRGB(43, 30, 24),
	RuleTransparency = 0.88,
	Accent = Color3.fromRGB(168, 72, 46),
	AccentInk = Color3.fromRGB(252, 247, 240),
	Focus = Color3.fromRGB(168, 72, 46),
	Dim = Color3.fromRGB(8, 6, 5),
	DimTransparency = 0.5,
	PanelRadius = 18,
	WellRadius = 14,
	Ramp = {
		Color3.fromRGB(120, 100, 88),
		Color3.fromRGB(150, 88, 64),
		Color3.fromRGB(168, 72, 46),
		Color3.fromRGB(196, 120, 70),
		Color3.fromRGB(214, 170, 100),
		Color3.fromRGB(232, 210, 160),
	},
	Display = font(Enum.Font.BuilderSans, Enum.FontWeight.Bold),
	Body = font(Enum.Font.BuilderSans),
	BodyMedium = font(Enum.Font.BuilderSans, Enum.FontWeight.Medium),
}

return Themes
