--!strict
-- Default Survivor settings unless overridden by a character config.

local SurvivorConfig = {
	Class = "Survivalist", -- Sentinel | Support | Survivalist
	Lives = 1,
	MaxLives = 1,
	HealthByLife = { 100 }, -- single life
	ExtraLifeHealth = 60, -- HP for any extra lives beyond HealthByLife

	-- At 0 HP with spare lives remaining, a Survivor enters Downed. Reviving consumes a life and restores them
	-- with the next life's HP. Bleeding out or reaching 0 HP on the last life eliminates them.
	Downed = {
		BleedOutTime = 30, -- seconds; paused while being revived
		ReviveTime = 4, -- seconds to hold the revive key
		ReviveRange = 6, -- studs
		ReviveInvulnerability = 2, -- seconds
	},

	Movement = { -- studs/second
		WalkSpeed = 12,
		SprintSpeed = 26,
		CrouchSpeed = 8,
		DownedSpeed = 4,
		JumpPower = 75,
		JumpCooldown = 2, -- internal jump cooldown in seconds (not shown on HUD)
		TractionScale = 1,
		InertiaScale = 1, -- multiplier on MovementConfig.Momentum
	},
}

return SurvivorConfig
