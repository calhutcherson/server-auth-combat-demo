--!strict
-- Hunter (Killer) config. Units: studs, seconds. Scales: 1 = no change.

local HunterKit: any = {
	Role = "Killer",
	Movement = {
		WalkSpeed = 7,
		SprintSpeed = 28,
		CrouchSpeed = 5,
		DownedSpeed = 0,
		JumpPower = 0,
		JumpCooldown = 2,
		TractionScale = 1,
		InertiaScale = 0,
		MaxStamina = 110,
	},

	Environment = {
		CanUseVents = true,
		CanDrown = false,
		CanClimbSpots = true,
		ForceZoneScale = 1,
	},

	Kit = {
		SlotCount = 4,
		GlobalAbilityLock = 0,
		ExclusiveAbilities = true,
	},
	Slots = { "FoundYou", "BloomingVine", "CrushingSlam", "NoEscape" },
	TerrorRadius = 80,

	BasicAttack = {
		Damage = 25,
		Cooldown = 2.7,
		StartupTime = 0.4,
		HitboxSize = Vector3.new(6, 6, 5.5),
		HitboxForwardOffset = 3,
	},

	States = {
		HunterFreeze = { Priority = 35, Speed = 0, CanJump = false, CanLandingRoll = false },
		HunterCarry = { Priority = 30, Speed = 14, CanJump = false, CanLandingRoll = false },
	},

	Passives = {
		TollOfTheBells = {
			HighlightDuration = 4.5,
		},
	},

	Abilities = {
		FoundYou = {
			Windup = 0.7,
			LungeDistance = 8,
			LungeDuration = 0.18,
			HitRadius = 4.5,
			GrabDamage = 15,
			HoldDuration = 3.5,
			CarryOffset = Vector3.new(0, 0.5, -3),
			ThrowDamage = 10,
			ThrowSpeed = 65,
			ThrowUpSpeed = 8,
			ThrowMaxTime = 0.75,
			ThrowRadius = 4.5,
			RagdollDuration = 1,
			SlamDamage = 20,
			SilenceDuration = 5,
			WallCheckRange = 5,
			SlamEndlag = 0.8,
			Cooldowns = {
				thrown = 28,
				slammed = 28,
				missed = 28,
				interrupted = 14,
			},
		},
		BloomingVine = {
			Windup = 0.45,
			Range = 15,
			Width = 4,
			Damage = 15,
			SpeedScale = 0.45, -- 55% slower while using this ability
			ShackledDuration = 3,
			ShackledSpeedScale = 0.8, -- Shackled 1 slow
			PullSpeed = 48,
			PullUpSpeed = 10,
			PullDuration = 0.3,
			Color = Color3.fromRGB(95, 145, 75),
			Cooldowns = {
				hit = 21,
				missed = 21,
				interrupted = 10,
			},
		},
		CrushingSlam = {
			Windup = 0.55,
			Radius = 10,
			Damage = 20,
			ShackledDuration = 2,
			HighlightDuration = 2.5,
			Endlag = 0.45,
			Color = Color3.fromRGB(120, 90, 60),
			Cooldowns = {
				hit = 25,
				missed = 25,
				interrupted = 12,
			},
		},
		NoEscape = {
			Windup = 0.55,
			Length = 10,
			Width = 4,
			Duration = 5,
			RootDuration = 2,
			HighlightDuration = 2,
			Endlag = 0.3,
			Color = Color3.fromRGB(70, 115, 55),
			Cooldowns = {
				placed = 28,
				interrupted = 14,
			},
		},
	},
}

return HunterKit
