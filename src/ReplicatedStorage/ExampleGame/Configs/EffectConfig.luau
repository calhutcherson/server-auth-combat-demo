--!strict
-- VFX and camera FOV delta slots (blank/omitted skipped). Names match AnimationConfig and SoundConfig.

export type Slot = { Effect: string, FieldOfView: number }

local EffectConfig: { [string]: { [string]: Slot } } = {
	Movement = {
		-- Active while the character remains in that movement state.
		Idle = { Effect = "", FieldOfView = 0 },
		Walk = { Effect = "", FieldOfView = 0 },
		Sprint = { Effect = "", FieldOfView = 0 },
		Crouch = { Effect = "", FieldOfView = 0 },
		CrouchIdle = { Effect = "", FieldOfView = 0 },
		Downed = { Effect = "", FieldOfView = 0 },
		DownedIdle = { Effect = "", FieldOfView = 0 },
		Fall = { Effect = "", FieldOfView = 0 },
		-- Moments
		Jump = { Effect = "", FieldOfView = 0 },
		Land = { Effect = "", FieldOfView = 0 },
		LandingRoll = { Effect = "", FieldOfView = 0 },
	},
	Combat = {
		BasicAttack = { Effect = "", FieldOfView = 0 },
		Damaged = { Effect = "", FieldOfView = 0 },
		Downed = { Effect = "", FieldOfView = 0 },
		Revived = { Effect = "", FieldOfView = 0 },
		Stunned = { Effect = "", FieldOfView = 0 },
	},
	Gimmicks = { -- spawned at the gimmick instance when present
		Spring = { Effect = "", FieldOfView = 0 },
		Pickup = { Effect = "", FieldOfView = 0 },
		BigPickup = { Effect = "", FieldOfView = 0 },
		BoostGate = { Effect = "", FieldOfView = 0 },
		DrownWarning = { Effect = "", FieldOfView = 0 },
		Drowned = { Effect = "", FieldOfView = 0 },
		ItemBoxBroken = { Effect = "", FieldOfView = 0 },
		ExtraLife = { Effect = "", FieldOfView = 0 },
		ShieldBroken = { Effect = "", FieldOfView = 0 },
	},
}

return EffectConfig
