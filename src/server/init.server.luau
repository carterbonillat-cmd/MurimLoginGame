--!strict
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local DataStoreService = game:GetService("DataStoreService")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Lighting = game:GetService("Lighting")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local StatConfig = require(Shared:WaitForChild("StatConfig"))

local RemotesFolder = ReplicatedStorage:FindFirstChild("SystemRemotes")
if not RemotesFolder then
	RemotesFolder = Instance.new("Folder")
	RemotesFolder.Name = "SystemRemotes"
	RemotesFolder.Parent = ReplicatedStorage
end

local function getOrCreateRemoteEvent(name: string): RemoteEvent
	local existing = RemotesFolder:FindFirstChild(name)
	if existing and existing:IsA("RemoteEvent") then
		return existing
	end
	local remote = Instance.new("RemoteEvent")
	remote.Name = name
	remote.Parent = RemotesFolder
	return remote
end

local SyncProfileEvent = getOrCreateRemoteEvent("SyncProfile")
local AllocateStatEvent = getOrCreateRemoteEvent("AllocateStat")
local EquipSkillEvent = getOrCreateRemoteEvent("EquipSkill")
local SwitchWorldEvent = getOrCreateRemoteEvent("SwitchWorld")
local WorldTransitionEvent = getOrCreateRemoteEvent("WorldTransition")
local SystemNoticeEvent = getOrCreateRemoteEvent("SystemNotice")
local DebugGainXPEvent = getOrCreateRemoteEvent("DebugGainXP")
local LevelUpEffectEvent = getOrCreateRemoteEvent("LevelUpEffect")
local ToggleSprintEvent = getOrCreateRemoteEvent("ToggleSprint")
local ToggleMeditateEvent = getOrCreateRemoteEvent("ToggleMeditate")
local MeleeAttackEvent = getOrCreateRemoteEvent("MeleeAttack")
local RequestProfileEvent = getOrCreateRemoteEvent("RequestProfile")
local UseSkillEvent = getOrCreateRemoteEvent("UseSkill")
local CombatVFXEvent = getOrCreateRemoteEvent("CombatVFX")

local ProfileStore: DataStore? = nil
local dsOk, dsResult = pcall(function()
	return DataStoreService:GetDataStore("MurimLogin_PlayerData_v1")
end)
if dsOk then
	ProfileStore = dsResult
else
	warn("[MurimLogin] DataStore unavailable (unpublished place) — running in session-only memory mode.")
end

local ActiveProfiles: { [number]: StatConfig.PlayerProfile } = {}
local SprintingPlayers: { [number]: boolean } = {}
local MeditatingPlayers: { [number]: boolean } = {}
local MeleeCooldowns: { [number]: number } = {}
local SkillCooldowns: { [number]: { [string]: number } } = {}
local WorldTravelCooldowns: { [number]: number } = {}

-- ============================================================================
-- LIGHTING & ATMOSPHERE SETUP
-- ============================================================================
local function configureBaseLighting()
	Lighting.ClockTime = 16.5
	Lighting.GeographicLatitude = 34
	Lighting.Brightness = 2.2
	Lighting.Ambient = Color3.fromRGB(72, 74, 84)
	Lighting.OutdoorAmbient = Color3.fromRGB(115, 118, 128)
	Lighting.EnvironmentDiffuseScale = 0.65
	Lighting.EnvironmentSpecularScale = 0.8

	local atmo = Lighting:FindFirstChildOfClass("Atmosphere")
	if not atmo then
		atmo = Instance.new("Atmosphere")
		atmo.Parent = Lighting
	end
	atmo.Density = 0.24
	atmo.Offset = 0.15
	atmo.Color = Color3.fromRGB(210, 205, 195)
	atmo.Decay = Color3.fromRGB(125, 118, 110)
	atmo.Glare = 0.15
	atmo.Haze = 1.2

	local bloom = Lighting:FindFirstChildOfClass("BloomEffect")
	if not bloom then
		bloom = Instance.new("BloomEffect")
		bloom.Parent = Lighting
	end
	bloom.Intensity = 0.45
	bloom.Size = 18
	bloom.Threshold = 1.15
end

task.defer(configureBaseLighting)

-- ============================================================================
-- PROFILE & COMBAT HELPERS
-- ============================================================================
local function deepCopyProfile(source: StatConfig.PlayerProfile): StatConfig.PlayerProfile
	return {
		Level = source.Level,
		XP = source.XP,
		StatPoints = source.StatPoints,
		RealmIndex = source.RealmIndex,
		World = source.World,
		Sect = source.Sect,
		SectRank = source.SectRank,
		SectXP = source.SectXP,
		EquippedSkills = {
			source.EquippedSkills[1] or "BlazingPalm",
			source.EquippedSkills[2] or "ShadowStep",
			source.EquippedSkills[3] or "QiWave",
		},
		Stats = {
			Strength = source.Stats.Strength,
			Agility = source.Stats.Agility,
			Stamina = source.Stats.Stamina,
			Intelligence = source.Stats.Intelligence,
			Qi = source.Stats.Qi,
		},
	}
end

local function applyStatsToCharacter(player: Player, profile: StatConfig.PlayerProfile)
	profile.Stats.Qi = StatConfig.CalculateTotalQiStat(profile)

	local character = player.Character
	if not character then
		return
	end

	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not humanoid then
		return
	end

	local derived = StatConfig.CalculateDerivedStats(profile)
	local prevMax = humanoid.MaxHealth
	humanoid.MaxHealth = derived.MaxHP

	if humanoid.Health >= prevMax or humanoid.Health <= 0 then
		humanoid.Health = derived.MaxHP
	else
		humanoid.Health = math.min(derived.MaxHP, humanoid.Health + (derived.MaxHP - prevMax))
	end

	local isMeditating = MeditatingPlayers[player.UserId] == true
	local isSprinting = SprintingPlayers[player.UserId] == true

	if isMeditating then
		humanoid.WalkSpeed = 0
		humanoid.JumpPower = 0
	else
		humanoid.WalkSpeed = if isSprinting then derived.SprintSpeed else derived.WalkSpeed
		humanoid.UseJumpPower = true
		humanoid.JumpPower = derived.JumpPower
	end

	character:SetAttribute("IsMeditating", isMeditating)
	character:SetAttribute("ActiveWorld", profile.World)
	character:SetAttribute("BaseWalkSpeed", derived.WalkSpeed)
	character:SetAttribute("SprintWalkSpeed", derived.SprintSpeed)

	local prevMaxQi = character:GetAttribute("MaxQi")
	character:SetAttribute("MaxQi", derived.MaxQi)
	local curQi = character:GetAttribute("CurrentQi")
	if type(curQi) ~= "number" or type(prevMaxQi) ~= "number" then
		character:SetAttribute("CurrentQi", derived.MaxQi)
	else
		character:SetAttribute("CurrentQi", math.min(derived.MaxQi, curQi + math.max(0, derived.MaxQi - prevMaxQi)))
	end

	character:SetAttribute("PhysicalDamage", derived.PhysicalDamage)
	character:SetAttribute("Realm", derived.RealmName)
end

local function syncClient(player: Player)
	local profile = ActiveProfiles[player.UserId]
	if profile then
		profile.Stats.Qi = StatConfig.CalculateTotalQiStat(profile)
		SyncProfileEvent:FireClient(player, profile)
	end
end

local function setMeditationState(player: Player, state: boolean)
	local profile = ActiveProfiles[player.UserId]
	if not profile then
		return
	end
	if MeditatingPlayers[player.UserId] == state then
		return
	end

	MeditatingPlayers[player.UserId] = state
	if state then
		SprintingPlayers[player.UserId] = false
	end
	applyStatsToCharacter(player, profile)
end

local function travelToWorld(player: Player, targetWorld: StatConfig.WorldName, instant: boolean?)
	local profile = ActiveProfiles[player.UserId]
	if not profile then
		return
	end

	local now = os.clock()
	if not instant then
		local lastTravel = WorldTravelCooldowns[player.UserId] or 0
		if now - lastTravel < 2.0 then
			return
		end
		WorldTravelCooldowns[player.UserId] = now
	end

	if MeditatingPlayers[player.UserId] then
		setMeditationState(player, false)
	end

	profile.World = targetWorld
	local worldData = StatConfig.Worlds[targetWorld]
	local destination = worldData.PlateauCenter + worldData.SpawnOffset + Vector3.new(0, 2, 0)

	if not instant then
		WorldTransitionEvent:FireClient(player, targetWorld, worldData.DisplayName)
		task.wait(0.35)
	end

	local character = player.Character
	if character then
		local hrp = character:FindFirstChild("HumanoidRootPart") :: BasePart?
		if hrp then
			hrp.AssemblyLinearVelocity = Vector3.zero
			hrp.CFrame = CFrame.new(destination)
		end
	end

	applyStatsToCharacter(player, profile)
	syncClient(player)

	if not instant then
		if targetWorld == "Murim" then
			SystemNoticeEvent:FireClient(
				player,
				"[SYSTEM LOGIN] Arrived at Grand Murim Jianghu Valley! Enter the 4 Sect Compounds to learn Sect Arts."
			)
		else
			SystemNoticeEvent:FireClient(
				player,
				"[SYSTEM LOGOUT] Returned to the Modern Hunter District."
			)
		end
	end
end

local function grantSectXP(player: Player, amount: number)
	local profile = ActiveProfiles[player.UserId]
	if not profile or profile.Sect == "None" or amount <= 0 then
		return
	end
	if profile.SectRank >= #StatConfig.SectRankNames then
		return
	end

	profile.SectXP += math.floor(amount)
	while profile.SectRank < #StatConfig.SectRankNames and profile.SectXP >= StatConfig.GetRequiredSectXP(profile.SectRank) do
		profile.SectXP -= StatConfig.GetRequiredSectXP(profile.SectRank)
		profile.SectRank += 1
		local rankName = StatConfig.SectRankNames[profile.SectRank] or "Elder"
		local sect = StatConfig.GetSectById(profile.Sect)
		SystemNoticeEvent:FireClient(
			player,
			string.format("[SECT PROMOTION] Promoted to %s of %s! (EXP Bonus: %.2fx)", rankName, if sect then sect.Name else profile.Sect, StatConfig.GetSectXPMultiplier(profile))
		)
	end
end

local function grantXP(player: Player, amount: number, silent: boolean?)
	local profile = ActiveProfiles[player.UserId]
	if not profile or amount <= 0 then
		return
	end

	local sectMult = StatConfig.GetSectXPMultiplier(profile)
	local finalAmount = math.max(1, math.floor(amount * sectMult))

	if profile.Sect ~= "None" then
		grantSectXP(player, math.max(1, math.floor(amount * 0.65)))
	end

	local oldLevel = profile.Level
	profile.XP += finalAmount
	local leveledUp = false
	local oldRealm = profile.RealmIndex
	local highestMilestoneHit: number? = nil

	while profile.XP >= StatConfig.GetRequiredXP(profile.Level) do
		profile.XP -= StatConfig.GetRequiredXP(profile.Level)
		profile.Level += 1
		profile.StatPoints += StatConfig.PointsPerLevel
		leveledUp = true

		if profile.Level % 10 == 0 then
			highestMilestoneHit = profile.Level
		end
	end

	if leveledUp then
		local newRealmIndex, realmInfo = StatConfig.GetRealmForLevel(profile.Level)
		profile.RealmIndex = newRealmIndex
		applyStatsToCharacter(player, profile)

		LevelUpEffectEvent:FireAllClients(
			player,
			profile.Level,
			highestMilestoneHit ~= nil,
			realmInfo.Color
		)

		if not silent then
			SystemNoticeEvent:FireClient(
				player,
				string.format("[SYSTEM] Level Up! You are now Level %d (+%d Stat Points).", profile.Level, StatConfig.PointsPerLevel)
			)
		end

		for _, skill in ipairs(StatConfig.MartialSkills) do
			if skill.UnlockLevel > oldLevel and skill.UnlockLevel <= profile.Level then
				local canUse = StatConfig.CanUseSkill(profile, skill)
				if canUse then
					SystemNoticeEvent:FireClient(
						player,
						string.format("[MARTIAL ART UNLOCKED] %s (Lv.%d)! Equip it in [J] -> Martial Arts.", skill.Name, skill.UnlockLevel)
					)
				end
			end
		end

		if newRealmIndex > oldRealm then
			SystemNoticeEvent:FireClient(
				player,
				string.format("[REALM BREAKTHROUGH] You have ascended to %s!", realmInfo.Name)
			)
		end

		if highestMilestoneHit then
			SystemNoticeEvent:FireClient(
				player,
				string.format("[MILESTONE LV.%d] Lotus Meridian Expansion Complete!", highestMilestoneHit)
			)
		end
	end

	syncClient(player)
end

local function showFloatingDamage(position: Vector3, damage: number, isSkill: boolean, colorOverride: Color3?)
	local anchor = Instance.new("Part")
	anchor.Anchored = true
	anchor.CanCollide = false
	anchor.Transparency = 1
	anchor.Size = Vector3.new(0.2, 0.2, 0.2)
	anchor.Position = position + Vector3.new((math.random() - 0.5) * 1.5, 2.5, (math.random() - 0.5) * 1.5)
	anchor.Parent = workspace

	local billboard = Instance.new("BillboardGui")
	billboard.Size = UDim2.new(0, 120, 0, 40)
	billboard.MaxDistance = 85
	billboard.AlwaysOnTop = true
	billboard.Parent = anchor

	local lbl = Instance.new("TextLabel")
	lbl.Size = UDim2.new(1, 0, 1, 0)
	lbl.BackgroundTransparency = 1
	lbl.Font = Enum.Font.GothamBlack
	lbl.TextSize = if isSkill then 22 else 17
	lbl.TextColor3 = colorOverride or (if isSkill then Color3.fromRGB(95, 205, 255) else Color3.fromRGB(222, 185, 115))
	lbl.TextStrokeTransparency = 0.1
	lbl.Text = "-" .. tostring(math.floor(damage))
	lbl.Parent = billboard

	TweenService:Create(anchor, TweenInfo.new(0.65, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Position = anchor.Position + Vector3.new(0, 2.5, 0),
	}):Play()
	TweenService:Create(lbl, TweenInfo.new(0.65), {
		TextTransparency = 1,
		TextStrokeTransparency = 1,
	}):Play()

	task.delay(0.7, function()
		anchor:Destroy()
	end)
end

local function dealAreaDamage(
	attacker: Player,
	origin: Vector3,
	radius: number,
	damage: number,
	knockbackDirection: Vector3?,
	knockbackForce: number,
	isSkill: boolean,
	dmgColor: Color3?
): number
	local attackerChar = attacker.Character
	local hitCount = 0
	local alreadyHit: { [Model]: boolean } = {}

	for _, obj in ipairs(workspace:GetDescendants()) do
		if obj:IsA("Humanoid") and obj.Health > 0 then
			local targetChar = obj.Parent
			if targetChar and targetChar:IsA("Model") and targetChar ~= attackerChar and not alreadyHit[targetChar] then
				local targetHrp = targetChar:FindFirstChild("HumanoidRootPart") :: BasePart?
				if targetHrp and (targetHrp.Position - origin).Magnitude <= radius then
					alreadyHit[targetChar] = true
					hitCount += 1
					obj:TakeDamage(damage)
					showFloatingDamage(targetHrp.Position, damage, isSkill, dmgColor)

					local targetPlayer = Players:GetPlayerFromCharacter(targetChar)
					if targetPlayer and MeditatingPlayers[targetPlayer.UserId] then
						setMeditationState(targetPlayer, false)
					end

					if knockbackDirection and knockbackForce > 0 then
						local pushDir = (knockbackDirection * Vector3.new(1, 0, 1))
						if pushDir.Magnitude > 0.01 then
							local kbMult = if targetChar:GetAttribute("IsBoss") then 0.25 else 1.0
							targetHrp.AssemblyLinearVelocity = pushDir.Unit * (knockbackForce * kbMult) + Vector3.new(0, 12 * kbMult, 0)
						end
					end

					local xpReward = targetChar:GetAttribute("XPReward")
					local bonusXP = if type(xpReward) == "number" then xpReward else 65
					grantXP(attacker, if isSkill then 18 else 10, true)
					if obj.Health <= 0 then
						grantXP(attacker, bonusXP, false)
					end
				end
			end
		end
	end

	return hitCount
end

-- ============================================================================
-- ARCHITECTURAL & ENVIRONMENT PRIMITIVES
-- ============================================================================
local function makePart(
	parent: Instance,
	size: Vector3,
	cframe: CFrame,
	color: Color3,
	material: Enum.Material,
	transparency: number?,
	canCollide: boolean?
): BasePart
	local p = Instance.new("Part")
	p.Anchored = true
	p.Size = size
	p.CFrame = cframe
	p.Color = color
	p.Material = material
	p.Transparency = transparency or 0
	p.CanCollide = if canCollide == nil then true else canCollide
	p.Parent = parent
	return p
end

local function spawnTree(parent: Instance, pos: Vector3, trunkColor: Color3, leafColor: Color3, leafMat: Enum.Material, scale: number, hasPetals: boolean?)
	makePart(
		parent,
		Vector3.new(1.5 * scale, 8.5 * scale, 1.5 * scale),
		CFrame.new(pos + Vector3.new(0, 4.25 * scale, 0)),
		trunkColor,
		Enum.Material.Wood
	)
	local offsets = {
		{ off = Vector3.new(0, 10.2 * scale, 0), sz = Vector3.new(8.5 * scale, 5.5 * scale, 8.5 * scale) },
		{ off = Vector3.new(2.5 * scale, 8.8 * scale, -1.8 * scale), sz = Vector3.new(6.2 * scale, 4.4 * scale, 6.2 * scale) },
		{ off = Vector3.new(-2.4 * scale, 9.0 * scale, 2.0 * scale), sz = Vector3.new(5.8 * scale, 4.2 * scale, 5.8 * scale) },
	}
	for idx, b in ipairs(offsets) do
		local canopy = Instance.new("Part")
		canopy.Anchored = true
		canopy.Shape = Enum.PartType.Ball
		canopy.Size = b.sz
		canopy.Position = pos + b.off
		canopy.Color = leafColor
		canopy.Material = leafMat
		canopy.Parent = parent

		if hasPetals and idx == 1 then
			local emitter = Instance.new("ParticleEmitter")
			emitter.Color = ColorSequence.new(Color3.fromRGB(255, 195, 220))
			emitter.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.25), NumberSequenceKeypoint.new(1, 0.1) })
			emitter.Lifetime = NumberRange.new(3.5, 5.5)
			emitter.Rate = 4
			emitter.Speed = NumberRange.new(1.5, 3.5)
			emitter.SpreadAngle = Vector2.new(45, 45)
			emitter.Acceleration = Vector3.new(1.2, -3.5, 0.8)
			emitter.Parent = canopy
		end
	end
