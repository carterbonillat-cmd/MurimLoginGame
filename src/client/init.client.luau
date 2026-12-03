--!strict
local StatConfig = {}

export type StatName = "Strength" | "Agility" | "Stamina" | "Intelligence" | "Qi"
export type AllocatableStatName = "Strength" | "Agility" | "Stamina" | "Intelligence"
export type WorldName = "Modern" | "Murim"
export type SectId = "None" | "MountHua" | "BlazingFist" | "WudangTaiji" | "HeavenlyDemon"
export type SkillCategory = "Palm" | "Movement" | "Wave" | "Blade" | "Flame" | "Divine"

export type PlayerStats = {
	Strength: number,
	Agility: number,
	Stamina: number,
	Intelligence: number,
	Qi: number,
}

export type PlayerProfile = {
	Level: number,
	XP: number,
	StatPoints: number,
	RealmIndex: number,
	World: WorldName,
	Sect: SectId,
	SectRank: number,
	SectXP: number,
	EquippedSkills: { string },
	Stats: PlayerStats,
}

export type DerivedStats = {
	MaxHP: number,
	MaxQi: number,
	QiRegenPerSec: number,
	PhysicalDamage: number,
	WalkSpeed: number,
	SprintSpeed: number,
	JumpPower: number,
	CooldownReduction: number,
	EffectiveQi: number,
	RealmName: string,
}

export type RealmInfo = {
	Name: string,
	MinLevel: number,
	QiBonus: number,
	Color: Color3,
}

export type WorldInfo = {
	DisplayName: string,
	PlateauCenter: Vector3,
	SpawnOffset: Vector3,
	CapsuleOffset: Vector3,
	ShrineOffset: Vector3,
	MeditationBonus: number,
}

export type SectInfo = {
	Id: SectId,
	Name: string,
	MasterName: string,
	Description: string,
	MinPlayerLevel: number,
	BaseXPBonus: number,
	PrimaryColor: Color3,
	AccentColor: Color3,
	HallOffset: Vector3,
}

export type MartialSkill = {
	Id: string,
	Name: string,
	ChineseSymbol: string,
	Category: SkillCategory,
	RequiredSect: SectId?,
	RequiredSectRank: number,
	UnlockLevel: number,
	QiCost: number,
	Cooldown: number,
	DamageMultiplier: number,
	Description: string,
	PrimaryColor: Color3,
	SecondaryColor: Color3,
}

StatConfig.PointsPerLevel = 5
StatConfig.BaseXP = 100
StatConfig.XPExponent = 1.45

StatConfig.AllocatableStats = {
	"Strength",
	"Agility",
	"Stamina",
	"Intelligence",
} :: { AllocatableStatName }

StatConfig.AllStatsDisplayOrder = {
	"Strength",
	"Agility",
	"Stamina",
	"Intelligence",
	"Qi",
} :: { StatName }

StatConfig.StatDescriptions = {
	Strength = "Increases melee & martial arts physical strike damage.",
	Agility = "Increases movement speed, sprint speed, jump height, and dash range.",
	Stamina = "Increases Maximum HP and physical durability.",
	Intelligence = "Increases Maximum Qi pool and reduces martial arts cooldowns.",
	Qi = "Cultivated automatically via Level, Realm Breakthroughs, and Meditation.",
} :: { [string]: string }

StatConfig.Realms = {
	{ Name = "Mortal Awakening", MinLevel = 1, QiBonus = 0, Color = Color3.fromRGB(222, 185, 115) },
	{ Name = "Qi Condensation", MinLevel = 5, QiBonus = 10, Color = Color3.fromRGB(95, 185, 255) },
	{ Name = "Foundation Establishment", MinLevel = 12, QiBonus = 25, Color = Color3.fromRGB(85, 205, 145) },
	{ Name = "Core Formation", MinLevel = 22, QiBonus = 45, Color = Color3.fromRGB(245, 155, 65) },
	{ Name = "Nascent Soul", MinLevel = 35, QiBonus = 75, Color = Color3.fromRGB(195, 95, 255) },
	{ Name = "Transcendent Sovereign", MinLevel = 50, QiBonus = 120, Color = Color3.fromRGB(255, 85, 95) },
} :: { RealmInfo }

