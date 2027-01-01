local Harness = require("./harness")

local STATE_PATH = "src/ReplicatedStorage/Core/Shared/MoveSim/State.luau"

local function makeVector3Stub()
	local Vector3Stub = {}
	local mt = {}
	function mt.__mul(a: any, b: any)
		if type(a) == "number" then
			return Vector3Stub.new(a * b.X, a * b.Y, a * b.Z)
		end
		return Vector3Stub.new(a.X * b, a.Y * b, a.Z * b)
	end
	function mt.__eq(a: any, b: any)
		return a.X == b.X and a.Y == b.Y and a.Z == b.Z
	end
	function Vector3Stub.new(x: number, y: number, z: number)
		return setmetatable({ X = x, Y = y, Z = z }, mt)
	end
	Vector3Stub.one = Vector3Stub.new(1, 1, 1)
	return Vector3Stub
end

local function makeInstanceCtor()
	local function makeNode(className: string)
		local attributes: { [string]: any } = {}
		local children: { [string]: any } = {}
		local node: any = {
			ClassName = className,
			Name = className,
			CFrame = { id = "origin" },
			setAttributeCalls = 0,
			_children = children,
		}
		local mt = {
			__newindex = function(tbl: any, key: string, value: any)
				if key == "Parent" then
					local oldParent = rawget(tbl, "_parent")
					if oldParent and oldParent._children[tbl.Name] == tbl then
						oldParent._children[tbl.Name] = nil
					end
					rawset(tbl, "_parent", value)
					if value then
						value._children[tbl.Name] = tbl
					end
				else
					rawset(tbl, key, value)
				end
			end,
			__index = function(tbl: any, key: string)
				if key == "Parent" then
					return rawget(tbl, "_parent")
				end
				return rawget(tbl, key)
			end,
		}
		function node:GetAttribute(name: string): any
			return attributes[name]
		end
		function node:SetAttribute(name: string, value: any)
			self.setAttributeCalls += 1
			attributes[name] = value
		end
		function node:FindFirstChild(name: string): any
			return children[name]
		end
		return setmetatable(node, mt)
	end

	return {
		new = makeNode,
	}, makeNode
end

local function loadState()
	local Vector3Stub = makeVector3Stub()
	local InstanceStub, makeNode = makeInstanceCtor()
	local State = Harness.loadModule(STATE_PATH, {
		Vector3 = Vector3Stub,
		Instance = InstanceStub,
	})
	return State, Vector3Stub, makeNode
end

local cases, test = Harness.suite("MoveSim/State")

test("constants match 60 Hz fixed-point contract", function()
	local State = loadState()
	Harness.eq(State.STEPS, 60)
	Harness.eq(State.RULES, "MoveRules")
	Harness.eq(State.EFFECTS, "MoveEffects")
	Harness.eq(State.GATES, "MoveGates")
	Harness.eq(State.STATE, "MoveState")
	Harness.eq(State.VELOCITY_UNIT, 1 / 1024)
	Harness.eq(State.FUEL_UNIT, 1 / 60 / 64)
	Harness.eq(State.STAMINA_RATE, 64)
	Harness.eq(State.STAMINA_UNITS, 60 * 64)
end)

test("stepsFor handles zero, exact tick boundaries, and float epsilon", function()
	local State = loadState()
	Harness.eq(State.stepsFor(0), 1)
	Harness.eq(State.stepsFor(1 / 60), 2)
	Harness.eq(State.stepsFor(2 / 60), 3)
	Harness.eq(State.stepsFor(0.1), 7)
	Harness.eq(State.stepsFor(1), 61)
	Harness.eq(State.stepsFor(1 / 60 + 1e-9), 2)
end)

test("buildBits assigns sequential powers of two and caps at 32 inputs", function()
	local State = loadState()
	local empty = State.buildBits({})
	Harness.eq(next(empty), nil)

	local bits = State.buildBits({ "Jump", "Dash", "Attack", "Block" })
	Harness.eq(bits.Jump, 1)
	Harness.eq(bits.Dash, 2)
	Harness.eq(bits.Attack, 4)
	Harness.eq(bits.Block, 8)

	local exact32: { string } = {}
	for i = 1, 32 do
		exact32[i] = `In{i}`
	end
	local maxBits = State.buildBits(exact32)
	Harness.eq(maxBits.In1, 1)
	Harness.eq(maxBits.In32, bit32.lshift(1, 31))

	local tooMany: { string } = {}
	for i = 1, 33 do
		tooMany[i] = `In{i}`
	end
	Harness.fails(function()
		State.buildBits(tooMany)
	end, "MoveSim supports at most 32 predicted inputs")
end)

