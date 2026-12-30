--!strict
-- Shared character collision/clearance queries (standing, crouching, wall grip, floor checks) used by CharacterBody and MoveSim.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local MovementConfig =
	require(ReplicatedStorage:WaitForChild("Core"):WaitForChild("Configs"):WaitForChild("MovementConfig"))
local Drift = MovementConfig.Drift
local MARGIN = MovementConfig.StandingRoomMargin

local Hitbox = {}

-- Reused query params and filter lists (overwritten before every query so callers never share stale state).
local overlapParams = OverlapParams.new()
overlapParams.RespectCanCollide = true
local rayParams = RaycastParams.new()
rayParams.RespectCanCollide = true
local singleFilter: { Instance } = {}
local ignoredList: { Instance } = {}

local function heightOf(character: Model, name: string): number
	local part = character:FindFirstChild(name)
	return if part and part:IsA("BasePart") then part.Size.Y else 0
end

-- Computes Humanoid.HipHeight so the top of `root` sits `height` studs above the floor.
function Hitbox.HipHeightFor(character: Model, root: BasePart, height: number): number
	local legHeight = heightOf(character, "Left Leg") -- R6 only; R15 counts its legs in HipHeight
	return math.max(height - root.Size.Y - legHeight, -legHeight)
end

function Hitbox.Get(character: Model, humanoid: Humanoid, root: BasePart, isLow: boolean): (CFrame, Vector3)
	local size = root.Size
	local bottom = size.Y / 2 + heightOf(character, "Left Leg") + humanoid.HipHeight
	local top = size.Y / 2 + (if isLow then 0 else heightOf(character, "Head"))
	return root.CFrame * CFrame.new(0, (top - bottom) / 2, 0), Vector3.new(size.X, top + bottom, size.Z)
end

-- Returns true if no solid world geometry blocks `top` studs above `root`.
function Hitbox.IsClearAbove(character: Model, root: BasePart, top: number): boolean
	singleFilter[1] = character
	overlapParams.FilterDescendantsInstances = singleFilter
	local size = Vector3.new(root.Size.X - MARGIN, math.max(top - MARGIN, 0), root.Size.Z - MARGIN)
	local center = root.CFrame * CFrame.new(0, (root.Size.Y + top) / 2, 0)
	local clear = #workspace:GetPartBoundsInBox(center, size, overlapParams) == 0
	singleFilter[1] = nil :: any
	return clear
end

-- Returns true if a crouched character has enough headroom to stand up.
function Hitbox.CanStand(character: Model, humanoid: Humanoid, root: BasePart, standingHipHeight: number): boolean
	return Hitbox.IsClearAbove(character, root, standingHipHeight - humanoid.HipHeight + heightOf(character, "Head"))
end

-- Horizontal ray directions relative to the character for wall detection.
local AROUND = {
	Vector3.new(0, 0, -1),
	Vector3.new(1, 0, -1).Unit,
	Vector3.new(1, 0, 0),
	Vector3.new(1, 0, 1).Unit,
	Vector3.new(0, 0, 1),
	Vector3.new(-1, 0, 1).Unit,
	Vector3.new(-1, 0, 0),
	Vector3.new(-1, 0, -1).Unit,
}

-- Returns true if `part` is a solid, visible, grippable surface (ignores barriers and NoGripTag parts).
local function isGrippable(part: BasePart): boolean
	return part.CollisionGroup ~= MovementConfig.BarrierCollisionGroup
		and part.Transparency < 1
		and not part:HasTag(MovementConfig.NoGripTag)
end

-- Returns the horizontal normal of the nearest wall within `range` (ignoring characters and slopes steeper than `maxSlope`), or nil.
-- If `toGrip` is true, skips non-grippable parts.
function Hitbox.NearestWall(
	character: Model,
	root: BasePart,
	range: number,
	maxSlope: number,
	toGrip: boolean?
): Vector3?
	rayParams.CollisionGroup = root.CollisionGroup -- ignore geometry the character can pass through
	table.clear(ignoredList)
	ignoredList[1] = character
	local normal: Vector3?, nearest = nil, math.huge
	for _, direction in AROUND do
		local towards = root.CFrame:VectorToWorldSpace(direction) * range
		while true do
			rayParams.FilterDescendantsInstances = ignoredList
			local wall = workspace:Raycast(root.Position, towards, rayParams)
			local model = wall and wall.Instance:FindFirstAncestorOfClass("Model")
			if model and model:FindFirstChildOfClass("Humanoid") then
				table.insert(ignoredList, model)
				continue
			end
			if wall and toGrip and not isGrippable(wall.Instance :: BasePart) then
				table.insert(ignoredList, wall.Instance)
				continue
			end
			if wall and wall.Distance < nearest and math.abs(wall.Normal.Y) <= maxSlope then
				normal, nearest = Vector3.new(wall.Normal.X, 0, wall.Normal.Z).Unit, wall.Distance
			end
			break
		end
	end
	table.clear(ignoredList)
	return normal