end

local function spawnBambooStalk(parent: Instance, pos: Vector3, height: number)
	local stalk = Instance.new("Part")
	stalk.Anchored = true
	stalk.Shape = Enum.PartType.Cylinder
	stalk.Size = Vector3.new(height, 0.72, 0.72)
	stalk.CFrame = CFrame.new(pos + Vector3.new(0, height / 2, 0)) * CFrame.Angles(0, 0, math.rad(90))
	stalk.Color = Color3.fromRGB(72, 152, 74)
	stalk.Material = Enum.Material.SmoothPlastic
	stalk.Parent = parent

	for ringY = 3.5, height - 2, 3.8 do
		local ring = Instance.new("Part")
		ring.Anchored = true
		ring.CanCollide = false
		ring.Shape = Enum.PartType.Cylinder
		ring.Size = Vector3.new(0.24, 0.84, 0.84)
		ring.CFrame = CFrame.new(pos + Vector3.new(0, ringY, 0)) * CFrame.Angles(0, 0, math.rad(90))
		ring.Color = Color3.fromRGB(48, 105, 52)
		ring.Parent = parent
	end

	makePart(
		parent,
		Vector3.new(3.8, 0.3, 1.4),
		CFrame.new(pos + Vector3.new(1.5, height - 1.5, 0)) * CFrame.Angles(0, 0, math.rad(-18)),
		Color3.fromRGB(92, 178, 86),
		Enum.Material.Grass,
		0,
		false
	)
	makePart(
		parent,
		Vector3.new(3.5, 0.3, 1.3),
		CFrame.new(pos + Vector3.new(-1.4, height - 3.2, 0.8)) * CFrame.Angles(0, math.rad(35), math.rad(20)),
		Color3.fromRGB(82, 165, 78),
		Enum.Material.Grass,
		0,
		false
	)
end

local function spawnStoneLantern(parent: Instance, pos: Vector3, glowColor: Color3)
	makePart(parent, Vector3.new(2.2, 0.8, 2.2), CFrame.new(pos + Vector3.new(0, 0.4, 0)), Color3.fromRGB(98, 96, 94), Enum.Material.Granite)
	makePart(parent, Vector3.new(1.1, 3.4, 1.1), CFrame.new(pos + Vector3.new(0, 2.5, 0)), Color3.fromRGB(115, 112, 108), Enum.Material.Granite)
	local core = makePart(parent, Vector3.new(1.8, 1.4, 1.8), CFrame.new(pos + Vector3.new(0, 4.8, 0)), glowColor, Enum.Material.Neon, 0.1, false)
	local light = Instance.new("PointLight")
	light.Color = glowColor
	light.Range = 18
	light.Brightness = 1.2
	light.Parent = core
	makePart(parent, Vector3.new(2.8, 0.7, 2.8), CFrame.new(pos + Vector3.new(0, 5.8, 0)), Color3.fromRGB(58, 58, 64), Enum.Material.Slate)
end

local function spawnFireBrazier(parent: Instance, pos: Vector3, flameColor: Color3)
	makePart(parent, Vector3.new(3.2, 2.2, 3.2), CFrame.new(pos + Vector3.new(0, 1.1, 0)), Color3.fromRGB(48, 46, 52), Enum.Material.Basalt)
	local core = makePart(parent, Vector3.new(2.2, 1.6, 2.2), CFrame.new(pos + Vector3.new(0, 2.7, 0)), flameColor, Enum.Material.Neon, 0.15, false)
	local fire = Instance.new("Fire")
	fire.Color = flameColor
	fire.SecondaryColor = Color3.fromRGB(255, 220, 110)
	fire.Size = 5
	fire.Heat = 6
	fire.Parent = core
	local light = Instance.new("PointLight")
	light.Color = flameColor
	light.Range = 24
	light.Brightness = 1.6
	light.Parent = core
end

local function spawnWeaponRack(parent: Instance, baseCf: CFrame, bladeColor: Color3)
	makePart(parent, Vector3.new(0.5, 4.8, 0.5), baseCf * CFrame.new(-2.4, 2.4, 0), Color3.fromRGB(78, 52, 34), Enum.Material.Wood)
	makePart(parent, Vector3.new(0.5, 4.8, 0.5), baseCf * CFrame.new(2.4, 2.4, 0), Color3.fromRGB(78, 52, 34), Enum.Material.Wood)
	makePart(parent, Vector3.new(5.4, 0.4, 0.4), baseCf * CFrame.new(0, 1.6, 0), Color3.fromRGB(78, 52, 34), Enum.Material.Wood)
	makePart(parent, Vector3.new(5.4, 0.4, 0.4), baseCf * CFrame.new(0, 3.8, 0), Color3.fromRGB(78, 52, 34), Enum.Material.Wood)

	for _, xOff in ipairs({ -1.4, 0, 1.4 }) do
		makePart(parent, Vector3.new(0.22, 4.6, 0.12), baseCf * CFrame.new(xOff, 2.6, 0) * CFrame.Angles(math.rad(12), 0, 0), bladeColor, Enum.Material.Metal, 0, false)
		makePart(parent, Vector3.new(0.7, 0.18, 0.25), baseCf * CFrame.new(xOff, 1.3, -0.25), Color3.fromRGB(218, 178, 95), Enum.Material.Metal, 0, false)
	end
end

local function spawnMeditationMat(parent: Instance, pos: Vector3, matColor: Color3)
	makePart(parent, Vector3.new(4.2, 0.25, 4.2), CFrame.new(pos + Vector3.new(0, 0.12, 0)), matColor, Enum.Material.Fabric)
	makePart(parent, Vector3.new(4.5, 0.18, 4.5), CFrame.new(pos + Vector3.new(0, 0.09, 0)), Color3.fromRGB(218, 178, 95), Enum.Material.WoodPlanks)
end

local function spawnMountainRidge(parent: Instance, center: Vector3, distance: number, peakColor: Color3, rockMat: Enum.Material)
	for i = 1, 16 do
		local angle = (i / 16) * math.pi * 2
		local dist = distance + ((i % 3) * 28)
		local mx = center.X + math.cos(angle) * dist
		local mz = center.Z + math.sin(angle) * dist
		local width = 95 + (i % 4) * 24
		local height = 85 + (i % 5) * 32
		makePart(
			parent,
			Vector3.new(width, height, width),
			CFrame.new(mx, height * 0.35 - 15, mz) * CFrame.Angles(math.rad(12), angle, math.rad(18)),
			peakColor,
			rockMat
		)
	end
end

local function buildShojiScreenPanel(
	parent: Instance,
	centerCf: CFrame,
	width: number,
	height: number,
	woodColor: Color3,
	paperColor: Color3
)
	makePart(parent, Vector3.new(width, height, 0.16), centerCf, paperColor, Enum.Material.Glass, 0.28, true)

	local frameThick = 0.26
	makePart(parent, Vector3.new(width, frameThick, 0.3), centerCf * CFrame.new(0, height / 2 - frameThick / 2, 0), woodColor, Enum.Material.Wood, 0, false)
	makePart(parent, Vector3.new(width, frameThick, 0.3), centerCf * CFrame.new(0, -height / 2 + frameThick / 2, 0), woodColor, Enum.Material.Wood, 0, false)
	makePart(parent, Vector3.new(frameThick, height, 0.3), centerCf * CFrame.new(-width / 2 + frameThick / 2, 0, 0), woodColor, Enum.Material.Wood, 0, false)
	makePart(parent, Vector3.new(frameThick, height, 0.3), centerCf * CFrame.new(width / 2 - frameThick / 2, 0, 0), woodColor, Enum.Material.Wood, 0, false)

	local cols = math.max(2, math.floor(width / 2.2))
	for c = 1, cols - 1 do
		local xOff = -width / 2 + (width / cols) * c
		makePart(parent, Vector3.new(0.11, height - frameThick, 0.22), centerCf * CFrame.new(xOff, 0, 0), woodColor, Enum.Material.Wood, 0, false)
	end

	local rows = math.max(3, math.floor(height / 2.0))
	for r = 1, rows - 1 do
		local yOff = -height / 2 + (height / rows) * r
		makePart(parent, Vector3.new(width - frameThick, 0.11, 0.22), centerCf * CFrame.new(0, yOff, 0), woodColor, Enum.Material.Wood, 0, false)
	end
end

local function buildOrientalPavilion(
	parent: Instance,
	baseCf: CFrame,
	width: number,
	depth: number,
	height: number,
	wallColor: Color3,
	woodColor: Color3,
	roofColor: Color3,
	openFront: boolean,
	shojiTint: Color3?
)
	local paperCol = shojiTint or Color3.fromRGB(248, 240, 222)

	makePart(parent, Vector3.new(width + 4, 1.6, depth + 4), baseCf * CFrame.new(0, 0.8, 0), Color3.fromRGB(132, 130, 126), Enum.Material.Granite)

	local halfW = width / 2 - 0.8
	local halfD = depth / 2 - 0.8
	for _, xOff in ipairs({ -halfW, 0, halfW }) do
		for _, zOff in ipairs({ -halfD, halfD }) do
			if not (openFront and zOff > 0 and xOff == 0) then
				local p = Instance.new("Part")
				p.Anchored = true
				p.Shape = Enum.PartType.Cylinder
				p.Size = Vector3.new(height, 1.3, 1.3)
				p.CFrame = baseCf * CFrame.new(xOff, 1.6 + height / 2, zOff) * CFrame.Angles(0, 0, math.rad(90))
				p.Color = woodColor
				p.Material = Enum.Material.Wood
				p.Parent = parent
			end
		end
	end

	local wallMidY = 1.6 + height / 2
	makePart(parent, Vector3.new(width - 1.2, 2.2, 0.9), baseCf * CFrame.new(0, 1.6 + 1.1, -halfD), wallColor, Enum.Material.SmoothPlastic)
	buildShojiScreenPanel(parent, baseCf * CFrame.new(0, 1.6 + 2.2 + (height - 2.2) / 2, -halfD), width - 2.4, height - 2.2, woodColor, paperCol)

	for _, sideX in ipairs({ -halfW, halfW }) do
		makePart(parent, Vector3.new(0.9, 2.4, depth - 1.2), baseCf * CFrame.new(sideX, 1.6 + 1.2, 0), wallColor, Enum.Material.SmoothPlastic)
		buildShojiScreenPanel(
			parent,
			baseCf * CFrame.new(sideX, 1.6 + 2.4 + (height - 2.4) / 2, 0) * CFrame.Angles(0, math.rad(90), 0),
			depth - 2.4,
			height - 2.4,
			woodColor,
			paperCol
		)
	end

	if openFront then
		local sideDoorW = (width - 12) / 2
		if sideDoorW > 3 then
			buildShojiScreenPanel(parent, baseCf * CFrame.new(-(6 + sideDoorW / 2), wallMidY, halfD), sideDoorW, height, woodColor, paperCol)
			buildShojiScreenPanel(parent, baseCf * CFrame.new((6 + sideDoorW / 2), wallMidY, halfD), sideDoorW, height, woodColor, paperCol)
		end
	end

	makePart(parent, Vector3.new(width + 1, 1.1, depth + 1), baseCf * CFrame.new(0, 1.6 + height, 0), woodColor, Enum.Material.Wood)

	local roofY1 = 1.6 + height + 1.2
	makePart(parent, Vector3.new(width + 8, 1.4, depth + 8), baseCf * CFrame.new(0, roofY1, 0), roofColor, Enum.Material.Slate)
	makePart(parent, Vector3.new(width + 10.5, 0.6, 2.2), baseCf * CFrame.new(0, roofY1 + 0.5, -(depth / 2 + 4.2)) * CFrame.Angles(math.rad(-16), 0, 0), roofColor, Enum.Material.Slate, 0, false)
	makePart(parent, Vector3.new(width + 10.5, 0.6, 2.2), baseCf * CFrame.new(0, roofY1 + 0.5, (depth / 2 + 4.2)) * CFrame.Angles(math.rad(16), 0, 0), roofColor, Enum.Material.Slate, 0, false)

	makePart(parent, Vector3.new(width * 0.65, 3.5, depth * 0.65), baseCf * CFrame.new(0, roofY1 + 2.4, 0), woodColor, Enum.Material.WoodPlanks)
	local roofY2 = roofY1 + 4.6
	makePart(parent, Vector3.new(width * 0.78 + 5, 1.4, depth * 0.78 + 5), baseCf * CFrame.new(0, roofY2, 0), roofColor, Enum.Material.Slate)
	makePart(parent, Vector3.new(width * 0.6 + 4, 1.2, 1.4), baseCf * CFrame.new(0, roofY2 + 1.1, 0), woodColor, Enum.Material.Wood)
end

local function buildSectPerimeterAndGate(
	parent: Instance,
	center: Vector3,
	width: number,
	depth: number,
	gateSide: "North" | "South" | "East" | "West",
	wallColor: Color3,
	wallMat: Enum.Material,
	roofColor: Color3,
	gateTitle: string,
	titleColor: Color3
)
	local wallHeight = 14
	local wallThick = 3.2
	local gateWidth = 22
	local halfW = width / 2
	local halfD = depth / 2

	local function buildWallSegment(pos: Vector3, sz: Vector3)
		makePart(parent, sz, CFrame.new(pos + Vector3.new(0, wallHeight / 2, 0)), wallColor, wallMat)
		makePart(parent, Vector3.new(sz.X + 1.4, 1.2, sz.Z + 1.4), CFrame.new(pos + Vector3.new(0, wallHeight + 0.6, 0)), roofColor, Enum.Material.Slate)
	end

	if gateSide == "North" then
		local sideLen = (width - gateWidth) / 2
		buildWallSegment(center + Vector3.new(-(gateWidth / 2 + sideLen / 2), 0, -halfD), Vector3.new(sideLen, wallHeight, wallThick))
		buildWallSegment(center + Vector3.new((gateWidth / 2 + sideLen / 2), 0, -halfD), Vector3.new(sideLen, wallHeight, wallThick))
	else
		buildWallSegment(center + Vector3.new(0, 0, -halfD), Vector3.new(width + wallThick, wallHeight, wallThick))
	end

	if gateSide == "South" then
		local sideLen = (width - gateWidth) / 2
		buildWallSegment(center + Vector3.new(-(gateWidth / 2 + sideLen / 2), 0, halfD), Vector3.new(sideLen, wallHeight, wallThick))
		buildWallSegment(center + Vector3.new((gateWidth / 2 + sideLen / 2), 0, halfD), Vector3.new(sideLen, wallHeight, wallThick))
	else
		buildWallSegment(center + Vector3.new(0, 0, halfD), Vector3.new(width + wallThick, wallHeight, wallThick))
	end

	if gateSide == "West" then
		local sideLen = (depth - gateWidth) / 2
		buildWallSegment(center + Vector3.new(-halfW, 0, -(gateWidth / 2 + sideLen / 2)), Vector3.new(wallThick, wallHeight, sideLen))
		buildWallSegment(center + Vector3.new(-halfW, 0, (gateWidth / 2 + sideLen / 2)), Vector3.new(wallThick, wallHeight, sideLen))
	else
		buildWallSegment(center + Vector3.new(-halfW, 0, 0), Vector3.new(wallThick, wallHeight, depth))
	end

	if gateSide == "East" then
		local sideLen = (depth - gateWidth) / 2
		buildWallSegment(center + Vector3.new(halfW, 0, -(gateWidth / 2 + sideLen / 2)), Vector3.new(wallThick, wallHeight, sideLen))
		buildWallSegment(center + Vector3.new(halfW, 0, (gateWidth / 2 + sideLen / 2)), Vector3.new(wallThick, wallHeight, sideLen))
	else
		buildWallSegment(center + Vector3.new(halfW, 0, 0), Vector3.new(wallThick, wallHeight, depth))
	end

	local gateCf = CFrame.new(center)
	if gateSide == "South" then
		gateCf = CFrame.new(center + Vector3.new(0, 0, halfD))
	elseif gateSide == "North" then
		gateCf = CFrame.new(center + Vector3.new(0, 0, -halfD)) * CFrame.Angles(0, math.rad(180), 0)
	elseif gateSide == "East" then
		gateCf = CFrame.new(center + Vector3.new(halfW, 0, 0)) * CFrame.Angles(0, math.rad(90), 0)
	else
		gateCf = CFrame.new(center + Vector3.new(-halfW, 0, 0)) * CFrame.Angles(0, math.rad(-90), 0)
	end

	makePart(parent, Vector3.new(5.5, 20, 8.5), gateCf * CFrame.new(-11.5, 10, 0), wallColor, wallMat)
	makePart(parent, Vector3.new(5.5, 20, 8.5), gateCf * CFrame.new(11.5, 10, 0), wallColor, wallMat)

	makePart(parent, Vector3.new(28, 2.4, 9.5), gateCf * CFrame.new(0, 18.8, 0), Color3.fromRGB(78, 52, 34), Enum.Material.Wood)
	makePart(parent, Vector3.new(34, 1.8, 13.5), gateCf * CFrame.new(0, 21.0, 0), roofColor, Enum.Material.Slate)
	makePart(parent, Vector3.new(22, 4.5, 8.5), gateCf * CFrame.new(0, 24.0, 0), Color3.fromRGB(78, 52, 34), Enum.Material.WoodPlanks)
	makePart(parent, Vector3.new(27, 1.8, 11.5), gateCf * CFrame.new(0, 27.0, 0), roofColor, Enum.Material.Slate)

	local plaqueBorder = makePart(parent, Vector3.new(17.6, 3.8, 0.9), gateCf * CFrame.new(0, 16.0, 4.4), Color3.fromRGB(218, 178, 95), Enum.Material.Metal, 0, false)
	local plaque = makePart(parent, Vector3.new(16.8, 3.2, 1.05), plaqueBorder.CFrame, Color3.fromRGB(24, 18, 16), Enum.Material.Wood, 0, false)

	for _, faceId in ipairs({ Enum.NormalId.Front, Enum.NormalId.Back }) do
		local sGui = Instance.new("SurfaceGui")
		sGui.Face = faceId
		sGui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
		sGui.PixelsPerStud = 35
		sGui.LightInfluence = 0
		sGui.Parent = plaque

		local sLbl = Instance.new("TextLabel")
		sLbl.Size = UDim2.new(1, -16, 1, -8)
		sLbl.Position = UDim2.new(0, 8, 0, 4)
		sLbl.BackgroundTransparency = 1
		sLbl.Font = Enum.Font.Fondamento
		sLbl.TextScaled = true
		sLbl.TextColor3 = titleColor
		sLbl.TextStrokeColor3 = Color3.fromRGB(0, 0, 0)
		sLbl.TextStrokeTransparency = 0.15
		sLbl.Text = gateTitle
		sLbl.Parent = sGui
	end
