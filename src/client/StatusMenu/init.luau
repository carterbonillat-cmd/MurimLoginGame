-- StatusMenu: the redesigned Status screen of the cultivation menu.
--
-- Built entirely in code so it lives in Rojo. Reads the profile the server
-- already sends on SystemRemotes.SyncProfile and spends points through
-- SystemRemotes.AllocateStat(statName, amount). Works with mouse, touch and
-- gamepad, and switches to a compact layout on short (phone) screens.
--
--   local StatusMenu = require(script.StatusMenu)
--   local menu = StatusMenu.new({ Theme = "Ember", ToggleKeyLabel = "J" })
--   menu:Toggle()
--   menu.TabRequested:Connect(function(tabName) ... end) -- other tabs

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local GuiService = game:GetService("GuiService")
local TweenService = game:GetService("TweenService")
local Lighting = game:GetService("Lighting")
local ContextActionService = game:GetService("ContextActionService")

local StatConfig = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("StatConfig"))
local Themes = require(script:WaitForChild("Themes"))

local Remotes = ReplicatedStorage:WaitForChild("SystemRemotes")
local SyncProfileEvent = Remotes:WaitForChild("SyncProfile") :: RemoteEvent
local AllocateStatEvent = Remotes:WaitForChild("AllocateStat") :: RemoteEvent
-- Asks the server to resend the profile; optional, for servers without it.
local RequestProfileEvent = Remotes:WaitForChild("RequestProfile", 10) :: RemoteEvent?

local TABS = { "Status", "Martial arts", "World and sect", "Gear", "Forge", "Bounties", "Path", "Rankings", "Social" }

local STATS = {
	{ Name = "Strength", Glyph = "力" },
	{ Name = "Agility", Glyph = "速" },
	{ Name = "Stamina", Glyph = "體" },
	{ Name = "Intelligence", Glyph = "神" },
}

-- Short names for the ramp labels, in StatConfig.Realms order.
local REALM_SHORT = { "Mortal", "Qi Condensation", "Foundation", "Core Formation", "Nascent Soul", "Transcendent" }

-- Logical sizes; a UIScale fits them to the screen.
local LAYOUTS = {
	Wide = {
		W = 860, H = 560, Tabs = 56, RealmTop = 56, RealmH = 164,
		Title = 36, ShowSub = true, ShowNames = true, Figure = 80,
		RowH = 68, ShowFooter = true,
	},
	Compact = {
		W = 820, H = 392, Tabs = 46, RealmTop = 46, RealmH = 92,
		Title = 26, ShowSub = false, ShowNames = false, Figure = 52,
		RowH = 58, ShowFooter = false,
	},
}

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

local function corner(r: number): UICorner
	return make("UICorner", { CornerRadius = UDim.new(0, r) })
end

local function reducedMotion(): boolean
	local ok, value = pcall(function()
		return (GuiService :: any).ReducedMotionEnabled
	end)
	return ok and value == true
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

function StatusMenu.new(options: { Theme: string?, ToggleKeyLabel: string? }?)
	local self = setmetatable({}, StatusMenu)
	self.Theme = Themes[(options and options.Theme) or "Ember"] or Themes.Ember
	self.ToggleKeyLabel = (options and options.ToggleKeyLabel) or "J"
	self.Profile = nil
	self.Selected = 1
	self.Amount = 1
	self.ShiftHeld = false
	self.Pending = false
	self.IsOpen = false
	self.LayoutName = "Wide"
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

