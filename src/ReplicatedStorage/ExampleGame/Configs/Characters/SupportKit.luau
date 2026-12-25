--!strict
-- SupportKit (Survivor) config. Units: studs, seconds. Scales: 1 = no change.

local SurvivorConfig = require(script.Parent.Parent.SurvivorConfig)

local SupportKit: any = {
	Role = "Survivor",
	Lives = SurvivorConfig.Lives,
	HealthByLife = SurvivorConfig.HealthByLife,
	Movement = {
		WalkSpeed = 13,
		SprintSpeed = 26,
		CrouchSpeed = SurvivorConfig.Movement.CrouchSpeed,
		DownedSpeed = SurvivorConfig.Movement.DownedSpeed,
		JumpPower = SurvivorConfig.Movement.JumpPower,
		JumpCooldown = SurvivorConfig.Movement.JumpCooldown,
		TractionScale = 1,
		InertiaScale = 1,
		MaxStamina = 100,
	},

	Environment = {
		CanUseVents = true,
		CanDrown = true,
		CanClimbSpots = false,
		ForceZoneScale = 1,
	},

	Kit = {
		SlotCount = 3,
		GlobalAbilityLock = 0,
		ExclusiveAbilities = true,
	},
	Slots = { "SupportStrike", "Rejuvenare", "OasisAestiva" },

	BasicAttack = {
		Damage = 0,
		Cooldown = 1.5,
		HitboxSize = Vector3.new(4, 4, 4),
		HitboxForwardOffset = 2,
	},

	Passives = {
		AuxiliumRange = 20, -- studs to detect an injured Survivor (Torn)
		AuxiliumSpeedScale = 1.1, -- +10% speed boost when near an injured Survivor
		PollInterval = 0.15,
	},

	Abilities = {
		SupportStrike = {
			Windup = 0.2,
			Range = 3.5, -- studs in facing direction
			Width = 3.5, -- swing hitbox width
			PushDistance = 3, -- studs
			PushDuration = 0.15, -- seconds
			DebuffDuration = 1, -- WalkOnly + Slowness I duration
			SlowScale = 0.85, -- Slowness I
			MissEndlagDuration = 0.6,
			MissEndlagSpeedScale = 0.85,
			Cooldowns = {
				hit = 30,
				missed = 30,
				interrupted = 10,
			},
		},
		Rejuvenare = {
			Windup = 0.35, -- aimed cast windup
			CastSlowScale = 0.85,
			Range = 75,
			Speed = 65, -- studs/second
			Radius = 1.2, -- projectile spherecast radius
			DirectHeal = 15,
			PoolHeal = 10,
			PoolRadius = 3,
			PoolDuration = 12,
			RegenPerSecond = 1,
			RegenDuration = 5,
			Color = Color3.fromRGB(115, 240, 175),
			Cooldowns = {
				cast = 50,
				interrupted = 12,
			},
		},
		OasisAestiva = {
			Windup = 0.25,
			Radius = 4, -- Ball zone radius
			HealPerSecond = 1,
			EmptyDespawnTime = 15, -- disappears if no Survivor enters/stays for 15s
			Color = Color3.fromRGB(130, 225, 255),
			Cooldowns = {
				placed = 30,
				interrupted = 10,
			},
		},
	},
}

return SupportKit