end

local function spawnTrainingDummy(spawnPos: Vector3, title: string, maxHp: number, parentFolder: Instance?)
	local dummy = Instance.new("Model")
	dummy.Name = title

	local base = Instance.new("Part")
	base.Name = "BaseStand"
	base.Anchored = true
	base.Size = Vector3.new(3.2, 0.6, 3.2)
	base.Position = spawnPos + Vector3.new(0, 0.3, 0)
	base.Color = Color3.fromRGB(82, 62, 44)
	base.Material = Enum.Material.WoodPlanks
	base.Parent = dummy

	local hrp = Instance.new("Part")
	hrp.Name = "HumanoidRootPart"
	hrp.Size = Vector3.new(1.8, 3.2, 1.4)
	hrp.Position = spawnPos + Vector3.new(0, 2.2, 0)
	hrp.Anchored = true
	hrp.Color = Color3.fromRGB(158, 114, 68)
	hrp.Material = Enum.Material.WoodPlanks
	hrp.Parent = dummy

	local crossArm = Instance.new("Part")
	crossArm.Anchored = true
	crossArm.Size = Vector3.new(4.2, 0.55, 0.55)
	crossArm.Position = spawnPos + Vector3.new(0, 3.1, 0)
	crossArm.Color = Color3.fromRGB(122, 84, 48)
	crossArm.Material = Enum.Material.Wood
	crossArm.Parent = dummy

	local head = Instance.new("Part")
	head.Name = "Head"
	head.Shape = Enum.PartType.Ball
	head.Size = Vector3.new(1.5, 1.5, 1.5)
	head.Position = spawnPos + Vector3.new(0, 4.5, 0)
	head.Anchored = true
	head.Color = Color3.fromRGB(195, 148, 94)
	head.Material = Enum.Material.Wood
	head.Parent = dummy

	local humanoid = Instance.new("Humanoid")
	humanoid.MaxHealth = maxHp
	humanoid.Health = maxHp
	humanoid.WalkSpeed = 0
	humanoid.DisplayName = title
	humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.Viewer
	humanoid.HealthDisplayDistance = 65
	humanoid.NameDisplayDistance = 65
	humanoid.Parent = dummy

	dummy:SetAttribute("XPReward", 65)
	dummy.PrimaryPart = hrp
	dummy.Parent = parentFolder or workspace

	humanoid.Died:Connect(function()
		task.delay(2.5, function()
			dummy:Destroy()
			spawnTrainingDummy(spawnPos, title, maxHp, parentFolder)
		end)
	end)
end

-- ============================================================================
-- ARTICULATED MONSTER & DUNGEON BOSS MODELS + ANIMATIONS + SPECIAL ABILITIES
-- ============================================================================
type MonsterConfig = {
	Name: string,
	RankTag: string,
	Archetype: "Goblin" | "Orc" | "ShadowKnight",
	IsBoss: boolean?,
	BossAbility: ("GoblinSlam" | "OrcCleave" | "AbyssalNova")?,
	RespawnTime: number?,
	MaxHP: number,
	Damage: number,
	WalkSpeed: number,
	XPReward: number,
	Scale: number,
	SkinColor: Color3,
	ArmorColor: Color3,
	TrimColor: Color3,
	EyeColor: Color3,
	WeaponColor: Color3,
}

local function createMotor(part0: BasePart, part1: BasePart, c0: CFrame, c1: CFrame, name: string): Motor6D
	local m = Instance.new("Motor6D")
	m.Name = name
	m.Part0 = part0
	m.Part1 = part1
	m.C0 = c0
	m.C1 = c1
	m.Parent = part0
	return m
end

local function weldParts(part0: BasePart, part1: BasePart)
	local w = Instance.new("WeldConstraint")
	w.Part0 = part0
	w.Part1 = part1
	w.Parent = part0
end

local function spawnDungeonMonster(spawnPos: Vector3, cfg: MonsterConfig, parentFolder: Instance)
	local s = cfg.Scale
	local isBoss = cfg.IsBoss == true
	local mob = Instance.new("Model")
	mob.Name = cfg.Name
	mob:SetAttribute("XPReward", cfg.XPReward)
	mob:SetAttribute("IsBoss", isBoss)

	local hrp = Instance.new("Part")
	hrp.Name = "HumanoidRootPart"
	hrp.Size = Vector3.new(2 * s, 2 * s, 1 * s)
	hrp.Position = spawnPos + Vector3.new(0, 3.6 * s, 0)
	hrp.Transparency = 1
	hrp.CanCollide = false
	hrp.Parent = mob

	local torso = Instance.new("Part")
	torso.Name = "Torso"
	torso.Size = Vector3.new(2.1 * s, 2.1 * s, 1.15 * s)
	torso.CFrame = hrp.CFrame
	torso.Color = cfg.ArmorColor
	torso.Material = Enum.Material.Metal
	torso.Parent = mob
	local rootJoint = createMotor(hrp, torso, CFrame.new(), CFrame.new(), "RootJoint")

	local chest = Instance.new("Part")
	chest.Size = Vector3.new(2.28 * s, 1.3 * s, 1.32 * s)
	chest.CFrame = torso.CFrame * CFrame.new(0, 0.35 * s, 0)
	chest.Color = cfg.TrimColor
	chest.Material = Enum.Material.Slate
	chest.CanCollide = false
	chest.Parent = mob
	weldParts(torso, chest)

	local coreRune = Instance.new("Part")
	coreRune.Size = Vector3.new(0.55 * s, 0.55 * s, 0.2 * s)
	coreRune.CFrame = chest.CFrame * CFrame.new(0, 0.05 * s, -0.62 * s) * CFrame.Angles(0, 0, math.rad(45))
	coreRune.Color = cfg.WeaponColor
	coreRune.Material = Enum.Material.Neon
	coreRune.CanCollide = false
	coreRune.Parent = mob
	weldParts(chest, coreRune)

	local belt = Instance.new("Part")
	belt.Size = Vector3.new(2.22 * s, 0.36 * s, 1.26 * s)
	belt.CFrame = torso.CFrame * CFrame.new(0, -0.85 * s, 0)
	belt.Color = cfg.WeaponColor
	belt.Material = Enum.Material.Neon
	belt.CanCollide = false
	belt.Parent = mob
	weldParts(torso, belt)

	local head = Instance.new("Part")
	head.Name = "Head"
	head.Size = Vector3.new(1.38 * s, 1.38 * s, 1.38 * s)
	head.CFrame = torso.CFrame * CFrame.new(0, 1.74 * s, 0)
	head.Color = cfg.SkinColor
	head.Material = Enum.Material.SmoothPlastic
	head.Parent = mob
	createMotor(torso, head, CFrame.new(0, 1.05 * s, 0), CFrame.new(0, -0.69 * s, 0), "Neck")

	for _, xSide in ipairs({ -0.32 * s, 0.32 * s }) do
		local eye = Instance.new("Part")
		eye.Size = Vector3.new(0.3 * s, 0.14 * s, 0.15 * s)
		eye.CFrame = head.CFrame * CFrame.new(xSide, 0.08 * s, -0.68 * s) * CFrame.Angles(0, 0, math.rad(xSide > 0 and 14 or -14))
		eye.Color = cfg.EyeColor
		eye.Material = Enum.Material.Neon
		eye.CanCollide = false
		eye.Parent = mob
		weldParts(head, eye)
	end

	if cfg.Archetype == "Goblin" then
		for _, xSide in ipairs({ -0.85 * s, 0.85 * s }) do
			local ear = Instance.new("Part")
			ear.Size = Vector3.new(0.62 * s, 0.24 * s, 0.2 * s)
			ear.CFrame = head.CFrame * CFrame.new(xSide, 0.12 * s, 0) * CFrame.Angles(0, 0, math.rad(xSide > 0 and 24 or -24))
			ear.Color = cfg.SkinColor
			ear.CanCollide = false
			ear.Parent = mob
			weldParts(head, ear)
		end
		if isBoss then
			for _, xHorn in ipairs({ -0.5 * s, 0, 0.5 * s }) do
				local spike = Instance.new("Part")
				spike.Size = Vector3.new(0.2 * s, 0.7 * s, 0.2 * s)
				spike.CFrame = head.CFrame * CFrame.new(xHorn, 0.92 * s, -0.2 * s)
				spike.Color = Color3.fromRGB(245, 235, 200)
				spike.CanCollide = false
				spike.Parent = mob
				weldParts(head, spike)
			end
		end
	elseif cfg.Archetype == "Orc" then
		for _, xSide in ipairs({ -0.36 * s, 0.36 * s }) do
			local tusk = Instance.new("Part")
			tusk.Size = Vector3.new(0.18 * s, 0.58 * s, 0.18 * s)
			tusk.CFrame = head.CFrame * CFrame.new(xSide, -0.38 * s, -0.7 * s) * CFrame.Angles(math.rad(-25), 0, 0)
			tusk.Color = Color3.fromRGB(242, 234, 212)
			tusk.CanCollide = false
			tusk.Parent = mob
			weldParts(head, tusk)
		end
		local crest = Instance.new("Part")
		crest.Size = Vector3.new(0.3 * s, 0.65 * s, 1.25 * s)
		crest.CFrame = head.CFrame * CFrame.new(0, 0.85 * s, 0.05 * s)
		crest.Color = if isBoss then cfg.WeaponColor else Color3.fromRGB(35, 25, 25)
		crest.Material = if isBoss then Enum.Material.Neon else Enum.Material.SmoothPlastic
		crest.CanCollide = false
		crest.Parent = mob
		weldParts(head, crest)
	else
		local helm = Instance.new("Part")
		helm.Size = Vector3.new(1.56 * s, 1.52 * s, 1.56 * s)
		helm.CFrame = head.CFrame * CFrame.new(0, 0.06 * s, 0.04 * s)
		helm.Color = cfg.ArmorColor
		helm.Material = Enum.Material.Metal
		helm.CanCollide = false
		helm.Parent = mob
		weldParts(head, helm)

		for _, xSide in ipairs({ -0.68 * s, 0.68 * s }) do
			local horn = Instance.new("Part")
			horn.Size = Vector3.new(0.26 * s, (if isBoss then 1.55 else 1.15) * s, 0.26 * s)
			horn.CFrame = helm.CFrame * CFrame.new(xSide, 0.95 * s, -0.1 * s) * CFrame.Angles(math.rad(15), 0, math.rad(xSide > 0 and -26 or 26))
			horn.Color = cfg.WeaponColor
			horn.Material = Enum.Material.Neon
			horn.CanCollide = false
			horn.Parent = mob
			weldParts(helm, horn)
		end

		local cape = Instance.new("Part")
		cape.Size = Vector3.new(2.2 * s, 3.6 * s, 0.18 * s)
		cape.CFrame = torso.CFrame * CFrame.new(0, -0.65 * s, 0.74 * s) * CFrame.Angles(math.rad(14), 0, 0)
		cape.Color = if isBoss then Color3.fromRGB(48, 16, 72) else Color3.fromRGB(22, 16, 34)
		cape.Material = Enum.Material.Fabric
		cape.CanCollide = false
		cape.Parent = mob
		weldParts(torso, cape)
	end

	local leftArm = Instance.new("Part")
	leftArm.Name = "Left Arm"
	leftArm.Size = Vector3.new(0.95 * s, 2.05 * s, 0.95 * s)
	leftArm.CFrame = torso.CFrame * CFrame.new(-1.55 * s, 0, 0)
	leftArm.Color = cfg.SkinColor
	leftArm.Parent = mob
	local leftShoulder = createMotor(torso, leftArm, CFrame.new(-1.55 * s, 0.75 * s, 0), CFrame.new(0, 0.75 * s, 0), "Left Shoulder")

	local rightArm = Instance.new("Part")
	rightArm.Name = "Right Arm"
	rightArm.Size = Vector3.new(0.95 * s, 2.05 * s, 0.95 * s)
	rightArm.CFrame = torso.CFrame * CFrame.new(1.55 * s, 0, 0)
	rightArm.Color = cfg.SkinColor
	rightArm.Parent = mob
	local rightShoulder = createMotor(torso, rightArm, CFrame.new(1.55 * s, 0.75 * s, 0), CFrame.new(0, 0.75 * s, 0), "Right Shoulder")

	for _, armPart in ipairs({ leftArm, rightArm }) do
		local pauldron = Instance.new("Part")
		pauldron.Size = Vector3.new(1.26 * s, 0.8 * s, 1.26 * s)
		pauldron.CFrame = armPart.CFrame * CFrame.new(0, 0.72 * s, 0)
		pauldron.Color = cfg.TrimColor
		pauldron.Material = Enum.Material.Metal
		pauldron.CanCollide = false
		pauldron.Parent = mob
		weldParts(armPart, pauldron)
	end

	local hilt = Instance.new("Part")
	hilt.Size = Vector3.new(0.24 * s, 0.24 * s, 1.5 * s)
	hilt.CFrame = rightArm.CFrame * CFrame.new(0, -0.85 * s, -0.6 * s)
	hilt.Color = Color3.fromRGB(55, 42, 34)
	hilt.Material = Enum.Material.Wood
	hilt.CanCollide = false
	hilt.Parent = mob
	weldParts(rightArm, hilt)

	local blade = Instance.new("Part")
	blade.Size = if cfg.Archetype == "Orc"
		then Vector3.new(0.28 * s, 1.65 * s, 1.6 * s)
		elseif cfg.Archetype == "Goblin" and isBoss then Vector3.new(0.85 * s, 0.85 * s, 2.6 * s)
		else Vector3.new(0.2 * s, 0.72 * s, 3.6 * s)
	blade.CFrame = hilt.CFrame * CFrame.new(0, 0, -1.8 * s)
	blade.Color = cfg.WeaponColor
	blade.Material = Enum.Material.Neon
	blade.CanCollide = false
	blade.Parent = mob
	weldParts(hilt, blade)

	local leftLeg = Instance.new("Part")
	leftLeg.Name = "Left Leg"
	leftLeg.Size = Vector3.new(0.95 * s, 2.05 * s, 0.95 * s)
	leftLeg.CFrame = torso.CFrame * CFrame.new(-0.54 * s, -2.05 * s, 0)
	leftLeg.Color = cfg.ArmorColor
	leftLeg.Parent = mob
	local leftHip = createMotor(torso, leftLeg, CFrame.new(-0.54 * s, -1.05 * s, 0), CFrame.new(0, 1.0 * s, 0), "Left Hip")

	local rightLeg = Instance.new("Part")
	rightLeg.Name = "Right Leg"
	rightLeg.Size = Vector3.new(0.95 * s, 2.05 * s, 0.95 * s)
	rightLeg.CFrame = torso.CFrame * CFrame.new(0.54 * s, -2.05 * s, 0)
	rightLeg.Color = cfg.ArmorColor
	rightLeg.Parent = mob
	local rightHip = createMotor(torso, rightLeg, CFrame.new(0.54 * s, -1.05 * s, 0), CFrame.new(0, 1.0 * s, 0), "Right Hip")

	local humanoid = Instance.new("Humanoid")
	humanoid.MaxHealth = cfg.MaxHP
	humanoid.Health = cfg.MaxHP
	humanoid.WalkSpeed = cfg.WalkSpeed
	humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
	humanoid.Parent = mob

	local hpGui = Instance.new("BillboardGui")
	hpGui.Size = if isBoss then UDim2.new(0, 260, 0, 52) else UDim2.new(0, 175, 0, 38)
	hpGui.StudsOffset = Vector3.new(0, 2.4 * s, 0)
	hpGui.MaxDistance = 85
	hpGui.AlwaysOnTop = true
	hpGui.Parent = head

	local titleLbl = Instance.new("TextLabel")
	titleLbl.Size = UDim2.new(1, 0, 0, 20)
	titleLbl.BackgroundTransparency = 1
	titleLbl.Font = if isBoss then Enum.Font.Fondamento else Enum.Font.GothamBold
	titleLbl.TextSize = if isBoss then 16 else 12
	titleLbl.TextColor3 = if isBoss then Color3.fromRGB(255, 195, 85) else Color3.fromRGB(242, 238, 228)
	titleLbl.TextStrokeTransparency = 0.1
	titleLbl.Text = string.format("[%s] %s", cfg.RankTag, cfg.Name)
	titleLbl.Parent = hpGui

	local track = Instance.new("Frame")
	track.Size = UDim2.new(0.85, 0, 0, if isBoss then 10 else 7)
	track.Position = UDim2.new(0.075, 0, 0, 22)
	track.BackgroundColor3 = Color3.fromRGB(16, 17, 22)
	track.BorderSizePixel = 1
	track.BorderColor3 = Color3.fromRGB(222, 185, 115)
	track.Parent = hpGui

	local fill = Instance.new("Frame")
	fill.Size = UDim2.new(1, 0, 1, 0)
	fill.BackgroundColor3 = if isBoss then Color3.fromRGB(225, 55, 65) else Color3.fromRGB(185, 42, 48)
	fill.BorderSizePixel = 0
	fill.Parent = track

	local berserkTriggered = false
	humanoid.HealthChanged:Connect(function(hp)
		local ratio = math.clamp(hp / math.max(1, humanoid.MaxHealth), 0, 1)
		fill.Size = UDim2.new(ratio, 0, 1, 0)

		if isBoss and cfg.BossAbility == "OrcCleave" and not berserkTriggered and ratio <= 0.45 and hp > 0 then
			berserkTriggered = true
			humanoid.WalkSpeed = cfg.WalkSpeed * 1.35
			chest.Color = Color3.fromRGB(255, 85, 25)
			chest.Material = Enum.Material.Neon
		end
	end)

	mob.PrimaryPart = hrp
	mob.Parent = parentFolder

	local alive = true
	local isAttacking = false

	humanoid.Died:Connect(function()
		alive = false
		local delaySec = cfg.RespawnTime or (if isBoss then 14.0 else 4.5)
		task.delay(delaySec, function()
			mob:Destroy()
			spawnDungeonMonster(spawnPos, cfg, parentFolder)
		end)
	end)

	task.spawn(function()
		local t = 0
		while alive and mob.Parent do
			local dt = task.wait(0.03)
			t += dt
			local speed = hrp.AssemblyLinearVelocity.Magnitude
			if speed > 1.5 then
				local swing = math.sin(t * 9) * 0.65
				leftHip.C0 = CFrame.new(-0.54 * s, -1.05 * s, 0) * CFrame.Angles(swing, 0, 0)
				rightHip.C0 = CFrame.new(0.54 * s, -1.05 * s, 0) * CFrame.Angles(-swing, 0, 0)
				leftShoulder.C0 = CFrame.new(-1.55 * s, 0.75 * s, 0) * CFrame.Angles(-swing * 0.8, 0, 0)
				if not isAttacking then
					rightShoulder.C0 = CFrame.new(1.55 * s, 0.75 * s, 0) * CFrame.Angles(swing * 0.6 + 0.3, 0, 0)
				end
				rootJoint.C0 = CFrame.new(0, math.abs(math.cos(t * 9)) * 0.14 * s, 0) * CFrame.Angles(math.rad(-8), 0, 0)
			else
				local breathe = math.sin(t * 2.5) * 0.05
				leftHip.C0 = CFrame.new(-0.54 * s, -1.05 * s, 0)
				rightHip.C0 = CFrame.new(0.54 * s, -1.05 * s, 0)
				leftShoulder.C0 = CFrame.new(-1.55 * s, 0.75 * s, 0) * CFrame.Angles(0, 0, -breathe)
				if not isAttacking then
					rightShoulder.C0 = CFrame.new(1.55 * s, 0.75 * s, 0) * CFrame.Angles(0.25, 0, breathe)
				end
				rootJoint.C0 = CFrame.new(0, breathe * s, 0)
			end
		end
	end)

	task.spawn(function()
		local lastHit = 0
		local lastSpecial = os.clock()
		while alive and mob.Parent do
			task.wait(0.3)
			local nearestHrp: BasePart? = nil
			local nearestHum: Humanoid? = nil
			local bestDist = if isBoss then 65 else 48

			for _, plr in ipairs(Players:GetPlayers()) do
				local char = plr.Character
				if char then
					local pHrp = char:FindFirstChild("HumanoidRootPart") :: BasePart?
					local pHum = char:FindFirstChildOfClass("Humanoid")
					if pHrp and pHum and pHum.Health > 0 then
						local d = (pHrp.Position - hrp.Position).Magnitude
						if d < bestDist then
							bestDist = d
							nearestHrp = pHrp
							nearestHum = pHum
						end
					end
				end
			end

			if nearestHrp and nearestHum then
				humanoid:MoveTo(nearestHrp.Position)

				if isBoss and cfg.BossAbility and (os.clock() - lastSpecial) >= 7.5 and bestDist <= 34 then
					lastSpecial = os.clock()
					isAttacking = true
					rightShoulder.C0 = CFrame.new(1.55 * s, 0.75 * s, 0) * CFrame.Angles(math.rad(145), 0, 0)

					local radius = if cfg.BossAbility == "AbyssalNova" then 22 else 16
					local teleRing = Instance.new("Part")
					teleRing.Anchored = true
					teleRing.CanCollide = false
					teleRing.Shape = Enum.PartType.Cylinder
					teleRing.Material = Enum.Material.Neon
					teleRing.Color = Color3.fromRGB(235, 45, 55)
					teleRing.Transparency = 0.55
					teleRing.Size = Vector3.new(0.3, radius * 2, radius * 2)
					teleRing.CFrame = CFrame.new(hrp.Position - Vector3.new(0, 3.2 * s, 0)) * CFrame.Angles(0, 0, math.rad(90))
					teleRing.Parent = workspace

					task.wait(0.85)
					teleRing:Destroy()

					if alive and mob.Parent then
						rightShoulder.C0 = CFrame.new(1.55 * s, 0.75 * s, 0) * CFrame.Angles(math.rad(-45), 0, 0)
						for _, plr in ipairs(Players:GetPlayers()) do
							local char = plr.Character
							local pHrp = if char then char:FindFirstChild("HumanoidRootPart") :: BasePart? else nil
							local pHum = if char then char:FindFirstChildOfClass("Humanoid") else nil
							if pHrp and pHum and pHum.Health > 0 and (pHrp.Position - hrp.Position).Magnitude <= radius then
								local specialDmg = math.floor(cfg.Damage * 1.65)
								pHum:TakeDamage(specialDmg)
								showFloatingDamage(pHrp.Position, specialDmg, true, Color3.fromRGB(255, 65, 85))
							end
						end
					end
					task.wait(0.25)
					isAttacking = false
				elseif bestDist <= 5.8 * s and (os.clock() - lastHit) >= 1.45 then
					lastHit = os.clock()
					isAttacking = true
					rightShoulder.C0 = CFrame.new(1.55 * s, 0.75 * s, 0) * CFrame.Angles(math.rad(115), 0, 0)
					task.wait(0.25)
					if alive and mob.Parent then
						rightShoulder.C0 = CFrame.new(1.55 * s, 0.75 * s, 0) * CFrame.Angles(math.rad(-35), 0, 0)
						if (nearestHrp.Position - hrp.Position).Magnitude <= 6.8 * s and nearestHum.Health > 0 then
							local dmgMult = if berserkTriggered then 1.35 else 1.0
							local finalDmg = math.floor(cfg.Damage * dmgMult)
							nearestHum:TakeDamage(finalDmg)
							showFloatingDamage(nearestHrp.Position, finalDmg, false, Color3.fromRGB(235, 55, 75))
						end
					end
					task.wait(0.2)
					isAttacking = false
				end
			else
				if (hrp.Position - spawnPos).Magnitude > 6 then
					humanoid:MoveTo(spawnPos)
				end
			end
		end
	end)
