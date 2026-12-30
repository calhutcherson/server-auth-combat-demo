--!strict
-- Pure/stateless math, momentum, lead-time, and crouch collision helpers for MoveSim.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local MovementConfig =
	require(ReplicatedStorage:WaitForChild("Core"):WaitForChild("Configs"):WaitForChild("MovementConfig"))
local State = require(script.Parent:WaitForChild("State"))

local Momentum = MovementConfig.Momentum
local Predicted = MovementConfig.Predicted
local Pull = MovementConfig.Pull

local Math = {}

-- Returns a unit vector in the direction of `vector`, or `fallback` if zero/NaN.
function Math.safeUnit(vector: Vector3, fallback: Vector3): Vector3
	local mag = vector.Magnitude
	return if mag >= 1e-6 then vector / mag else fallback
end

-- Computes replication lead delay (~ping + margin, clamped to Pull.MaxLeadTime) so client and server start server-initiated pulls/orbits together.
function Math.leadTime(root: BasePart): number
	local parent = root.Parent
	local player = if parent and parent:IsA("Model") then Players:GetPlayerFromCharacter(parent) else nil
	local ping = if player then player:GetNetworkPing() else 0
	return math.clamp(ping + Pull.LeadMargin, Pull.LeadTime, Pull.MaxLeadTime)
end

-- Rotates horizontal unit vector `from` toward `to` by at most `most` radians.
function Math.turnToward(from: Vector3, to: Vector3, most: number): Vector3
	if from:Angle(to) <= most then
		return to
	end
	-- Break ~180-degree turns consistently so floating-point noise doesn't split client/server direction.
	local side = if from:Cross(to).Y >= -Predicted.TurnTie then 1 else -1
	return CFrame.fromAxisAngle(Vector3.yAxis, most * side) * from
end

local function bySpeed(range: { Slow: number, Fast: number }, speed: number): number
	return range.Slow + (range.Fast - range.Slow) * math.clamp(speed / Momentum.FullSpeed, 0, 1)
end

-- Advances horizontal velocity `from` toward `goal` by one step using Momentum rules.
function Math.applyMomentum(
	from: Vector3,
	goal: Vector3,
	inertiaScale: number,
	deltaTime: number,
	accelerationScale: number?
): Vector3
	if inertiaScale <= 0 then
		return goal
	end
	local time = deltaTime / inertiaScale
	local speed, goalSpeed = from.Magnitude, goal.Magnitude
	local turnsFreely = speed <= Momentum.FreeTurnSpeed
	local braking = bySpeed(Momentum.Deceleration, speed) * time
	if goalSpeed == 0 or (not turnsFreely and from:Angle(goal) > math.rad(Momentum.BrakeAngle)) then
		return if speed <= braking then Vector3.zero else from.Unit * (speed - braking)
	end
	local direction = goal.Unit
	if not turnsFreely then
		direction = Math.turnToward(from.Unit, direction, math.rad(bySpeed(Momentum.TurnRate, speed)) * time)
	end
	local most = if goalSpeed > speed
		then bySpeed(Momentum.Acceleration, speed) * (accelerationScale or 1) * time
		else braking
	speed += math.clamp(goalSpeed - speed, -most, most)
	return if speed == goalSpeed and direction == goal.Unit then goal else direction * speed
end

-- Lowers HipHeight and moves non-root body parts to LowHitboxCollisionGroup so only root collides.
function Math.setLow(
	character: Model,
	humanoid: Humanoid,
	root: BasePart,
	isLow: boolean,
	hipHeight: number,
	group: string
)
	State.keep(root, "Low", isLow)
	humanoid.HipHeight = hipHeight
	for _, part in character:GetDescendants() do
		if part:IsA("BasePart") and part ~= root then
			part.CollisionGroup = if isLow then MovementConfig.LowHitboxCollisionGroup else group
		end
	end
end

return Math