test("rounded and roundedVector quantize to configured units", function()
	local State, Vector3Stub = loadState()
	local unit = State.VELOCITY_UNIT
	Harness.eq(State.rounded(5 * unit, unit), 5 * unit)
	Harness.eq(State.rounded(5.4 * unit, unit), 5 * unit)
	Harness.eq(State.rounded(-5.6 * unit, unit), -6 * unit)

	local rounded = State.roundedVector(Vector3Stub.new(10.3 * unit, -2.7 * unit, 0))
	Harness.eq(rounded.X, 10 * unit)
	Harness.eq(rounded.Y, -3 * unit)
	Harness.eq(rounded.Z, 0)
end)

test("set skips redundant SetAttribute writes", function()
	local State, _, makeNode = loadState()
	local node = makeNode("Part")

	State.set(node, "Speed", 16)
	Harness.eq(node:GetAttribute("Speed"), 16)
	Harness.eq(node.setAttributeCalls, 1)

	State.set(node, "Speed", 16)
	Harness.eq(node.setAttributeCalls, 1)

	State.set(node, "Speed", 20)
	Harness.eq(node:GetAttribute("Speed"), 20)
	Harness.eq(node.setAttributeCalls, 2)
end)

test("stateOf falls back to root and attach creates holders and welded MoveState", function()
	local State, _, makeNode = loadState()
	local root = makeNode("Part")
	root.Name = "HumanoidRootPart"
	root.CFrame = { id = "root-cf" }

	Harness.eq(State.stateOf(root), root)
	Harness.eq(State.holderOf(root, "WalkSpeed"), nil)
	Harness.eq(State.ruleOf(root, "WalkSpeed"), nil)

	State.publish(root, { WalkSpeed = 18 })
	Harness.eq(root.setAttributeCalls, 0)

	State.attach(root)
	Harness.eq(root:FindFirstChild(State.RULES).ClassName, "Configuration")
	Harness.eq(root:FindFirstChild(State.EFFECTS).ClassName, "Configuration")
	Harness.eq(root:FindFirstChild(State.GATES).ClassName, "Configuration")

	local statePart = State.stateOf(root)
	Harness.eq(statePart.Name, State.STATE)
	Harness.eq(statePart.ClassName, "Part")
	Harness.eq(statePart.Transparency, 1)
	Harness.eq(statePart.CanCollide, false)
	Harness.eq(statePart.CanTouch, false)
	Harness.eq(statePart.CanQuery, false)
	Harness.eq(statePart.Massless, true)
	Harness.eq(statePart.CFrame, root.CFrame)

	local weld = statePart:FindFirstChild("WeldConstraint")
	Harness.ok(weld ~= nil)
	Harness.eq(weld.Part0, root)
	Harness.eq(weld.Part1, statePart)

	State.keep(root, "Grounded", true)
	Harness.eq(statePart:GetAttribute("Grounded"), true)
	Harness.eq(root:GetAttribute("Grounded"), nil)
end)

test("holderOf, ruleOf, and publish route attributes to RULES, EFFECTS, and GATES", function()
	local State, _, makeNode = loadState()
	local root = makeNode("Part")
	State.attach(root)

	local rules = root:FindFirstChild(State.RULES)
	local effects = root:FindFirstChild(State.EFFECTS)
	local gates = root:FindFirstChild(State.GATES)

	Harness.eq(State.holderOf(root, "WalkSpeed"), rules)
	Harness.eq(State.holderOf(root, "OrbitCenter"), effects)
	Harness.eq(State.holderOf(root, "MaxStamina"), effects)
	Harness.eq(State.holderOf(root, "MoveKit"), gates)
	Harness.eq(State.holderOf(root, "UsesGimmicks"), gates)

	State.publish(root, {
		WalkSpeed = 16,
		MaxStamina = 100,
		Allowed = true,
	})
	Harness.eq(State.ruleOf(root, "WalkSpeed"), 16)
	Harness.eq(State.ruleOf(root, "MaxStamina"), 100)
	Harness.eq(State.ruleOf(root, "Allowed"), true)
	Harness.eq(rules:GetAttribute("WalkSpeed"), 16)
	Harness.eq(effects:GetAttribute("MaxStamina"), 100)
	Harness.eq(gates:GetAttribute("Allowed"), true)

	local callsBefore = rules.setAttributeCalls
	State.publish(root, { WalkSpeed = 16 })
	Harness.eq(rules.setAttributeCalls, callsBefore)
end)

return cases