end

-- ============================================================================
-- DETAILED SECT MASTER (HANFU ROBES, SCULPTED HEAD, SWORD & AURA) & ELDERS
-- ============================================================================
local function spawnSectNPC(
	position: Vector3,
	facingPos: Vector3,
	name: string,
	robeColor: Color3,
	trimColor: Color3,
	hasHat: boolean,
	isSeated: boolean,
	parentFolder: Instance,
	sectToJoin: StatConfig.SectInfo?
)
	local npc = Instance.new("Model")
	npc.Name = name

	local hipHeight = if isSeated then 3.15 else 4.25
	local lookCf = CFrame.lookAt(
		position + Vector3.new(0, hipHeight, 0),
		Vector3.new(facingPos.X, position.Y + hipHeight, facingPos.Z)
	)

	local hrp = Instance.new("Part")
	hrp.Name = "HumanoidRootPart"
	hrp.Size = Vector3.new(2, 2, 1)
	hrp.CFrame = lookCf
	hrp.Anchored = true
	hrp.Transparency = 1
	hrp.Parent = npc

	-- Upper Torso + Crossed Hanfu Lapels
	makePart(npc, Vector3.new(1.95, 2.15, 1.05), lookCf, robeColor, Enum.Material.Fabric)
	makePart(npc, Vector3.new(1.5, 1.8, 1.12), lookCf * CFrame.new(0, 0.1, -0.02), Color3.fromRGB(242, 238, 230), Enum.Material.Fabric, 0, false)
	makePart(npc, Vector3.new(0.28, 1.9, 1.16), lookCf * CFrame.new(-0.22, 0.05, -0.03) * CFrame.Angles(0, 0, math.rad(-18)), trimColor, Enum.Material.SmoothPlastic, 0, false)
	makePart(npc, Vector3.new(0.28, 1.9, 1.16), lookCf * CFrame.new(0.22, 0.05, -0.03) * CFrame.Angles(0, 0, math.rad(18)), trimColor, Enum.Material.SmoothPlastic, 0, false)

	-- Silk Sash Belt & Jade Waist Pendant
	makePart(npc, Vector3.new(2.08, 0.34, 1.18), lookCf * CFrame.new(0, -0.65, 0), trimColor, Enum.Material.SmoothPlastic, 0, false)
	makePart(npc, Vector3.new(0.32, 0.45, 0.15), lookCf * CFrame.new(0.45, -1.05, -0.62), Color3.fromRGB(95, 215, 155), Enum.Material.Neon, 0.1, false)

	-- Flowing Lower Robe / Hakama & Boots
	if isSeated then
		makePart(npc, Vector3.new(0.92, 0.85, 1.65), lookCf * CFrame.new(-0.5, -1.05, -0.45), robeColor, Enum.Material.Fabric)
		makePart(npc, Vector3.new(0.92, 0.85, 1.65), lookCf * CFrame.new(0.5, -1.05, -0.45), robeColor, Enum.Material.Fabric)
		makePart(npc, Vector3.new(0.88, 1.5, 0.88), lookCf * CFrame.new(-0.5, -1.8, -1.0), Color3.fromRGB(22, 22, 26), Enum.Material.Fabric)
		makePart(npc, Vector3.new(0.88, 1.5, 0.88), lookCf * CFrame.new(0.5, -1.8, -1.0), Color3.fromRGB(22, 22, 26), Enum.Material.Fabric)
	else
		makePart(npc, Vector3.new(2.15, 1.75, 1.25), lookCf * CFrame.new(0, -1.55, 0), robeColor, Enum.Material.Fabric)
		makePart(npc, Vector3.new(2.22, 0.22, 1.32), lookCf * CFrame.new(0, -2.35, 0), trimColor, Enum.Material.SmoothPlastic, 0, false)
		makePart(npc, Vector3.new(0.75, 0.65, 1.1), lookCf * CFrame.new(-0.52, -2.65, -0.15), Color3.fromRGB(24, 24, 28), Enum.Material.SmoothPlastic)
		makePart(npc, Vector3.new(0.75, 0.65, 1.1), lookCf * CFrame.new(0.52, -2.65, -0.15), Color3.fromRGB(24, 24, 28), Enum.Material.SmoothPlastic)
	end

	-- Arms with Wide Flowing Martial Sleeves & Hands
	for _, side in ipairs({ -1, 1 }) do
		local armCf = if isSeated
			then lookCf * CFrame.new(side * 1.35, -0.05, -0.25) * CFrame.Angles(math.rad(-25), 0, math.rad(side * 8))
			else lookCf * CFrame.new(side * 1.32, -0.05, -0.08) * CFrame.Angles(math.rad(-8), 0, math.rad(side * 10))
		makePart(npc, Vector3.new(0.82, 1.55, 0.95), armCf, robeColor, Enum.Material.Fabric)
		makePart(npc, Vector3.new(0.86, 0.22, 1.0), armCf * CFrame.new(0, -0.68, 0), trimColor, Enum.Material.SmoothPlastic, 0, false)
		makePart(npc, Vector3.new(0.58, 0.55, 0.58), armCf * CFrame.new(0, -0.95, 0), Color3.fromRGB(235, 205, 175), Enum.Material.SmoothPlastic)
	end

	-- Sculpted Head, Eyes, Hair Topknot & Sect-Specific Accessories
	local head = makePart(npc, Vector3.new(1.18, 1.22, 1.18), lookCf * CFrame.new(0, 1.72, 0), Color3.fromRGB(235, 205, 175), Enum.Material.SmoothPlastic)

	for _, side in ipairs({ -1, 1 }) do
		makePart(npc, Vector3.new(0.22, 0.1, 0.08), head.CFrame * CFrame.new(side * 0.26, 0.06, -0.58), Color3.fromRGB(28, 28, 34), Enum.Material.SmoothPlastic, 0, false)
		makePart(npc, Vector3.new(0.28, 0.07, 0.09), head.CFrame * CFrame.new(side * 0.26, 0.2, -0.59) * CFrame.Angles(0, 0, math.rad(side * 12)), Color3.fromRGB(30, 30, 35), Enum.Material.SmoothPlastic, 0, false)
	end

	local isElder = string.find(name, "Zhang") ~= nil
	local hairColor = if isElder then Color3.fromRGB(235, 238, 245) else Color3.fromRGB(22, 22, 28)

	makePart(npc, Vector3.new(1.26, 0.42, 1.26), head.CFrame * CFrame.new(0, 0.52, 0.04), hairColor, Enum.Material.SmoothPlastic, 0, false)
	makePart(npc, Vector3.new(0.22, 1.35, 0.22), head.CFrame * CFrame.new(-0.56, -0.1, -0.32), hairColor, Enum.Material.SmoothPlastic, 0, false)
	makePart(npc, Vector3.new(0.22, 1.35, 0.22), head.CFrame * CFrame.new(0.56, -0.1, -0.32), hairColor, Enum.Material.SmoothPlastic, 0, false)
	makePart(npc, Vector3.new(0.46, 0.52, 0.46), head.CFrame * CFrame.new(0, 0.92, 0.08), hairColor, Enum.Material.SmoothPlastic, 0, false)
	makePart(npc, Vector3.new(0.95, 0.1, 0.1), head.CFrame * CFrame.new(0, 0.92, 0.08), Color3.fromRGB(222, 185, 115), Enum.Material.Metal, 0, false)

	if isElder then
		makePart(npc, Vector3.new(0.48, 1.35, 0.22), head.CFrame * CFrame.new(0, -0.95, -0.52), hairColor, Enum.Material.SmoothPlastic, 0, false)
	end

	if hasHat then
		local brim = Instance.new("Part")
		brim.Shape = Enum.PartType.Cylinder
		brim.Size = Vector3.new(0.18, 3.6, 3.6)
		brim.CFrame = head.CFrame * CFrame.new(0, 0.72, 0) * CFrame.Angles(0, 0, math.rad(90))
		brim.Anchored = true
		brim.CanCollide = false
		brim.Color = Color3.fromRGB(196, 162, 102)
		brim.Material = Enum.Material.WoodPlanks
		brim.Parent = npc

		local crown = Instance.new("Part")
		crown.Shape = Enum.PartType.Ball
		crown.Size = Vector3.new(1.5, 0.85, 1.5)
		crown.CFrame = head.CFrame * CFrame.new(0, 0.85, 0)
		crown.Anchored = true
		crown.CanCollide = false
		crown.Color = trimColor
		crown.Material = Enum.Material.SmoothPlastic
		crown.Parent = npc
	end

	if sectToJoin then
		local scabbard = makePart(npc, Vector3.new(0.22, 4.2, 0.32), lookCf * CFrame.new(0.2, 0.3, 0.65) * CFrame.Angles(0, 0, math.rad(-28)), trimColor, Enum.Material.Metal, 0, false)
		makePart(npc, Vector3.new(0.75, 0.16, 0.36), scabbard.CFrame * CFrame.new(0, 1.45, 0), Color3.fromRGB(222, 185, 115), Enum.Material.Metal, 0, false)
		makePart(npc, Vector3.new(0.18, 0.95, 0.18), scabbard.CFrame * CFrame.new(0, 1.95, 0), Color3.fromRGB(45, 32, 28), Enum.Material.Wood, 0, false)

		local aura = Instance.new("Part")
		aura.Anchored = true
		aura.CanCollide = false
		aura.Shape = Enum.PartType.Cylinder
		aura.Size = Vector3.new(0.15, 5.5, 5.5)
		aura.CFrame = CFrame.new(position + Vector3.new(0, 0.1, 0)) * CFrame.Angles(0, 0, math.rad(90))
		aura.Color = sectToJoin.AccentColor
		aura.Material = Enum.Material.Neon
		aura.Transparency = 0.55
		aura.Parent = npc

		local sign = Instance.new("BillboardGui")
		sign.Size = UDim2.new(0, 310, 0, 66)
		sign.StudsOffset = Vector3.new(0, 4.4, 0)
		sign.MaxDistance = 72
		sign.AlwaysOnTop = true
		sign.Parent = head

		local signLbl = Instance.new("TextLabel")
		signLbl.Size = UDim2.new(1, 0, 1, 0)
		signLbl.BackgroundTransparency = 1
		signLbl.Font = Enum.Font.Fondamento
		signLbl.TextSize = 18
		signLbl.TextColor3 = sectToJoin.AccentColor
		signLbl.TextStrokeTransparency = 0.1
		signLbl.Text = string.format(
			"◈ %s ◈\n%s\n[E] JOIN SECT (Lv.%d+ • %.2fx EXP)",
			string.upper(sectToJoin.Name),
			sectToJoin.MasterName,
			sectToJoin.MinPlayerLevel,
			sectToJoin.BaseXPBonus
		)
		signLbl.Parent = sign

		local prompt = Instance.new("ProximityPrompt")
		prompt.ActionText = "Speak to Sect Master"
		prompt.ObjectText = sectToJoin.Name
		prompt.KeyboardKeyCode = Enum.KeyCode.E
		prompt.HoldDuration = 0.25
		prompt.MaxActivationDistance = 16
		prompt.RequiresLineOfSight = false
		prompt.Parent = hrp

		prompt.Triggered:Connect(function(player: Player)
			local profile = ActiveProfiles[player.UserId]
			if not profile then
				return
			end

			if profile.Level < sectToJoin.MinPlayerLevel then
				SystemNoticeEvent:FireClient(
					player,
					string.format("[%s] You must reach Level %d before joining our Sect!", sectToJoin.Name, sectToJoin.MinPlayerLevel)
				)
				return
			end

			if profile.Sect == sectToJoin.Id then
				local rankName = StatConfig.SectRankNames[profile.SectRank] or "Disciple"
				SystemNoticeEvent:FireClient(
					player,
					string.format("[%s] Rank: %s (%.2fx EXP). Meditate or defeat foes to raise Sect Rank!", sectToJoin.Name, rankName, StatConfig.GetSectXPMultiplier(profile))
				)
				return
			end

			profile.Sect = sectToJoin.Id
			profile.SectRank = 1
			profile.SectXP = 0
			syncClient(player)

			SystemNoticeEvent:FireClient(
				player,
				string.format("[SECT JOINED] Welcome to %s! XP Gain is now %.2fx and Sect Martial Arts are unlocked in [J]!", sectToJoin.Name, sectToJoin.BaseXPBonus)
			)
		end)
	end

	npc.Parent = parentFolder
