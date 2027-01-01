local Harness = require("./harness")

local COMBAT_CONFIG_PATH = "src/ReplicatedStorage/Core/Configs/CombatConfig.luau"
local MOVEMENT_CONFIG_PATH = "src/ReplicatedStorage/Core/Configs/MovementConfig.luau"
local LIFECYCLE_PATH = "src/ReplicatedStorage/Core/Shared/Lifecycle.luau"
local COMBAT_BUFFS_PATH = "src/ServerScriptService/Core/CombatBuffs.luau"
local HEALTH_PATH = "src/ServerScriptService/Core/Health.luau"
local HIT_RESOLVER_PATH = "src/ServerScriptService/Core/HitResolver.luau"

local function makeSignal()
	local listeners: { { fn: (...any) -> (), connected: boolean } } = {}
	local signal = {}
	function signal:Connect(fn: (...any) -> ())
		local entry = { fn = fn, connected = true }
		table.insert(listeners, entry)
		return {
			Connected = true,
			Disconnect = function(conn)
				conn.Connected = false
				entry.connected = false
			end,
		}
	end
	function signal:Fire(...: any)
		for _, entry in table.clone(listeners) do
			if entry.connected then
				entry.fn(...)
			end
		end
	end
	return signal
end

local function makeCharacter(name: string)
	local attrs: { [string]: any } = {}
	local tags: { [string]: boolean } = {}
	return {
		Name = name,
		attrs = attrs,
		tags = tags,
		SetAttribute = function(_, key: string, value: any)
			attrs[key] = value
		end,
		GetAttribute = function(_, key: string)
			return attrs[key]
		end,
		AddTag = function(_, tag: string)
			tags[tag] = true
		end,
		RemoveTag = function(_, tag: string)
			tags[tag] = nil
		end,
	}
end

local function makeBody(role: string)
	local overrides: { string } = {}
	local body = {
		Config = { Role = role },
		overrides = overrides,
		currentOverride = nil :: string?,
		SetOverride = function(self: any, name: string): boolean
			self.currentOverride = name
			table.insert(overrides, `set:{name}`)
			return true
		end,
		ClearOverride = function(self: any, name: string)
			if self.currentOverride == name then
				self.currentOverride = nil
			end
			table.insert(overrides, `clear:{name}`)
		end,
	}
	return body
end

local function loadHitResolver()
	local now = 10
	local warnings: { string } = {}
	local cancelledThreads: { thread } = {}
	local interrupted: { any } = {}
	local gates: { (player: any, character: any) -> string? } = {}
	local bodies: { [any]: any } = {}
	local postSimulation = makeSignal()

	local osStub = setmetatable({
		clock = function()
			return now
		end,
	}, { __index = os })
	local taskStub = {
		spawn = function(fn: (...any) -> (), ...: any)
			fn(...)
		end,
		cancel = function(thread: thread)
			table.insert(cancelledThreads, thread)
		end,
	}
	local requirePass = function(target: any)
		return target
	end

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
	local baseGame = {
		GetService = function(_, name: string)
			if name == "ReplicatedStorage" then
				return replicatedStorage
			elseif name == "RunService" then
				return { PostSimulation = postSimulation }
			end
			return nil
		end,
	}
	local CombatBuffs = Harness.loadModule(COMBAT_BUFFS_PATH, {
		require = requirePass,
		game = baseGame,
	})
	local Health = Harness.loadModule(HEALTH_PATH, {
		require = requirePass,
		game = baseGame,
		task = taskStub,
	})
	local CharacterBodyStub = {
		Get = function(character: any)
			return bodies[character]
		end,
	}
	local KitSessionsStub = {
		Interrupt = function(character: any)
			table.insert(interrupted, character)
		end,
		AddGate = function(gate: (player: any, character: any) -> string?)
			table.insert(gates, gate)
		end,
	}
	local serverScriptService = {
		Core = {
			CharacterBody = CharacterBodyStub,
			CombatBuffs = CombatBuffs,
			Health = Health,
			KitSessions = KitSessionsStub,
		},
	}
	local HitResolver = Harness.loadModule(HIT_RESOLVER_PATH, {
		require = requirePass,
		os = osStub,
		task = taskStub,
		warn = function(message: any)
			table.insert(warnings, tostring(message))
		end,
		game = {
			GetService = function(_, name: string)
				if name == "ReplicatedStorage" then
					return replicatedStorage
				elseif name == "RunService" then
					return { PostSimulation = postSimulation }
				elseif name == "ServerScriptService" then
					return serverScriptService
				end
				return nil
			end,
		},
	})

	return {
		HitResolver = HitResolver,
		CombatConfig = CombatConfig,
		CombatBuffs = CombatBuffs,
		Health = Health,
		Lifecycle = Lifecycle,
		bodies = bodies,
		warnings = warnings,
		cancelledThreads = cancelledThreads,
		interrupted = interrupted,
		gates = gates,
		postSimulation = postSimulation,
		advance = function(seconds: number)
			now += seconds
		end,
	}