end

-- Spherecasts from `root` to find the first wall hit along `direction` (avoids thin-ray seam misses).
-- Keep `radius` smaller than the distance to any wall the root already touches.
function Hitbox.CastWall(
	character: Model,
	root: BasePart,
	direction: Vector3,
	distance: number,
	radius: number,
	toGrip: boolean?
): RaycastResult?
	if not (direction.Magnitude >= 1e-6) then
		return nil
	end
	rayParams.CollisionGroup = root.CollisionGroup -- ignore geometry the character can pass through
	table.clear(ignoredList)
	ignoredList[1] = character
	local cast = direction.Unit * distance
	while true do
		rayParams.FilterDescendantsInstances = ignoredList
		local wall = workspace:Spherecast(root.Position, radius, cast, rayParams)
		if not wall then
			table.clear(ignoredList)
			return nil
		end
		local model = wall.Instance:FindFirstAncestorOfClass("Model")
		if model and model:FindFirstChildOfClass("Humanoid") then
			table.insert(ignoredList, model)
		elseif toGrip and not isGrippable(wall.Instance :: BasePart) then
			table.insert(ignoredList, wall.Instance)
		else
			table.clear(ignoredList)
			return wall
		end
	end
end

-- Returns true if a walkable floor (normal.Y >= minSlope) lies within `distance` below `from`.
function Hitbox.HasFloor(character: Model, root: BasePart, from: Vector3, distance: number, minSlope: number): boolean
	rayParams.CollisionGroup = root.CollisionGroup
	table.clear(ignoredList)
	ignoredList[1] = character
	while true do
		rayParams.FilterDescendantsInstances = ignoredList
		local floor = workspace:Raycast(from, -Vector3.yAxis * distance, rayParams)
		local model = floor and floor.Instance:FindFirstAncestorOfClass("Model")
		if not model or not model:FindFirstChildOfClass("Humanoid") then
			table.clear(ignoredList)
			return floor ~= nil and floor.Normal.Y > minSlope
		end
		table.insert(ignoredList, model)
	end
end

-- Returns true if no world geometry blocks the path between two points for collision group `group`.
function Hitbox.CanReach(from: Vector3, to: Vector3, group: string): boolean
	rayParams.CollisionGroup = group
	table.clear(ignoredList)
	while true do
		rayParams.FilterDescendantsInstances = ignoredList
		local wall = workspace:Raycast(from, to - from, rayParams)
		local model = wall and wall.Instance:FindFirstAncestorOfClass("Model")
		if not model or not model:FindFirstChildOfClass("Humanoid") then
			table.clear(ignoredList)
			return wall == nil
		end
		table.insert(ignoredList, model)
	end
end

-- Returns the horizontal normal of a wall directly ahead of the character, or nil.
-- `travel` looks ahead by one step distance so walls aren't missed before contact.
function Hitbox.FindWall(
	root: BasePart,
	hitbox: CFrame,
	size: Vector3,
	direction: Vector3,
	passable: { Instance },
	passCharacters: boolean?,
	travel: number?
): Vector3?
	if not (direction.Magnitude >= 1e-6) then
		return nil
	end
	local bottom = root.Position.Y - root.Size.Y / 2 -- anything lower can be stepped over
	local top = hitbox.Position.Y + size.Y / 2
	local box = Vector3.new(size.X - MARGIN, top - bottom - MARGIN, size.Z - MARGIN)
	local from = hitbox.Rotation + Vector3.new(hitbox.Position.X, (top + bottom) / 2, hitbox.Position.Z)
	local reach = direction.Unit * (Drift.WallProbe + MARGIN + (travel or 0))
	table.clear(ignoredList)
	table.move(passable, 1, #passable, 1, ignoredList)
	rayParams.CollisionGroup = root.CollisionGroup
	while true do
		rayParams.FilterDescendantsInstances = ignoredList
		local wall = workspace:Blockcast(from, box, reach, rayParams)
		local model = if wall and passCharacters then wall.Instance:FindFirstAncestorOfClass("Model") else nil
		if model and model:FindFirstChildOfClass("Humanoid") then
			table.insert(ignoredList, model)
		elseif not wall or math.abs(wall.Normal.Y) > Drift.WallMaxSlope then
			table.clear(ignoredList)
			return nil
		else
			table.clear(ignoredList)
			return Vector3.new(wall.Normal.X, 0, wall.Normal.Z).Unit
		end
	end
end

return Hitbox