end

-- ============================================================================
-- WORLD ARCHITECT: MODERN METROPOLIS + 3 BOSS DUNGEONS + MURIM VALLEY
-- ============================================================================
local function buildPerimeterCurb(parent: Instance, center: Vector3, size: number, color: Color3, material: Enum.Material)
	local half = size / 2 + 1
	local thickness = 2.5
	local height = 1.6

	local segments = {
		{ pos = Vector3.new(0, height / 2 + 0.5, -half), sz = Vector3.new(size + 5, height, thickness) },
		{ pos = Vector3.new(0, height / 2 + 0.5, half), sz = Vector3.new(size + 5, height, thickness) },
		{ pos = Vector3.new(-half, height / 2 + 0.5, 0), sz = Vector3.new(thickness, height, size) },
		{ pos = Vector3.new(half, height / 2 + 0.5, 0), sz = Vector3.new(thickness, height, size) },
	}

	for _, seg in ipairs(segments) do
		makePart(parent, seg.sz, CFrame.new(center + seg.pos), color, material)
	end
end

local function createGatePortal(
	parent: Instance,
	position: Vector3,
	rotationYDeg: number,
	title: string,
	subtitle: string,
	portalColor: Color3,
	destination: Vector3
)
	local baseCf = CFrame.new(position) * CFrame.Angles(0, math.rad(rotationYDeg), 0)

	makePart(parent, Vector3.new(16, 1.4, 7), baseCf * CFrame.new(0, 1.2, 0), Color3.fromRGB(38, 42, 50), Enum.Material.Metal)
	makePart(parent, Vector3.new(2.2, 15, 3.0), baseCf * CFrame.new(-6.2, 8.5, 0), Color3.fromRGB(48, 52, 62), Enum.Material.Slate)
	makePart(parent, Vector3.new(2.2, 15, 3.0), baseCf * CFrame.new(6.2, 8.5, 0), Color3.fromRGB(48, 52, 62), Enum.Material.Slate)
	makePart(parent, Vector3.new(15.2, 2.2, 3.4), baseCf * CFrame.new(0, 16.2, 0), Color3.fromRGB(48, 52, 62), Enum.Material.Slate)
	makePart(parent, Vector3.new(14.4, 0.45, 3.6), baseCf * CFrame.new(0, 15.2, 0), portalColor, Enum.Material.Neon, 0, false)

	local vortex = makePart(parent, Vector3.new(10.2, 13.2, 0.5), baseCf * CFrame.new(0, 8.5, 0), portalColor, Enum.Material.Neon, 0.32, false)
	vortex.Name = "GateVortex"

	local sign = Instance.new("BillboardGui")
	sign.Size = UDim2.new(0, 260, 0, 54)
	sign.StudsOffset = Vector3.new(0, 10.5, 0)
	sign.MaxDistance = 72
	sign.AlwaysOnTop = true
	sign.Parent = vortex

	local signLbl = Instance.new("TextLabel")
	signLbl.Size = UDim2.new(1, 0, 1, 0)
	signLbl.BackgroundTransparency = 1
	signLbl.Font = Enum.Font.Fondamento
	signLbl.TextSize = 18
	signLbl.TextColor3 = portalColor
	signLbl.TextStrokeTransparency = 0.1
	signLbl.Text = title .. "\n" .. subtitle
	signLbl.Parent = sign

	local prompt = Instance.new("ProximityPrompt")
	prompt.ActionText = "Enter Gate"
	prompt.ObjectText = title
	prompt.KeyboardKeyCode = Enum.KeyCode.E
	prompt.HoldDuration = 0.2
	prompt.MaxActivationDistance = 13
	prompt.RequiresLineOfSight = false
	prompt.Parent = vortex

	local function warpPlayer(player: Player)
		local now = os.clock()
		local last = WorldTravelCooldowns[player.UserId] or 0
		if now - last < 1.5 then
			return
		end
		WorldTravelCooldowns[player.UserId] = now

		local char = player.Character
		local hrp = if char then char:FindFirstChild("HumanoidRootPart") :: BasePart? else nil
		if hrp then
			hrp.AssemblyLinearVelocity = Vector3.zero
			hrp.CFrame = CFrame.new(destination)
			SystemNoticeEvent:FireClient(player, "[DUNGEON GATE] Entered " .. title .. "!")
		end
	end

	prompt.Triggered:Connect(warpPlayer)
	vortex.Touched:Connect(function(hit: BasePart)
		local char = hit.Parent
		if char then
			local plr = Players:GetPlayerFromCharacter(char)
			if plr then
				warpPlayer(plr)
			end
		end
	end)
end

local function buildSeparateDungeonPlatform(
	parent: Instance,
	center: Vector3,
	theme: "GoblinForest" | "OrcCanyon" | "ShadowCitadel",
	modernReturnPos: Vector3,
	mobConfig: MonsterConfig,
	bossConfig: MonsterConfig
)
	local size = 185
	local floorColor = if theme == "GoblinForest"
		then Color3.fromRGB(78, 108, 66)
		elseif theme == "OrcCanyon" then Color3.fromRGB(76, 62, 58)
		else Color3.fromRGB(30, 26, 42)
	local floorMat = if theme == "GoblinForest"
		then Enum.Material.Grass
		elseif theme == "OrcCanyon" then Enum.Material.Basalt
		else Enum.Material.Slate
	local curbColor = if theme == "GoblinForest"
		then Color3.fromRGB(54, 72, 46)
		elseif theme == "OrcCanyon" then Color3.fromRGB(165, 62, 32)
		else Color3.fromRGB(145, 55, 215)

	makePart(parent, Vector3.new(size, 4, size), CFrame.new(center + Vector3.new(0, -1.5, 0)), floorColor, floorMat)
	buildPerimeterCurb(parent, center, size, curbColor, Enum.Material.Slate)

	if theme == "GoblinForest" then
		spawnMountainRidge(parent, center, 185, Color3.fromRGB(68, 86, 64), Enum.Material.Rock)
		for _, off in ipairs({
			Vector3.new(-72, 0, -65),
			Vector3.new(-48, 0, -76),
			Vector3.new(48, 0, -76),
			Vector3.new(72, 0, -65),
			Vector3.new(-74, 0, 18),
			Vector3.new(74, 0, 22),
		}) do
			spawnTree(parent, center + off, Color3.fromRGB(88, 58, 36), Color3.fromRGB(52, 118, 56), Enum.Material.Grass, 1.45, false)
		end
		makePart(parent, Vector3.new(14, 1, 110), CFrame.new(center + Vector3.new(0, 0.55, 0)), Color3.fromRGB(122, 102, 76), Enum.Material.Ground)
		makePart(parent, Vector3.new(36, 1.8, 28), CFrame.new(center + Vector3.new(0, 1.4, -56)), Color3.fromRGB(92, 86, 74), Enum.Material.Rock)
		spawnFireBrazier(parent, center + Vector3.new(-16, 0, -44), Color3.fromRGB(255, 165, 55))
		spawnFireBrazier(parent, center + Vector3.new(16, 0, -44), Color3.fromRGB(255, 165, 55))
	elseif theme == "OrcCanyon" then
		spawnMountainRidge(parent, center, 185, Color3.fromRGB(72, 46, 42), Enum.Material.Basalt)
		makePart(parent, Vector3.new(140, 0.3, 4), CFrame.new(center + Vector3.new(0, 0.52, -12)), Color3.fromRGB(255, 85, 25), Enum.Material.Neon, 0, false)
		makePart(parent, Vector3.new(4, 0.3, 125), CFrame.new(center + Vector3.new(-32, 0.52, -10)), Color3.fromRGB(255, 85, 25), Enum.Material.Neon, 0, false)
		for _, off in ipairs({
			Vector3.new(-68, 0, -62),
			Vector3.new(68, 0, -62),
			Vector3.new(-72, 0, 15),
			Vector3.new(72, 0, 15),
		}) do
			makePart(parent, Vector3.new(14, 28, 14), CFrame.new(center + off + Vector3.new(0, 14, 0)) * CFrame.Angles(0, math.rad(25), 0), Color3.fromRGB(58, 44, 42), Enum.Material.Basalt)
			spawnFireBrazier(parent, center + off + Vector3.new(0, 0, 11), Color3.fromRGB(255, 75, 30))
		end
		makePart(parent, Vector3.new(42, 2.2, 30), CFrame.new(center + Vector3.new(0, 1.6, -58)), Color3.fromRGB(48, 36, 36), Enum.Material.Basalt)
	else
		spawnMountainRidge(parent, center, 195, Color3.fromRGB(26, 22, 38), Enum.Material.Basalt)
		makePart(parent, Vector3.new(30, 0.4, 138), CFrame.new(center + Vector3.new(0, 0.52, -4)), Color3.fromRGB(56, 38, 82), Enum.Material.Marble)
		makePart(parent, Vector3.new(2.2, 0.35, 134), CFrame.new(center + Vector3.new(-14, 0.55, -4)), Color3.fromRGB(165, 55, 245), Enum.Material.Neon, 0.15, false)
		makePart(parent, Vector3.new(2.2, 0.35, 134), CFrame.new(center + Vector3.new(14, 0.55, -4)), Color3.fromRGB(165, 55, 245), Enum.Material.Neon, 0.15, false)

		for _, xSide in ipairs({ -44, 44 }) do
			for _, zPos in ipairs({ -58, -22, 14 }) do
				makePart(parent, Vector3.new(6.5, 2.0, 6.5), CFrame.new(center + Vector3.new(xSide, 1.5, zPos)), Color3.fromRGB(42, 36, 56), Enum.Material.Slate)
				makePart(parent, Vector3.new(4.5, 24, 4.5), CFrame.new(center + Vector3.new(xSide, 13.5, zPos)), Color3.fromRGB(24, 22, 34), Enum.Material.Basalt)
				makePart(parent, Vector3.new(2.6, 4.4, 2.6), CFrame.new(center + Vector3.new(xSide, 28.5, zPos)) * CFrame.Angles(math.rad(45), math.rad(25), math.rad(45)), Color3.fromRGB(195, 75, 255), Enum.Material.Neon, 0.1, false)
			end
		end

		makePart(parent, Vector3.new(48, 2.6, 24), CFrame.new(center + Vector3.new(0, 1.8, -62)), Color3.fromRGB(26, 22, 38), Enum.Material.Basalt)
		makePart(parent, Vector3.new(24, 18, 4), CFrame.new(center + Vector3.new(0, 11.5, -70)), Color3.fromRGB(20, 18, 30), Enum.Material.Slate)
		spawnFireBrazier(parent, center + Vector3.new(-26, 0, -52), Color3.fromRGB(185, 55, 255))
		spawnFireBrazier(parent, center + Vector3.new(26, 0, -52), Color3.fromRGB(185, 55, 255))
	end

	createGatePortal(
		parent,
		center + Vector3.new(0, 0, 74),
		0,
		"◈ EXIT GATE ◈",
		"[E] RETURN TO MODERN PLAZA",
		Color3.fromRGB(95, 205, 255),
		modernReturnPos
	)

	for idx = 1, 4 do
		local xOff = -42 + (idx - 1) * 28
		local zOff = -16 - (idx % 2) * 14
		spawnDungeonMonster(center + Vector3.new(xOff, 1, zOff), mobConfig, parent)
	end

	spawnDungeonMonster(center + Vector3.new(0, 3.0, -58), bossConfig, parent)
end

