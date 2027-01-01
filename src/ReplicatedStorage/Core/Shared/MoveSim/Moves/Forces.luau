--!strict
-- Pull, Orbit, and Flight vertical-velocity calculations.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local MovementConfig =
	require(ReplicatedStorage:WaitForChild("Core"):WaitForChild("Configs"):WaitForChild("MovementConfig"))
local Types = require(script.Parent.Parent:WaitForChild("Types"))

local Orbit = MovementConfig.Orbit
local Pull = MovementConfig.Pull
local FLAT = Vector3.new(1, 0, 1)

local Forces = {}

-- Computes active Pull or Orbit velocity override for the current step, or nil if inactive.
function Forces.computePull(
	root: BasePart,
	now: number,
	deltaTime: number,
	get: Types.GetFn,
	keep: Types.KeepFn,
	rule: Types.RuleFn
): Vector3?
	local pull: Vector3? = nil
	if now >= get("PullStartsAt", 0) and now < get("PullEndsAt", 0) then
		local offset = get("PullTo") - root.Position
		if offset.Magnitude > Pull.ArriveRange then
			pull = offset.Unit * math.min(get("PullSpeed"), offset.Magnitude * Pull.Easing)
		else
			keep(root, "PullEndsAt", 0)
		end
	end

	if now >= (rule("OrbitStartsAt") or 0) and now < (rule("OrbitEndsAt") or 0) then
		local from: Vector3, shape: Vector3 = rule("OrbitFrom"), rule("OrbitShape")
		local out = from * FLAT
		local share =
			math.clamp((now + deltaTime - rule("OrbitStartsAt")) / (rule("OrbitEndsAt") - rule("OrbitStartsAt")), 0, 1)
		local arrived = math.min(share / Orbit.ApproachShare, 1)
		local radius = out.Magnitude + (shape.X - out.Magnitude) * arrived
		local turn = CFrame.fromAxisAngle(Vector3.yAxis, shape.Z * 2 * math.pi * share)
		local direction = turn * (if out.Magnitude > 0 then out.Unit else Vector3.zAxis)
		local goal = rule("OrbitCenter") + direction * radius + Vector3.yAxis * (from.Y + (shape.Y - from.Y) * share)
		local needed = (goal - root.Position) / deltaTime
		pull = if needed.Magnitude > Orbit.MaxSpeed then needed.Unit * Orbit.MaxSpeed else needed
	end

	return pull
end

-- Computes smoothed vertical speed while flying.
function Forces.computeFlightVertical(
	root: BasePart,
	flight: Types.Flight,
	climbing: boolean,
	isDiving: boolean,
	deltaTime: number
): number
	local goal = if climbing
		then flight.AscentSpeed
		elseif flight.DiveSpeed and isDiving then -flight.DiveSpeed
		else -flight.DescentRate
	local from = root.AssemblyLinearVelocity.Y
	local most = flight.VerticalAcceleration * deltaTime
	return from + math.clamp(goal - from, -most, most)
end

return Forces