StatConfig.Worlds = {
	Modern = {
		DisplayName = "Modern Hunter District",
		PlateauCenter = Vector3.new(0, 0, 0),
		SpawnOffset = Vector3.new(0, 3, 65),
		CapsuleOffset = Vector3.new(68, 0, 12),
		ShrineOffset = Vector3.zero,
		MeditationBonus = 1.0,
	},
	Murim = {
		DisplayName = "Grand Murim Jianghu Valley",
		PlateauCenter = Vector3.new(6000, 0, 0),
		SpawnOffset = Vector3.new(0, 3, 28),
		CapsuleOffset = Vector3.zero,
		ShrineOffset = Vector3.new(0, 0, 0),
		MeditationBonus = 1.75,
	},
} :: { [WorldName]: WorldInfo }

StatConfig.SectRankNames = {
	"Outer Disciple",
	"Inner Disciple",
	"Core Disciple",
	"Sect Elder",
}

StatConfig.Sects = {
	{
		Id = "MountHua",
		Name = "Mount Hua Plum Sect",
		MasterName = "Sword Sage Cheong Myung",
		Description = "Righteous swordsmanship blooming like 24 crimson plum blossoms.",
		MinPlayerLevel = 3,
		BaseXPBonus = 1.15,
		PrimaryColor = Color3.fromRGB(235, 130, 165),
		AccentColor = Color3.fromRGB(255, 195, 215),
		HallOffset = Vector3.new(-155, 0, -155),
	},
	{
		Id = "BlazingFist",
		Name = "Southern Blazing Fist Sect",
		MasterName = "Flame Sovereign Jin Tae-Kyung",
		Description = "Overwhelming Yang palm strikes forged in volcanic inner fire.",
		MinPlayerLevel = 3,
		BaseXPBonus = 1.15,
		PrimaryColor = Color3.fromRGB(235, 85, 35),
		AccentColor = Color3.fromRGB(255, 185, 75),
		HallOffset = Vector3.new(155, 0, -155),
	},
	{
		Id = "WudangTaiji",
		Name = "Wudang Taiji Daoist Sect",
		MasterName = "Grandmaster Zhang Sanfeng",
		Description = "Harmonious Yin-Yang Qi circulation that turns enemy force back.",
		MinPlayerLevel = 5,
		BaseXPBonus = 1.20,
		PrimaryColor = Color3.fromRGB(95, 195, 235),
		AccentColor = Color3.fromRGB(240, 245, 255),
		HallOffset = Vector3.new(-155, 0, 155),
	},
	{
		Id = "HeavenlyDemon",
		Name = "Heavenly Demon Divine Cult",
		MasterName = "Heavenly Demon Chun Ma",
		Description = "Supreme abyssal martial arts that devour heaven and earth.",
		MinPlayerLevel = 8,
		BaseXPBonus = 1.25,
		PrimaryColor = Color3.fromRGB(165, 55, 235),
		AccentColor = Color3.fromRGB(235, 95, 125),
		HallOffset = Vector3.new(155, 0, 155),
	},
} :: { SectInfo }