local function buildTwoWorlds()
	if workspace:FindFirstChild("DualWorldPlateaus") then
		return
	end

	local worldFolder = Instance.new("Folder")
	worldFolder.Name = "DualWorldPlateaus"
	worldFolder.Parent = workspace

	-- ========================================================================
	-- 1. MODERN HUNTER METROPOLIS & GATE PLAZA (X = 0)
	-- ========================================================================
	local modCenter = StatConfig.Worlds.Modern.PlateauCenter
	local modReturnPos = modCenter + StatConfig.Worlds.Modern.SpawnOffset + Vector3.new(0, 1, 0)

	makePart(worldFolder, Vector3.new(280, 4, 280), CFrame.new(modCenter + Vector3.new(0, -1.5, 0)), Color3.fromRGB(92, 98, 108), Enum.Material.Concrete)
	buildPerimeterCurb(worldFolder, modCenter, 280, Color3.fromRGB(48, 54, 64), Enum.Material.Metal)

	-- Main North-South Boulevard + Cross Avenue + Lane Markings
	makePart(worldFolder, Vector3.new(28, 0.25, 250), CFrame.new(modCenter + Vector3.new(0, 0.55, 0)), Color3.fromRGB(42, 46, 54), Enum.Material.Asphalt)
	makePart(worldFolder, Vector3.new(240, 0.25, 24), CFrame.new(modCenter + Vector3.new(0, 0.55, 12)), Color3.fromRGB(42, 46, 54), Enum.Material.Asphalt)
	for zMark = -40, 110, 14 do
		makePart(worldFolder, Vector3.new(0.6, 0.3, 6), CFrame.new(modCenter + Vector3.new(0, 0.58, zMark)), Color3.fromRGB(235, 215, 130), Enum.Material.Neon, 0.15, false)
	end

	-- Streetlamps & Tree Planters along the Boulevard
	for _, sideX in ipairs({ -16.5, 16.5 }) do
		for _, zLamp in ipairs({ -28, -4, 34, 62, 90 }) do
			makePart(worldFolder, Vector3.new(0.5, 13, 0.5), CFrame.new(modCenter + Vector3.new(sideX, 7.0, zLamp)), Color3.fromRGB(45, 50, 58), Enum.Material.Metal)
			makePart(worldFolder, Vector3.new(2.2, 0.4, 0.6), CFrame.new(modCenter + Vector3.new(sideX + (sideX > 0 and -0.9 or 0.9), 13.4, zLamp)), Color3.fromRGB(45, 50, 58), Enum.Material.Metal)
			local bulb = makePart(worldFolder, Vector3.new(1.4, 0.3, 0.5), CFrame.new(modCenter + Vector3.new(sideX + (sideX > 0 and -1.2 or 1.2), 13.15, zLamp)), Color3.fromRGB(185, 225, 255), Enum.Material.Neon, 0, false)
			local lampLight = Instance.new("PointLight")
			lampLight.Color = Color3.fromRGB(185, 225, 255)
			lampLight.Range = 22
			lampLight.Brightness = 0.9
			lampLight.Parent = bulb
		end
		for _, zTree in ipairs({ -16, 48, 76 }) do
			makePart(worldFolder, Vector3.new(4.5, 1.2, 4.5), CFrame.new(modCenter + Vector3.new(sideX + (sideX > 0 and 4.5 or -4.5), 1.1, zTree)), Color3.fromRGB(115, 120, 128), Enum.Material.Concrete)
			spawnTree(worldFolder, modCenter + Vector3.new(sideX + (sideX > 0 and 4.5 or -4.5), 1.6, zTree), Color3.fromRGB(82, 56, 38), Color3.fromRGB(64, 142, 72), Enum.Material.Grass, 0.85, false)
		end
	end

	-- Glass Skyscrapers with Illuminated Window Bands & Rooftop Spires
	local buildings = {
		{ pos = Vector3.new(-92, 0, -78), sz = Vector3.new(42, 115, 42), col = Color3.fromRGB(44, 58, 78), trim = Color3.fromRGB(95, 205, 255) },
		{ pos = Vector3.new(92, 0, -78), sz = Vector3.new(42, 128, 42), col = Color3.fromRGB(48, 62, 84), trim = Color3.fromRGB(95, 205, 255) },
		{ pos = Vector3.new(-92, 0, 58), sz = Vector3.new(44, 96, 46), col = Color3.fromRGB(52, 64, 80), trim = Color3.fromRGB(222, 185, 115) },
		{ pos = Vector3.new(92, 0, 68), sz = Vector3.new(44, 108, 44), col = Color3.fromRGB(46, 58, 76), trim = Color3.fromRGB(95, 205, 255) },
	}
	for _, b in ipairs(buildings) do
		local bCenter = modCenter + b.pos + Vector3.new(0, b.sz.Y / 2 + 0.5, 0)
		makePart(worldFolder, b.sz, CFrame.new(bCenter), b.col, Enum.Material.Glass)
		makePart(worldFolder, Vector3.new(b.sz.X + 2.5, 2.2, b.sz.Z + 2.5), CFrame.new(modCenter + b.pos + Vector3.new(0, b.sz.Y + 1.5, 0)), Color3.fromRGB(32, 36, 44), Enum.Material.Metal)
		makePart(worldFolder, Vector3.new(b.sz.X + 3.0, 0.6, b.sz.Z + 3.0), CFrame.new(modCenter + b.pos + Vector3.new(0, b.sz.Y + 2.7, 0)), b.trim, Enum.Material.Neon, 0.1, false)
		makePart(worldFolder, Vector3.new(1.2, 22, 1.2), CFrame.new(modCenter + b.pos + Vector3.new(0, b.sz.Y + 13, 0)), Color3.fromRGB(165, 175, 190), Enum.Material.Metal)
		for wy = 14, b.sz.Y - 10, 14 do
			makePart(worldFolder, Vector3.new(b.sz.X + 0.5, 2.4, b.sz.Z + 0.5), CFrame.new(modCenter + b.pos + Vector3.new(0, wy, 0)), Color3.fromRGB(185, 225, 255), Enum.Material.Neon, 0.35, false)
		end
	end

	-- Distant Skyline Towers outside the City Perimeter (Clean, Zero Clipping)
	for i = 1, 14 do
		local ang = (i / 14) * math.pi * 2
		local dist = 245 + (i % 3) * 25
		local sx = modCenter.X + math.cos(ang) * dist
		local sz = modCenter.Z + math.sin(ang) * dist
		local sh = 140 + (i % 4) * 35
		makePart(worldFolder, Vector3.new(48, sh, 48), CFrame.new(sx, sh / 2 - 10, sz), Color3.fromRGB(48, 56, 70), Enum.Material.SmoothPlastic)
	end

	-- Elevated Hunter Gate Plaza Deck (North)
	makePart(worldFolder, Vector3.new(146, 1.4, 44), CFrame.new(modCenter + Vector3.new(0, 1.2, -78)), Color3.fromRGB(52, 58, 68), Enum.Material.SmoothPlastic)
	makePart(worldFolder, Vector3.new(148, 0.35, 46), CFrame.new(modCenter + Vector3.new(0, 0.7, -78)), Color3.fromRGB(95, 205, 255), Enum.Material.Neon, 0.15, false)

	-- High-Tech VR Capsule Research Pavilion (East Plaza)
	local capPos = modCenter + StatConfig.Worlds.Modern.CapsuleOffset
	makePart(worldFolder, Vector3.new(28, 1.2, 28), CFrame.new(capPos + Vector3.new(0, 1.1, 0)), Color3.fromRGB(38, 44, 54), Enum.Material.Metal)
	makePart(worldFolder, Vector3.new(29, 0.35, 29), CFrame.new(capPos + Vector3.new(0, 0.65, 0)), Color3.fromRGB(222, 185, 115), Enum.Material.Neon, 0.15, false)
	for _, px in ipairs({ -11, 11 }) do
		for _, pz in ipairs({ -11, 11 }) do
			makePart(worldFolder, Vector3.new(1.8, 16, 1.8), CFrame.new(capPos + Vector3.new(px, 9.5, pz)), Color3.fromRGB(46, 52, 64), Enum.Material.Metal)
		end
	end
	makePart(worldFolder, Vector3.new(26, 1.4, 26), CFrame.new(capPos + Vector3.new(0, 18.2, 0)), Color3.fromRGB(34, 40, 50), Enum.Material.Metal)

	local capBase = makePart(worldFolder, Vector3.new(12, 1.5, 12), CFrame.new(capPos + Vector3.new(0, 2.4, 0)), Color3.fromRGB(32, 38, 48), Enum.Material.Metal)
	capBase.Name = "VRCapsuleBase"

	local capPod = Instance.new("Part")
	capPod.Name = "VRCapsulePod"
	capPod.Anchored = true
	capPod.CanCollide = false
	capPod.Shape = Enum.PartType.Cylinder
	capPod.Size = Vector3.new(10, 6.8, 6.8)
	capPod.CFrame = CFrame.new(capPos + Vector3.new(0, 7.6, 0)) * CFrame.Angles(0, 0, math.rad(90))
	capPod.Color = Color3.fromRGB(95, 185, 245)
	capPod.Transparency = 0.42
	capPod.Material = Enum.Material.Glass
	capPod.Parent = worldFolder

	local capPrompt = Instance.new("ProximityPrompt")
	capPrompt.ActionText = "Enter VR Capsule"
	capPrompt.ObjectText = "Login to Murim World"
	capPrompt.KeyboardKeyCode = Enum.KeyCode.E
	capPrompt.HoldDuration = 0.25
	capPrompt.MaxActivationDistance = 13
	capPrompt.RequiresLineOfSight = false
	capPrompt.Parent = capBase

	capPrompt.Triggered:Connect(function(player: Player)
		travelToWorld(player, "Murim", false)
	end)

	local capSign = Instance.new("BillboardGui")
	capSign.Size = UDim2.new(0, 260, 0, 52)
	capSign.StudsOffset = Vector3.new(0, 11, 0)
	capSign.MaxDistance = 72
	capSign.AlwaysOnTop = true
	capSign.Parent = capBase

	local capTitle = Instance.new("TextLabel")
	capTitle.Size = UDim2.new(1, 0, 1, 0)
	capTitle.BackgroundTransparency = 1
	capTitle.Font = Enum.Font.Fondamento
	capTitle.TextSize = 19
	capTitle.TextColor3 = Color3.fromRGB(222, 185, 115)
	capTitle.TextStrokeTransparency = 0.1
	capTitle.Text = "◈ VR CAPSULE ◈\n[E] LOGIN TO MURIM"
	capTitle.Parent = capSign

	-- ========================================================================
	-- 2. THREE WELL-SPACED GATES -> 3 THEMED ISLANDS WITH UNIQUE BOSSES
	-- ========================================================================
	local goblinCenter = Vector3.new(-6000, 0, -2500)
	local orcCenter = Vector3.new(-6000, 0, 0)
	local knightCenter = Vector3.new(-6000, 0, 2500)

	createGatePortal(
		worldFolder,
		modCenter + Vector3.new(-46, 1.0, -76),
		0,
		"◈ [E-RANK] GOBLIN FOREST ◈",
		"Boss: Goblin Chieftain [Lv.8]",
		Color3.fromRGB(85, 220, 125),
		goblinCenter + Vector3.new(0, 4, 54)
	)
	buildSeparateDungeonPlatform(
		worldFolder,
		goblinCenter,
		"GoblinForest",
		modReturnPos,
		{
			Name = "Gate Goblin Raider",
			RankTag = "E-RANK",
			Archetype = "Goblin",
			MaxHP = 180,
			Damage = 12,
			WalkSpeed = 14,
			XPReward = 60,
			Scale = 0.92,
			SkinColor = Color3.fromRGB(88, 145, 72),
			ArmorColor = Color3.fromRGB(86, 64, 44),
			TrimColor = Color3.fromRGB(115, 88, 56),
			EyeColor = Color3.fromRGB(255, 215, 65),
			WeaponColor = Color3.fromRGB(165, 195, 115),
		},
		{
			Name = "Goblin Chieftain Grok",
			RankTag = "E-BOSS",
			Archetype = "Goblin",
			IsBoss = true,
			BossAbility = "GoblinSlam",
			RespawnTime = 12,
			MaxHP = 950,
			Damage = 28,
			WalkSpeed = 15,
			XPReward = 260,
			Scale = 1.48,
			SkinColor = Color3.fromRGB(64, 118, 54),
			ArmorColor = Color3.fromRGB(72, 48, 34),
			TrimColor = Color3.fromRGB(185, 142, 65),
			EyeColor = Color3.fromRGB(255, 85, 45),
			WeaponColor = Color3.fromRGB(255, 185, 65),
		}
	)

	createGatePortal(
		worldFolder,
		modCenter + Vector3.new(0, 1.0, -76),
		0,
		"◈ [C-RANK] ORC CANYON ◈",
		"Boss: High Orc Warlord [Lv.18]",
		Color3.fromRGB(75, 155, 255),
		orcCenter + Vector3.new(0, 4, 54)
	)
	buildSeparateDungeonPlatform(
		worldFolder,
		orcCenter,
		"OrcCanyon",
		modReturnPos,
		{
			Name = "High Orc Berserker",
			RankTag = "C-RANK",
			Archetype = "Orc",
			MaxHP = 650,
			Damage = 28,
			WalkSpeed = 13,
			XPReward = 150,
			Scale = 1.25,
			SkinColor = Color3.fromRGB(128, 62, 52),
			ArmorColor = Color3.fromRGB(48, 52, 62),
			TrimColor = Color3.fromRGB(155, 58, 42),
			EyeColor = Color3.fromRGB(255, 75, 45),
			WeaponColor = Color3.fromRGB(255, 105, 35),
		},
		{
			Name = "High Orc Warlord Kargath",
			RankTag = "C-BOSS",
			Archetype = "Orc",
			IsBoss = true,
			BossAbility = "OrcCleave",
			RespawnTime = 15,
			MaxHP = 3200,
			Damage = 62,
			WalkSpeed = 14,
			XPReward = 680,
			Scale = 1.82,
			SkinColor = Color3.fromRGB(145, 46, 38),
			ArmorColor = Color3.fromRGB(32, 34, 42),
			TrimColor = Color3.fromRGB(215, 75, 32),
			EyeColor = Color3.fromRGB(255, 215, 45),
			WeaponColor = Color3.fromRGB(255, 95, 25),
		}
	)

	createGatePortal(
		worldFolder,
		modCenter + Vector3.new(46, 1.0, -76),
		0,
		"◈ [A-RANK] ABYSSAL CITADEL ◈",
		"Boss: Abyssal Sovereign [Lv.35]",
		Color3.fromRGB(195, 65, 245),
		knightCenter + Vector3.new(0, 4, 54)
	)
	buildSeparateDungeonPlatform(
		worldFolder,
		knightCenter,
		"ShadowCitadel",
		modReturnPos,
		{
			Name = "Abyssal Shadow Knight",
			RankTag = "A-RANK",
			Archetype = "ShadowKnight",
			MaxHP = 1800,
			Damage = 55,
			WalkSpeed = 16,
			XPReward = 350,
			Scale = 1.4,
			SkinColor = Color3.fromRGB(28, 30, 40),
			ArmorColor = Color3.fromRGB(22, 20, 32),
			TrimColor = Color3.fromRGB(72, 42, 115),
			EyeColor = Color3.fromRGB(195, 75, 255),
			WeaponColor = Color3.fromRGB(185, 65, 255),
		},
		{
			Name = "Abyssal Sovereign Igris",
			RankTag = "A-BOSS",
			Archetype = "ShadowKnight",
			IsBoss = true,
			BossAbility = "AbyssalNova",
			RespawnTime = 18,
			MaxHP = 7800,
			Damage = 115,
			WalkSpeed = 18,
			XPReward = 1500,
			Scale = 1.95,
			SkinColor = Color3.fromRGB(18, 16, 28),
			ArmorColor = Color3.fromRGB(14, 12, 22),
			TrimColor = Color3.fromRGB(135, 42, 195),
			EyeColor = Color3.fromRGB(245, 75, 255),
			WeaponColor = Color3.fromRGB(215, 55, 255),
		}
	)

	-- ========================================================================
	-- 3. GRAND MURIM JIANGHU VALLEY, SHRINE & 4 WALLED SECT COMPOUNDS
	-- ========================================================================
	local murimCenter = StatConfig.Worlds.Murim.PlateauCenter
	makePart(worldFolder, Vector3.new(540, 4, 540), CFrame.new(murimCenter + Vector3.new(0, -1.5, 0)), Color3.fromRGB(126, 118, 106), Enum.Material.Cobblestone)
	buildPerimeterCurb(worldFolder, murimCenter, 540, Color3.fromRGB(92, 74, 54), Enum.Material.Brick)
	spawnMountainRidge(worldFolder, murimCenter, 380, Color3.fromRGB(88, 96, 86), Enum.Material.Rock)

	makePart(worldFolder, Vector3.new(18, 0.25, 260), CFrame.new(murimCenter + Vector3.new(0, 0.55, 0)), Color3.fromRGB(96, 92, 88), Enum.Material.Slate)
	makePart(worldFolder, Vector3.new(260, 0.25, 18), CFrame.new(murimCenter + Vector3.new(0, 0.55, -90)), Color3.fromRGB(96, 92, 88), Enum.Material.Slate)
	makePart(worldFolder, Vector3.new(260, 0.25, 18), CFrame.new(murimCenter + Vector3.new(0, 0.55, 80)), Color3.fromRGB(96, 92, 88), Enum.Material.Slate)

	-- Center Murim Shrine & Logout Altar
	local shrinePos = murimCenter + StatConfig.Worlds.Murim.ShrineOffset
	makePart(worldFolder, Vector3.new(34, 1.2, 34), CFrame.new(shrinePos + Vector3.new(0, 1.1, 0)), Color3.fromRGB(96, 90, 84), Enum.Material.Granite)
	makePart(worldFolder, Vector3.new(24, 1.2, 24), CFrame.new(shrinePos + Vector3.new(0, 2.3, 0)), Color3.fromRGB(112, 104, 96), Enum.Material.Granite)

	for _, pOff in ipairs({
		Vector3.new(-9, 0, -9),
		Vector3.new(9, 0, -9),
		Vector3.new(-9, 0, 9),
		Vector3.new(9, 0, 9),
	}) do
		local pillar = Instance.new("Part")
		pillar.Anchored = true
		pillar.Shape = Enum.PartType.Cylinder
		pillar.Size = Vector3.new(15, 2.0, 2.0)
		pillar.CFrame = CFrame.new(shrinePos + pOff + Vector3.new(0, 10.2, 0)) * CFrame.Angles(0, 0, math.rad(90))
		pillar.Color = Color3.fromRGB(145, 34, 38)
		pillar.Material = Enum.Material.Wood
		pillar.Parent = worldFolder
	end

	makePart(worldFolder, Vector3.new(28, 1.8, 28), CFrame.new(shrinePos + Vector3.new(0, 18.5, 0)), Color3.fromRGB(48, 44, 46), Enum.Material.Slate)
	makePart(worldFolder, Vector3.new(18, 2.0, 18), CFrame.new(shrinePos + Vector3.new(0, 20.2, 0)), Color3.fromRGB(168, 134, 78), Enum.Material.WoodPlanks)

	local altar = makePart(worldFolder, Vector3.new(3.8, 6.5, 1.8), CFrame.new(shrinePos + Vector3.new(0, 6.2, 0)), Color3.fromRGB(168, 134, 78), Enum.Material.Marble)
	altar.Name = "MurimShrineAltar"

	local shrinePrompt = Instance.new("ProximityPrompt")
	shrinePrompt.ActionText = "Shrine Logout"
	shrinePrompt.ObjectText = "Return to Modern World"
	shrinePrompt.KeyboardKeyCode = Enum.KeyCode.E
	shrinePrompt.HoldDuration = 0.25
	shrinePrompt.MaxActivationDistance = 14
	shrinePrompt.RequiresLineOfSight = false
	shrinePrompt.Parent = altar

	shrinePrompt.Triggered:Connect(function(player: Player)
		travelToWorld(player, "Modern", false)
	end)

	local shrineSign = Instance.new("BillboardGui")
	shrineSign.Size = UDim2.new(0, 300, 0, 52)
	shrineSign.StudsOffset = Vector3.new(0, 7.2, 0)
	shrineSign.MaxDistance = 72
	shrineSign.AlwaysOnTop = true
	shrineSign.Parent = altar

	local shrineTitle = Instance.new("TextLabel")
	shrineTitle.Size = UDim2.new(1, 0, 1, 0)
	shrineTitle.BackgroundTransparency = 1
	shrineTitle.Font = Enum.Font.Fondamento
	shrineTitle.TextSize = 19
	shrineTitle.TextColor3 = Color3.fromRGB(222, 185, 115)
	shrineTitle.TextStrokeTransparency = 0.1
	shrineTitle.Text = "◈ GRAND MURIM SHRINE ◈\n[E] LOGOUT TO MODERN (OR USE [J] MENU)"
	shrineTitle.Parent = shrineSign

	-- Central Training Yard & Dummies
	local yardPos = murimCenter + Vector3.new(0, 0, 165)
	makePart(worldFolder, Vector3.new(88, 0.8, 52), CFrame.new(yardPos + Vector3.new(0, 0.9, 0)), Color3.fromRGB(110, 92, 72), Enum.Material.WoodPlanks)
	buildPerimeterCurb(worldFolder, yardPos + Vector3.new(0, 0.4, 0), 52, Color3.fromRGB(145, 34, 38), Enum.Material.Wood)

	spawnWeaponRack(worldFolder, CFrame.new(yardPos + Vector3.new(-34, 1.3, -12)), Color3.fromRGB(205, 212, 220))
	spawnWeaponRack(worldFolder, CFrame.new(yardPos + Vector3.new(34, 1.3, -12)), Color3.fromRGB(205, 212, 220))
	spawnMeditationMat(worldFolder, yardPos + Vector3.new(-12, 1.3, -14), Color3.fromRGB(145, 34, 38))
	spawnMeditationMat(worldFolder, yardPos + Vector3.new(12, 1.3, -14), Color3.fromRGB(145, 34, 38))

	spawnTrainingDummy(yardPos + Vector3.new(-22, 1.3, 10), "Sect Initiate Dummy [Lv.5]", 500, worldFolder)
	spawnTrainingDummy(yardPos + Vector3.new(0, 1.3, 10), "Iron Body Sparring Dummy [Lv.15]", 1500, worldFolder)
	spawnTrainingDummy(yardPos + Vector3.new(22, 1.3, 10), "Grandmaster Steel Dummy [Lv.30]", 4000, worldFolder)

	-- ========================================================================
	-- SECT 1: MOUNT HUA PLUM SECT (NORTH-WEST)
	-- ========================================================================
	local huaSect = StatConfig.GetSectById("MountHua") :: StatConfig.SectInfo
	local huaPos = murimCenter + huaSect.HallOffset
	local huaFloorY = 1.0

	makePart(worldFolder, Vector3.new(124, 0.9, 124), CFrame.new(huaPos + Vector3.new(0, 0.55, 0)), Color3.fromRGB(154, 152, 148), Enum.Material.Cobblestone)
	buildSectPerimeterAndGate(
		worldFolder,
		huaPos + Vector3.new(0, huaFloorY, 0),
		124,
		124,
		"South",
		Color3.fromRGB(155, 152, 148),
		Enum.Material.Granite,
		Color3.fromRGB(54, 58, 68),
		"◈ MOUNT HUA PLUM SECT ◈",
		Color3.fromRGB(255, 185, 210)
	)

	makePart(worldFolder, Vector3.new(118, 0.35, 18), CFrame.new(huaPos + Vector3.new(0, huaFloorY + 0.15, 18)), Color3.fromRGB(68, 178, 228), Enum.Material.Glass, 0.2, false)
	makePart(worldFolder, Vector3.new(118, 0.9, 1.6), CFrame.new(huaPos + Vector3.new(0, huaFloorY + 0.45, 9)), Color3.fromRGB(115, 112, 108), Enum.Material.Rock)
	makePart(worldFolder, Vector3.new(118, 0.9, 1.6), CFrame.new(huaPos + Vector3.new(0, huaFloorY + 0.45, 27)), Color3.fromRGB(115, 112, 108), Enum.Material.Rock)

	local bridgeZ = { 7.5, 10.5, 13.5, 16.5, 19.5, 22.5, 25.5, 28.5 }
	local bridgeY = { 0.6, 1.4, 2.2, 2.7, 2.7, 2.2, 1.4, 0.6 }
	local bridgePitch = { 16, 14, 8, 0, 0, -8, -14, -16 }
	for i = 1, #bridgeZ do
		local bz = bridgeZ[i]
		local by = huaFloorY + bridgeY[i]
		local bp = math.rad(bridgePitch[i])
		makePart(worldFolder, Vector3.new(9.5, 0.55, 3.4), CFrame.new(huaPos + Vector3.new(0, by, bz)) * CFrame.Angles(bp, 0, 0), Color3.fromRGB(132, 74, 48), Enum.Material.WoodPlanks)
		for _, rx in ipairs({ -4.4, 4.4 }) do
			makePart(worldFolder, Vector3.new(0.45, 2.4, 0.45), CFrame.new(huaPos + Vector3.new(rx, by + 1.2, bz)), Color3.fromRGB(98, 46, 32), Enum.Material.Wood)
			makePart(worldFolder, Vector3.new(0.5, 0.4, 3.5), CFrame.new(huaPos + Vector3.new(rx, by + 2.3, bz)) * CFrame.Angles(bp, 0, 0), Color3.fromRGB(145, 38, 44), Enum.Material.Wood)
		end
	end

	for _, tOff in ipairs({
		Vector3.new(-38, 0, -12),
		Vector3.new(38, 0, -12),
		Vector3.new(-42, 0, 42),
		Vector3.new(42, 0, 42),
		Vector3.new(-44, 0, -40),
		Vector3.new(44, 0, -40),
	}) do
		spawnTree(worldFolder, huaPos + Vector3.new(tOff.X, huaFloorY, tOff.Z), Color3.fromRGB(76, 48, 38), Color3.fromRGB(255, 142, 184), Enum.Material.SmoothPlastic, 1.25, true)
	end
	spawnStoneLantern(worldFolder, huaPos + Vector3.new(-7.5, huaFloorY, 32), Color3.fromRGB(255, 185, 205))
	spawnStoneLantern(worldFolder, huaPos + Vector3.new(7.5, huaFloorY, 32), Color3.fromRGB(255, 185, 205))
	spawnStoneLantern(worldFolder, huaPos + Vector3.new(-7.5, huaFloorY, 3), Color3.fromRGB(255, 185, 205))
	spawnStoneLantern(worldFolder, huaPos + Vector3.new(7.5, huaFloorY, 3), Color3.fromRGB(255, 185, 205))
	spawnWeaponRack(worldFolder, CFrame.new(huaPos + Vector3.new(-16, huaFloorY, -6)), Color3.fromRGB(255, 195, 215))
	spawnWeaponRack(worldFolder, CFrame.new(huaPos + Vector3.new(16, huaFloorY, -6)), Color3.fromRGB(255, 195, 215))

	buildOrientalPavilion(
		worldFolder,
		CFrame.new(huaPos + Vector3.new(0, huaFloorY, -28)),
		46,
		26,
		11,
		Color3.fromRGB(232, 224, 214),
		Color3.fromRGB(122, 56, 44),
		Color3.fromRGB(54, 58, 68),
		true,
		Color3.fromRGB(255, 232, 240)
	)
	spawnSectNPC(
		huaPos + Vector3.new(0, huaFloorY + 1.6, -24),
		huaPos + Vector3.new(0, huaFloorY + 1.6, 30),
		huaSect.MasterName,
		huaSect.PrimaryColor,
		huaSect.AccentColor,
		true,
		false,
		worldFolder,
		huaSect
	)

	-- ========================================================================
	-- SECT 2: SOUTHERN BLAZING FIST SECT (NORTH-EAST)
	-- ========================================================================
	local blazeSect = StatConfig.GetSectById("BlazingFist") :: StatConfig.SectInfo
	local blazePos = murimCenter + blazeSect.HallOffset
	local blazeFloorY = 1.0

	makePart(worldFolder, Vector3.new(148, 0.9, 148), CFrame.new(blazePos + Vector3.new(0, 0.55, 0)), Color3.fromRGB(48, 40, 42), Enum.Material.Basalt)
	buildSectPerimeterAndGate(
		worldFolder,
		blazePos + Vector3.new(0, blazeFloorY, 0),
		148,
		148,
		"South",
		Color3.fromRGB(36, 30, 32),
		Enum.Material.Basalt,
		Color3.fromRGB(145, 38, 24),
		"◈ SOUTHERN BLAZING FIST SECT ◈",
		Color3.fromRGB(255, 155, 65)
	)

	for stepIdx = 1, 14 do
		local sy = blazeFloorY + stepIdx * 0.95
		local sz = 36 - stepIdx * 2.2
		makePart(worldFolder, Vector3.new(26, 0.95, 2.6), CFrame.new(blazePos + Vector3.new(0, sy, sz)), Color3.fromRGB(42, 36, 38), Enum.Material.Basalt)
		makePart(worldFolder, Vector3.new(2.0, 1.05, 2.7), CFrame.new(blazePos + Vector3.new(-14.2, sy + 0.1, sz)), Color3.fromRGB(255, 85, 20), Enum.Material.Neon, 0, false)
		makePart(worldFolder, Vector3.new(2.0, 1.05, 2.7), CFrame.new(blazePos + Vector3.new(14.2, sy + 0.1, sz)), Color3.fromRGB(255, 85, 20), Enum.Material.Neon, 0, false)
	end

	local volcY = blazeFloorY + 13.3
	makePart(worldFolder, Vector3.new(72, 13.3, 54), CFrame.new(blazePos + Vector3.new(0, blazeFloorY + 6.65, -24)), Color3.fromRGB(44, 34, 34), Enum.Material.Rock)

	for _, rim in ipairs({
		{ off = Vector3.new(-30, 14, -36), sz = Vector3.new(22, 32, 22), rot = Vector3.new(8, 20, -14) },
		{ off = Vector3.new(30, 14, -36), sz = Vector3.new(22, 32, 22), rot = Vector3.new(8, -20, 14) },
		{ off = Vector3.new(-16, 18, -46), sz = Vector3.new(24, 38, 18), rot = Vector3.new(14, 10, -8) },
		{ off = Vector3.new(16, 18, -46), sz = Vector3.new(24, 38, 18), rot = Vector3.new(14, -10, 8) },
		{ off = Vector3.new(0, 15, -48), sz = Vector3.new(24, 32, 16), rot = Vector3.new(16, 0, 0) },
	}) do
		makePart(
			worldFolder,
			rim.sz,
			CFrame.new(blazePos + Vector3.new(rim.off.X, volcY + rim.off.Y, rim.off.Z)) * CFrame.Angles(math.rad(rim.rot.X), math.rad(rim.rot.Y), math.rad(rim.rot.Z)),
			Color3.fromRGB(38, 28, 28),
			Enum.Material.Basalt
		)
	end
	local lavaCore = makePart(worldFolder, Vector3.new(26, 0.6, 16), CFrame.new(blazePos + Vector3.new(0, volcY + 0.3, -34)), Color3.fromRGB(255, 85, 20), Enum.Material.Neon, 0, false)
	local volcSmoke = Instance.new("Smoke")
	volcSmoke.Color = Color3.fromRGB(55, 45, 45)
	volcSmoke.Size = 14
	volcSmoke.RiseVelocity = 12
	volcSmoke.Parent = lavaCore

	spawnFireBrazier(worldFolder, blazePos + Vector3.new(-16, volcY, -10), Color3.fromRGB(255, 85, 25))
	spawnFireBrazier(worldFolder, blazePos + Vector3.new(16, volcY, -10), Color3.fromRGB(255, 85, 25))

	buildOrientalPavilion(
		worldFolder,
		CFrame.new(blazePos + Vector3.new(-48, blazeFloorY, 22)) * CFrame.Angles(0, math.rad(90), 0),
		34,
		18,
		10,
		Color3.fromRGB(68, 42, 38),
		Color3.fromRGB(36, 28, 30),
		Color3.fromRGB(145, 38, 24),
		true,
		Color3.fromRGB(255, 210, 165)
	)
	buildOrientalPavilion(
		worldFolder,
		CFrame.new(blazePos + Vector3.new(48, blazeFloorY, 22)) * CFrame.Angles(0, math.rad(-90), 0),
		34,
		18,
		10,
		Color3.fromRGB(68, 42, 38),
		Color3.fromRGB(36, 28, 30),
		Color3.fromRGB(145, 38, 24),
		true,
		Color3.fromRGB(255, 210, 165)
	)

	spawnSectNPC(
		blazePos + Vector3.new(0, volcY, -16),
		blazePos + Vector3.new(0, volcY, 40),
		blazeSect.MasterName,
		blazeSect.PrimaryColor,
		blazeSect.AccentColor,
		false,
		false,
		worldFolder,
		blazeSect
	)

	-- ========================================================================
	-- SECT 3: WUDANG TAIJI DAOIST SECT (SOUTH-WEST)
	-- ========================================================================
	local wudangSect = StatConfig.GetSectById("WudangTaiji") :: StatConfig.SectInfo
	local wudangPos = murimCenter + wudangSect.HallOffset
	local wudangFloorY = 1.0

	makePart(worldFolder, Vector3.new(124, 0.9, 124), CFrame.new(wudangPos + Vector3.new(0, 0.55, 0)), Color3.fromRGB(76, 108, 68), Enum.Material.Grass)
	buildSectPerimeterAndGate(
		worldFolder,
		wudangPos + Vector3.new(0, wudangFloorY, 0),
		124,
		124,
		"North",
		Color3.fromRGB(158, 162, 166),
		Enum.Material.Granite,
		Color3.fromRGB(54, 62, 74),
		"◈ WUDANG TAIJI DAOIST SECT ◈",
		Color3.fromRGB(155, 235, 255)
	)

	local pond = Instance.new("Part")
	pond.Anchored = true
	pond.Shape = Enum.PartType.Cylinder
	pond.Size = Vector3.new(0.4, 66, 66)
	pond.CFrame = CFrame.new(wudangPos + Vector3.new(0, wudangFloorY + 0.15, 16)) * CFrame.Angles(0, 0, math.rad(90))
	pond.Color = Color3.fromRGB(65, 188, 218)
	pond.Material = Enum.Material.Glass
	pond.Transparency = 0.22
	pond.Parent = worldFolder

	for bx = -52, 52, 9 do
		for bz = -52, 52, 9 do
			local distFromPond = Vector2.new(bx, bz - 16).Magnitude
			local inWalkway = math.abs(bx) < 8 and bz >= -56 and bz <= 16
			if distFromPond > 35 and not inWalkway then
				local jitterX = ((bx * 7 + bz * 3) % 5) - 2
				local jitterZ = ((bx * 3 + bz * 11) % 5) - 2
				local h = 18 + ((math.abs(bx + bz) % 4) * 3)
				spawnBambooStalk(worldFolder, wudangPos + Vector3.new(bx + jitterX, wudangFloorY, bz + jitterZ), h)
			end
		end
	end

	makePart(worldFolder, Vector3.new(7.5, 0.6, 68), CFrame.new(wudangPos + Vector3.new(0, wudangFloorY + 1.4, -22)), Color3.fromRGB(134, 96, 62), Enum.Material.WoodPlanks)
	for wz = -52, 12, 8 do
		for _, rx in ipairs({ -3.4, 3.4 }) do
			makePart(worldFolder, Vector3.new(0.45, 3.4, 0.45), CFrame.new(wudangPos + Vector3.new(rx, wudangFloorY + 1.7, wz)), Color3.fromRGB(88, 62, 42), Enum.Material.Wood)
		end
		spawnStoneLantern(worldFolder, wudangPos + Vector3.new(-4.8, wudangFloorY, wz), Color3.fromRGB(165, 240, 255))
	end

	local stiltY = wudangFloorY + 4.8
	for _, sx in ipairs({ -12, 0, 12 }) do
		for _, sz in ipairs({ 6, 18, 30 }) do
			local stilt = Instance.new("Part")
			stilt.Anchored = true
			stilt.Shape = Enum.PartType.Cylinder
			stilt.Size = Vector3.new(5.2, 1.2, 1.2)
			stilt.CFrame = CFrame.new(wudangPos + Vector3.new(sx, wudangFloorY + 2.4, sz)) * CFrame.Angles(0, 0, math.rad(90))
			stilt.Color = Color3.fromRGB(82, 56, 38)
			stilt.Material = Enum.Material.Wood
			stilt.Parent = worldFolder
		end
	end

	buildOrientalPavilion(
		worldFolder,
		CFrame.new(wudangPos + Vector3.new(0, stiltY, 18)) * CFrame.Angles(0, math.rad(180), 0),
		28,
		26,
		10,
		Color3.fromRGB(232, 228, 220),
		Color3.fromRGB(98, 66, 44),
		Color3.fromRGB(54, 62, 74),
		true,
		Color3.fromRGB(232, 248, 255)
	)
	spawnSectNPC(
		wudangPos + Vector3.new(0, stiltY + 1.6, 18),
		wudangPos + Vector3.new(0, stiltY + 1.6, -40),
		wudangSect.MasterName,
		wudangSect.PrimaryColor,
		wudangSect.AccentColor,
		true,
		false,
		worldFolder,
		wudangSect
	)

	-- ========================================================================
	-- SECT 4: HEAVENLY DEMON DIVINE CULT (SOUTH-EAST)
	-- ========================================================================
	local demonSect = StatConfig.GetSectById("HeavenlyDemon") :: StatConfig.SectInfo
	local demonPos = murimCenter + demonSect.HallOffset
	local demonFloorY = 1.0

	makePart(worldFolder, Vector3.new(134, 0.9, 134), CFrame.new(demonPos + Vector3.new(0, 0.55, 0)), Color3.fromRGB(28, 24, 34), Enum.Material.Basalt)
	buildSectPerimeterAndGate(
		worldFolder,
		demonPos + Vector3.new(0, demonFloorY, 0),
		134,
		134,
		"North",
		Color3.fromRGB(34, 30, 40),
		Enum.Material.Slate,
		Color3.fromRGB(22, 18, 26),
		"◈ HEAVENLY DEMON DIVINE CULT ◈",
		Color3.fromRGB(225, 75, 255)
	)

	local hallCf = CFrame.new(demonPos + Vector3.new(0, demonFloorY, 16))
	local hallW, hallD, hallH = 74, 86, 26

	makePart(worldFolder, Vector3.new(hallW, 0.6, hallD), hallCf * CFrame.new(0, 0.3, 0), Color3.fromRGB(24, 20, 30), Enum.Material.Marble)
	makePart(worldFolder, Vector3.new(18, 0.7, 54), hallCf * CFrame.new(0, 0.38, -14), Color3.fromRGB(132, 22, 34), Enum.Material.Fabric)
	makePart(worldFolder, Vector3.new(0.8, 0.75, 54), hallCf * CFrame.new(-8.6, 0.4, -14), Color3.fromRGB(218, 178, 95), Enum.Material.Neon, 0.2, false)
	makePart(worldFolder, Vector3.new(0.8, 0.75, 54), hallCf * CFrame.new(8.6, 0.4, -14), Color3.fromRGB(218, 178, 95), Enum.Material.Neon, 0.2, false)

	makePart(worldFolder, Vector3.new(hallW, hallH, 2.5), hallCf * CFrame.new(0, hallH / 2, hallD / 2), Color3.fromRGB(22, 18, 28), Enum.Material.Slate)
	makePart(worldFolder, Vector3.new(2.5, hallH, hallD), hallCf * CFrame.new(-hallW / 2, hallH / 2, 0), Color3.fromRGB(22, 18, 28), Enum.Material.Slate)
	makePart(worldFolder, Vector3.new(2.5, hallH, hallD), hallCf * CFrame.new(hallW / 2, hallH / 2, 0), Color3.fromRGB(22, 18, 28), Enum.Material.Slate)
	makePart(worldFolder, Vector3.new(hallW + 6, 2.4, hallD + 6), hallCf * CFrame.new(0, hallH + 1.2, 0), Color3.fromRGB(18, 15, 24), Enum.Material.Slate)

	for _, zWin in ipairs({ -22, -2, 18 }) do
		buildShojiScreenPanel(worldFolder, hallCf * CFrame.new(-hallW / 2 + 1.4, 11, zWin) * CFrame.Angles(0, math.rad(90), 0), 12, 14, Color3.fromRGB(36, 22, 28), Color3.fromRGB(185, 95, 135))
		buildShojiScreenPanel(worldFolder, hallCf * CFrame.new(hallW / 2 - 1.4, 11, zWin) * CFrame.Angles(0, math.rad(90), 0), 12, 14, Color3.fromRGB(36, 22, 28), Color3.fromRGB(185, 95, 135))
	end

	for _, xCol in ipairs({ -28, 28 }) do
		for _, zCol in ipairs({ -32, -12, 8, 28 }) do
			local col = Instance.new("Part")
			col.Anchored = true
			col.Shape = Enum.PartType.Cylinder
			col.Size = Vector3.new(hallH, 3.2, 3.2)
			col.CFrame = hallCf * CFrame.new(xCol, hallH / 2, zCol) * CFrame.Angles(0, 0, math.rad(90))
			col.Color = Color3.fromRGB(30, 24, 38)
			col.Material = Enum.Material.Basalt
			col.Parent = worldFolder
		end
	end
	spawnFireBrazier(worldFolder, demonPos + Vector3.new(-20, demonFloorY + 0.6, -22), Color3.fromRGB(185, 45, 245))
	spawnFireBrazier(worldFolder, demonPos + Vector3.new(20, demonFloorY + 0.6, -22), Color3.fromRGB(185, 45, 245))

	for _, bx in ipairs({ -16, 0, 16 }) do
		makePart(worldFolder, Vector3.new(11, 8.5, 0.3), hallCf * CFrame.new(bx, hallH - 4.5, 16), Color3.fromRGB(125, 18, 32), Enum.Material.Fabric, 0.1, false)
	end

	for st = 1, 6 do
		local sy = 0.6 + st * 0.85
		local sz = 12 + st * 1.9
		makePart(worldFolder, Vector3.new(44, 0.85, 2.2), hallCf * CFrame.new(0, sy, sz), Color3.fromRGB(32, 26, 38), Enum.Material.Slate)
		makePart(worldFolder, Vector3.new(10, 0.9, 2.3), hallCf * CFrame.new(0, sy + 0.04, sz), Color3.fromRGB(215, 172, 85), Enum.Material.Metal)
	end

	local daisY = 0.6 + 6 * 0.85
	makePart(worldFolder, Vector3.new(44, daisY, 18), hallCf * CFrame.new(0, daisY / 2, 31), Color3.fromRGB(28, 22, 34), Enum.Material.Marble)
	makePart(worldFolder, Vector3.new(24, 1.2, 10), hallCf * CFrame.new(0, daisY + 0.6, 31), Color3.fromRGB(132, 22, 34), Enum.Material.Fabric)

	for idx, px in ipairs({ -11, -5.5, 0, 5.5, 11 }) do
		local panelH = if idx == 3 then 12.5 else 10.5
		makePart(worldFolder, Vector3.new(5.0, panelH, 0.6), hallCf * CFrame.new(px, daisY + 1.2 + panelH / 2, 36.5), Color3.fromRGB(38, 28, 24), Enum.Material.Wood)
		makePart(
			worldFolder,
			Vector3.new(4.0, panelH - 1.4, 0.7),
			hallCf * CFrame.new(px, daisY + 1.2 + panelH / 2, 36.4),
			if idx == 3 then Color3.fromRGB(145, 24, 36) else Color3.fromRGB(195, 162, 108),
			Enum.Material.SmoothPlastic
		)
	end

	local throneCf = hallCf * CFrame.new(0, daisY + 1.2, 31.5)
	makePart(worldFolder, Vector3.new(4.6, 1.8, 3.8), throneCf * CFrame.new(0, 0.9, 0), Color3.fromRGB(26, 22, 32), Enum.Material.Basalt)
	makePart(worldFolder, Vector3.new(4.8, 7.2, 0.9), throneCf * CFrame.new(0, 4.4, 1.5), Color3.fromRGB(32, 26, 38), Enum.Material.Slate)
	makePart(worldFolder, Vector3.new(5.2, 0.6, 1.1), throneCf * CFrame.new(0, 8.1, 1.5), Color3.fromRGB(222, 185, 115), Enum.Material.Metal)
	makePart(worldFolder, Vector3.new(0.8, 2.8, 3.8), throneCf * CFrame.new(-2.1, 2.2, 0), Color3.fromRGB(222, 185, 115), Enum.Material.Metal)
	makePart(worldFolder, Vector3.new(0.8, 2.8, 3.8), throneCf * CFrame.new(2.1, 2.2, 0), Color3.fromRGB(222, 185, 115), Enum.Material.Metal)

	local seatPos = (throneCf * CFrame.new(0, 1.8, -0.2)).Position
	local northLook = (hallCf * CFrame.new(0, daisY + 3, -30)).Position
	spawnSectNPC(
		seatPos,
		northLook,
		demonSect.MasterName,
		Color3.fromRGB(20, 16, 26),
		Color3.fromRGB(235, 195, 115),
		false,
		true,
		worldFolder,
		demonSect
	)

	spawnSectNPC(
		(hallCf * CFrame.new(-6.5, daisY + 1.2, 31.5)).Position,
		northLook,
		"Left Guardian Elder",
		Color3.fromRGB(165, 135, 175),
		Color3.fromRGB(215, 185, 120),
		false,
		false,
		worldFolder,
		nil
	)
	spawnSectNPC(
		(hallCf * CFrame.new(6.5, daisY + 1.2, 31.5)).Position,
		northLook,
		"Right Blood General",
		Color3.fromRGB(115, 24, 38),
		Color3.fromRGB(215, 185, 120),
		false,
		false,
		worldFolder,
		nil
	)

	for _, zElder in ipairs({ -24, -15, -6, 3 }) do
		spawnSectNPC(
			(hallCf * CFrame.new(-15, 0.6, zElder)).Position,
			(hallCf * CFrame.new(15, 0.6, zElder)).Position,
			"Demonic Cult Elder",
			Color3.fromRGB(36, 28, 46),
			Color3.fromRGB(185, 65, 225),
			false,
			false,
			worldFolder,
			nil
		)
		spawnSectNPC(
			(hallCf * CFrame.new(15, 0.6, zElder)).Position,
			(hallCf * CFrame.new(-15, 0.6, zElder)).Position,
			"Demonic Cult Elder",
			Color3.fromRGB(36, 28, 46),
			Color3.fromRGB(185, 65, 225),
			false,
			false,
			worldFolder,
			nil
		)
	end