function StatusMenu:_build()
	local t = self.Theme
	local playerGui = Players.LocalPlayer:WaitForChild("PlayerGui")

	local gui = make("ScreenGui", {
		Name = "StatusMenu",
		ResetOnSpawn = false,
		IgnoreGuiInset = true,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = 20,
		Enabled = false,
		Parent = playerGui,
	})
	self.Gui = gui

	self.Dim = make("Frame", {
		Name = "Dim",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = t.Dim,
		BackgroundTransparency = t.DimTransparency,
		BorderSizePixel = 0,
		Parent = gui,
	})

	-- Safe-area holder so the panel never sits under a notch.
	local safe = make("Frame", {
		Name = "Safe",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Parent = gui,
	})
	self.Safe = safe

	local panel = make("Frame", {
		Name = "Panel",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		BackgroundColor3 = t.Paper,
		BorderSizePixel = 0,
		ClipsDescendants = true,
		Parent = safe,
	}, { corner(t.PanelRadius) })
	self.Panel = panel
	self.Scale = make("UIScale", { Parent = panel })

	-- Selection ring for gamepad, shared by every control.
	self.Ring = make("Frame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
	}, {
		corner(999),
		make("UIStroke", { Color = t.Focus, Thickness = 2, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }),
	})

	self:_buildTabs()
	self:_buildRealm()
	self:_buildRows()
	self:_buildFooter()
end

function StatusMenu:_label(props: { [string]: any }): TextLabel
	local t = self.Theme
	local base = {
		BackgroundTransparency = 1,
		FontFace = t.Body,
		TextColor3 = t.Ink,
		TextSize = 15,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Center,
	}
	for k, v in props do
		base[k] = v
	end
	return make("TextLabel", base)
end

function StatusMenu:_rule(parent: Instance, y: number, x: number?): Frame
	local t = self.Theme
	return make("Frame", {
		Name = "Rule",
		Position = UDim2.new(0, x or 0, 0, y),
		Size = UDim2.new(1, -2 * (x or 0), 0, 1),
		BackgroundColor3 = t.Rule,
		BackgroundTransparency = t.RuleTransparency,
		BorderSizePixel = 0,
		Parent = parent,
	})
end

function StatusMenu:_buildTabs()
	local t = self.Theme
	local bar = make("Frame", { Name = "Tabs", BackgroundTransparency = 1, Parent = self.Panel })
	self.TabBar = bar

	local list = make("Frame", {
		Name = "List",
		Position = UDim2.fromOffset(32, 0),
		Size = UDim2.new(1, -200, 1, 0),
		BackgroundTransparency = 1,
		Parent = bar,
	}, {
		make("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			Padding = UDim.new(0, 16),
			VerticalAlignment = Enum.VerticalAlignment.Center,
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})

	self.TabButtons = {}
	for i, name in TABS do
		local isStatus = i == 1
		local button = make("TextButton", {
			Name = name,
			LayoutOrder = i,
			AutomaticSize = Enum.AutomaticSize.X,
			Size = UDim2.new(0, 0, 1, 0),
			BackgroundTransparency = 1,
			AutoButtonColor = false,
			Text = name,
			FontFace = if isStatus then t.BodyMedium else t.Body,
			TextSize = 14,
			TextColor3 = if isStatus then t.Ink else t.Muted,
			SelectionImageObject = self.Ring,
			Parent = list,
		})
		if isStatus then
			make("Frame", {
				Name = "Bar",
				AnchorPoint = Vector2.new(0, 1),
				Position = UDim2.fromScale(0, 1),
				Size = UDim2.new(1, 0, 0, 2),
				BackgroundColor3 = t.Accent,
				BorderSizePixel = 0,
				Parent = button,
			})
		else
			button.MouseEnter:Connect(function()
				button.TextColor3 = t.Ink
			end)
			button.MouseLeave:Connect(function()
				button.TextColor3 = t.Muted
			end)
			button.Activated:Connect(function()
				self.TabRequestedEvent:Fire(name)
			end)
		end
		self.TabButtons[i] = button
	end

	-- Close: a real button for touch, with the key shown beside it on keyboard.
	local close = make("TextButton", {
		Name = "Close",
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -24, 0.5, 0),
		Size = UDim2.fromOffset(110, 34),
		BackgroundTransparency = 1,
		AutoButtonColor = false,
		Text = "",
		SelectionImageObject = self.Ring,
		Parent = bar,
	}, {
		make("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			HorizontalAlignment = Enum.HorizontalAlignment.Right,
			VerticalAlignment = Enum.VerticalAlignment.Center,
			Padding = UDim.new(0, 6),
		}),
	})
	self.CloseKey = self:_keycap(self.ToggleKeyLabel)
	self.CloseKey.LayoutOrder = 1
	self.CloseKey.Parent = close
	self:_label({
		LayoutOrder = 2,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.new(0, 0, 1, 0),
		Text = "Close",
		TextColor3 = t.Muted,
		TextSize = 14,
		Parent = close,
	})
	close.Activated:Connect(function()
		self:Close()
	end)
	self.CloseButton = close

	self.TabRule = self:_rule(self.Panel, 0)
