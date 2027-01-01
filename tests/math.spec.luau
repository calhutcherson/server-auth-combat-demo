--!strict
local Harness = require("./harness")

local MOVEMENT_CONFIG_PATH = "src/ReplicatedStorage/Core/Configs/MovementConfig.luau"
local STATE_PATH = "src/ReplicatedStorage/Core/Shared/MoveSim/State.luau"
local MATH_PATH = "src/ReplicatedStorage/Core/Shared/MoveSim/Math.luau"

local function makeCFrameStub(Vector3Stub: any)
	return {
		fromAxisAngle = function(_axis: any, angle: number)
			local c, s = math.cos(angle), math.sin(angle)
			return setmetatable({}, {
				__mul = function(_, vec: any)
					-- Right-handed rotation around +Y.
					return Vector3Stub.new(vec.X * c + vec.Z * s, vec.Y, -vec.X * s + vec.Z * c)
				end,
			})
		end,
	}
end

local function loadMath(pingByCharacter: { [any]: number }?)
	local Vector3Stub = Harness.makeVector3Stub()
	local CFrameStub = makeCFrameStub(Vector3Stub)
	local EnumStub = { KeyCode = { LeftControl = "LeftControl" } }
	local MovementConfig = Harness.loadModule(MOVEMENT_CONFIG_PATH, { Enum = EnumStub })
	local State = Harness.loadModule(STATE_PATH, { Vector3 = Vector3Stub })

	local players = {
		GetPlayerFromCharacter = function(_, character: any): any
			local ping = pingByCharacter and pingByCharacter[character]
			if ping == nil then
				return nil
			end
			return {
				GetNetworkPing = function()
					return ping
				end,
			}
		end,
	}
	local replicatedStorage = Harness.makeNode({
		Core = Harness.makeNode({
			Configs = Harness.makeNode({
				MovementConfig = MovementConfig,
			}),
		}),
	})
	local scriptStub = {
		Parent = Harness.makeNode({ State = State }),
	}

	local Math = Harness.loadModule(MATH_PATH, {
		require = function(target: any)
			return target
		end,
		game = {
			GetService = function(_, name: string): any
				if name == "Players" then
					return players
				elseif name == "ReplicatedStorage" then
					return replicatedStorage
				end
				return nil
			end,
		},
		script = scriptStub,
		Vector3 = Vector3Stub,
		CFrame = CFrameStub,
		Enum = EnumStub,
	})

	return Math, MovementConfig, Vector3Stub
end

local cases, test = Harness.suite("MoveSim/Math")

test("safeUnit normalizes non-zero vectors and falls back below epsilon", function()
	local Math, _, V = loadMath()
	local fallback = V.new(0, 0, -1)

	local unit = Math.safeUnit(V.new(3, 0, 4), fallback)
	Harness.near(unit.X, 0.6)
	Harness.near(unit.Y, 0)
	Harness.near(unit.Z, 0.8)
	Harness.eq(Math.safeUnit(V.zero, fallback), fallback)
	Harness.eq(Math.safeUnit(V.new(1e-7, 0, 0), fallback), fallback)
end)

test("leadTime clamps ping + LeadMargin and defaults to LeadTime for NPCs", function()
	local playerChar = {
		IsA = function(_, className: string)
			return className == "Model"
		end,
	}
	local npcChar = {
		IsA = function(_, className: string)
			return className == "Model"
		end,
	}
	local Math, Config = loadMath({
		[playerChar] = 0.2,
	})
	local Pull = Config.Pull

	Harness.near(Math.leadTime({ Parent = npcChar }), Pull.LeadTime)
	Harness.near(
		Math.leadTime({ Parent = playerChar }),
		math.clamp(0.2 + Pull.LeadMargin, Pull.LeadTime, Pull.MaxLeadTime)
	)

	local highPing = loadMath({ [playerChar] = 1.0 })
	Harness.near(highPing.leadTime({ Parent = playerChar }), Pull.MaxLeadTime)
end)