end

local cases, test = Harness.suite("HitResolver")

test("Damage runs hooks in HookOrder priority then FIFO and honors Cancel", function()
	local env = loadHitResolver()
	local target = makeCharacter("Target")
	env.Health.Start(target, 100)

	local order: { string } = {}
	env.HitResolver.OnBeforeDamage(function()
		table.insert(order, "Default")
	end, target, "Default")
	env.HitResolver.OnBeforeDamage(function()
		table.insert(order, "Reduction")
	end, target, "Reduction")
	env.HitResolver.OnBeforeDamage(function()
		table.insert(order, "Shield")
	end, target, "Shield")
	env.HitResolver.OnBeforeDamage(function()
		table.insert(order, "Counter")
	end, target, "Counter")
	env.HitResolver.OnBeforeDamage(function()
		table.insert(order, "Attacker1")
	end, target, "Attacker")
	env.HitResolver.OnBeforeDamage(function()
		table.insert(order, "Immunity")
	end, target, "Immunity")
	env.HitResolver.OnBeforeDamage(function()
		table.insert(order, "Attacker2")
	end, target, "Attacker")

	local result = env.HitResolver.Damage({ Target = target, Amount = 10, Tags = { "Melee" } })
	Harness.eq(result.Applied, true)
	Harness.eq(result.Amount, 10)
	Harness.eq(table.concat(order, ","), "Attacker1,Attacker2,Counter,Immunity,Shield,Reduction,Default")

	env.HitResolver.OnBeforeDamage(function(context: any)
		table.insert(order, "CancelAtShield")
		context:Cancel("parried")
	end, target, "Shield")
	table.clear(order)
	local cancelled = env.HitResolver.Damage({ Target = target, Amount = 20, Tags = { "Melee" } })
	Harness.eq(cancelled.Applied, false)
	Harness.eq(cancelled.Amount, 0)
	Harness.eq(cancelled.Reason, "parried")
	Harness.eq(table.concat(order, ","), "Attacker1,Attacker2,Counter,Immunity,Shield,CancelAtShield")
	local hp = env.Health.HealthOf(target)
	Harness.eq(hp, 90)
end)

test("Redirect transfers hits with damageTaken override and stops redirect cycles", function()
	local env = loadHitResolver()
	local victim = makeCharacter("Victim")
	local protector = makeCharacter("Protector")
	env.Health.Start(victim, 100)
	env.Health.Start(protector, 100)

	local conn = env.HitResolver.OnBeforeDamage(function(context: any)
		context:Redirect(protector, 0.5)
	end, victim, "Redirect")

	local result = env.HitResolver.Damage({ Target = victim, Amount = 40, Tags = { "Melee" } })
	Harness.eq(result.Applied, true)
	Harness.eq(result.Amount, 20)
	Harness.eq((env.Health.HealthOf(victim)), 100)
	Harness.eq((env.Health.HealthOf(protector)), 80)

	conn:Disconnect()

	local charA = makeCharacter("A")
	local charB = makeCharacter("B")
	env.Health.Start(charA, 100)
	env.Health.Start(charB, 100)
	env.HitResolver.OnBeforeDamage(function(context: any)
		context:Redirect(charB)
	end, charA, "Redirect")
	env.HitResolver.OnBeforeDamage(function(context: any)
		context:Redirect(charA)
	end, charB, "Redirect")

	local cycle = env.HitResolver.Damage({ Target = charA, Amount = 25, Tags = { "Melee" } })
	Harness.eq(cycle.Applied, false)
	Harness.eq(cycle.Amount, 0)
	Harness.eq(cycle.Reason, "redirect cycle")
	Harness.eq((env.Health.HealthOf(charA)), 100)
	Harness.eq((env.Health.HealthOf(charB)), 100)
end)

