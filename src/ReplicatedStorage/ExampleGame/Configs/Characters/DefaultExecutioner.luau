--!strict
-- Basic Killer template with M1 attack only.

local Configs = script.Parent.Parent
local SurvivorConfig = require(Configs.SurvivorConfig)

return {
	Role = "Killer",
	Movement = {
		WalkSpeed = SurvivorConfig.Movement.WalkSpeed,
		SprintSpeed = 52.5, -- slightly faster than Survivors
		CrouchSpeed = SurvivorConfig.Movement.CrouchSpeed,
		DownedSpeed = 0, -- Killers cannot be Downed
		JumpPower = 0,
		JumpCooldown = SurvivorConfig.Movement.JumpCooldown,
		TractionScale = 1,
		InertiaScale = 1,
	},

	Environment = {
		CanUseVents = true,
		CanDrown = false,
		CanClimbSpots = true,
		ForceZoneScale = 1,
	},

	Kit = { -- global ability lock only affects Survivors chaining abilities
		SlotCount = 4,
		GlobalAbilityLock = 0,
		ExclusiveAbilities = false,
	},
	Slots = {},
	Abilities = {},

	BasicAttack = {
		Cooldown = 1.89,
		Damage = 28,
		HitboxSize = Vector3.new(6, 6, 6),
		HitboxForwardOffset = 3, -- distance from root to hitbox center
	},
}
