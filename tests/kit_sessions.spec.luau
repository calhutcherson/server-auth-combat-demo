local Harness = require("./harness")

local KIT_CONFIG_PATH = "src/ReplicatedStorage/Core/Configs/KitConfig.luau"
local LIFECYCLE_PATH = "src/ReplicatedStorage/Core/Shared/Lifecycle.luau"
local TRACKER_PATH = "src/ServerScriptService/Core/Tracker.luau"
local KIT_SESSIONS_PATH = "src/ServerScriptService/Core/KitSessions.luau"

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
	function signal:Once(fn: (...any) -> ())
		local conn: any
		conn = self:Connect(function(...: any)
			conn:Disconnect()
			fn(...)
		end)
		return conn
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

local function makeCharacter()
	local attrs: { [string]: any } = {}
	local humanoid = {
		Health = 100,
		Died = makeSignal(),
	}
	return {
		attrs = attrs,
		humanoid = humanoid,
		SetAttribute = function(_, key: string, value: any)
			attrs[key] = value
		end,
		GetAttribute = function(_, key: string)
			return attrs[key]
		end,
		FindFirstChildOfClass = function(_, className: string)
			return if className == "Humanoid" then humanoid else nil
		end,
		WaitForChild = function(_, name: string)
			return if name == "Humanoid" then humanoid else nil
		end,
	}
end

local function makePlayer(playersService: any)
	local attrs: { [string]: any } = {}
	local character = makeCharacter()
	return {
		Parent = playersService,
		Character = character,
		CharacterAdded = makeSignal(),
		CharacterRemoving = makeSignal(),
		attrs = attrs,
		SetAttribute = function(_, key: string, value: any)
			attrs[key] = value
		end,
		GetAttribute = function(_, key: string)
			return attrs[key]
		end,
	}
end

local function makeConfig(exclusive: boolean?)
	return {
		Kit = {
			SlotCount = 3,
			GlobalAbilityLock = 5,
			ExclusiveAbilities = if exclusive ~= nil then exclusive else true,
		},
		Slots = { "Dash", "Blink", "Free" },
		Abilities = {
			Dash = { Cooldowns = { hit = 10, missed = 6, interrupted = 4 } },
			Blink = { Cooldowns = { used = 8, interrupted = 3 } },
			Free = { IgnoresLock = true, Cooldowns = { used = 2, interrupted = 1 } },
		},
	}
end

local function loadKitSessions()
	local now = 100
	local serverNow = 1000
	local playerRemoving = makeSignal()
	local playersService: any = {
		PlayerRemoving = playerRemoving,
		GetPlayerFromCharacter = function()
			return nil
		end,
	}
	local osStub = setmetatable({
		clock = function()
			return now
		end,
	}, { __index = os })
	local taskStub = {
		spawn = function(fn: (...any) -> (), ...: any)
			local thread = coroutine.create(fn)
			coroutine.resume(thread, ...)
			return thread
		end,
		cancel = function() end,
		defer = function(fn: () -> ())
			fn()
		end,
	}
	local requirePass = function(target: any)
		return target
	end

	local KitConfig = Harness.loadModule(KIT_CONFIG_PATH)
	local Lifecycle = Harness.loadModule(LIFECYCLE_PATH, {
		task = {
			spawn = function(fn: () -> ())
				pcall(fn)
			end,
		},
	})
	local Tracker = Harness.loadModule(TRACKER_PATH, {
		task = taskStub,
	})
	local replicatedStorage = {
		Core = {
			Configs = { KitConfig = KitConfig },
			Shared = { Lifecycle = Lifecycle },
		},
	}
	local serverScriptService = {
		Core = { Tracker = Tracker },
	}
	local KitSessions = Harness.loadModule(KIT_SESSIONS_PATH, {
		require = requirePass,
		os = osStub,
		task = taskStub,
		workspace = {
			GetServerTimeNow = function()
				return serverNow
			end,
		},
		game = {
			GetService = function(_, name: string)
				if name == "Players" then
					return playersService
				elseif name == "ReplicatedStorage" then
					return replicatedStorage
				elseif name == "ServerScriptService" then
					return serverScriptService
				end
				return nil
			end,
		},
	})

	return {
		KitSessions = KitSessions,
		KitConfig = KitConfig,
		Lifecycle = Lifecycle,
		playersService = playersService,
		serverNow = function()
			return serverNow
		end,
		advance = function(seconds: number)
			now += seconds
			serverNow += seconds
		end,
	}
end

local cases, test = Harness.suite("KitSessions")