end

task.defer(buildTwoWorlds)

-- ============================================================================
-- QI REGENERATION, MEDITATION & PLAYER DATA LIFECYCLE
-- ============================================================================
task.spawn(function()
	while true do
		task.wait(0.5)
		for _, player in ipairs(Players:GetPlayers()) do
			local profile = ActiveProfiles[player.UserId]
			local character = player.Character
			if profile and character then
				local humanoid = character:FindFirstChildOfClass("Humanoid")
				if humanoid and humanoid.Health > 0 then
					local derived = StatConfig.CalculateDerivedStats(profile)
					local isMeditating = MeditatingPlayers[player.UserId] == true
					local worldMult = StatConfig.Worlds[profile.World].MeditationBonus

					local regenMultiplier = if isMeditating then (2.5 * worldMult) else 0.35
					local qiGain = (derived.QiRegenPerSec * 0.5) * regenMultiplier

					local curQi = (character:GetAttribute("CurrentQi") :: number?) or derived.MaxQi
					local nextQi = math.min(derived.MaxQi, curQi + qiGain)
					character:SetAttribute("CurrentQi", nextQi)

					if isMeditating then
						local hpHeal = math.max(1, math.floor(derived.MaxHP * 0.03 * worldMult))
						humanoid.Health = math.min(derived.MaxHP, humanoid.Health + hpHeal)
						grantXP(player, math.floor((4 + profile.Level) * worldMult), true)
					end
				end
			end
		end
	end
end)

