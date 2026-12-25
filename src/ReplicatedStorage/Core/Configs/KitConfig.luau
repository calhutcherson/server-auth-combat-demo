--!strict
-- Ability rules shared by every Survivor kit; Killers set their own. Cooldowns are in each character's config.
-- Other shared kit settings are in KitToolConfig. Units: seconds.

local KitConfig = {
	SlotCount = 3,
	GlobalAbilityLock = 5.5, -- global cooldown after an ability before starting another
	LockRestartsOnEnd = true, -- counts GlobalAbilityLock from when the ability ends rather than starts
	ExclusiveAbilities = true, -- blocks starting other abilities while one is active

	Attributes = { -- on the Player, read-only for clients. Times are workspace:GetServerTimeNow()
		Slot = "Slot", -- Slot1, Slot2, etc.: assigned ability name
		Active = "ActiveAbility",
		CooldownEndsAt = "CooldownEndsAt_", -- followed by the ability or passive
		LockEndsAt = "AbilityLockEndsAt",
		SilenceEndsAt = "SilenceEndsAt",
		LockedBy = "LockedBy_", -- suffixed with ability name: lock reason (unset when unlocked)
	},

	InterruptedOutcome = "interrupted", -- every ability must list a cooldown for it
}

return KitConfig