end

function StatusMenu:_keycap(text: string): Frame
	local t = self.Theme
	local cap = make("Frame", {
		Name = "Key",
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(22, 22),
		BackgroundTransparency = 1,
	}, {
		corner(6),
		make("UIStroke", { Color = t.Rule, Transparency = math.min(t.RuleTransparency, 0.75), Thickness = 1 }),
		make("UIPadding", { PaddingLeft = UDim.new(0, 6), PaddingRight = UDim.new(0, 6) }),
	})
	self:_label({
		Name = "Text",
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromScale(0, 1),
		Text = text,
		FontFace = self.Theme.BodyMedium,
		TextSize = 12,
		TextColor3 = t.Ink2,
		Parent = cap,
	})
	return cap
end

function StatusMenu:_buildRealm()
	local t = self.Theme
	local block = make("Frame", { Name = "Realm", BackgroundTransparency = 1, Parent = self.Panel })
	self.RealmBlock = block

	self.RealmTitle = self:_label({ Name = "Title", FontFace = t.Display, Parent = block })
	self.RealmSub = self:_label({ Name = "Sub", TextColor3 = t.Ink2, TextSize = 15, Parent = block })

	local ramp = make("Frame", { Name = "Ramp", BackgroundTransparency = 1, Parent = block }, {
		make("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			Padding = UDim.new(0, 4),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})
	self.Ramp = ramp
	self.RampSegments = {}
	for i = 1, #StatConfig.Realms do
		self.RampSegments[i] = make("Frame", {
			LayoutOrder = i,
			Size = UDim2.new(1 / #StatConfig.Realms, -4, 1, 0),
			BackgroundColor3 = t.Ramp[i] or t.Ramp[#t.Ramp],
			BorderSizePixel = 0,
			Parent = ramp,
		}, { corner(999) })
	end
	self.RampMarker = make("Frame", {
		Name = "Marker",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Size = UDim2.new(0, 2, 0, 20),
		BackgroundColor3 = t.Ink,
		BorderSizePixel = 0,
		ZIndex = 2,
		Parent = block,
	})

	local names = make("Frame", { Name = "Names", BackgroundTransparency = 1, Parent = block }, {
		make("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			Padding = UDim.new(0, 4),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})
	self.RampNames = names
	self.RampNameLabels = {}
	for i, realm in StatConfig.Realms do
		self.RampNameLabels[i] = self:_label({
			LayoutOrder = i,
			Size = UDim2.new(1 / #StatConfig.Realms, -4, 1, 0),
			Text = REALM_SHORT[i] or realm.Name,
			TextSize = 12,
			TextColor3 = t.Faint,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Parent = names,
		})
	end

	-- Points: one big figure, its label, and the x1 / x5 switch.
	self.PointsFigure = self:_label({
		Name = "Points",
		AnchorPoint = Vector2.new(1, 0),
		FontFace = t.Display,
		TextXAlignment = Enum.TextXAlignment.Right,
		Parent = block,
	})
	self.PointsLabel = self:_label({
		Name = "PointsLabel",
		AnchorPoint = Vector2.new(1, 0),
		Size = UDim2.fromOffset(220, 18),
		TextXAlignment = Enum.TextXAlignment.Right,
		TextColor3 = t.Muted,
		TextSize = 13,
		Parent = block,
	})

	local switch = make("Frame", {
		Name = "Amount",
		AnchorPoint = Vector2.new(1, 0),
		Size = UDim2.fromOffset(96, 28),
		BackgroundColor3 = t.Paper2,
		BorderSizePixel = 0,
		Parent = block,
	}, {
		corner(999),
		make("UIStroke", { Color = t.Rule, Transparency = t.RuleTransparency, Thickness = 1 }),
		make("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, SortOrder = Enum.SortOrder.LayoutOrder }),
	})
	self.AmountSwitch = switch
	self.AmountButtons = {}
	for i, amount in { 1, 5 } do
		local b = make("TextButton", {
			Name = "x" .. amount,
			LayoutOrder = i,
			Size = UDim2.fromScale(0.5, 1),
			BackgroundColor3 = t.Ink,
			BackgroundTransparency = 1,
			AutoButtonColor = false,
			Text = "×" .. amount,
			FontFace = t.BodyMedium,
			TextSize = 13,
			TextColor3 = t.Muted,
			SelectionImageObject = self.Ring,
			Parent = switch,
		}, { corner(999) })
		b.Activated:Connect(function()
			self.Amount = amount
			self:Render()
		end)
		self.AmountButtons[amount] = b
	end
end

function StatusMenu:_buildRows()
	local t = self.Theme
	local well = make("Frame", {
		Name = "Stats",
		BackgroundColor3 = t.Paper2,
		BorderSizePixel = 0,
		ClipsDescendants = true,
		Parent = self.Panel,
	}, {
		corner(t.WellRadius),
		make("UIStroke", { Color = t.Rule, Transparency = t.RuleTransparency, Thickness = 1 }),
	})
	self.Well = well
	self.Rows = {}

	for i, stat in STATS do
		local row = make("TextButton", {
			Name = stat.Name,
			BackgroundColor3 = t.Paper3,
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			AutoButtonColor = false,
			Selectable = false,
			Text = "",
			Parent = well,
		})
		if i > 1 then
			self:_rule(row, 0)
		end

		local glyph = self:_label({
			Name = "Glyph",
			Position = UDim2.fromOffset(14, 0),
			Size = UDim2.new(0, 40, 1, 0),
			Text = stat.Glyph,
			TextSize = 24,
			TextColor3 = t.Muted,
			TextXAlignment = Enum.TextXAlignment.Center,
			Parent = row,
		})
		local name = self:_label({
			Name = "StatName",
			AnchorPoint = Vector2.new(0, 1),
			Position = UDim2.new(0, 66, 0.5, 1),
			Size = UDim2.new(1, -300, 0, 20),
			Text = stat.Name,
			FontFace = t.BodyMedium,
			TextSize = 16,
			Parent = row,
		})
		local effect = self:_label({
			Name = "Effect",
			Position = UDim2.new(0, 66, 0.5, 3),
			Size = UDim2.new(1, -300, 0, 18),
			RichText = true,
			TextSize = 13,
			TextColor3 = t.Muted,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Parent = row,
		})
		local value = self:_label({
			Name = "Value",
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -128, 0.5, 0),
			Size = UDim2.fromOffset(90, 40),
			FontFace = t.Display,
			TextSize = 32,
			TextXAlignment = Enum.TextXAlignment.Right,
			Parent = row,
		})
		local button = make("TextButton", {
			Name = "Temper",
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -16, 0.5, 0),
			Size = UDim2.fromOffset(96, 40),
			BackgroundColor3 = t.Accent,
			BackgroundTransparency = 1,
			AutoButtonColor = false,
			Text = "Temper",
			FontFace = t.BodyMedium,
			TextSize = 14,
			TextColor3 = t.Ink,
			SelectionImageObject = self.Ring,
			Parent = row,
		}, { corner(999) })
		local stroke = make("UIStroke", {
			Color = t.Ink,
			Transparency = 0.8,
			Thickness = 1,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
			Parent = button,
		})
		local press = make("UIScale", { Parent = button })

		local function select()
			if self.Selected ~= i then
				self.Selected = i
				self:Render()
			end
		end
		row.MouseEnter:Connect(select)
		row.Activated:Connect(select)
		button.MouseEnter:Connect(select)
		button.SelectionGained:Connect(select)
		button.MouseButton1Down:Connect(function()
			press.Scale = 0.96
		end)
		button.MouseButton1Up:Connect(function()
			press.Scale = 1
		end)
		button.MouseLeave:Connect(function()
			press.Scale = 1
		end)
		button.Activated:Connect(function()
			select()
			self:_spend(stat.Name)
		end)

		self.Rows[i] = {
			Stat = stat.Name,
			Frame = row,
			Glyph = glyph,
			Name = name,
			Effect = effect,
			Value = value,
			Button = button,
			Stroke = stroke,
		}
	end
end

function StatusMenu:_buildFooter()
	local footer = make("Frame", {
		Name = "Footer",
		BackgroundTransparency = 1,
		Parent = self.Panel,
	}, {
		make("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			VerticalAlignment = Enum.VerticalAlignment.Center,
			Padding = UDim.new(0, 18),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})
	self.Footer = footer
end

function StatusMenu:_setHints()
	for _, child in self.Footer:GetChildren() do
		if not child:IsA("UIListLayout") then
			child:Destroy()
		end
	end

	local inputType = UserInputService:GetLastInputType()
	local isGamepad = inputType.Name:sub(1, 7) == "Gamepad"
	local isTouch = inputType == Enum.UserInputType.Touch

	self.CloseKey.Visible = not isTouch
	self.CloseKey.Text.Text = if isGamepad then "B" else self.ToggleKeyLabel

	local hints = if isGamepad
		then { { "A", "temper" }, { "LB RB", "switch ×1 and ×5" } }
		elseif isTouch then {}
		else { { "Shift", "temper five" }, { "C", "meditate" } }

	for i, hint in hints do
		local item = make("Frame", {
			LayoutOrder = i,
			AutomaticSize = Enum.AutomaticSize.X,
			Size = UDim2.new(0, 0, 1, 0),
			BackgroundTransparency = 1,
			Parent = self.Footer,
		}, {
			make("UIListLayout", {
				FillDirection = Enum.FillDirection.Horizontal,
				VerticalAlignment = Enum.VerticalAlignment.Center,
				Padding = UDim.new(0, 6),
				SortOrder = Enum.SortOrder.LayoutOrder,
			}),
		})
		local cap = self:_keycap(hint[1])
		cap.LayoutOrder = 1
		cap.Parent = item
		self:_label({
			LayoutOrder = 2,
			AutomaticSize = Enum.AutomaticSize.X,
			Size = UDim2.new(0, 0, 1, 0),
			Text = hint[2],
			TextSize = 12,
			TextColor3 = self.Theme.Faint,
			Parent = item,
		})
	end
end

-- Positions everything for the current layout and fits it to the screen.
function StatusMenu:_layout()
	local camera = workspace.CurrentCamera
	if not camera then
		return
	end
	local view = camera.ViewportSize
	local insetTL, insetBR = GuiService:GetGuiInset()
	local usableW = view.X - insetTL.X - insetBR.X
	local usableH = view.Y - insetTL.Y - insetBR.Y

	self.LayoutName = if usableH < 560 then "Compact" else "Wide"
	local L = LAYOUTS[self.LayoutName]

	self.Safe.Position = UDim2.fromOffset(insetTL.X, insetTL.Y)
	self.Safe.Size = UDim2.new(1, -(insetTL.X + insetBR.X), 1, -(insetTL.Y + insetBR.Y))

	self.Panel.Size = UDim2.fromOffset(L.W, L.H)
	self.Scale.Scale = math.clamp(math.min(usableW * 0.96 / L.W, usableH * 0.94 / L.H), 0.5, 1.35)

	-- Tabs
	self.TabBar.Position = UDim2.fromOffset(0, 0)
	self.TabBar.Size = UDim2.new(1, 0, 0, L.Tabs)
	self.TabRule.Position = UDim2.fromOffset(0, L.Tabs)

	-- Realm block
	local pad = 32
	self.RealmBlock.Position = UDim2.fromOffset(0, L.RealmTop)
	self.RealmBlock.Size = UDim2.new(1, 0, 0, L.RealmH)
	local rampW = L.W - pad * 2 - 230

	self.RealmTitle.TextSize = L.Title
	self.RealmTitle.Position = UDim2.fromOffset(pad, if L.ShowSub then 24 else 12)
	self.RealmTitle.Size = UDim2.fromOffset(rampW, L.Title + 6)

	self.RealmSub.Visible = L.ShowSub
	self.RealmSub.Position = UDim2.fromOffset(pad, 72)
	self.RealmSub.Size = UDim2.fromOffset(rampW, 20)

	local rampY = if L.ShowSub then 108 else 58
	self.Ramp.Position = UDim2.fromOffset(pad, rampY)
	self.Ramp.Size = UDim2.fromOffset(rampW, 8)
	self.RampNames.Visible = L.ShowNames
	self.RampNames.Position = UDim2.fromOffset(pad, rampY + 16)
	self.RampNames.Size = UDim2.fromOffset(rampW, 16)
	self.RampY = rampY
	self.RampX = pad
	self.RampW = rampW

	self.PointsFigure.TextSize = L.Figure
	self.PointsFigure.Position = UDim2.new(1, -pad, 0, if L.ShowSub then 14 else 6)
	self.PointsFigure.Size = UDim2.fromOffset(180, L.Figure)
	self.PointsLabel.Position = UDim2.new(1, -pad, 0, (if L.ShowSub then 14 else 6) + L.Figure + 2)
	self.PointsLabel.Visible = L.ShowSub
	self.AmountSwitch.Position = UDim2.new(1, -pad, 0, if L.ShowSub then 122 else 58)

	-- Stat rows
	local wellTop = L.RealmTop + L.RealmH + 8
	self.Well.Position = UDim2.fromOffset(24, wellTop)
	self.Well.Size = UDim2.fromOffset(L.W - 48, L.RowH * #STATS)
	for i, row in self.Rows do
		row.Frame.Position = UDim2.fromOffset(0, (i - 1) * L.RowH)
		row.Frame.Size = UDim2.new(1, 0, 0, L.RowH)
	end

	-- Footer
	self.Footer.Visible = L.ShowFooter
	self.Footer.Position = UDim2.fromOffset(pad, wellTop + L.RowH * #STATS + 8)
	self.Footer.Size = UDim2.new(1, -pad * 2, 0, L.H - (wellTop + L.RowH * #STATS + 8))

	self:Render()
end

function StatusMenu:_effectText(statName: string, amount: number): string
	local profile = self.Profile
	local now = StatConfig.CalculateDerivedStats(profile)
	local cur = effects(statName, now)
	if amount <= 0 then
		local parts = {}
		for _, pair in cur do
			table.insert(parts, pair[1] .. " " .. pair[2])
		end
		return table.concat(parts, ", ")
	end

	local nxt = effects(statName, StatConfig.CalculateDerivedStats(withStat(profile, statName, amount)))
	local strong = hex(self.Theme.Ink)
	local parts = {}
	local changed = false
	for k, pair in cur do
		local after = nxt[k][2]
		if after ~= pair[2] then
			changed = true
			table.insert(parts, string.format('%s %s to <font color="%s"><b>%s</b></font>', pair[1], pair[2], strong, after))
		else
			table.insert(parts, pair[1] .. " " .. pair[2])
		end
	end
	local text = table.concat(parts, ", ")
	if not changed then
		text ..= ", already at its cap"
	end
	return text
end

function StatusMenu:Render()
	local t = self.Theme
	local profile = self.Profile
	if not profile then
		self.RealmTitle.Text = "Reading your meridians"
		self.RealmSub.Text = ""
		self.PointsFigure.Text = ""
		self.PointsLabel.Text = ""
		for _, row in self.Rows do
			row.Value.Text = ""
			row.Effect.Text = ""
			row.Button.Active = false
			row.Button.Selectable = false
		end
		return
	end

	-- Realm
	local realmIndex, realm = StatConfig.GetRealmForLevel(profile.Level)
	local nextRealm = StatConfig.Realms[realmIndex + 1]
	self.RealmTitle.Text = realm.Name
	if nextRealm then
		self.RealmSub.Text = string.format("Level %d. %s opens at level %d.", profile.Level, nextRealm.Name, nextRealm.MinLevel)
	else
		self.RealmSub.Text = string.format("Level %d. The final realm.", profile.Level)
	end

	for i, seg in self.RampSegments do
		seg.BackgroundTransparency = if i <= realmIndex then 0 else 0.6
	end
	for i, lbl in self.RampNameLabels do
		lbl.TextColor3 = if i == realmIndex then t.Ink2 else t.Faint
	end
	local frac = 1
	if nextRealm then
		frac = math.clamp((profile.Level - realm.MinLevel) / math.max(1, nextRealm.MinLevel - realm.MinLevel), 0, 1)
	end
	local count = #StatConfig.Realms
	local segW = (self.RampW - 4 * (count - 1)) / count
	local markerX = self.RampX + (realmIndex - 1) * (segW + 4) + segW * frac
	self.RampMarker.Position = UDim2.fromOffset(markerX, self.RampY + 4)

	-- Points
	local points = profile.StatPoints
	local amount = if self.ShiftHeld then 5 else self.Amount
	self.PointsFigure.Text = tostring(points)
	self.PointsFigure.TextColor3 = if points > 0 then t.Ink else t.Faint
	self.PointsLabel.Text = if points > 0
		then (if points == 1 then "point to temper" else "points to temper")
		else string.format("Level up for %d more", StatConfig.PointsPerLevel)
	for value, b in self.AmountButtons do
		local on = value == amount
		b.BackgroundTransparency = if on then 0 else 1
		b.BackgroundColor3 = t.Ink
		b.TextColor3 = if on then t.Paper else t.Muted
	end

	-- Rows
	local canSpend = points >= amount and not self.Pending
	for i, row in self.Rows do
		local selected = i == self.Selected
		row.Frame.BackgroundTransparency = if selected then 0 else 1
		row.Value.Text = tostring(profile.Stats[row.Stat])
		row.Glyph.TextColor3 = if selected then t.Ink2 else t.Muted
		row.Effect.Text = self:_effectText(row.Stat, if selected and canSpend then amount else 0)

		local button = row.Button
		button.Text = if amount == 5 then "Temper ×5" else "Temper"
		button.Active = canSpend
		button.Selectable = canSpend
		if not canSpend then
			button.BackgroundTransparency = 1
			button.TextColor3 = t.Faint
			row.Stroke.Transparency = 0.92
		elseif selected then
			button.BackgroundTransparency = 0
			button.TextColor3 = t.AccentInk
			row.Stroke.Transparency = 1
		else
			button.BackgroundTransparency = 1
			button.TextColor3 = t.Ink
			row.Stroke.Transparency = 0.8
		end
	end
end

function StatusMenu:_spend(statName: string)
	local profile = self.Profile
	if not profile or self.Pending then
		return
	end
	local amount = if self.ShiftHeld then 5 else self.Amount
	if profile.StatPoints < amount then
		return
	end
	-- Lock until the server answers with a fresh profile, so a double tap
	-- cannot send two spends against the same points.
	self.Pending = true
	self:Render()
	AllocateStatEvent:FireServer(statName, amount)
	task.delay(2, function()
		if self.Pending then
			self.Pending = false
			self:Render()
		end
	end)
end

function StatusMenu:_bind()
	table.insert(self.Connections, SyncProfileEvent.OnClientEvent:Connect(function(profile)
		self.Profile = profile
		self.Pending = false
		if self.IsOpen then
			self:Render()
		end
	end))

	local camera = workspace.CurrentCamera
	if camera then
		table.insert(self.Connections, camera:GetPropertyChangedSignal("ViewportSize"):Connect(function()
			if self.IsOpen then
				self:_layout()
			end
		end))
	end

	table.insert(self.Connections, UserInputService.LastInputTypeChanged:Connect(function()
		if self.IsOpen then
			self:_setHints()
		end
	end))

	local function shift(_, state)
		self.ShiftHeld = state == Enum.UserInputState.Begin
		if self.IsOpen then
			self:Render()
		end
	end
	table.insert(self.Connections, UserInputService.InputBegan:Connect(function(input)
		if input.KeyCode == Enum.KeyCode.LeftShift or input.KeyCode == Enum.KeyCode.RightShift then
			shift(nil, Enum.UserInputState.Begin)
		end
	end))
	table.insert(self.Connections, UserInputService.InputEnded:Connect(function(input)
		if input.KeyCode == Enum.KeyCode.LeftShift or input.KeyCode == Enum.KeyCode.RightShift then
			shift(nil, Enum.UserInputState.End)
		end
	end))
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
	self:_setHints()
	self:_layout()

	-- Blur the world behind the menu (Roblox's own camera blur).
	local blur = Lighting:FindFirstChild("StatusMenuBlur") or make("BlurEffect", {
		Name = "StatusMenuBlur",
		Size = 0,
		Parent = Lighting,
	})
	self.Blur = blur

	if reducedMotion() then
		blur.Size = 12
	else
		local target = self.Scale.Scale
		self.Scale.Scale = target * 0.97
		TweenService:Create(self.Scale, TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Scale = target }):Play()
		TweenService:Create(blur, TweenInfo.new(0.25), { Size = 12 }):Play()
	end

	-- Gamepad: close on B, switch amount on the bumpers.
	ContextActionService:BindActionAtPriority("StatusMenuPad", function(_, state, input)
		if state ~= Enum.UserInputState.Begin then
			return Enum.ContextActionResult.Pass
		end
		if input.KeyCode == Enum.KeyCode.ButtonB then
			self:Close()
		else
			self.Amount = if self.Amount == 1 then 5 else 1
			self:Render()
		end
		return Enum.ContextActionResult.Sink
	end, false, Enum.ContextActionPriority.High.Value, Enum.KeyCode.ButtonB, Enum.KeyCode.ButtonL1, Enum.KeyCode.ButtonR1)

	local inputType = UserInputService:GetLastInputType()
	if inputType.Name:sub(1, 7) == "Gamepad" then
		local row = self.Rows[self.Selected]
		GuiService.SelectedObject = if row.Button.Selectable then row.Button else self.CloseButton
	end
end

function StatusMenu:Close()
	if not self.IsOpen then
		return
	end
	self.IsOpen = false
	self.Gui.Enabled = false
	ContextActionService:UnbindAction("StatusMenuPad")
	if GuiService.SelectedObject and GuiService.SelectedObject:IsDescendantOf(self.Gui) then
		GuiService.SelectedObject = nil
	end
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