local function loadPlayerData(player: Player)
	local profile = StatConfig.GetDefaultProfile()

	if ProfileStore then
		local store = ProfileStore
		local success, savedData = pcall(function()
			return store:GetAsync("Player_" .. tostring(player.UserId))
		end)

		if success and type(savedData) == "table" then
			profile.Level = savedData.Level or profile.Level
			profile.XP = savedData.XP or profile.XP
			profile.StatPoints = savedData.StatPoints or profile.StatPoints
			profile.RealmIndex = savedData.RealmIndex or profile.RealmIndex
			profile.World = if savedData.World == "Murim" then "Murim" else "Modern"
			if type(savedData.Sect) == "string" then
				profile.Sect = savedData.Sect :: StatConfig.SectId
			end
			profile.SectRank = savedData.SectRank or 1
			profile.SectXP = savedData.SectXP or 0

			if type(savedData.EquippedSkills) == "table" then
				for slot = 1, 3 do
					local sId = savedData.EquippedSkills[slot]
					if type(sId) == "string" and StatConfig.GetSkillById(sId) then
						profile.EquippedSkills[slot] = sId
					end
				end
			end

			if type(savedData.Stats) == "table" then
				for _, statName in ipairs(StatConfig.AllocatableStats) do
					if type(savedData.Stats[statName]) == "number" then
						profile.Stats[statName] = savedData.Stats[statName]
					end
				end
			end
		end
	end

	profile.Stats.Qi = StatConfig.CalculateTotalQiStat(profile)
	local realmIdx = StatConfig.GetRealmForLevel(profile.Level)
	profile.RealmIndex = realmIdx
	ActiveProfiles[player.UserId] = profile
	SkillCooldowns[player.UserId] = {}

	player.CharacterAdded:Connect(function(char)
		MeditatingPlayers[player.UserId] = false
		task.wait(0.1)
		travelToWorld(player, profile.World, true)

		local hum = char:WaitForChild("Humanoid") :: Humanoid
		local lastHealth = hum.Health
		hum.HealthChanged:Connect(function(newHealth)
			if newHealth < lastHealth and MeditatingPlayers[player.UserId] then
				setMeditationState(player, false)
			end
			lastHealth = newHealth
		end)
	end)

	if player.Character then
		travelToWorld(player, profile.World, true)
	end

	syncClient(player)
	SystemNoticeEvent:FireClient(player, "[SYSTEM] Ready. Head North to the Hunter Gates or East to the VR Capsule!")
end

local function savePlayerData(player: Player)
	local profile = ActiveProfiles[player.UserId]
	if not profile or not ProfileStore then
		return
	end

	local store = ProfileStore
	local copy = deepCopyProfile(profile)
	pcall(function()
		store:SetAsync("Player_" .. tostring(player.UserId), copy)
	end)
end

SwitchWorldEvent.OnServerEvent:Connect(function(player: Player, requestedWorld: any)
	local profile = ActiveProfiles[player.UserId]
	if not profile then
		return
	end

	if requestedWorld == "Modern" and profile.World == "Murim" then
		travelToWorld(player, "Modern", false)
	elseif requestedWorld == "Murim" and RunService:IsStudio() then
		travelToWorld(player, "Murim", false)
	end
end)

AllocateStatEvent.OnServerEvent:Connect(function(player: Player, statName: any, amount: any)
	local profile = ActiveProfiles[player.UserId]
	if not profile then
		return
	end

	if type(statName) ~= "string" or not StatConfig.IsAllocatableStat(statName) then
		return
	end

	local pointsToSpend = if type(amount) == "number" then math.clamp(math.floor(amount), 1, 100) else 1
	if profile.StatPoints < pointsToSpend then
		return
	end

	profile.StatPoints -= pointsToSpend
	profile.Stats[statName :: StatConfig.AllocatableStatName] += pointsToSpend

	applyStatsToCharacter(player, profile)
	syncClient(player)
end)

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

EquipSkillEvent.OnServerEvent:Connect(function(player: Player, slotIndex: any, skillId: any)
	local profile = ActiveProfiles[player.UserId]
	if not profile or type(slotIndex) ~= "number" or type(skillId) ~= "string" then
		return
	end

	local slot = math.floor(slotIndex)
	if slot < 1 or slot > 3 then
		return
	end

	local skill = StatConfig.GetSkillById(skillId)
	if not skill then
		return
	end

	local canUse, reason = StatConfig.CanUseSkill(profile, skill)
	if not canUse then
		SystemNoticeEvent:FireClient(
			player,
			string.format("[LOCKED] %s — Requires %s!", skill.Name, reason)
		)
		return
	end

	for i = 1, 3 do
		if i ~= slot and profile.EquippedSkills[i] == skillId then
			profile.EquippedSkills[i] = profile.EquippedSkills[slot]
		end
	end
	profile.EquippedSkills[slot] = skillId

	SystemNoticeEvent:FireClient(
		player,
		string.format("[EQUIPPED] %s bound to Slot [%d].", skill.Name, slot)
	)
	syncClient(player)
end)

ToggleSprintEvent.OnServerEvent:Connect(function(player: Player, isSprinting: any)
	local profile = ActiveProfiles[player.UserId]
	if not profile then
		return
	end
	if MeditatingPlayers[player.UserId] then
		setMeditationState(player, false)
	end
	SprintingPlayers[player.UserId] = isSprinting == true
	applyStatsToCharacter(player, profile)
end)

ToggleMeditateEvent.OnServerEvent:Connect(function(player: Player, desiredState: any)
	local nextState = if type(desiredState) == "boolean"
		then desiredState
		else not (MeditatingPlayers[player.UserId] == true)
	setMeditationState(player, nextState)
end)

MeleeAttackEvent.OnServerEvent:Connect(function(player: Player, comboStep: any)
	local profile = ActiveProfiles[player.UserId]
	local character = player.Character
	if not profile or not character then
		return
	end

	local hrp = character:FindFirstChild("HumanoidRootPart") :: BasePart?
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not hrp or not humanoid or humanoid.Health <= 0 then
		return
	end

	local now = os.clock()
	local lastSwing = MeleeCooldowns[player.UserId] or 0
	if now - lastSwing < 0.28 then
		return
	end
	MeleeCooldowns[player.UserId] = now

	if MeditatingPlayers[player.UserId] then
		setMeditationState(player, false)
	end

	local step = if type(comboStep) == "number" then math.clamp(math.floor(comboStep), 1, 4) else 1
	local derived = StatConfig.CalculateDerivedStats(profile)
	local comboMult = if step == 4 then 1.55 else 1.0 + (step - 1) * 0.12
	local damage = math.floor(derived.PhysicalDamage * comboMult)
	local knockback = if step == 4 then 38 else 12

	local hitOrigin = hrp.Position + hrp.CFrame.LookVector * 4.2
	dealAreaDamage(player, hitOrigin, 5.5, damage, hrp.CFrame.LookVector, knockback, false, nil)
	CombatVFXEvent:FireAllClients(player, "Melee", step)
end)

UseSkillEvent.OnServerEvent:Connect(function(player: Player, skillId: any)
	local profile = ActiveProfiles[player.UserId]
	local character = player.Character
	if not profile or not character or type(skillId) ~= "string" then
		return
	end

	local hrp = character:FindFirstChild("HumanoidRootPart") :: BasePart?
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not hrp or not humanoid or humanoid.Health <= 0 then
		return
	end

	local chosenSkill = StatConfig.GetSkillById(skillId)
	if not chosenSkill then
		return
	end

	local canUse = StatConfig.CanUseSkill(profile, chosenSkill)
	if not canUse then
		return
	end

	local isEquipped = false
	for i = 1, 3 do
		if profile.EquippedSkills[i] == skillId then
			isEquipped = true
			break
		end
	end
	if not isEquipped then
		return
	end

	local derived = StatConfig.CalculateDerivedStats(profile)
	local userCooldowns = SkillCooldowns[player.UserId] or {}
	SkillCooldowns[player.UserId] = userCooldowns

	local now = os.clock()
	local readyAt = userCooldowns[skillId] or 0
	if now < readyAt then
		return
	end

	local curQi = (character:GetAttribute("CurrentQi") :: number?) or 0
	if curQi < chosenSkill.QiCost then
		SystemNoticeEvent:FireClient(player, "[SYSTEM] Insufficient Qi! Press [C] to Meditate.")
		return
	end

	if MeditatingPlayers[player.UserId] then
		setMeditationState(player, false)
	end

	character:SetAttribute("CurrentQi", curQi - chosenSkill.QiCost)
	local effectiveCooldown = chosenSkill.Cooldown * (1 - derived.CooldownReduction)
	userCooldowns[skillId] = now + effectiveCooldown

	local skillDamage = math.floor((derived.PhysicalDamage + derived.EffectiveQi * 1.4) * chosenSkill.DamageMultiplier)
	local cat = chosenSkill.Category

	if cat == "Movement" then
		local dashDist = math.min(38, 18 + (profile.Stats.Agility - 5) * 0.45 + chosenSkill.UnlockLevel * 0.15)
		local rayParams = RaycastParams.new()
		rayParams.FilterDescendantsInstances = { character }
		rayParams.FilterType = Enum.RaycastFilterType.Exclude

		local rayResult = workspace:Raycast(hrp.Position, hrp.CFrame.LookVector * dashDist, rayParams)
		local destination = if rayResult
			then rayResult.Position - hrp.CFrame.LookVector * 2.5
			else hrp.Position + hrp.CFrame.LookVector * dashDist

		CombatVFXEvent:FireAllClients(player, skillId, effectiveCooldown, hrp.Position, destination)
		hrp.CFrame = CFrame.lookAt(destination, destination + hrp.CFrame.LookVector)
	elseif cat == "Wave" or cat == "Blade" then
		CombatVFXEvent:FireAllClients(player, skillId, effectiveCooldown, hrp.Position, hrp.CFrame.LookVector)
		local startPos = hrp.Position
		local dir = hrp.CFrame.LookVector
		task.spawn(function()
			for step = 1, 5 do
				local wavePos = startPos + dir * (step * 6.5)
				dealAreaDamage(player, wavePos, 6.2, skillDamage, dir, 35, true, chosenSkill.PrimaryColor)
				task.wait(0.08)
			end
		end)
	elseif cat == "Divine" or cat == "Flame" then
		local palmPos = hrp.Position + hrp.CFrame.LookVector * 5.5
		dealAreaDamage(player, palmPos, 9.0, skillDamage, hrp.CFrame.LookVector, 58, true, chosenSkill.PrimaryColor)
		CombatVFXEvent:FireAllClients(player, skillId, effectiveCooldown)
	else
		local palmPos = hrp.Position + hrp.CFrame.LookVector * 5.0
		dealAreaDamage(player, palmPos, 7.5, skillDamage, hrp.CFrame.LookVector, 50, true, chosenSkill.PrimaryColor)
		CombatVFXEvent:FireAllClients(player, skillId, effectiveCooldown)
	end
end)

DebugGainXPEvent.OnServerEvent:Connect(function(player: Player)
	if RunService:IsStudio() then
		grantXP(player, 150, false)
	end
end)

Players.PlayerAdded:Connect(loadPlayerData)
Players.PlayerRemoving:Connect(function(player: Player)
	savePlayerData(player)
	ActiveProfiles[player.UserId] = nil
	SprintingPlayers[player.UserId] = nil
	MeditatingPlayers[player.UserId] = nil
	MeleeCooldowns[player.UserId] = nil
	SkillCooldowns[player.UserId] = nil
	WorldTravelCooldowns[player.UserId] = nil
end)

for _, player in ipairs(Players:GetPlayers()) do
	task.spawn(loadPlayerData, player)
end

game:BindToClose(function()
	for _, player in ipairs(Players:GetPlayers()) do
		savePlayerData(player)
	end
end)