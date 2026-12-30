--!strict
-- Aerial, wall-cling, wall-hold, dive landing, and flight fuel helpers.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local MovementConfig =
	require(ReplicatedStorage:WaitForChild("Core"):WaitForChild("Configs"):WaitForChild("MovementConfig"))
local Hitbox = require(ReplicatedStorage:WaitForChild("Core"):WaitForChild("Shared"):WaitForChild("Hitbox"))
local State = require(script.Parent.Parent:WaitForChild("State"))

local Predicted = MovementConfig.Predicted
local FLAT = Vector3.new(1, 0, 1)
local FUEL_UNIT = State.FUEL_UNIT
local CLING_STEERING = 0.3 -- min dot product of steering direction into wall normal to cling

local Aerial = {}

-- Reused RaycastParams for fast downward dive landing checks (non-yielding; overwritten before every raycast).
local diveRayParams = RaycastParams.new()
diveRayParams.RespectCanCollide = true
local diveFilter: { Instance } = {}

-- Humanoid floor detection lags during fast downward dives, so raycast ahead for landing.
function Aerial.hasLanded(
	character: Model,
	humanoid: Humanoid,
	root: BasePart,
	dive: any,
	elapsed: number,
	grounded: boolean,
	deltaTime: number,
	get: (name: string, default: any?) -> any
): boolean
	local falling = (get("DiveVelocity") :: Vector3).Y - dive.Gravity * elapsed
	if grounded or falling > 0 then
		return grounded and falling <= 0
	end
	local hitbox, size = Hitbox.Get(character, humanoid, root, get("Low", false))
	diveFilter[1] = character
	diveRayParams.FilterDescendantsInstances = diveFilter
	diveRayParams.CollisionGroup = root.CollisionGroup
	local reach = size.Y / 2 + Predicted.DiveFloorReach - falling * deltaTime
	local hit = workspace:Raycast(hitbox.Position, -Vector3.yAxis * reach, diveRayParams) ~= nil
	diveFilter[1] = nil :: any
	return hit
end

-- Verifies the character still has a grippable wall behind them and no floor underneath.
function Aerial.holdsOn(
	character: Model,
	humanoid: Humanoid,
	root: BasePart,
	holds: any,
	elapsed: number,
	get: (name: string, default: any?) -> any
): boolean
	local away = get("MoveDirection") :: Vector3
	if away.Magnitude == 0 or not Hitbox.CastWall(character, root, -away, holds.Range, holds.Radius, true) then
		return false
	elseif elapsed < Predicted.TakeoffTime then
		return true
	end
	-- Sample slightly behind and ahead of center to catch narrow ledges and sloped walls.
	local hitbox, size = Hitbox.Get(character, humanoid, root, get("Low", false))
	local reach = size.Y / 2 + holds.FloorReach
	for side = -1, 1 do
		local from = hitbox.Position + away * holds.Radius * side
		if Hitbox.HasFloor(character, root, from, reach, holds.MaxSlope) then
			return false
		end
	end
	return true
end

-- Checks midair wall clings and chains into `clings.Next` when steering into a grippable wall.
function Aerial.stepClings(
	character: Model,
	root: BasePart,
	move: any?,
	grounded: boolean,
	heading: Vector3,
	now: number,
	get: (name: string, default: any?) -> any,
	keep: (root: BasePart, name: string, value: any) -> (),
	begin: (name: string, direction: Vector3) -> ()
)
	local clings = if move and not grounded and heading.Magnitude > 0 then move.Clings else nil
	if not clings or now - get("MoveStartedAt") < clings.After or now < get("ThrowEndsAt", 0) then
		return
	end
	local flush = clings.Flush
	local away: Vector3?, at: Vector3? = nil, nil
	if get("WallsUsed", 0) >= clings.Max then
		away = nil
	elseif flush then
		local wall = Hitbox.CastWall(character, root, heading * FLAT, clings.Range, flush.Radius, true)
		if wall and math.abs(wall.Normal.Y) <= clings.MaxSlope then
			away, at = (wall.Normal * FLAT).Unit, wall.Position
		end
	else
		away = Hitbox.NearestWall(character, root, clings.Range, clings.MaxSlope, true)
	end
	if away and heading.Unit:Dot(away) < -CLING_STEERING then
		keep(root, "WallsUsed", get("WallsUsed", 0) + 1)
		if flush and at then -- snap against the spherecast hit point since nearby geometry may not match
			local beside = Vector3.new(at.X, root.Position.Y, at.Z)
			root.CFrame = CFrame.lookAlong(beside + away * flush.Offset, away)
			root.AssemblyLinearVelocity = Vector3.zero
		end
		begin(clings.Next, away)
	end
end

-- Updates quantized flight fuel drain and grounded recharge.
function Aerial.stepFlight(
	root: BasePart,
	flight: any?,
	tank: any?,
	rechargeSteps: number,
	climbing: boolean,
	deltaTime: number,
	get: (name: string, default: any?) -> any,
	keep: (root: BasePart, name: string, value: any) -> ()
)
	if flight then
		local drain = flight.BaseDrainRate * (if climbing then flight.ClimbDrainMultiplier else 1)
		keep(
			root,
			"FuelUsed",
			State.rounded(math.min(get("FuelUsed", 0) + drain * deltaTime, flight.MaxFuel), FUEL_UNIT)
		)
	elseif get("FuelUsed", 0) > 0 and rechargeSteps > 0 and get("GroundedSteps", 0) >= rechargeSteps then
		local refill = tank.RechargeRate :: number * deltaTime
		keep(root, "FuelUsed", State.rounded(math.max(get("FuelUsed", 0) - refill, 0), FUEL_UNIT))
	end
end

return Aerial
