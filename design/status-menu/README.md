# The new Status menu

A cream scroll that slides in from the left. One stat is in focus; hold to temper it.

![The menu on PC](../mockups/roblox/v6-desktop.png)

## Quickest way to see it (no git, no Rojo)

1. In Studio, right-click **StarterPlayer → StarterPlayerScripts** and choose **Insert from File…**
2. Pick `design/status-menu/StatusMenu.rbxmx` (download it from the branch on GitHub if it isn't on your computer).
3. You now have a folder **StatusMenuPackage** with the preview LocalScript and the StatusMenu module inside.
4. Press **Play**, click into the game, press **K**. On a phone or in mobile emulation, tap the **Stats** button.

J still opens your old menu; the new one is on K until you decide to switch.

## What it needs from your game

The menu looks for these by name. If one is missing it waits forever and never appears, and Output shows an "Infinite yield possible" warning naming the missing thing.

| Needs | Where | Used for |
| --- | --- | --- |
| ModuleScript `StatConfig` | ReplicatedStorage → Shared | realms, stat formulas |
| Folder `SystemRemotes` | ReplicatedStorage | holds the remotes below |
| RemoteEvent `SyncProfile` | ReplicatedStorage → SystemRemotes | the server sends your profile |
| RemoteEvent `AllocateStat` | ReplicatedStorage → SystemRemotes | spending a point: `(statName, 1)` |
| RemoteEvent `RequestProfile` | ReplicatedStorage → SystemRemotes | optional; asks the server to resend the profile |

The repo's server script creates all of these. If your live place uses different names, tell me and I'll match them.

## Controls

| Action | Keyboard and mouse | Controller | Touch |
| --- | --- | --- | --- |
| Open or close | K | B closes | Stats button, Close |
| Temper (spend 1 point) | hold Space, or hold the stat | hold A | hold the stat |
| Keep spending | keep holding (one point every 0.6 s) | keep holding | keep holding |
| Choose a stat | 1 to 4, or click it | d-pad | tap it |
| Other tabs | Q / E | LB / RB | tap the tab name |

While the menu is open, Space, 1 to 4, Q and E belong to the menu, so you won't jump or fire skills by accident. The other tabs fire `menu.TabRequested(tabName)`; the preview script just prints it for now.

## Brush images (optional, for the full look)

Without these the menu works but shows plain bars and plain characters. With them it gets the gold brush glyphs, rough edge, brushed hold bar and paper grain.

1. Upload the 7 PNGs in `design/roblox-assets/` as decals (Creator Hub or Studio's Asset Manager).
2. Paste each `rbxassetid://…` into the **Assets** module.

| File | Goes in |
| --- | --- |
| glyph-strength.png (力) | `Glyphs.Strength` |
| glyph-agility.png (速) | `Glyphs.Agility` |
| glyph-stamina.png (体) | `Glyphs.Stamina` |
| glyph-intelligence.png (神) | `Glyphs.Intelligence` |
| edge-stroke.png | `EdgeStroke` |
| hold-stroke.png | `HoldStroke` |
| grain.png | `PaperGrain` |

## Changing things

- **Colours, fonts, sizes, hold speed:** the **Style** module.
- **Flavour lines** ("Your strikes land heavier."): the `STATS` table near the top of **StatusMenu**.
- **Open it with J instead of K:** in **StatusMenuPreview**, change `Enum.KeyCode.K` to `Enum.KeyCode.J` and `"K"` to `"J"`, and stop your old menu from opening on J.

## Files

In Studio the layout is:

```
StarterPlayerScripts
  StatusMenuPackage (Folder)
    StatusMenuPreview (LocalScript)
    StatusMenu (ModuleScript)
      Style (ModuleScript)
      Assets (ModuleScript)
```

In the repo they are `src/client/StatusMenuPreview.client.luau` and `src/client/StatusMenu/` (`init.luau`, `Style.luau`, `Assets.luau`).

### StatusMenuPreview (LocalScript)

```lua
-- Preview of the redesigned Status screen, opened with K so it does not fight
-- the current menu on J. Once you are happy with it, open StatusMenu from the
-- menu's own J handler instead and delete this script.

local ContextActionService = game:GetService("ContextActionService")

local StatusMenu = require(script.Parent:WaitForChild("StatusMenu"))

local menu = StatusMenu.new({ ToggleKeyLabel = "K" })

-- The other tabs still live in the current menu; say which one was asked for.
menu.TabRequested:Connect(function(tabName)
	print("[StatusMenu] tab requested:", tabName)
end)

ContextActionService:BindAction("StatusMenuPreviewToggle", function(_, state)
	if state == Enum.UserInputState.Begin then
		menu:Toggle()
	end
	return Enum.ContextActionResult.Sink
end, true, Enum.KeyCode.K)
ContextActionService:SetTitle("StatusMenuPreviewToggle", "Stats")
```

### StatusMenu (ModuleScript)

```lua
-- StatusMenu: the Status screen of the cultivation menu, as a cream scroll that
-- slides in from the left with the world still visible beside it.
--
-- One stat is in focus at a time. Hold to temper it: Space, the A button, or
-- press and hold the stat with mouse or touch. Holding on keeps spending, one
-- point per HoldSeconds. 1-4 (or the d-pad) choose a stat; Q/E (or LB/RB) ask
-- for the neighbouring tabs through TabRequested.
--
-- Reads the profile from SystemRemotes.SyncProfile and spends through
-- SystemRemotes.AllocateStat(statName, 1).
--
--   local StatusMenu = require(script.StatusMenu)
--   local menu = StatusMenu.new({ ToggleKeyLabel = "J" })
--   menu:Toggle()
--   menu.TabRequested:Connect(function(tabName) ... end)

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local GuiService = game:GetService("GuiService")
local TweenService = game:GetService("TweenService")
local RunService = game:GetService("RunService")
local Lighting = game:GetService("Lighting")
local ContextActionService = game:GetService("ContextActionService")

local StatConfig = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("StatConfig"))
local Style = require(script:WaitForChild("Style"))
local Assets = require(script:WaitForChild("Assets"))

local Remotes = ReplicatedStorage:WaitForChild("SystemRemotes")
local SyncProfileEvent = Remotes:WaitForChild("SyncProfile") :: RemoteEvent
local AllocateStatEvent = Remotes:WaitForChild("AllocateStat") :: RemoteEvent
-- Asks the server to resend the profile; optional, for servers without it.
local RequestProfileEvent = Remotes:WaitForChild("RequestProfile", 10) :: RemoteEvent?

local TABS = { "Status", "Martial arts", "World and sect", "Gear", "Forge", "Bounties", "Path", "Rankings", "Social" }

local STATS = {
	{ Name = "Strength", Glyph = "力", Flavour = "Your strikes land heavier." },
	{ Name = "Agility", Glyph = "速", Flavour = "Lighter steps, higher leaps." },
	{ Name = "Stamina", Glyph = "体", Flavour = "A body that endures." },
	{ Name = "Intelligence", Glyph = "神", Flavour = "A deeper Qi sea, quicker arts." },
}

-- Short names for the realm path, in StatConfig.Realms order.
local REALM_SHORT = { "Mortal", "Qi Condensation", "Foundation", "Core Formation", "Nascent Soul", "Transcendent" }

local NUMBER_KEYS = { Enum.KeyCode.One, Enum.KeyCode.Two, Enum.KeyCode.Three, Enum.KeyCode.Four }

local function hex(c: Color3): string
	return string.format("#%02x%02x%02x", math.floor(c.R * 255 + 0.5), math.floor(c.G * 255 + 0.5), math.floor(c.B * 255 + 0.5))
end

local function round1(x: number): string
	return tostring(math.floor(x * 10 + 0.5) / 10)
end

local function make(className: string, props: { [string]: any }, children: { Instance }?): any
	local inst = Instance.new(className)
	for k, v in props do
		if k ~= "Parent" then
			(inst :: any)[k] = v
		end
	end
	if children then
		for _, child in children do
			child.Parent = inst
		end
	end
	if props.Parent then
		inst.Parent = props.Parent
	end
	return inst
end

local function list(direction: Enum.FillDirection, padding: number, vertical: Enum.VerticalAlignment?): UIListLayout
	return make("UIListLayout", {
		FillDirection = direction,
		Padding = UDim.new(0, padding),
		SortOrder = Enum.SortOrder.LayoutOrder,
		VerticalAlignment = vertical or Enum.VerticalAlignment.Center,
	})
end

local function reducedMotion(): boolean
	local ok, value = pcall(function()
		return (GuiService :: any).ReducedMotionEnabled
	end)
	return ok and value == true
end

local function inputKind(): string
	local t = UserInputService:GetLastInputType()
	if t == Enum.UserInputType.Touch then
		return "Touch"
	elseif t.Name:sub(1, 7) == "Gamepad" then
		return "Gamepad"
	end
	return "Keyboard"
end

-- What a stat does, as label/value pairs, from the real formulas.
local function effects(statName: string, d: any): { { string } }
	if statName == "Strength" then
		return { { "Physical damage", tostring(d.PhysicalDamage) } }
	elseif statName == "Agility" then
		return { { "Walk speed", round1(d.WalkSpeed) }, { "jump", round1(d.JumpPower) } }
	elseif statName == "Stamina" then
		return { { "Max HP", tostring(d.MaxHP) } }
	else
		return {
			{ "Max Qi", tostring(d.MaxQi) },
			{ "cooldowns", tostring(math.floor(d.CooldownReduction * 100 + 0.5)) .. "% shorter" },
		}
	end
end

local function withStat(profile: any, statName: string, add: number): any
	local copy = table.clone(profile)
	copy.Stats = table.clone(profile.Stats)
	copy.Stats[statName] += add
	return copy
end

local StatusMenu = {}
StatusMenu.__index = StatusMenu

function StatusMenu.new(options: { ToggleKeyLabel: string? }?)
	local self = setmetatable({}, StatusMenu)
	self.ToggleKeyLabel = (options and options.ToggleKeyLabel) or "J"
	self.Profile = nil
	self.Selected = 1
	self.Pending = false
	self.IsOpen = false
	self.Holding = false
	self.HoldConnection = nil
	self.Layout = Style.Layouts.Wide
	self.Connections = {}
	self.TabRequestedEvent = Instance.new("BindableEvent")
	self.TabRequested = self.TabRequestedEvent.Event

	self:_build()
	self:_bind()
	if RequestProfileEvent then
		RequestProfileEvent:FireServer()
	end
	return self
end

-- Building ---------------------------------------------------------------------

function StatusMenu:_text(props: { [string]: any }, className: string?): any
	local base = {
		BackgroundTransparency = 1,
		FontFace = Style.Body,
		TextColor3 = Style.Ink,
		TextSize = 14,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Center,
	}
	for k, v in props do
		base[k] = v
	end
	return make(className or "TextLabel", base)
end

function StatusMenu:_button(props: { [string]: any }): TextButton
	props.AutoButtonColor = false
	return self:_text(props, "TextButton")
end

function StatusMenu:_keycap(text: string, order: number?): Frame
	local cap = make("Frame", {
		Name = "Key",
		LayoutOrder = order or 0,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(20, 20),
		BackgroundTransparency = 1,
	}, {
		make("UICorner", { CornerRadius = UDim.new(0, 4) }),
		make("UIStroke", { Color = Style.Ink, Transparency = 0.7, Thickness = 1 }),
		make("UIPadding", { PaddingLeft = UDim.new(0, 6), PaddingRight = UDim.new(0, 6) }),
	})
	self:_text({
		Name = "Label",
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromScale(0, 1),
		Text = text,
		FontFace = Style.BodyBold,
		TextSize = 11,
		TextColor3 = Style.Ink2,
		Parent = cap,
	})
	return cap
end

-- A brush shape: the uploaded stroke if there is one, a plain bar if not.
function StatusMenu:_stroke(assetId: string, props: { [string]: any }): GuiObject
	local base: { [string]: any } = { BorderSizePixel = 0 }
	for k, v in props do
		base[k] = v
	end
	if assetId ~= "" then
		base.BackgroundTransparency = 1
		base.Image = assetId
		base.ImageColor3 = props.Color or Style.Gold
		base.ImageTransparency = props.Transparency or 0
		base.ScaleType = Enum.ScaleType.Stretch
		base.Color = nil
		base.Transparency = nil
		return make("ImageLabel", base)
	end
	base.BackgroundColor3 = props.Color or Style.Gold
	base.BackgroundTransparency = props.Transparency or 0
	base.Color = nil
	base.Transparency = nil
	return make("Frame", base, { make("UICorner", { CornerRadius = UDim.new(0, 999) }) })
end

-- A stat glyph: the uploaded brush image if there is one, the character if not.
function StatusMenu:_glyph(statName: string, char: string, color: Color3, props: { [string]: any }): GuiObject
	local id = Assets.Glyphs[statName] or ""
	local base: { [string]: any } = { BackgroundTransparency = 1 }
	for k, v in props do
		base[k] = v
	end
	if id ~= "" then
		base.Image = id
		base.ImageColor3 = color
		base.ScaleType = Enum.ScaleType.Fit
		return make("ImageLabel", base)
	end
	base.Text = char
	base.TextColor3 = color
	base.TextScaled = true
	base.FontFace = Style.Body
	return make("TextLabel", base)
end

function StatusMenu:_build()
	local playerGui = Players.LocalPlayer:WaitForChild("PlayerGui")

	local gui = make("ScreenGui", {
		Name = "StatusMenu",
		ResetOnSpawn = false,
		ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = 20,
		Enabled = false,
		Parent = playerGui,
	})
	self.Gui = gui

	-- Light dim over the world; oversized so it also covers the safe-area margins.
	make("Frame", {
		Name = "Dim",
		Position = UDim2.fromScale(-0.5, -0.5),
		Size = UDim2.fromScale(2, 2),
		BackgroundColor3 = Style.Dim,
		BackgroundTransparency = Style.DimTransparency,
		BorderSizePixel = 0,
		Parent = gui,
	})

	-- The sheet is laid out in logical units; UIScale fits it to the screen.
	local sheet = make("Frame", { Name = "Sheet", BackgroundTransparency = 1, Parent = gui })
	self.Sheet = sheet
	self.Scale = make("UIScale", { Parent = sheet })

	-- Paper reaches past the safe area (under the notch and the top bar).
	local paper = make("Frame", {
		Name = "Paper",
		Position = UDim2.fromOffset(-400, -200),
		Size = UDim2.new(1, 400, 1, 400),
		BackgroundColor3 = Style.Paper,
		BorderSizePixel = 0,
		ZIndex = 0,
		Parent = sheet,
	})
	if Assets.PaperGrain ~= "" then
		make("ImageLabel", {
			Name = "Grain",
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			Image = Assets.PaperGrain,
			ImageColor3 = Style.Ink,
			ImageTransparency = 0.9,
			ScaleType = Enum.ScaleType.Tile,
			TileSize = UDim2.fromOffset(256, 256),
			Parent = paper,
		})
	end
	self:_stroke(Assets.EdgeStroke, {
		Name = "Edge",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(1, -2, 0, -200),
		Size = UDim2.new(0, if Assets.EdgeStroke ~= "" then 14 else 6, 1, 400),
		Color = Style.Gold,
		Parent = sheet,
	})

	self:_buildTabs()
	self:_buildRealm()
	self:_buildFocus()
	self:_buildOthers()
	self:_buildPath()
	self.Hints = make("Frame", {
		Name = "Hints",
		AnchorPoint = Vector2.new(0, 1),
		Size = UDim2.fromOffset(400, 20),
		BackgroundTransparency = 1,
		Parent = sheet,
	}, { list(Enum.FillDirection.Horizontal, 18) })
end

function StatusMenu:_buildTabs()
	local row = make("Frame", {
		Name = "Tabs",
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 36),
		BackgroundTransparency = 1,
		Parent = self.Sheet,
	}, { list(Enum.FillDirection.Horizontal, 16) })
	self.TabRow = row

	self.TabKeyPrev = self:_keycap("Q", 1)
	self.TabKeyPrev.Parent = row
	self.TabPrev = self:_button({
		Name = "Prev",
		LayoutOrder = 2,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromScale(0, 1),
		Text = TABS[#TABS],
		TextColor3 = Style.Faint,
		Parent = row,
	})
	self.TabCurrent = self:_text({
		Name = "Current",
		LayoutOrder = 3,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromScale(0, 1),
		Text = TABS[1],
		FontFace = Style.SerifMedium,
		Parent = row,
	})
	self.TabNext = self:_button({
		Name = "Next",
		LayoutOrder = 4,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromScale(0, 1),
		Text = TABS[2],
		TextColor3 = Style.Faint,
		Parent = row,
	})
	self.TabKeyNext = self:_keycap("E", 5)
	self.TabKeyNext.Parent = row

	self.TabPrev.Activated:Connect(function()
		self.TabRequestedEvent:Fire(TABS[#TABS])
	end)
	self.TabNext.Activated:Connect(function()
		self.TabRequestedEvent:Fire(TABS[2])
	end)

	-- Touch has no key to close with, so it gets a button.
	self.CloseButton = self:_button({
		Name = "Close",
		AnchorPoint = Vector2.new(1, 0),
		Size = UDim2.fromOffset(64, 36),
		Text = "Close",
		TextColor3 = Style.Muted,
		TextXAlignment = Enum.TextXAlignment.Right,
		Parent = self.Sheet,
	})
	self.CloseButton.Activated:Connect(function()
		self:Close()
	end)
end

function StatusMenu:_buildRealm()
	local left = make("Frame", {
		Name = "Realm",
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 26),
		BackgroundTransparency = 1,
		Parent = self.Sheet,
	}, { list(Enum.FillDirection.Horizontal, 8, Enum.VerticalAlignment.Bottom) })
	self.RealmRow = left
	self.RealmName = self:_text({
		LayoutOrder = 1,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromScale(0, 1),
		FontFace = Style.Serif,
		TextSize = 20,
		TextColor3 = Style.Ink2,
		Parent = left,
	})
	self.RealmLevel = self:_text({
		LayoutOrder = 2,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 22),
		TextColor3 = Style.Muted,
		Parent = left,
	})

	local right = make("Frame", {
		Name = "Points",
		AnchorPoint = Vector2.new(1, 0),
		Size = UDim2.fromOffset(220, 26),
		BackgroundTransparency = 1,
		Parent = self.Sheet,
	}, {
		make("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			HorizontalAlignment = Enum.HorizontalAlignment.Right,
			VerticalAlignment = Enum.VerticalAlignment.Bottom,
			Padding = UDim.new(0, 6),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})
	self.PointsRow = right
	self.PointsNumber = self:_text({
		LayoutOrder = 1,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromScale(0, 1),
		FontFace = Style.SerifMedium,
		TextSize = 20,
		Parent = right,
	})
	self.PointsLabel = self:_text({
		LayoutOrder = 2,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 22),
		TextColor3 = Style.Muted,
		Parent = right,
	})
end

function StatusMenu:_buildFocus()
	-- The whole focus block is the hold target for mouse and touch.
	local focus = make("TextButton", {
		Name = "Focus",
		BackgroundTransparency = 1,
		AutoButtonColor = false,
		Text = "",
		Selectable = false,
		Parent = self.Sheet,
	})
	self.Focus = focus

	self.FocusGlyphHolder = make("Frame", {
		Name = "GlyphHolder",
		AnchorPoint = Vector2.new(1, 0),
		BackgroundTransparency = 1,
		Parent = focus,
	})
	self.FocusName = self:_text({
		Name = "StatName",
		Size = UDim2.new(1, 0, 0, 56),
		FontFace = Style.SerifMedium,
		TextYAlignment = Enum.TextYAlignment.Top,
		Parent = focus,
	})
	self.FocusFlavour = self:_text({
		Name = "Flavour",
		Size = UDim2.new(1, -120, 0, 24),
		FontFace = Style.Serif,
		TextSize = 19,
		TextColor3 = Style.Ink2,
		Parent = focus,
	})

	local numRow = make("Frame", {
		Name = "NumRow",
		AutomaticSize = Enum.AutomaticSize.X,
		BackgroundTransparency = 1,
		Parent = focus,
	}, { list(Enum.FillDirection.Horizontal, 14, Enum.VerticalAlignment.Bottom) })
	self.NumRow = numRow
	self.FocusValue = self:_text({
		Name = "Value",
		LayoutOrder = 1,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromScale(0, 1),
		FontFace = Style.SerifMedium,
		TextYAlignment = Enum.TextYAlignment.Bottom,
		Parent = numRow,
	})
	self.FocusEffect = self:_text({
		Name = "Effect",
		LayoutOrder = 2,
		AutomaticSize = Enum.AutomaticSize.XY,
		Size = UDim2.fromOffset(0, 0),
		RichText = true,
		LineHeight = 1.3,
		TextColor3 = Style.Muted,
		TextYAlignment = Enum.TextYAlignment.Bottom,
		Parent = numRow,
	})

	-- Hold bar: a faint track, and the fill that grows while you hold.
	self.HoldTrack = self:_stroke(Assets.HoldStroke, {
		Name = "HoldTrack",
		Size = UDim2.new(0.58, 0, 0, 7),
		Color = Style.Gold,
		Transparency = Style.GoldIdleTransparency,
		ClipsDescendants = true,
		Parent = focus,
	})
	self.HoldFill = self:_stroke(Assets.HoldStroke, {
		Name = "HoldFill",
		Size = UDim2.fromScale(0, 1),
		Color = Style.Gold,
		Parent = self.HoldTrack,
	})
	self.HoldLabel = self:_text({
		Name = "HoldLabel",
		Size = UDim2.new(1, 0, 0, 16),
		TextSize = 12,
		TextColor3 = Style.Muted,
		Parent = focus,
	})

	focus.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			self:_startHold()
		end
	end)
	focus.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			self:_stopHold()
		end
	end)
	focus.MouseLeave:Connect(function()
		self:_stopHold()
	end)
end

function StatusMenu:_buildOthers()
	local row = make("Frame", {
		Name = "Others",
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 56),
		BackgroundTransparency = 1,
		Parent = self.Sheet,
	}, { list(Enum.FillDirection.Horizontal, 30) })
	self.OthersRow = row
	self.Others = {}

	for i, stat in STATS do
		local item = make("TextButton", {
			Name = stat.Name,
			LayoutOrder = i,
			AutomaticSize = Enum.AutomaticSize.X,
			Size = UDim2.fromScale(0, 1),
			BackgroundTransparency = 1,
			AutoButtonColor = false,
			Text = "",
			Parent = row,
		}, { list(Enum.FillDirection.Horizontal, 10) })
		local glyph = self:_glyph(stat.Name, stat.Glyph, Style.Ink2, {
			Name = "Glyph",
			LayoutOrder = 1,
			Size = UDim2.fromOffset(34, 34),
			Parent = item,
		})
		local stack = make("Frame", {
			LayoutOrder = 2,
			AutomaticSize = Enum.AutomaticSize.X,
			Size = UDim2.fromOffset(0, 44),
			BackgroundTransparency = 1,
			Parent = item,
		}, { list(Enum.FillDirection.Vertical, 0, Enum.VerticalAlignment.Center) })
		self:_text({
			LayoutOrder = 1,
			AutomaticSize = Enum.AutomaticSize.X,
			Size = UDim2.fromOffset(0, 18),
			Text = stat.Name,
			FontFace = Style.BodyMedium,
			TextColor3 = Style.Ink2,
			Parent = stack,
		})
		local value = self:_text({
			LayoutOrder = 2,
			AutomaticSize = Enum.AutomaticSize.X,
			Size = UDim2.fromOffset(0, 24),
			FontFace = Style.Serif,
			TextSize = 22,
			Parent = stack,
		})
		item.Activated:Connect(function()
			self:_select(i)
		end)
		self.Others[i] = { Item = item, Glyph = glyph, Value = value }
	end

	-- The focus glyphs, one per stat, shown one at a time.
	self.FocusGlyphs = {}
	for i, stat in STATS do
		self.FocusGlyphs[i] = self:_glyph(stat.Name, stat.Glyph, Style.Gold, {
			Name = stat.Name,
			Size = UDim2.fromScale(1, 1),
			Visible = false,
			Parent = self.FocusGlyphHolder,
		})
	end
end

function StatusMenu:_buildPath()
	local path = make("Frame", {
		Name = "Path",
		AnchorPoint = Vector2.new(0, 1),
		BackgroundTransparency = 1,
		Parent = self.Sheet,
	})
	self.Path = path
	make("Frame", {
		Name = "Track",
		Position = UDim2.fromOffset(0, 2),
		Size = UDim2.new(1, 0, 0, 1),
		BackgroundColor3 = Style.Line,
		BackgroundTransparency = Style.LineTransparency,
		BorderSizePixel = 0,
		Parent = path,
	})
	self.PathStroke = self:_stroke(Assets.HoldStroke, {
		Name = "Progress",
		Size = UDim2.new(0, 0, 0, 4),
		Color = Style.Gold,
		Parent = path,
	})
	self.PathHere = self:_text({
		Name = "Here",
		Position = UDim2.fromOffset(0, 12),
		Size = UDim2.new(0.5, 0, 0, 16),
		TextSize = 12,
		TextColor3 = Style.Ink2,
		Parent = path,
	})
	self.PathNext = self:_text({
		Name = "Next",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 0, 0, 12),
		Size = UDim2.new(0.6, 0, 0, 16),
		TextSize = 12,
		TextColor3 = Style.Faint,
		TextXAlignment = Enum.TextXAlignment.Right,
		Parent = path,
	})
end

-- Layout -----------------------------------------------------------------------

function StatusMenu:_layout()
	local size = self.Gui.AbsoluteSize
	if size.X <= 0 or size.Y <= 0 then
		local camera = workspace.CurrentCamera
		if not camera then
			return
		end
		size = camera.ViewportSize
	end

	local L = if size.Y < 520 then Style.Layouts.Compact else Style.Layouts.Wide
	self.Layout = L
	local scale = math.clamp(size.Y / L.DesignH, 0.75, 1.6)
	scale = math.min(scale, size.X * 0.62 / L.W)
	local h = size.Y / scale
	local pad = L.Pad

	self.Scale.Scale = scale
	self.Sheet.Size = UDim2.fromOffset(L.W, h)
	self.SheetWidth = L.W * scale

	self.TabRow.Position = UDim2.fromOffset(pad, L.TabsY)
	self.TabCurrent.TextSize = L.TabSize
	self.TabPrev.TextSize = L.TabSideSize
	self.TabNext.TextSize = L.TabSideSize
	self.CloseButton.Position = UDim2.new(1, -pad, 0, L.TabsY)

	self.RealmRow.Position = UDim2.fromOffset(pad, L.RealmY)
	self.PointsRow.Position = UDim2.new(1, -pad, 0, L.RealmY)

	local focusW = L.W - pad * 2
	self.Focus.Position = UDim2.fromOffset(pad, L.FocusY)
	self.Focus.Size = UDim2.fromOffset(focusW, L.OthersY - L.FocusY - 12)
	self.FocusGlyphHolder.Position = UDim2.new(1, 14, 0, L.GlyphY)
	self.FocusGlyphHolder.Size = UDim2.fromOffset(L.GlyphSize, L.GlyphSize)
	self.FocusName.TextSize = L.NameSize
	self.FocusName.Size = UDim2.new(1, -L.GlyphSize * 0.6, 0, L.NameSize + 4)
	self.FocusFlavour.Visible = L.ShowFlavour
	self.FocusFlavour.Position = UDim2.fromOffset(0, L.NameSize + 6)
	self.NumRow.Position = UDim2.fromOffset(0, L.NumY)
	self.NumRow.Size = UDim2.fromOffset(0, L.NumSize)
	self.FocusValue.TextSize = L.NumSize
	self.HoldTrack.Position = UDim2.fromOffset(0, L.HoldY)
	self.HoldLabel.Position = UDim2.fromOffset(0, L.HoldY + 14)

	self.OthersRow.Position = UDim2.fromOffset(pad, L.OthersY)
	self.OthersRow:FindFirstChildOfClass("UIListLayout").Padding = UDim.new(0, L.OthersGap)
	for _, other in self.Others do
		other.Glyph.Size = UDim2.fromOffset(L.OthersGlyph, L.OthersGlyph)
	end

	self.Path.Position = UDim2.new(0, pad, 1, -L.PathBottom)
	self.Path.Size = UDim2.fromOffset(focusW, 30)

	self.Hints.Position = UDim2.new(0, pad, 1, -22)

	self:_setInputHints()
	self:Render()
end

function StatusMenu:_setInputHints()
	local kind = inputKind()
	local L = self.Layout

	self.TabKeyPrev.Visible = kind ~= "Touch"
	self.TabKeyNext.Visible = kind ~= "Touch"
	self.TabKeyPrev.Label.Text = if kind == "Gamepad" then "LB" else "Q"
	self.TabKeyNext.Label.Text = if kind == "Gamepad" then "RB" else "E"
	self.CloseButton.Visible = kind == "Touch"

	self.HoldPrompt = if kind == "Gamepad"
		then "Hold A to temper"
		elseif kind == "Touch" then "Hold to temper"
		else "Hold Space to temper"

	for _, child in self.Hints:GetChildren() do
		if not child:IsA("UIListLayout") then
			child:Destroy()
		end
	end
	self.Hints.Visible = L.ShowHints and kind ~= "Touch"
	local hints = if kind == "Gamepad"
		then { { "D-pad", "choose a stat" }, { "B", "close" } }
		else { { "1–4", "choose a stat" }, { self.ToggleKeyLabel, "close" } }
	for i, hint in hints do
		local item = make("Frame", {
			LayoutOrder = i,
			AutomaticSize = Enum.AutomaticSize.X,
			Size = UDim2.fromScale(0, 1),
			BackgroundTransparency = 1,
			Parent = self.Hints,
		}, { list(Enum.FillDirection.Horizontal, 6) })
		self:_keycap(hint[1], 1).Parent = item
		self:_text({
			LayoutOrder = 2,
			AutomaticSize = Enum.AutomaticSize.X,
			Size = UDim2.fromScale(0, 1),
			Text = hint[2],
			TextSize = 12,
			TextColor3 = Style.Faint,
			Parent = item,
		})
	end
end

-- Rendering --------------------------------------------------------------------

function StatusMenu:_canSpend(): boolean
	return self.Profile ~= nil and self.Profile.StatPoints >= 1 and not self.Pending
end

function StatusMenu:_effectText(statName: string): string
	local profile = self.Profile
	local cur = effects(statName, StatConfig.CalculateDerivedStats(profile))
	local parts = {}
	for _, pair in cur do
		table.insert(parts, pair[1] .. " " .. pair[2])
	end
	local line1 = table.concat(parts, ", ")

	if profile.StatPoints < 1 then
		return line1 .. "\nLevel up to earn more points"
	end

	local nxt = effects(statName, StatConfig.CalculateDerivedStats(withStat(profile, statName, 1)))
	local ink = hex(Style.Ink)
	local changed = {}
	for k, pair in cur do
		local after = nxt[k][2]
		if after ~= pair[2] then
			local bold = string.format('<font color="%s"><b>%s</b></font>', ink, after)
			table.insert(changed, if #cur == 1 then bold else string.lower(pair[1]) .. " " .. bold)
		end
	end
	if #changed == 0 then
		return line1 .. "\nAlready at its cap"
	elseif #cur == 1 then
		return line1 .. "\n" .. changed[1] .. " after this point"
	end
	return line1 .. "\nAfter this point: " .. table.concat(changed, ", ")
end

function StatusMenu:Render()
	local profile = self.Profile
	local stat = STATS[self.Selected]

	for i, glyph in self.FocusGlyphs do
		glyph.Visible = i == self.Selected
	end
	for i, other in self.Others do
		other.Item.Visible = i ~= self.Selected
	end
	self.FocusName.Text = stat.Name
	self.FocusFlavour.Text = stat.Flavour

	if not profile then
		self.RealmName.Text = "Reading your meridians"
		self.RealmLevel.Text = ""
		self.PointsNumber.Text = ""
		self.PointsLabel.Text = ""
		self.FocusValue.Text = ""
		self.FocusEffect.Text = ""
		self.HoldLabel.Text = ""
		for _, other in self.Others do
			other.Value.Text = ""
		end
		return
	end

	-- Realm and points
	local realmIndex, realm = StatConfig.GetRealmForLevel(profile.Level)
	local nextRealm = StatConfig.Realms[realmIndex + 1]
	self.RealmName.Text = realm.Name
	self.RealmLevel.Text = "level " .. profile.Level
	local points = profile.StatPoints
	self.PointsNumber.Text = tostring(points)
	self.PointsLabel.Text = if points == 1 then "point to temper" else "points to temper"

	-- Focus
	self.FocusValue.Text = tostring(profile.Stats[stat.Name])
	self.FocusEffect.Text = self:_effectText(stat.Name)
	local canSpend = self:_canSpend()
	self.HoldLabel.Text = if points < 1 then "No points to spend" else self.HoldPrompt or ""
	self.HoldTrack.Visible = points >= 1
	if not self.Holding then
		self.HoldFill.Size = UDim2.fromScale(0, 1)
	end
	self.HoldLabel.TextTransparency = if canSpend or points < 1 then 0 else 0.4

	-- The other three
	for i, other in self.Others do
		other.Value.Text = tostring(profile.Stats[STATS[i].Name])
	end

	-- Realm path: progress toward the next realm.
	local frac = 1
	if nextRealm then
		frac = math.clamp((profile.Level - realm.MinLevel) / math.max(1, nextRealm.MinLevel - realm.MinLevel), 0, 1)
	end
	self.PathStroke.Size = UDim2.new(math.max(frac, 0.02), 0, 0, 4)
	self.PathHere.Text = REALM_SHORT[realmIndex] or realm.Name
	self.PathNext.Text = if nextRealm
		then string.format("%s at level %d", REALM_SHORT[realmIndex + 1] or nextRealm.Name, nextRealm.MinLevel)
		else "The final realm"
end

-- Selecting and tempering ------------------------------------------------------

function StatusMenu:_select(index: number)
	if index == self.Selected then
		return
	end
	self:_stopHold()
	self.Selected = index
	self:Render()
end

function StatusMenu:_spend(): boolean
	if not self:_canSpend() then
		return false
	end
	-- Lock until the server answers with a fresh profile, so a long hold
	-- cannot send spends against points already spent.
	self.Pending = true
	AllocateStatEvent:FireServer(STATS[self.Selected].Name, 1)
	task.delay(2, function()
		if self.Pending then
			self.Pending = false
			if self.IsOpen then
				self:Render()
			end
		end
	end)
	return true
end

function StatusMenu:_startHold()
	if self.Holding or not self:_canSpend() then
		return
	end
	self.Holding = true
	local started = os.clock()
	self.HoldConnection = RunService.RenderStepped:Connect(function()
		local p = (os.clock() - started) / Style.HoldSeconds
		if p >= 1 then
			if not self:_spend() then
				-- Waiting on the server, or out of points: keep the bar full
				-- and try again next frame while the hold lasts.
				if not self.Profile or self.Profile.StatPoints < 1 then
					self:_stopHold()
					return
				end
				p = 1
			else
				started = os.clock()
				p = 0
			end
		end
		self.HoldFill.Size = UDim2.fromScale(p, 1)
	end)
end

function StatusMenu:_stopHold()
	self.Holding = false
	if self.HoldConnection then
		self.HoldConnection:Disconnect()
		self.HoldConnection = nil
	end
	if self.HoldFill then
		self.HoldFill.Size = UDim2.fromScale(0, 1)
	end
end

-- Input and lifecycle ----------------------------------------------------------

function StatusMenu:_bind()
	table.insert(self.Connections, SyncProfileEvent.OnClientEvent:Connect(function(profile)
		self.Profile = profile
		self.Pending = false
		if self.IsOpen then
			self:Render()
		end
	end))

	table.insert(self.Connections, self.Gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		if self.IsOpen then
			self:_layout()
		end
	end))

	-- A press that ends off the focus block never reaches it; stop the hold anyway.
	table.insert(self.Connections, UserInputService.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			self:_stopHold()
		end
	end))

	table.insert(self.Connections, UserInputService.LastInputTypeChanged:Connect(function()
		if self.IsOpen then
			self:_setInputHints()
			self:Render()
		end
	end))
end

function StatusMenu:_onAction(_, state: Enum.UserInputState, input: InputObject): Enum.ContextActionResult
	local key = input.KeyCode

	if key == Enum.KeyCode.Space or key == Enum.KeyCode.ButtonA then
		if state == Enum.UserInputState.Begin then
			self:_startHold()
		else
			self:_stopHold()
		end
		return Enum.ContextActionResult.Sink
	end

	if state ~= Enum.UserInputState.Begin then
		return Enum.ContextActionResult.Sink
	end

	for i, numberKey in NUMBER_KEYS do
		if key == numberKey then
			self:_select(i)
			return Enum.ContextActionResult.Sink
		end
	end

	if key == Enum.KeyCode.DPadDown or key == Enum.KeyCode.DPadRight then
		self:_select(self.Selected % #STATS + 1)
	elseif key == Enum.KeyCode.DPadUp or key == Enum.KeyCode.DPadLeft then
		self:_select((self.Selected - 2) % #STATS + 1)
	elseif key == Enum.KeyCode.Q or key == Enum.KeyCode.ButtonL1 then
		self.TabRequestedEvent:Fire(TABS[#TABS])
	elseif key == Enum.KeyCode.E or key == Enum.KeyCode.ButtonR1 then
		self.TabRequestedEvent:Fire(TABS[2])
	elseif key == Enum.KeyCode.ButtonB then
		self:Close()
	end
	return Enum.ContextActionResult.Sink
end

function StatusMenu:Open()
	if self.IsOpen then
		return
	end
	self.IsOpen = true
	self.Gui.Enabled = true
	if not self.Profile and RequestProfileEvent then
		RequestProfileEvent:FireServer()
	end
	self:_layout()

	local blur = Lighting:FindFirstChild("StatusMenuBlur") or make("BlurEffect", {
		Name = "StatusMenuBlur",
		Size = Style.WorldBlur,
		Parent = Lighting,
	})
	self.Blur = blur

	-- Slide in from the left.
	if not reducedMotion() then
		self.Sheet.Position = UDim2.fromOffset(-self.SheetWidth, 0)
		TweenService:Create(
			self.Sheet,
			TweenInfo.new(0.22, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
			{ Position = UDim2.fromOffset(0, 0) }
		):Play()
	else
		self.Sheet.Position = UDim2.fromOffset(0, 0)
	end

	-- While open, these keys belong to the menu (Space would jump, 1-4 would
	-- fire skills).
	ContextActionService:BindActionAtPriority("StatusMenuInput", function(...)
		return self:_onAction(...)
	end, false, Enum.ContextActionPriority.High.Value,
		Enum.KeyCode.Space, Enum.KeyCode.ButtonA, Enum.KeyCode.ButtonB,
		Enum.KeyCode.One, Enum.KeyCode.Two, Enum.KeyCode.Three, Enum.KeyCode.Four,
		Enum.KeyCode.DPadUp, Enum.KeyCode.DPadDown, Enum.KeyCode.DPadLeft, Enum.KeyCode.DPadRight,
		Enum.KeyCode.Q, Enum.KeyCode.E, Enum.KeyCode.ButtonL1, Enum.KeyCode.ButtonR1)
end

function StatusMenu:Close()
	if not self.IsOpen then
		return
	end
	self.IsOpen = false
	self:_stopHold()
	self.Gui.Enabled = false
	ContextActionService:UnbindAction("StatusMenuInput")
	if self.Blur then
		self.Blur:Destroy()
		self.Blur = nil
	end
end

function StatusMenu:Toggle()
	if self.IsOpen then
		self:Close()
	else
		self:Open()
	end
end

function StatusMenu:Destroy()
	self:Close()
	for _, c in self.Connections do
		c:Disconnect()
	end
	self.TabRequestedEvent:Destroy()
	self.Gui:Destroy()
end

return StatusMenu
```

### Style (ModuleScript, inside StatusMenu)

```lua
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
```

### Assets (ModuleScript, inside StatusMenu)

```lua
-- Uploaded images for StatusMenu. Upload the PNGs in design/roblox-assets/
-- (Creator Hub > Development Items > Decals, or Studio's Asset Manager), then
-- paste each "rbxassetid://123..." here.
--
-- Every image is white on transparent; the code tints it gold or ink. Any id
-- left empty falls back to a plain shape or text, so the menu works without them.

return {
	PaperGrain = "", -- grain.png, tiled over the sheet
	EdgeStroke = "", -- edge-stroke.png, the rough gold edge of the sheet
	HoldStroke = "", -- hold-stroke.png, the hold bar and the realm path
	Glyphs = {
		Strength = "", -- glyph-strength.png, 力
		Agility = "", -- glyph-agility.png, 速
		Stamina = "", -- glyph-stamina.png, 体
		Intelligence = "", -- glyph-intelligence.png, 神
	},
}
```

### Server addition (optional)

Add this to the server script, next to the other `getOrCreateRemoteEvent` lines and after `syncClient` is defined. It lets the menu ask for your profile when it opens, so it doesn't wait for your next level-up. The repo's server already has it.

```lua
local RequestProfileEvent = getOrCreateRemoteEvent("RequestProfile")

-- Lets a UI that loads late ask for the profile again (StatusMenu does).
local LastProfileRequest: { [number]: number } = {}
RequestProfileEvent.OnServerEvent:Connect(function(player: Player)
	local now = os.clock()
	if now - (LastProfileRequest[player.UserId] or 0) < 1 then
		return
	end
	LastProfileRequest[player.UserId] = now
	syncClient(player)
end)
Players.PlayerRemoving:Connect(function(player: Player)
	LastProfileRequest[player.UserId] = nil
end)
```

## Not tested yet

This hasn't been run in Studio. If anything errors, send the red line from **View → Output** and I'll fix it.
