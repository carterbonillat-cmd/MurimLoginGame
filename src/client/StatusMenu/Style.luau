-- Colours, fonts and layout sizes for StatusMenu: cream paper, dark ink, gold brush.
-- Gold is only for brush shapes (glyph, edge, hold bar, realm path), never for
-- text: gold text on cream is too faint to read.

local function font(enum: Enum.Font, weight: Enum.FontWeight?): Font
	return Font.new(Font.fromEnum(enum).Family, weight or Enum.FontWeight.Regular)
end

local Style = {
	Paper = Color3.fromRGB(245, 237, 220), -- the sheet
	Ink = Color3.fromRGB(38, 28, 20), -- main text
	Ink2 = Color3.fromRGB(78, 62, 46), -- secondary text
	Muted = Color3.fromRGB(122, 106, 88), -- labels
	Faint = Color3.fromRGB(150, 136, 118), -- hints, side tabs
	Line = Color3.fromRGB(38, 28, 20), -- hairlines, drawn at LineTransparency
	LineTransparency = 0.85,
	Gold = Color3.fromRGB(190, 142, 44), -- brush strokes and the glyph
	GoldIdleTransparency = 0.78, -- the hold bar before you hold
	Dim = Color3.fromRGB(10, 8, 7), -- over the world
	DimTransparency = 0.75,
	WorldBlur = 4,

	Serif = font(Enum.Font.Garamond), -- names, figures, the realm
	SerifMedium = font(Enum.Font.Garamond, Enum.FontWeight.Medium),
	Body = font(Enum.Font.BuilderSans),
	BodyMedium = font(Enum.Font.BuilderSans, Enum.FontWeight.Medium),
	BodyBold = font(Enum.Font.BuilderSans, Enum.FontWeight.SemiBold),

	HoldSeconds = 0.6, -- how long to hold for one point; holding on repeats

	-- Logical sizes; a UIScale fits them to the screen. Compact is for phones
	-- held sideways (short screens).
	Layouts = {
		Wide = {
			DesignH = 720, W = 540, Pad = 44,
			TabsY = 24, TabSize = 28, TabSideSize = 15,
			RealmY = 92,
			FocusY = 158, NameSize = 52, ShowFlavour = true, NumY = 116, NumSize = 96, HoldY = 226,
			GlyphSize = 200, GlyphY = -24,
			OthersY = 452, OthersGap = 30, OthersGlyph = 34,
			PathBottom = 68, ShowHints = true,
		},
		Compact = {
			DesignH = 390, W = 480, Pad = 28,
			TabsY = 14, TabSize = 26, TabSideSize = 14,
			RealmY = 56,
			FocusY = 92, NameSize = 34, ShowFlavour = false, NumY = 44, NumSize = 52, HoldY = 130,
			GlyphSize = 96, GlyphY = 14,
			OthersY = 262, OthersGap = 22, OthersGlyph = 26,
			PathBottom = 18, ShowHints = false,
		},
	},
}

return Style