StatConfig.MartialSkills = {
	{
		Id = "BlazingPalm",
		Name = "Blazing Jin Palm",
		ChineseSymbol = "掌",
		Category = "Palm",
		RequiredSect = nil,
		RequiredSectRank = 0,
		UnlockLevel = 1,
		QiCost = 15,
		Cooldown = 3.0,
		DamageMultiplier = 1.65,
		Description = "Concentrates inner Yang Qi into a heavy shockwave palm strike.",
		PrimaryColor = Color3.fromRGB(255, 165, 55),
		SecondaryColor = Color3.fromRGB(255, 235, 165),
	},
	{
		Id = "ShadowStep",
		Name = "Qinggong Step",
		ChineseSymbol = "步",
		Category = "Movement",
		RequiredSect = nil,
		RequiredSectRank = 0,
		UnlockLevel = 1,
		QiCost = 20,
		Cooldown = 4.0,
		DamageMultiplier = 0,
		Description = "Light-body footwork that dashes forward in an instant.",
		PrimaryColor = Color3.fromRGB(85, 205, 255),
		SecondaryColor = Color3.fromRGB(205, 245, 255),
	},
	{
		Id = "QiWave",
		Name = "Crescent Qi Slash",
		ChineseSymbol = "波",
		Category = "Wave",
		RequiredSect = nil,
		RequiredSectRank = 0,
		UnlockLevel = 2,
		QiCost = 35,
		Cooldown = 5.5,
		DamageMultiplier = 2.15,
		Description = "Launches a piercing crescent wave of condensed Qi forward.",
		PrimaryColor = Color3.fromRGB(222, 185, 115),
		SecondaryColor = Color3.fromRGB(255, 245, 210),
	},
	{
		Id = "GaleStep",
		Name = "Nine Heavens Gale Step",
		ChineseSymbol = "風",
		Category = "Movement",
		RequiredSect = nil,
		RequiredSectRank = 0,
		UnlockLevel = 6,
		QiCost = 28,
		Cooldown = 3.2,
		DamageMultiplier = 0,
		Description = "Advanced Qinggong step leaving azure wind afterimages.",
		PrimaryColor = Color3.fromRGB(95, 235, 185),
		SecondaryColor = Color3.fromRGB(210, 255, 240),
	},
	{
		Id = "PlumBlossom",
		Name = "24 Plum Blossom Wave",
		ChineseSymbol = "梅",
		Category = "Blade",
		RequiredSect = "MountHua",
		RequiredSectRank = 1,
		UnlockLevel = 4,
		QiCost = 40,
		Cooldown = 5.0,
		DamageMultiplier = 2.55,
		Description = "[Mount Hua] Unleashes a sweeping crimson-pink sword wave of petals.",
		PrimaryColor = Color3.fromRGB(255, 130, 175),
		SecondaryColor = Color3.fromRGB(255, 210, 230),
	},
	{
		Id = "ScorchingDragon",
		Name = "Scorching Yang Dragon",
		ChineseSymbol = "炎",
		Category = "Flame",
		RequiredSect = "BlazingFist",
		RequiredSectRank = 1,
		UnlockLevel = 4,
		QiCost = 45,
		Cooldown = 5.5,
		DamageMultiplier = 2.75,
		Description = "[Blazing Fist] Erupts a massive fiery Yang blast that launches foes.",
		PrimaryColor = Color3.fromRGB(255, 95, 35),
		SecondaryColor = Color3.fromRGB(255, 205, 85),
	},
	{
		Id = "TaijiArray",
		Name = "Taiji Yin-Yang Array",
		ChineseSymbol = "太",
		Category = "Wave",
		RequiredSect = "WudangTaiji",
		RequiredSectRank = 1,
		UnlockLevel = 6,
		QiCost = 45,
		Cooldown = 5.2,
		DamageMultiplier = 2.65,
		Description = "[Wudang] Projects a spinning Yin-Yang Qi disk that shreds enemies.",
		PrimaryColor = Color3.fromRGB(85, 195, 245),
		SecondaryColor = Color3.fromRGB(245, 250, 255),
	},
	{
		Id = "HeavenlyAnnihilation",
		Name = "Heavenly Demon Annihilation",
		ChineseSymbol = "魔",
		Category = "Divine",
		RequiredSect = "HeavenlyDemon",
		RequiredSectRank = 1,
		UnlockLevel = 9,
		QiCost = 60,
		Cooldown = 6.5,
		DamageMultiplier = 3.25,
		Description = "[Heavenly Demon] Crushes the area in a devastating abyssal Qi implosion.",
		PrimaryColor = Color3.fromRGB(185, 65, 255),
		SecondaryColor = Color3.fromRGB(245, 75, 115),
	},
} :: { MartialSkill }

function StatConfig.GetDefaultProfile(): PlayerProfile
	return {
		Level = 1,
		XP = 0,
		StatPoints = 5,
		RealmIndex = 1,
		World = "Modern",
		Sect = "None",
		SectRank = 1,
		SectXP = 0,
		EquippedSkills = { "BlazingPalm", "ShadowStep", "QiWave" },
		Stats = {
			Strength = 5,
			Agility = 5,
			Stamina = 5,
			Intelligence = 5,
			Qi = 5,
		},
	}
end