test("turnToward snaps inside limit, clamps turn rate, and breaks 180-deg ties consistently", function()
	local Math, _, V = loadMath()
	local forward = V.new(1, 0, 0)
	local slight = V.new(math.cos(0.1), 0, math.sin(0.1))

	Harness.eq(Math.turnToward(forward, slight, 0.5), slight)

	local rotated = Math.turnToward(forward, V.new(-1, 0, 0), math.rad(30))
	Harness.near(forward:Angle(rotated), math.rad(30), 1e-5)
	Harness.ok(rotated.Z < 0, "180-degree tie should rotate consistently toward +Y cross side")
end)

test("applyMomentum handles instant snap, acceleration, braking, and turn-brake cutoff", function()
	local Math, Config, V = loadMath()
	local Momentum = Config.Momentum
	local goal = V.new(20, 0, 0)

	Harness.eq(Math.applyMomentum(V.zero, goal, 0, 1 / 60), goal)

	local accel = Math.applyMomentum(V.zero, goal, 1, 0.1)
	Harness.near(accel.X, Momentum.Acceleration.Slow * 0.1, 1e-5)
	Harness.near(accel.Z, 0)

	local scaled = Math.applyMomentum(V.zero, goal, 1, 0.1, 2)
	Harness.near(scaled.X, math.min(Momentum.Acceleration.Slow * 0.2, 20), 1e-5)

	local braking = Math.applyMomentum(V.new(10, 0, 0), V.zero, 1, 0.05)
	Harness.ok(braking.X > 0 and braking.X < 10)
	Harness.eq(Math.applyMomentum(V.new(1, 0, 0), V.zero, 1, 1), V.zero)

	-- Above FreeTurnSpeed and past BrakeAngle, momentum brakes along current heading instead of turning.
	local reverseBrake = Math.applyMomentum(V.new(15, 0, 0), V.new(-15, 0, 0), 1, 0.05)
	Harness.ok(reverseBrake.X > 0 and reverseBrake.X < 15)
	Harness.near(reverseBrake.Z, 0)

	-- At or below FreeTurnSpeed, velocity redirects onto goal.Unit immediately.
	local freeTurn = Math.applyMomentum(V.new(Momentum.FreeTurnSpeed, 0, 0), V.new(0, 0, 10), 1, 0.05)
	Harness.near(freeTurn.X, 0)
	Harness.ok(freeTurn.Z > Momentum.FreeTurnSpeed)
end)

test("setLow updates Low attribute, HipHeight, and non-root collision groups", function()
	local Math, Config = loadMath()
	local attributes: { [string]: any } = {}
	local root = {
		CollisionGroup = "SurvivorRoot",
		IsA = function(_, className: string)
			return className == "BasePart"
		end,
		FindFirstChild = function()
			return nil
		end,
		GetAttribute = function(_, name: string)
			return attributes[name]
		end,
		SetAttribute = function(_, name: string, value: any)
			attributes[name] = value
		end,
	}
	local torso = {
		CollisionGroup = "SurvivorBody",
		IsA = function(_, className: string)
			return className == "BasePart"
		end,
	}
	local character = {
		GetDescendants = function()
			return { root, torso }
		end,
	}
	local humanoid = { HipHeight = 2 }

	Math.setLow(character, humanoid, root, true, 0.8, "SurvivorBody")
	Harness.eq(attributes.Low, true)
	Harness.eq(humanoid.HipHeight, 0.8)
	Harness.eq(root.CollisionGroup, "SurvivorRoot")
	Harness.eq(torso.CollisionGroup, Config.LowHitboxCollisionGroup)

	Math.setLow(character, humanoid, root, false, 2, "SurvivorBody")
	Harness.eq(attributes.Low, false)
	Harness.eq(humanoid.HipHeight, 2)
	Harness.eq(torso.CollisionGroup, "SurvivorBody")
end)

return cases
