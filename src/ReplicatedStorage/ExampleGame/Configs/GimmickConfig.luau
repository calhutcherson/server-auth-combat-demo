--!strict
-- Configuration for map gimmicks. Units: studs, seconds. Parts or Models become gimmicks via CollectionService Tag.
--
-- Attributes on the tagged instance override matching keys in that gimmick's Part table
-- for that instance only (e.g., LaunchSpeed = 160 on a specific Spring).

local GimmickConfig = {
	Detection = {
		MaxSweep = 20, -- per-frame displacement above this is treated as a teleport (skips sweep collision)
		SweepStep = 2, -- step size smaller than character width to prevent tunneling
		FloorProbe = 0.5, -- probe distance below feet to detect ground
		EdgeMargin = 0.1, -- inset margin so side-brushing doesn't count as standing on a surface
	},

	Spring = {
		Tag = "Spring",
		Part = { LaunchSpeed = 120 }, -- rises ~49 studs
		Cooldown = { Survivor = 4, Killer = 0 }, -- per player, shared across all Springs
	},
	Pickup = {
		Tag = "Pickup",
		Part = {
			Score = 10,
			RespawnTime = 20, -- also resets on RoundEnd
		},
		Roles = { Survivor = true },
	},
	BoostGate = {
		Tag = "BoostGate",
		Part = { Score = 25, SpeedAdd = 1.75, Duration = 3 },
		RepeatTime = 4, -- per-player cooldown before reusing the same gate
		Roles = { Survivor = true }, -- Killer excluded
	},
	FireHazard = {
		Tag = "FireHazard",
		Part = {
			DamagePerTick = 5,
			TickInterval = 0.5,
		},
		MaxDamage = 25, -- max cumulative damage per burn session across all fire sources
		BurnResetTime = 5, -- seconds out of fire before cumulative burn damage resets to 0
		Roles = { Survivor = true }, -- Killers do not take burn damage even if they have HP
	},
	WaterZone = {
		Tag = "WaterZone",
		Part = {
			SpeedScale = 0.7,
			GravityScale = 0.6,
		},
		DrownTime = 20, -- seconds with head submerged before drowning
		WarningTime = 15, -- elapsed submerged seconds before drowning warning triggers
	},
	IceFloor = {
		Tag = "IceFloor",
		Part = { TractionScale = 0.1 },
	},
	ForceZone = {
		Tag = "ForceZone",
		Part = { Push = Vector3.new(0, 0, 0) }, -- world direction. X and Z: studs/second; Y: studs/second^2
	},
	Vent = {
		Tag = "Vent", -- passage usable only by crouched characters with CanUseVents
	},
	ClimbSpot = {
		Tag = "ClimbSpot",
		Range = 6, -- max distance from HumanoidRootPart to wall
		RevealStyle = "Danger",
	},

	ItemBox = {
		Tag = "ItemBox",
		TypeAttribute = "ItemType", -- key in Types
		BrokenBy = { -- stays broken until RoundEnd
			Survivor = { Jump = true, Attack = false },
			Killer = { Jump = false, Attack = true },
		},
		LandingTime = 0.2, -- time window after being airborne to count contact as a landing
		EffectRoles = { Survivor = true }, -- other roles break the box without receiving the effect
		Types = {
			ExtraLife = {
				RevealDuration = 5, -- highlight duration visible to all other players
				RevealStyle = "Default",
			},
			SpeedItem = {
				SpeedScale = 1.2,
				Duration = 8,
			},
			BigPickup = {
				Score = 50,
			},
			Shield = {}, -- absorbs one hit, no duration limit
			Invincibility = {
				Duration = 8,
			},
			Trap = {
				Damage = 10,
				DamageTag = "AoE", -- explosion tag so kits can distinguish it from melee swings
				SlowScale = 0.75,
				SlowDuration = 2,
			},
		},
	},

	Attributes = { -- character attributes (server-replicated, read-only on clients)
		AirLeft = "AirLeft", -- set only while drowning
		Shield = "Shielded",
		Invincibility = "Invincible",
	},

	StatusTrigger = {
		Tag = "StatusTrigger",
		Part = {
			Status = "Slowness", -- "Slowness" or "Poisoned"
			Duration = 2,
			SpeedScale = 0.8,
			DamagePerTick = 4,
			TickInterval = 1,
		},
	},
	Generator = {
		Tag = "Generator",
		MinigameGoal = 5,
		MinigameMaxMisses = 2,
		MinigameDuration = 12,
		TimeRemoved = 15, -- seconds shaved off active round timer on completion
		CompletedColor = Color3.fromRGB(70, 200, 100),
	},
	EvilTree = {
		Tag = "EvilTree",
		HoldDuration = 1.5,
		MaxDistance = 12,
		TimeRemoved = 20,
		CompletedTransparency = 0.65,
	},
}

return GimmickConfig
