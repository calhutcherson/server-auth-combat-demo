--!strict
-- Shared combat rules and hook ordering (damage values belong to individual character/ability configs).

local CombatConfig = {
	-- A hit may carry several tags. A rule applies unless any of its tags turns it off.
	DamageTags = {
		Melee = { Interceptable = true, RespectsInvulnerability = true },
		AoE = { Interceptable = true, RespectsInvulnerability = true },
		TrueDamage = { Interceptable = false, RespectsInvulnerability = false }, -- nothing reduces it
	},

	-- Damage hooks run in this order, then oldest first, until one cancels the hit.
	HookOrder = {
		Attacker = 0, -- how hard the attacker hits
		Counter = 1,
		Immunity = 2,
		Shield = 3,
		Redirect = 4, -- redirected to another target
		Reduction = 5,
		Default = 6,
	},

	-- Clients see remote players slightly delayed; hits/touches are validated using Rewind for attacker view.
	Rewind = {
		Max = 0.25, -- max rewind cap in seconds regardless of ping; 0 disables rewind
		ViewDelay = 0.125, -- added on top of player ping
		Kept = 0.7, -- snapshot history duration in seconds; must exceed Max/TouchMax + ReportTime + Jitter

		-- Touch hits are client-checked via Rewind.CouldTouch; uses a slightly larger window to avoid false rejections.
		TouchMax = 0.4,
		Jitter = 0.12, -- +/- view timing tolerance around ViewDelay
		ReportTime = 0.15, -- max age of a client touch report
		Margin = 1, -- extra studs added to touch range
	},

	-- What buffs can multiply; see CombatBuffs. Attributes on the character while not 1, read-only for clients.
	Multipliers = {
		StunDuration = "StunDurationMultiplier", -- scales stun duration applied to a Killer
		Healing = "HealingMultiplier", -- scales healing given or received
		DamageTaken = "DamageTakenMultiplier", -- reduction only (<= 1); lowest active wins
		DamageVulnerability = "DamageVulnerabilityMultiplier", -- amplification only (>= 1); highest active wins
	},
	LowestCounts = { DamageTaken = true }, -- uses the lowest active multiplier instead of the highest
	MultiplierBounds = {
		DamageTaken = { Max = 1 },
		DamageVulnerability = { Min = 1 },
	},
	DrainLeaves = 1, -- minimum HP preserved by ability health costs

	Attributes = { -- on the character, read-only for clients
		Health = "HP", -- separate from Humanoid.Health, which stays full
		MaxHealth = "MaxHP",
		Overheal = "Overheal", -- bonus HP above MaxHP (integers; unset when 0)
		Lives = "Lives",
		LifeState = "LifeState",
		BleedOutLeft = "BleedOutLeft",
		ReviveProgress = "ReviveProgress", -- 0 to 1, on both the reviver and the Downed Survivor
		Stunned = "Stunned",
	},
}

return CombatConfig
