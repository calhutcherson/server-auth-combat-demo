--!strict
-- Default keys. Each group is one InputContext, and reports presses and releases to its remote.

local InputConfig = {
	Movement = {
		Remote = "MovementInput",
		Inputs = {
			Sprint = { Enum.KeyCode.LeftShift, Enum.KeyCode.ButtonL2 },
			Crouch = { Enum.KeyCode.C, Enum.KeyCode.ButtonB }, -- LeftControl is shift lock; see ShiftLockClient
			Jump = { Enum.KeyCode.Space, Enum.KeyCode.ButtonA },
		},
	},
	Ability = { -- the number is the slot
		Remote = "AbilityInput",
		Inputs = {
			Ability1 = { Enum.KeyCode.Q, Enum.KeyCode.ButtonL1 },
			Ability2 = { Enum.KeyCode.R, Enum.KeyCode.ButtonY },
			Ability3 = { Enum.KeyCode.F, Enum.KeyCode.DPadUp },
			Ability4 = { Enum.KeyCode.X, Enum.KeyCode.DPadDown },
		},
	},
	Combat = {
		Remote = "CombatInput",
		Inputs = {
			BasicAttack = { Enum.KeyCode.MouseLeftButton, Enum.KeyCode.ButtonR2 },
			Revive = { Enum.KeyCode.E, Enum.KeyCode.ButtonX },
		},
	},
}

return InputConfig