test("Reduction hook multiplies DamageTaken by DamageVulnerability and clamps hit override", function()
	local env = loadHitResolver()
	local target = makeCharacter("Target")
	env.Health.Start(target, 200)

	env.CombatBuffs.Set(target, "Guard", { DamageTaken = 0.5 })
	env.CombatBuffs.Set(target, "Exposed", { DamageVulnerability = 1.5 })
	local combined = env.HitResolver.Damage({ Target = target, Amount = 40, Tags = { "Melee" } })
	Harness.eq(combined.Applied, true)
	Harness.near(combined.Amount, 30)

	local lowerOverride = env.HitResolver.Damage({
		Target = target,
		Amount = 50,
		Tags = { "Melee" },
		DamageTaken = 0.4,
	})
	Harness.eq(lowerOverride.Applied, true)
	Harness.near(lowerOverride.Amount, 30)

	env.CombatBuffs.Remove(target, "Guard")
	local highOverride = env.HitResolver.Damage({
		Target = target,
		Amount = 40,
		Tags = { "Melee" },
		DamageTaken = 2.0,
	})
	Harness.eq(highOverride.Applied, true)
	Harness.near(highOverride.Amount, 60)

	local trueHit = env.HitResolver.Damage({ Target = target, Amount = 20, Tags = { "TrueDamage" } })
	Harness.eq(trueHit.Applied, true)
	Harness.near(trueHit.Amount, 20)
end)

test("Drain leaves at least CombatConfig.DrainLeaves HP", function()
	local env = loadHitResolver()
	local target = makeCharacter("Target")
	env.Health.Start(target, 10)

	local first = env.HitResolver.Drain(target, 4)
	Harness.eq(first.Applied, true)
	Harness.eq(first.Amount, 4)
	Harness.eq((env.Health.HealthOf(target)), 6)

	local second = env.HitResolver.Drain(target, 50)
	Harness.eq(second.Applied, true)
	Harness.eq(second.Amount, 10 - 4 - env.CombatConfig.DrainLeaves)
	Harness.eq((env.Health.HealthOf(target)), env.CombatConfig.DrainLeaves)

	local floor = env.HitResolver.Drain(target, 5)
	Harness.eq(floor.Applied, false)
	Harness.eq(floor.Amount, 0)
	Harness.eq((env.Health.HealthOf(target)), env.CombatConfig.DrainLeaves)
end)

test("Heal uses max Healing multiplier without stacking and runs OnBeforeHeal hooks", function()
	local env = loadHitResolver()
	local healer = makeCharacter("Healer")
	local target = makeCharacter("Target")
	env.Health.Start(target, 100)
	env.Health.ApplyDamage(target, 80)

	env.CombatBuffs.Set(target, "TargetBuff", { Healing = 1.2 })
	env.CombatBuffs.Set(healer, "HealerBuff", { Healing = 1.5 })
	local healed = env.HitResolver.Heal({ Target = target, Source = healer, Amount = 20 })
	Harness.eq(healed.Applied, true)
	Harness.near(healed.Amount, 30)
	Harness.near((env.Health.HealthOf(target)), 50)

	env.HitResolver.OnBeforeHeal(function(context: any)
		context.Amount *= 0.5
	end, target, "Reduction")
	local reduced = env.HitResolver.Heal({ Target = target, Amount = 20 })
	Harness.eq(reduced.Applied, true)
	Harness.near(reduced.Amount, 12)

	env.HitResolver.OnBeforeHeal(function(context: any)
		context:Cancel("antiheal")
	end, target, "Immunity")
	local blocked = env.HitResolver.Heal({ Target = target, Amount = 20 })
	Harness.eq(blocked.Applied, false)
	Harness.eq(blocked.Amount, 0)
	Harness.eq(blocked.Reason, "antiheal")
end)