function StatConfig.IsAllocatableStat(statName: string): boolean
	for _, valid in ipairs(StatConfig.AllocatableStats) do
		if valid == statName then
			return true
		end
	end
	return false
end

function StatConfig.GetRequiredXP(level: number): number
	return math.floor(StatConfig.BaseXP * (math.max(1, level) ^ StatConfig.XPExponent))
end

function StatConfig.GetRequiredSectXP(sectRank: number): number
	return 250 * (math.max(1, sectRank) ^ 2)
end

function StatConfig.GetRealmForLevel(level: number): (number, RealmInfo)
	local chosenIndex = 1
	for idx, realm in ipairs(StatConfig.Realms) do
		if level >= realm.MinLevel then
			chosenIndex = idx
		else
			break
		end
	end
	return chosenIndex, StatConfig.Realms[chosenIndex]
end

function StatConfig.GetSectById(sectId: string): SectInfo?
	for _, sect in ipairs(StatConfig.Sects) do
		if sect.Id == sectId then
			return sect
		end
	end
	return nil
end

function StatConfig.GetSectXPMultiplier(profile: PlayerProfile): number
	local sect = StatConfig.GetSectById(profile.Sect)
	if not sect then
		return 1.0
	end
	local rankBonus = (math.max(1, profile.SectRank) - 1) * 0.05
	return sect.BaseXPBonus + rankBonus
end

function StatConfig.GetSkillById(skillId: string): MartialSkill?
	for _, skill in ipairs(StatConfig.MartialSkills) do
		if skill.Id == skillId then
			return skill
		end
	end
	return nil
end

function StatConfig.CanUseSkill(profile: PlayerProfile, skill: MartialSkill): (boolean, string)
	if profile.Level < skill.UnlockLevel then
		return false, string.format("Requires Lv.%d", skill.UnlockLevel)
	end
	if skill.RequiredSect and profile.Sect ~= skill.RequiredSect then
		local sect = StatConfig.GetSectById(skill.RequiredSect)
		return false, string.format("Requires %s", if sect then sect.Name else skill.RequiredSect)
	end
	if skill.RequiredSectRank > 0 and profile.SectRank < skill.RequiredSectRank then
		return false, string.format("Requires Sect Rank %d", skill.RequiredSectRank)
	end
	return true, "Unlocked"
end

function StatConfig.CalculateTotalQiStat(profile: PlayerProfile): number
	local _, realmInfo = StatConfig.GetRealmForLevel(profile.Level)
	local baseQi = 5 + (profile.Level - 1) * 2
	return baseQi + realmInfo.QiBonus
end

function StatConfig.CalculateDerivedStats(profile: PlayerProfile): DerivedStats
	local _, realmInfo = StatConfig.GetRealmForLevel(profile.Level)
	local stats = profile.Stats
	local totalQiStat = StatConfig.CalculateTotalQiStat(profile)
	local effectiveQi = totalQiStat + (stats.Intelligence - 5) * 0.5

	local maxHP = 100 + (stats.Stamina - 5) * 25 + (profile.Level - 1) * 15
	local maxQi = 50 + effectiveQi * 12 + (stats.Intelligence - 5) * 10
	local qiRegenPerSec = 2.0 + effectiveQi * 0.35 + (stats.Intelligence - 5) * 0.25
	local physicalDamage = 10 + (stats.Strength - 5) * 4.5 + effectiveQi * 1.2
	local walkSpeed = math.min(36, 16 + (stats.Agility - 5) * 0.45)
	local sprintSpeed = math.min(54, walkSpeed * 1.55)
	local jumpPower = math.min(95, 50 + (stats.Agility - 5) * 0.7)
	local cooldownReduction = math.min(0.45, (stats.Intelligence - 5) * 0.01 + effectiveQi * 0.002)

	return {
		MaxHP = math.floor(maxHP),
		MaxQi = math.floor(maxQi),
		QiRegenPerSec = qiRegenPerSec,
		PhysicalDamage = math.floor(physicalDamage),
		WalkSpeed = walkSpeed,
		SprintSpeed = sprintSpeed,
		JumpPower = jumpPower,
		CooldownReduction = cooldownReduction,
		EffectiveQi = effectiveQi,
		RealmName = realmInfo.Name,
	}
end

return StatConfig