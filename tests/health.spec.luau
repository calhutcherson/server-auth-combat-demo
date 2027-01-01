--!strict
local Harness = require("./harness")

local COMBAT_CONFIG_PATH = "src/ReplicatedStorage/Core/Configs/CombatConfig.luau"
local MOVEMENT_CONFIG_PATH = "src/ReplicatedStorage/Core/Configs/MovementConfig.luau"
local LIFECYCLE_PATH = "src/ReplicatedStorage/Core/Shared/Lifecycle.luau"
local HEALTH_PATH = "src/ServerScriptService/Core/Health.luau"

local function loadHealth()
	local CombatConfig = Harness.loadModule(COMBAT_CONFIG_PATH)
	local MovementConfig = Harness.loadModule(MOVEMENT_CONFIG_PATH, {
		Enum = { KeyCode = { LeftControl = "LeftControl" } },
	})
	local Lifecycle = Harness.loadModule(LIFECYCLE_PATH, {
		task = {
			spawn = function(fn: () -> ())
				pcall(fn)
			end,
		},
	})
	local replicatedStorage = {
		Core = {
			Configs = {
				CombatConfig = CombatConfig,
				MovementConfig = MovementConfig,
			},
			Shared = {
				Lifecycle = Lifecycle,
			},
		},
	}
	local Health = Harness.loadModule(HEALTH_PATH, {
		require = function(target: any)
			return target
		end,
		game = {
			GetService = function(_, name: string)
				return if name == "ReplicatedStorage" then replicatedStorage else nil
			end,
		},
		task = {
			spawn = function(fn: (...any) -> (), ...: any)
				fn(...)
			end,
		},
	})
	return Health, CombatConfig, MovementConfig, Lifecycle
end

local function makeCharacter()
	local attrs: { [string]: any } = {}
	local tags: { [string]: boolean } = {}
	return {
		attrs = attrs,
		tags = tags,
		SetAttribute = function(_, name: string, value: any)
			attrs[name] = value
		end,
		AddTag = function(_, tag: string)
			tags[tag] = true
		end,
		RemoveTag = function(_, tag: string)
			tags[tag] = nil
		end,
	}
end

local cases, test = Harness.suite("Health")

test("default pool handles Start, damage, elimination, Heal, Stop, and Reset", function()
	local Health, CombatConfig, MovementConfig, Lifecycle = loadHealth()
	local Attr = CombatConfig.Attributes
	local strikable = MovementConfig.Predicted.StrikableTag
	local character = makeCharacter()
	local events: { any } = {}

	Health.OnStateChanged(function(char: any, state: any, previous: any, reason: string)
		table.insert(events, { char = char, state = state, previous = previous, reason = reason })
	end)

	Harness.fails(function()
		Health.Start(character, 0)
	end, "Bad health")
	Harness.fails(function()
		Health.Start(character, math.huge)
	end, "Bad health")

	Health.Start(character, 100)
	Harness.eq(Health.IsAlive(character), true)
	Harness.eq(character.attrs[Attr.Health], 100)
	Harness.eq(character.attrs[Attr.MaxHealth], 100)
	Harness.eq(character.tags[strikable], true)

	Harness.eq(Health.ApplyDamage(character, 40), 40)
	local hp, maxHp = Health.HealthOf(character)
	Harness.eq(hp, 60)
	Harness.eq(maxHp, 100)

	Harness.eq(Health.Heal(character, 200), 40)
	Harness.eq(character.attrs[Attr.Health], 100)

	Harness.eq(Health.ApplyDamage(character, 150), 100)
	Harness.eq(Health.StateOf(character), "Eliminated")
	Harness.eq(Health.IsAlive(character), false)
	Harness.eq(character.tags[strikable], nil)
	Harness.eq(#events, 1)
	Harness.eq(events[1].previous, "Alive")
	Harness.eq(events[1].state, "Eliminated")
	Harness.eq(events[1].reason, "no health left")

	Harness.eq(Health.ApplyDamage(character, 10), 0)
	Harness.eq(Health.Heal(character, 10), 0)

	Health.Stop(character)
	Harness.eq(Health.StateOf(character), nil)
	Harness.eq(character.attrs[Attr.Health], nil)

	Health.Start(character, 50)
	Lifecycle.Reset()
	Harness.eq(Health.StateOf(character), nil)
	Harness.eq(character.tags[strikable], nil)
end)

test("Use delegates to custom Provider and rejects duplicate or post-Start registration", function()
	local Health = loadHealth()
	local character = makeCharacter()
	local onChanged: ((any, any, any, string) -> ())? = nil
	local seen = {}
	local cancel = function() end

	Health.OnStateChanged(function(_char: any, state: any, previous: any, reason: string)
		table.insert(seen, { state = state, previous = previous, reason = reason })
	end)

	Health.Use({
		StateOf = function()
			return "Downed"
		end,
		HealthOf = function()
			return 15, 100
		end,
		IsInvulnerable = function()
			return true
		end,
		ApplyDamage = function(_, amount: number)
			return amount * 0.5
		end,
		Heal = function(_, amount: number)
			return amount
		end,
		Overheal = function()
			return cancel
		end,
		OnStateChanged = function(cb: (any, any, any, string) -> ())
			onChanged = cb
		end,
	})

	Harness.eq(Health.StateOf(character), "Downed")
	local hp, maxHp = Health.HealthOf(character)
	Harness.eq(hp, 15)
	Harness.eq(maxHp, 100)
	Harness.eq(Health.IsInvulnerable(character), true)
	Harness.eq(Health.ApplyDamage(character, 20), 10)
	Harness.eq(Health.Heal(character, 5), 5)
	Harness.eq(Health.Overheal(character, { Amount = 10, GainTime = 1, DrainRate = 1 }), cancel)

	Harness.ok(onChanged ~= nil)
	if onChanged then
		onChanged(character, "Alive", "Downed", "revived")
	end
	Harness.eq(#seen, 1)
	Harness.eq(seen[1].reason, "revived")

	Harness.fails(function()
		Health.Use({
			StateOf = function()
				return nil
			end,
			HealthOf = function()
				return 0, 0
			end,
			IsInvulnerable = function()
				return false
			end,
			ApplyDamage = function()
				return 0
			end,
			Heal = function()
				return 0
			end,
			OnStateChanged = function() end,
		})
	end, "Something else keeps everybody's health already")

	Harness.fails(function()
		Health.Start(character, 100)
	end, "Something else keeps everybody's health")
end)

return cases
