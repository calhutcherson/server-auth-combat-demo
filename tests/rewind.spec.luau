local Harness = require("./harness")

local COMBAT_CONFIG_PATH = "src/ReplicatedStorage/Core/Configs/CombatConfig.luau"
local REWIND_PATH = "src/ReplicatedStorage/Core/Shared/Rewind.luau"

local function makeVec3(x: number, y: number, z: number)
	local mt = {}
	function mt.__sub(a: any, b: any)
		return makeVec3(a.X - b.X, a.Y - b.Y, a.Z - b.Z)
	end
	function mt.__index(tbl: any, key: string): any
		if key == "Magnitude" then
			return math.sqrt(tbl.X * tbl.X + tbl.Y * tbl.Y + tbl.Z * tbl.Z)
		end
		return rawget(tbl, key)
	end
	return setmetatable({ X = x, Y = y, Z = z }, mt)
end

local function makeCFrame(x: number, y: number, z: number)
	return { Position = makeVec3(x, y, z) }
end

local function makeNode(children: { [string]: any }?)
	local node = { _children = children or {} }
	function node:WaitForChild(name: string)
		return self._children[name]
	end
	return node
end

local function loadRewind(isServer: boolean)
	local CombatConfig = Harness.loadModule(COMBAT_CONFIG_PATH)
	local now = 0
	local players: { any } = {}
	local preSim: ((...any) -> ())? = nil
	local removing: ((any) -> ())? = nil

	local services = {
		Players = {
			GetPlayers = function()
				return players
			end,
			PlayerRemoving = {
				Connect = function(_, fn: (any) -> ())
					removing = fn
					return { Disconnect = function() end }
				end,
			},
		},
		ReplicatedStorage = makeNode({
			Core = makeNode({
				Configs = makeNode({
					CombatConfig = CombatConfig,
				}),
			}),
		}),
		RunService = {
			IsServer = function()
				return isServer
			end,
			PreSimulation = {
				Connect = function(_, fn: (...any) -> ())
					preSim = fn
					return { Disconnect = function() end }
				end,
			},
		},
	}

	local Rewind = Harness.loadModule(REWIND_PATH, {
		require = function(target: any)
			return target
		end,
		game = {
			GetService = function(_, name: string)
				return services[name]
			end,
		},
		time = function()
			return now
		end,
	})

	return {
		Rewind = Rewind,
		Config = CombatConfig.Rewind,
		setTime = function(value: number)
			now = value
		end,
		setPlayers = function(list: { any })
			players = list
		end,
		stepPreSim = function()
			if preSim then
				preSim()
			end
		end,
		fireRemoving = function(player: any)
			if removing then
				removing(player)
			end
		end,
	}
end

local cases, test = Harness.suite("Rewind")

test("Limit clamps swing and touch delays to configured caps", function()
	local env = loadRewind(false)
	Harness.eq(env.Rewind.Limit(0.1, false), 0.1)
	Harness.eq(env.Rewind.Limit(1, false), env.Config.Max)
	Harness.eq(env.Rewind.Limit(0.3, true), 0.3)
	Harness.eq(env.Rewind.Limit(1, true), env.Config.TouchMax)
end)

test("At returns closest earlier moment, oldest fallback, or nil when empty", function()
	local env = loadRewind(false)
	local cf1, cf2, cf3 = makeCFrame(1, 0, 0), makeCFrame(2, 0, 0), makeCFrame(3, 0, 0)
	local moments = {
		{ at = 1.0, cframe = cf1 },
		{ at = 1.2, cframe = cf2 },
		{ at = 1.5, cframe = cf3 },
	}

	Harness.eq(env.Rewind.At({}, 1.0), nil)
	Harness.eq(env.Rewind.At(moments, 0.5), cf1)
	Harness.eq(env.Rewind.At(moments, 1.2), cf2)
	Harness.eq(env.Rewind.At(moments, 1.49), cf2)
	Harness.eq(env.Rewind.At(moments, 2.0), cf3)
end)

test("server Record, DelayOf, Seen, and PlayerRemoving track and prune history", function()
	local env = loadRewind(true)
	local player = {
		GetNetworkPing = function()
			return 0.075
		end,
	}
	env.setPlayers({ player })
	env.stepPreSim()

	local expectedDelay = math.min(0.075 + env.Config.ViewDelay, env.Config.Max)
	Harness.near(env.Rewind.DelayOf(player, false), expectedDelay)
	Harness.eq(env.Rewind.DelayOf({}, false), 0)

	local root = { CFrame = makeCFrame(0, 0, 0) }
	env.Rewind.Track(root)

	env.setTime(0.0)
	root.CFrame = makeCFrame(10, 0, 0)
	env.Rewind.Record()

	env.setTime(0.2)
	root.CFrame = makeCFrame(20, 0, 0)
	env.Rewind.Record()

	-- At t=0.3 with 0.2s delay, attacker sees target at t=0.1 -> snapshot from t=0.0.
	env.setTime(0.3)
	root.CFrame = makeCFrame(30, 0, 0)
	Harness.eq(env.Rewind.Seen(player, root).Position.X, 10)
	Harness.eq(env.Rewind.Seen(nil, root).Position.X, 30)

	-- Advancing past Kept prunes the t=0.0 snapshot.
	env.setTime(env.Config.Kept + 0.1)
	env.Rewind.Record()
	Harness.eq(env.Rewind.Seen(player, root).Position.X, 20)

	env.fireRemoving(player)
	Harness.eq(env.Rewind.DelayOf(player, false), 0)
	Harness.eq(env.Rewind.Seen(player, root).Position.X, 30)
end)

test("CouldTouch checks rewound window with Margin, Jitter, and ReportTime", function()
	local env = loadRewind(true)
	local player = {
		GetNetworkPing = function()
			return 0.0
		end,
	}
	env.setPlayers({ player })
	env.stepPreSim()

	local mine = { CFrame = makeCFrame(0, 0, 0) }
	local theirs = { CFrame = makeCFrame(0, 0, 0) }
	Harness.eq(env.Rewind.CouldTouch(player, mine, theirs, 2), nil)

	env.Rewind.Track(mine)
	env.Rewind.Track(theirs)

	-- Target stood at X=2 at t=0.875 (matching attacker at t=1.0 minus ViewDelay=0.125).
	env.setTime(0.875)
	mine.CFrame = makeCFrame(50, 0, 0)
	theirs.CFrame = makeCFrame(2, 0, 0)
	env.Rewind.Record()

	env.setTime(1.0)
	mine.CFrame = makeCFrame(0, 0, 0)
	theirs.CFrame = makeCFrame(100, 0, 0)
	env.Rewind.Record()

	Harness.near(env.Rewind.CouldTouch(player, mine, theirs, 1.5), 2)
	Harness.eq(env.Rewind.CouldTouch(player, mine, theirs, 0.5), nil)

	-- Once past ReportTime, the earlier contact is too old to accept.
	env.setTime(1.0 + env.Config.ReportTime + 0.01)
	Harness.eq(env.Rewind.CouldTouch(player, mine, theirs, 1.5), nil)
end)

return cases