test("Create binds slots, validates configs, and BindSlot preserves cooldowns across rebind", function()
	local env = loadKitSessions()
	local player = makePlayer(env.playersService)
	local Attr = env.KitConfig.Attributes

	Harness.fails(function()
		env.KitSessions.Create({ Parent = nil, Character = makeCharacter() }, makeConfig())
	end, "The player has left")

	local badConfig = makeConfig()
	badConfig.Abilities.Dash.Cooldowns.interrupted = nil :: any
	Harness.fails(function()
		env.KitSessions.Create(player, badConfig)
	end, 'needs an "interrupted" cooldown')

	local session = env.KitSessions.Create(player, makeConfig())
	Harness.eq(session:AbilityIn(1), "Dash")
	Harness.eq(player.attrs[Attr.Slot .. 1], "Dash")
	Harness.eq(player.attrs[Attr.Slot .. 2], "Blink")
	Harness.eq(player.attrs[Attr.Slot .. 3], "Free")

	session:StartCooldown("Dash", 12)
	session:BindSlot(1, "Blink")
	Harness.eq(session:AbilityIn(1), "Blink")
	Harness.eq(player.attrs[Attr.Slot .. 1], "Blink")
	Harness.near(session:CooldownLeft("Dash"), 12)

	session:End("test")
	Harness.eq(player.attrs[Attr.Slot .. 1], nil)
	Harness.eq(player.attrs[Attr.CooldownEndsAt .. "Dash"], nil)
	Harness.eq(player.attrs[Attr.SilenceEndsAt], nil)
	Harness.eq(player.attrs[Attr.LockEndsAt], nil)
end)

