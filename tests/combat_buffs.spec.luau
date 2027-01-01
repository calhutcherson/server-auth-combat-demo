--!strict
local Harness = require("./harness")

local COMBAT_CONFIG_PATH = "src/ReplicatedStorage/Core/Configs/CombatConfig.luau"
local LIFECYCLE_PATH = "src/ReplicatedStorage/Core/Shared/Lifecycle.luau"
local COMBAT_BUFFS_PATH = "src/ServerScriptService/Core/CombatBuffs.luau"

local function loadCombatBuffs()
	local CombatConfig = Harness.loadModule(COMBAT_CONFIG_PATH)
	local Lifecycle = Harness.loadModule(LIFECYCLE_PATH, {
		task = {
			spawn = function(fn: () -> ())
				pcall(fn)
			end,
		},
	})
	local replicatedStorage = {
		Core = {
			Configs = { CombatConfig = CombatConfig },
			Shared = { Lifecycle = Lifecycle },
		},
	}
	local CombatBuffs = Harness.loadModule(COMBAT_BUFFS_PATH, {
		require = function(target: any)
			return target
		end,
		game = {
			GetService = function(_, name: string)
				return if name == "ReplicatedStorage" then replicatedStorage else nil
			end,
		},
	})
	return CombatBuffs, CombatConfig, Lifecycle
end

local function makeCharacter()
	local attrs: { [string]: any } = {}
	return {
		attrs = attrs,
		SetAttribute = function(_, name: string, value: any)
			attrs[name] = value
		end,
	}
end

local cases, test = Harness.suite("CombatBuffs")

test("Get defaults to 1 and rejects unknown multipliers", function()
	local CombatBuffs = loadCombatBuffs()
	local character = makeCharacter()

	Harness.eq(CombatBuffs.Get(character, "Healing"), 1)
	Harness.eq(CombatBuffs.Get(character, "DamageTaken"), 1)
	Harness.eq(CombatBuffs.Get(character, "DamageVulnerability"), 1)
	Harness.fails(function()
		CombatBuffs.Get(character, "Bogus")
	end, 'Unknown multiplier "Bogus"')
end)

test("Set picks max for normal keys, min for LowestCounts, clones input, and clears attr at 1", function()
	local CombatBuffs, Config = loadCombatBuffs()
	local character = makeCharacter()
	local sourceA = { Healing = 1.5, DamageTaken = 0.8, DamageVulnerability = 1.25 }

	CombatBuffs.Set(character, "A", sourceA)
	sourceA.Healing = 99
	Harness.eq(CombatBuffs.Get(character, "Healing"), 1.5)
	Harness.eq(character.attrs[Config.Multipliers.Healing], 1.5)
	Harness.eq(character.attrs[Config.Multipliers.DamageTaken], 0.8)
	Harness.eq(character.attrs[Config.Multipliers.DamageVulnerability], 1.25)

	CombatBuffs.Set(character, "B", { Healing = 2.0, DamageTaken = 0.5, DamageVulnerability = 1.5 })
	Harness.eq(CombatBuffs.Get(character, "Healing"), 2.0)
	Harness.eq(CombatBuffs.Get(character, "DamageTaken"), 0.5)
	Harness.eq(CombatBuffs.Get(character, "DamageVulnerability"), 1.5)

	CombatBuffs.Remove(character, "B")
	Harness.eq(CombatBuffs.Get(character, "Healing"), 1.5)
	Harness.eq(CombatBuffs.Get(character, "DamageTaken"), 0.8)
	Harness.eq(CombatBuffs.Get(character, "DamageVulnerability"), 1.25)

	CombatBuffs.Remove(character, "A")
	Harness.eq(CombatBuffs.Get(character, "Healing"), 1)
	Harness.eq(character.attrs[Config.Multipliers.Healing], nil)
	Harness.eq(character.attrs[Config.Multipliers.DamageTaken], nil)
	Harness.eq(character.attrs[Config.Multipliers.DamageVulnerability], nil)
end)

test("Set enforces multiplier bounds and rejects invalid values; Reset clears all characters", function()
	local CombatBuffs, Config, Lifecycle = loadCombatBuffs()
	local character = makeCharacter()

	Harness.fails(function()
		CombatBuffs.Set(character, "Bad", { Healing = -1 })
	end, 'Bad multiplier from "Bad"')
	Harness.fails(function()
		CombatBuffs.Set(character, "Inf", { Healing = math.huge })
	end, 'Bad multiplier from "Inf"')
	Harness.fails(function()
		CombatBuffs.Set(character, "HighResist", { DamageTaken = 1.2 })
	end, 'Multiplier "DamageTaken" from "HighResist" must be <= 1')
	Harness.fails(function()
		CombatBuffs.Set(character, "LowVuln", { DamageVulnerability = 0.8 })
	end, 'Multiplier "DamageVulnerability" from "LowVuln" must be >= 1')
	Harness.eq(CombatBuffs.Get(character, "DamageTaken"), 1)
	Harness.eq(CombatBuffs.Get(character, "DamageVulnerability"), 1)
	Harness.eq(character.attrs[Config.Multipliers.DamageTaken], nil)
	Harness.eq(character.attrs[Config.Multipliers.DamageVulnerability], nil)

	CombatBuffs.Set(character, "Exact", { DamageTaken = 1, DamageVulnerability = 1 })
	Harness.eq(character.attrs[Config.Multipliers.DamageTaken], nil)
	Harness.eq(character.attrs[Config.Multipliers.DamageVulnerability], nil)

	CombatBuffs.Set(character, "Buff", { StunDuration = 1.4, DamageVulnerability = 1.3 })
	Harness.eq(character.attrs[Config.Multipliers.StunDuration], 1.4)
	Harness.eq(character.attrs[Config.Multipliers.DamageVulnerability], 1.3)

	Lifecycle.Reset()
	Harness.eq(CombatBuffs.Get(character, "StunDuration"), 1)
	Harness.eq(CombatBuffs.Get(character, "DamageVulnerability"), 1)
	Harness.eq(character.attrs[Config.Multipliers.StunDuration], nil)
	Harness.eq(character.attrs[Config.Multipliers.DamageVulnerability], nil)
end)

return cases
