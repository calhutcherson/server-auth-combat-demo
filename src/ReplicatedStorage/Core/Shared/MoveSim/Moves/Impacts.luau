--!strict
-- Wall-stop, crash, wall-kick, and ricochet impact handlers.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local MovementConfig =
	require(ReplicatedStorage:WaitForChild("Core"):WaitForChild("Configs"):WaitForChild("MovementConfig"))
local Hitbox = require(ReplicatedStorage:WaitForChild("Core"):WaitForChild("Shared"):WaitForChild("Hitbox"))
local State = require(script.Parent.Parent:WaitForChild("State"))

local Drift = MovementConfig.Drift
local MARGIN = MovementConfig.StandingRoomMargin
local STAMINA_UNITS = State.STAMINA_UNITS
local KICK_STEERING = 0.2 -- min dot product into wall normal to wall-kick (shallower angles slide)

local crashRayParams = RaycastParams.new()
crashRayParams.RespectCanCollide = true
local crashIgnored: { Instance } = {}

-- Raycasts from root center as a fallback when a Blockcast starts flush/overlapping a wall (< ~0.6 studs away).
local function findCloseWall(
	character: Model,
	root: BasePart,
	size: Vector3,
	direction: Vector3,
	travel: number
): Vector3?
	if not (direction.Magnitude >= 1e-6) then
		return nil
	end
	local reach = direction.Unit * (math.max(size.X, size.Z) / 2 + Drift.WallProbe + MARGIN + travel)
	table.clear(crashIgnored)
	crashIgnored[1] = character
	crashRayParams.CollisionGroup = root.CollisionGroup
	while true do
		crashRayParams.FilterDescendantsInstances = crashIgnored
		local hit = workspace:Raycast(root.Position, reach, crashRayParams)
		local model = if hit then hit.Instance:FindFirstAncestorOfClass("Model") else nil
		if model and model:FindFirstChildOfClass("Humanoid") then
			table.insert(crashIgnored, model)
		elseif not hit or math.abs(hit.Normal.Y) > Drift.WallMaxSlope then
			table.clear(crashIgnored)
			return nil
		else
			table.clear(crashIgnored)
			return Vector3.new(hit.Normal.X, 0, hit.Normal.Z).Unit
		end
	end
end

local Impacts = {}

-- Ends the move immediately when a wall lies ahead within `move.StopsAtWall`.
function Impacts.stepStopsAtWall(
	character: Model,
	root: BasePart,
	hitbox: CFrame,
	size: Vector3,
	move: any?,
	from: Vector3,
	get: (name: string, default: any?) -> any,
	finish: (phase: any) -> ()
)
	if not move or not move.StopsAtWall then
		return
	end
	local course = if move.Grip and get("Drifting", false) then from else get("MoveDirection")
	if course.Magnitude > 0 and Hitbox.FindWall(root, hitbox, size, course, { character }, true, move.StopsAtWall) then
		finish("End")
	end
end

-- Ends the move with "Crash" on wall impact above `MinSpeed` (after optional `Grace` delay).
function Impacts.stepCrashes(
	character: Model,
	root: BasePart,
	hitbox: CFrame,
	size: Vector3,
	move: any?,
	from: Vector3,
	now: number,
	deltaTime: number,
	get: (name: string, default: any?) -> any,
	keep: (root: BasePart, name: string, value: any) -> (),
	finish: (phase: any) -> ()
)
	if not move or not move.Crashes then
		return
	end
	local crashAt: number = get("CrashAt", 0)
	if crashAt == 0 and now >= get("ThrowEndsAt", 0) and from.Magnitude >= move.Crashes.MinSpeed then
		local travel = from.Magnitude * deltaTime
		local wall = Hitbox.FindWall(root, hitbox, size, from, { character }, true, travel)
			or findCloseWall(character, root, size, from, travel)
		if wall and -from:Dot(wall) >= move.Crashes.MinSpeed then
			crashAt = now + (move.Crashes.Grace or 0)
			keep(root, "CrashAt", crashAt)
		end
	end
	if crashAt > 0 and now >= crashAt then
		finish("Crash")
	end
end

-- Reflects off walls with an upward/away impulse when `move.Kicks` is active.
function Impacts.stepKicks(
	character: Model,
	root: BasePart,
	hitbox: CFrame,
	size: Vector3,
	move: any?,
	from: Vector3,
	speed: number,
	now: number,
	deltaTime: number,
	get: (name: string, default: any?) -> any,
	keep: (root: BasePart, name: string, value: any) -> (),
	throwFn: (root: BasePart, velocity: Vector3, duration: number) -> (),
	launchFn: (root: BasePart, speed: number) -> (),
	report: (phase: any) -> ()
)
	if not move or not move.Kicks or now < get("ThrowEndsAt", 0) or get("WallsUsed", 0) >= move.Kicks.Max then
		return
	end
	local kicks = move.Kicks
	-- Check actual velocity first, then intended MoveDirection (in case already pressed flush against a wall).
	for _, course in { from, get("MoveDirection") :: Vector3 } do
		if course.Magnitude < 1e-3 then
			continue
		end
		local travel = kicks.Range + math.max(from.Magnitude, speed) * deltaTime
		local wall = Hitbox.FindWall(root, hitbox, size, course, { character }, true, travel)
		local into = if wall then -course.Unit:Dot(wall) else 0
		if not wall or into < KICK_STEERING then
			continue
		end
		local along = course.Unit + wall * into
		local out = math.max(into, kicks.MinAway)
		local away = if along.Magnitude > 1e-3
			then along.Unit * math.sqrt(1 - math.min(out, 1) ^ 2) + wall * out
			else wall
		away = State.roundedVector(away).Unit
		keep(root, "MoveDirection", away)
		keep(root, "SteersAt", now + kicks.SteerDelay)
		keep(root, "WallsUsed", get("WallsUsed", 0) + 1)
		throwFn(root, away * kicks.Speed, kicks.Duration)
		launchFn(root, kicks.UpSpeed)
		if kicks.StaminaGain and kicks.StaminaGain > 0 then
			keep(
				root,
				"StaminaUsed",
				math.max(0, get("StaminaUsed", 0) - math.round(kicks.StaminaGain * STAMINA_UNITS))
			)
		end
		root.CFrame = CFrame.lookAlong(root.Position, away)
		report("Kick")
		break
	end
end

-- Reflects move direction off walls and extends move duration when `move.Ricochets` is active.
function Impacts.stepRicochets(
	character: Model,
	root: BasePart,
	hitbox: CFrame,
	size: Vector3,
	move: any?,
	speed: number,
	now: number,
	deltaTime: number,
	get: (name: string, default: any?) -> any,
	keep: (root: BasePart, name: string, value: any) -> (),
	rule: (name: string) -> any,
	pickFn: (value: any, charge: number) -> number,
	report: (phase: any) -> ()
)
	if not move or not move.Ricochets then
		return
	end
	local ricochets = move.Ricochets
	local direction: Vector3 = get("MoveDirection")
	local passes = rule("PassesCharacters")
	local wall = Hitbox.FindWall(root, hitbox, size, direction, { character }, passes, speed * deltaTime)
	if wall and direction:Dot(wall) < 0 then
		keep(root, "MoveDirection", (direction - 2 * direction:Dot(wall) * wall).Unit)
		keep(root, "SteersAt", now + ricochets.BounceSteerDelay)
		local most = ricochets.MaxDuration - pickFn(move.Duration, get("MoveCharge", 0))
		keep(root, "ExtraTime", math.min(get("ExtraTime", 0) + ricochets.WallBounceExtension, most))
		report("Ricochet")
	end
end

return Impacts