test("ClearStun handles overlapping stuns with source/ability filtering and updates gate", function()
	local env = loadHitResolver()
	local killer = makeCharacter("Killer")
	local sourceA = makeCharacter("SurvivorA")
	local sourceB = makeCharacter("SurvivorB")
	local body = makeBody("Killer")
	env.bodies[killer] = body
	env.Health.Start(killer, 100)
	env.CombatBuffs.Set(sourceA, "Bonus", { StunDuration = 1.5 })

	local stunA = env.HitResolver.Stun({ Target = killer, Source = sourceA, Ability = "Flash", Duration = 2 })
	Harness.eq(stunA.Applied, true)
	Harness.near(stunA.Amount, 3)
	Harness.eq(env.HitResolver.IsStunned(killer), true)
	Harness.eq(killer.attrs[env.CombatConfig.Attributes.Stunned], true)
	Harness.eq(#env.interrupted, 1)
	Harness.eq(env.gates[1](nil, killer), "stunned")

	env.advance(1)
	local stunB = env.HitResolver.Stun({ Target = killer, Source = sourceB, Ability = "Trap", Duration = 1 })
	Harness.eq(stunB.Applied, true)

	env.HitResolver.ClearStun(killer, sourceA, "WrongAbility")
	Harness.eq(env.HitResolver.IsStunned(killer), true)

	env.HitResolver.ClearStun(killer, sourceA, "Flash")
	Harness.eq(env.HitResolver.IsStunned(killer), true)
	Harness.eq(env.gates[1](nil, killer), "stunned")

	env.advance(1.01)
	env.postSimulation:Fire()
	Harness.eq(env.HitResolver.IsStunned(killer), false)
	Harness.eq(killer.attrs[env.CombatConfig.Attributes.Stunned], nil)
	Harness.eq(body.currentOverride, nil)
	Harness.eq(env.gates[1](nil, killer), nil)

	env.HitResolver.Stun({ Target = killer, Source = sourceA, Ability = "Flash", Duration = 1 })
	env.HitResolver.Stun({ Target = killer, Source = sourceB, Ability = "Trap", Duration = 5 })
	env.HitResolver.ClearStun(killer)
	Harness.eq(env.HitResolver.IsStunned(killer), false)
	Harness.eq(killer.attrs[env.CombatConfig.Attributes.Stunned], nil)
end)

test("hooks reject yield, error, NaN, negative, and infinite values without losing prior amount", function()
	local env = loadHitResolver()
	local target = makeCharacter("Target")
	local body = makeBody("Survivor")
	env.bodies[target] = body
	env.Health.Start(target, 100)

	env.HitResolver.OnBeforeDamage(function(context: any)
		context.Amount = 50
	end, target, "Attacker")
	env.HitResolver.OnBeforeDamage(function()
		coroutine.yield()
	end, target, "Counter")
	env.HitResolver.OnBeforeDamage(function()
		error("hook boom")
	end, target, "Counter")
	env.HitResolver.OnBeforeDamage(function(context: any)
		context.Amount = 0 / 0
	end, target, "Counter")
	env.HitResolver.OnBeforeDamage(function(context: any)
		context.Amount = -5
	end, target, "Counter")
	env.HitResolver.OnBeforeDamage(function(context: any)
		context.Amount = math.huge
	end, target, "Counter")

	local observed: number? = nil
	env.HitResolver.OnBeforeDamage(function(context: any)
		observed = context.Amount
	end, target, "Default")

	local result = env.HitResolver.Damage({ Target = target, Amount = 10, Tags = { "Melee" } })
	Harness.eq(result.Applied, true)
	Harness.eq(result.Amount, 50)
	Harness.eq(observed, 50)
	Harness.eq(#env.cancelledThreads, 1)
	Harness.eq(#env.warnings, 5)

	env.HitResolver.OnStunned(function(context: any)
		context.Duration = 0 / 0
	end, target)
	local stun = env.HitResolver.Stun({ Target = target, Duration = 2 })
	Harness.eq(stun.Applied, true)
	Harness.eq(stun.Amount, 2)
	Harness.eq(#env.warnings, 6)
end)

return cases
