--!strict
-- Basic Survivor template with no abilities.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Configs = script.Parent.Parent
local KitConfig = require(ReplicatedStorage.Core.Configs.KitConfig)
local SurvivorConfig = require(Configs.SurvivorConfig)

return {
	Role = "Survivor",
	Lives = SurvivorConfig.Lives,
	HealthByLife = SurvivorConfig.HealthByLife,
	Movement = SurvivorConfig.Movement,

	Environment = { -- map gimmicks read these flags instead of character name or team
		CanUseVents = true,
		CanDrown = true,
		CanClimbSpots = false,
		ForceZoneScale = 1,
	},

	Kit = {
		SlotCount = KitConfig.SlotCount,
		GlobalAbilityLock = KitConfig.GlobalAbilityLock,
		ExclusiveAbilities = KitConfig.ExclusiveAbilities,
	},
	Slots = {}, -- ability IDs in slot order
	Abilities = {},
}