test("BeginAbility, EndAbility, global lock, IgnoresLock, and InterruptAll apply outcome cooldowns", function()
	local env = loadKitSessions()
	local player = makePlayer(env.playersService)
	local interrupted: { string } = {}
	local session = env.KitSessions.Create(player, makeConfig(false), {
		Interrupted = function(_, ability: any)
			table.insert(interrupted, ability.Id)
		end,
	})

	local dash = session:BeginAbility(1)
	Harness.ok(dash ~= nil)
	Harness.eq(player.attrs[env.KitConfig.Attributes.Active], "Dash")
	Harness.near(session:GlobalLockLeft(), 5)

	local blockedBlink, blinkReason = session:CanActivate(2)
	Harness.eq(blockedBlink, false)
	Harness.eq(blinkReason, "global lock")

	local free = session:BeginAbility(3)
	Harness.ok(free ~= nil)
	session:EndAbility(free, "used")
	Harness.near(session:CooldownLeft("Free"), 2)
	Harness.near(session:GlobalLockLeft(), 5)

	env.advance(2)
	session:EndAbility(dash, "hit")
	Harness.near(session:CooldownLeft("Dash"), 10)
	Harness.near(session:GlobalLockLeft(), 5)

	-- Repeating EndAbility on an already-ended handle is a no-op
	env.advance(3)
	session:EndAbility(dash, "missed")
	Harness.near(session:CooldownLeft("Dash"), 7)
	Harness.near(session:GlobalLockLeft(), 2)

	-- Global lock restarted on EndAbility still blocks Blink until it expires
	local stillLocked, lockReason = session:CanActivate(2)
	Harness.eq(stillLocked, false)
	Harness.eq(lockReason, "global lock")

	env.advance(2)
	local blink = session:BeginAbility(2)
	Harness.ok(blink ~= nil)
	session:InterruptAll()
	Harness.eq(#interrupted, 1)
	Harness.eq(interrupted[1], "Blink")
	Harness.near(session:CooldownLeft("Blink"), 3)
end)

test("ExclusiveAbilities blocks overlapping abilities while allowing them when disabled", function()
	local env = loadKitSessions()
	local playerA = makePlayer(env.playersService)
	local exclusive = env.KitSessions.Create(playerA, makeConfig(true))
	local dash = exclusive:BeginAbility(1)
	Harness.ok(dash ~= nil)

	local sameAllowed, sameReason = exclusive:CanActivate(1)
	Harness.eq(sameAllowed, false)
	Harness.eq(sameReason, "already active")

	local otherAllowed, otherReason = exclusive:CanActivate(3)
	Harness.eq(otherAllowed, false)
	Harness.eq(otherReason, "another ability is active")

	local playerB = makePlayer(env.playersService)
	local nonExclusive = env.KitSessions.Create(playerB, makeConfig(false))
	Harness.ok(nonExclusive:BeginAbility(1) ~= nil)
	local freeAllowed, freeReason = nonExclusive:CanActivate(3)
	Harness.eq(freeAllowed, true)
	Harness.eq(freeReason, nil)
end)

test("source-keyed Silence overlaps, ignores StatusImmune, and ClearSilence preserves cooldowns", function()
	local env = loadKitSessions()
	local player = makePlayer(env.playersService)
	local Attr = env.KitConfig.Attributes
	local session = env.KitSessions.Create(player, makeConfig())

	session:StartCooldown("Dash", 20)
	session:Silence(10, "A")
	Harness.near(session:SilenceLeft(), 10)
	Harness.near(player.attrs[Attr.SilenceEndsAt], env.serverNow() + 10)
	local allowed, reason = session:CanActivate(2)
	Harness.eq(allowed, false)
	Harness.eq(reason, "silenced")

	env.advance(2)
	session:Silence(4, "B")
	Harness.near(session:SilenceLeft(), 8)
	Harness.near(player.attrs[Attr.SilenceEndsAt], env.serverNow() + 8)

	-- Shorter re-apply on the same source never shortens it
	session:Silence(3, "A")
	Harness.near(session:SilenceLeft(), 8)

	-- Clearing A reveals B without wiping Dash's cooldown
	session:ClearSilence("A")
	Harness.near(session:SilenceLeft(), 4)
	Harness.near(player.attrs[Attr.SilenceEndsAt], env.serverNow() + 4)
	Harness.near(session:CooldownLeft("Dash"), 18)

	-- Default source coexists independently with B
	session:Silence(6)
	Harness.near(session:SilenceLeft(), 6)
	session:ClearSilence("B")
	Harness.near(session:SilenceLeft(), 6)

	-- ClearSilence() clears all remaining silences without resetting cooldowns
	session:ClearSilence()
	Harness.eq(session:SilenceLeft(), 0)
	Harness.eq(player.attrs[Attr.SilenceEndsAt], nil)
	Harness.near(session:CooldownLeft("Dash"), 18)

	-- StatusImmune cleanly ignores Silence
	player.Character.attrs.StatusImmune = true
	session:Silence(5, "ImmuneTest")
	Harness.eq(session:SilenceLeft(), 0)
	Harness.eq(player.attrs[Attr.SilenceEndsAt], nil)

	-- Active silence expires naturally
	player.Character.attrs.StatusImmune = nil
	session:Silence(3, "Expiring")
	env.advance(3.01)
	Harness.eq(session:SilenceLeft(), 0)
end)

test("AddAbilityGate blocks RequestActivate and CanActivate without entering HeldBy or BlockReason", function()
	local env = loadKitSessions()
	local player = makePlayer(env.playersService)
	local attacking = false
	local held = false
	local calls: { string } = {}

	env.KitSessions.AddAbilityGate(function()
		return if attacking then "attacking" else nil
	end)
	env.KitSessions.AddGate(function()
		return if held then "stunned" else nil
	end)

	local session = env.KitSessions.Create(player, makeConfig(), {
		Press = function()
			table.insert(calls, "press")
			return false
		end,
		Reactivate = function()
			table.insert(calls, "reactivate")
		end,
		Activate = function(_, slot: number, payload: unknown)
			table.insert(calls, `activate:{slot}:{tostring(payload)}`)
		end,
		Input = function()
			table.insert(calls, "input")
			return true
		end,
	})

	attacking = true
	Harness.eq(env.KitSessions.HeldBy(player), nil)
	Harness.eq(env.KitSessions.BlockReason(player), nil)
	local canWhileAttacking, canReason = session:CanActivate(1)
	Harness.eq(canWhileAttacking, false)
	Harness.eq(canReason, "attacking")
	local reqWhileAttacking, reqReason = env.KitSessions.RequestActivate(player, 1, "go")
	Harness.eq(reqWhileAttacking, false)
	Harness.eq(reqReason, "attacking")
	Harness.eq(#calls, 0)
	Harness.eq(env.KitSessions.OfferInput(player, "Sprint", true), true)
	Harness.eq(calls[1], "input")

	-- Reactivate is also blocked by an ability gate even while the ability is already active
	attacking = false
	local activeDash = session:BeginAbility(1)
	Harness.ok(activeDash ~= nil)
	attacking = true
	local reactivateBlocked, reactivateReason = env.KitSessions.RequestActivate(player, 1)
	Harness.eq(reactivateBlocked, false)
	Harness.eq(reactivateReason, "attacking")
	Harness.eq(#calls, 1)
	attacking = false
	session:EndAbility(activeDash, "missed")
	env.advance(6)

	attacking = false
	local canNow, canNowReason = session:CanActivate(1)
	Harness.eq(canNow, true)
	Harness.eq(canNowReason, nil)
	local reqOk, reqOkReason = env.KitSessions.RequestActivate(player, 1, "go")
	Harness.eq(reqOk, true)
	Harness.eq(reqOkReason, nil)
	Harness.eq(table.concat(calls, ","), "input,press,activate:1:go")

	-- Regular AddGate still enters HeldBy, BlockReason, and blocks OfferInput
	held = true
	Harness.eq(env.KitSessions.HeldBy(player), "stunned")
	Harness.eq(env.KitSessions.BlockReason(player), "stunned")
	Harness.eq(env.KitSessions.OfferInput(player, "Sprint", true), false)
end)

return cases
