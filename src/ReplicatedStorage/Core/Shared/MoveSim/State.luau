--!strict
-- Attribute bucket routing, quantization helpers, step conversion, and MoveState rig helpers for MoveSim.
-- Contains no game-specific tag logic; PLACES keeps exact compatibility with existing bucket assignments.

local State = {}

local STEPS = 60 -- simulation tick rate (Hz)
local RULES = "MoveRules"
local EFFECTS = "MoveEffects"
local GATES = "MoveGates"
local STATE = "MoveState"

-- Attribute bucket overrides (default is RULES). GATES attributes replicate with normal latency without mispredicts,
-- so use GATES only for start checks, not continuous movement (UsesGimmicks only changes at round end).
local PLACES: { [string]: string } = {
	OrbitCenter = EFFECTS,
	OrbitFrom = EFFECTS,
	OrbitShape = EFFECTS,
	OrbitStartsAt = EFFECTS,
	OrbitEndsAt = EFFECTS,
	InvertedFrom = EFFECTS,
	InvertedUntil = EFFECTS,
	IgnoredKeys = EFFECTS,
	IgnoredUntil = EFFECTS,
	MoveKit = GATES,
	Allowed = GATES,
	CanAttack = GATES,
	AttackCooldown = GATES,
	AttackWindup = GATES,
	AttackTapTime = GATES,
	HeldCooldown = GATES,
	CanSpring = GATES,
	SpringCooldown = GATES,
	UsesGimmicks = GATES,
	MaxStamina = EFFECTS, -- stored in EFFECTS due to RULES attribute space limits
	StaminaDrainScale = EFFECTS,
	StaminaGainScale = EFFECTS,
}

-- Quantization units for MoveState attributes. Fuel drains/refills per step in whole units to prevent rounding drift.
local VELOCITY_UNIT = 1 / 1024 -- studs/second
local FUEL_UNIT = 1 / STEPS / 64 -- seconds
local STAMINA_RATE = 64 -- fixed-point stamina sub-units per step (at 1/s rate)
local STAMINA_UNITS = STEPS * STAMINA_RATE -- total sub-units per 1.0 stamina

State.STEPS = STEPS
State.RULES = RULES
State.EFFECTS = EFFECTS
State.GATES = GATES
State.STATE = STATE
State.PLACES = PLACES
State.VELOCITY_UNIT = VELOCITY_UNIT
State.FUEL_UNIT = FUEL_UNIT
State.STAMINA_RATE = STAMINA_RATE
State.STAMINA_UNITS = STAMINA_UNITS

-- Number of consecutive steps required to span `seconds` (first step counts as 0s).
function State.stepsFor(seconds: number): number
	return math.ceil(seconds * STEPS - 1e-6) + 1
end

-- Builds a deterministic bitmask index map for predicted input names.
function State.buildBits(inputs: { string }): { [string]: number }
	local bits: { [string]: number } = {}
	for index, input in inputs do
		assert(index <= 32, "MoveSim supports at most 32 predicted inputs")
		bits[input] = bit32.lshift(1, index - 1)
	end
	return bits
end

function State.set(instance: Instance, name: string, value: any)
	if instance:GetAttribute(name) ~= value then
		instance:SetAttribute(name, value)
	end
end

-- Returns the welded MoveState child part used for predicted/rewound attributes (keeps root free for Animate).
-- NPCs without MoveState fall back to their root.
function State.stateOf(root: BasePart): BasePart
	return (root:FindFirstChild(STATE) or root) :: BasePart
end

function State.keep(root: BasePart, name: string, value: any)
	State.set(State.stateOf(root), name, value)
end

-- Creates MoveRules/MoveEffects/MoveGates configs and the welded MoveState part on `root`.
function State.attach(root: BasePart)
	for _, name in { RULES, EFFECTS, GATES } do
		local holder = Instance.new("Configuration")
		holder.Name = name
		holder.Parent = root
	end

	local state = Instance.new("Part")
	state.Name = STATE
	state.Size = Vector3.one * 0.1
	state.Transparency = 1
	state.CanCollide = false
	state.CanTouch = false
	state.CanQuery = false
	state.Massless = true
	state.CFrame = root.CFrame
	local weld = Instance.new("WeldConstraint")
	weld.Part0 = root
	weld.Part1 = state
	weld.Parent = state
	state.Parent = root
end

-- Returns the attribute holder for `name` (see PLACES), or nil before attach.
function State.holderOf(root: Instance, name: string): Instance?
	return root:FindFirstChild(PLACES[name] or RULES)
end

-- Reads a rule attribute from its designated holder.
function State.ruleOf(root: Instance, name: string): any
	local holder = State.holderOf(root, name)
	return if holder then holder:GetAttribute(name) else nil
end

function State.publish(root: BasePart, numbers: { [string]: any })
	for name, value in numbers do
		local holder = State.holderOf(root, name)
		if holder then
			State.set(holder, name, value)
		end
	end
end

-- Quantize persistent state to prevent client/server float drift from cascading into mispredicts.
function State.rounded(value: number, unit: number): number
	return math.round(value / unit) * unit
end

function State.roundedVector(velocity: Vector3): Vector3
	return Vector3.new(
		State.rounded(velocity.X, VELOCITY_UNIT),
		State.rounded(velocity.Y, VELOCITY_UNIT),
		State.rounded(velocity.Z, VELOCITY_UNIT)
	)
end

return State
