--!strict
-- Fixed-step swept projectiles (DirectImpact, Sticky, GrappleAnchor); auto-cleaned by owner Tracker.

local RunService = game:GetService("RunService")
local ServerScriptService = game:GetService("ServerScriptService")

local CharacterBody = require(ServerScriptService.Core.CharacterBody)
local KitModels = require(ServerScriptService.ExampleGame.Presentation.KitModels)
local Tracker = require(ServerScriptService.Core.Tracker)

type Body = CharacterBody.CharacterBody

export type Hit = {
	Position: Vector3,
	Normal: Vector3, -- surface normal, or reverse flight direction for character hits
	Surface: BasePart?, -- nil when hitting a character
	Body: Body?, -- hit character's CharacterBody
	Gadget: BasePart?, -- persistent projectile part for Sticky/GrappleAnchor; destroy when done
}
export type Options = {
	Name: string,
	Size: Vector3,
	Color: Color3,
	Shape: Enum.PartType?,
	Caster: Body,
	From: Vector3,
	Velocity: Vector3,
	Gravity: number, -- studs/second^2; 0 flies straight
	Radius: number, -- spherecast collision radius
	MaxTime: number, -- seconds
	Behavior: "DirectImpact" | "Sticky" | "GrappleAnchor",
	Hits: ((body: Body) -> boolean)?, -- filter predicate for hit targets; nil passes through all characters
	Pull: { Speed: number, StandOff: number }?, -- GrappleAnchor pull speed and stop distance from the surface
	Returns: boolean?, -- visual boomerang return to caster if projectile expires without hitting
	Landed: ((hit: Hit) -> ())?,
	Expired: ((at: Vector3) -> ())?, -- called if MaxTime elapses without a hit
}

local STEP = 1 / 60 -- seconds
local RETURN_TIME = 3 -- max return flight duration (seconds)
local CATCH_RANGE = 3 -- studs

local Projectile = {}
Projectile.__index = Projectile
type Fields = {
	_options: Options,
	_tracker: Tracker.Tracker,
	_part: BasePart,
	_steps: number, -- simulation ticks elapsed since launch
	_pending: number, -- accumulated delta time awaiting simulation steps
	_position: Vector3,
	_returnUntil: number?, -- step index when return flight expires
}
export type Projectile = typeof(setmetatable({} :: Fields, Projectile))

local flying: { [Projectile]: true } = {}

local Projectiles = {}

-- Cancels and destroys the projectile immediately without firing Landed.
function Projectile.Cancel(self: Projectile)
	flying[self] = nil
	self._tracker:Clean()
end

local function findSurface(options: Options, from: Vector3, path: Vector3): RaycastResult?
	local params = RaycastParams.new()
	params.FilterDescendantsInstances = CharacterBody.GetAllCharacters()
	params.RespectCanCollide = true
	params.CollisionGroup = "Projectile" -- phases through IgnoreProjectile wedges and KillerOnly doors
	-- Fallback Raycast catches cases where the sphere already starts inside geometry.
	return workspace:Spherecast(from, options.Radius, path, params) or workspace:Raycast(from, path, params)
end

-- Returns the first valid CharacterBody intersected along `path` and the normalized distance t (0..1).
local function findBody(options: Options, from: Vector3, path: Vector3): (Body?, number)
	local found: Body?, nearest = nil, math.huge
	for _, body in CharacterBody.GetAll() do
		if not options.Hits or body == options.Caster or not options.Hits(body) then
			continue
		end
		local hitbox, size = body:GetHitbox()
		local along = math.clamp((hitbox.Position - from):Dot(path) / math.max(path:Dot(path), 1e-6), 0, 1)
		local point = from + path * along
		local offset = point - hitbox.Position
		-- Distance outside the character's cylindrical hitbox (horizontally and vertically).
		local across = math.max(Vector3.new(offset.X, 0, offset.Z).Magnitude - math.max(size.X, size.Z) / 2, 0)
		local height = math.max(math.abs(offset.Y) - size.Y / 2, 0)
		local gap = Vector3.new(across, height, 0).Magnitude
		local distance = path.Magnitude * along
		if gap <= options.Radius and distance < nearest then
			found, nearest = body, distance
		end
	end
	return found, nearest
end

local function land(self: Projectile, hit: Hit)
	local options = self._options
	flying[self] = nil
	if options.Behavior == "DirectImpact" then
		self._tracker:Clean()
	else
		local part = self._part
		local up = if math.abs(hit.Normal.Y) > 0.99 then Vector3.xAxis else Vector3.yAxis
		part.CFrame = CFrame.lookAt(hit.Position, hit.Position + hit.Normal, up)
		if hit.Surface and not hit.Surface.Anchored then
			local weld = Instance.new("WeldConstraint")
			weld.Part0 = hit.Surface
			weld.Part1 = part
			weld.Parent = part
			part.Massless = true
			part.Anchored = false
		end
		self._tracker:TrackConnection(part.Destroying:Once(function()
			self._tracker:Clean() -- projectile gadget was destroyed externally
		end))
		hit.Gadget = part
	end
	if options.Behavior == "GrappleAnchor" and options.Pull then
		options.Caster:Pull(hit.Position + hit.Normal * options.Pull.StandOff, options.Pull.Speed)
	end
	if options.Landed then
		options.Landed(hit)
	end
end

local function flyBack(self: Projectile)
	local offset = self._options.Caster.Root.Position - self._position
	if offset.Magnitude <= CATCH_RANGE or self._steps >= self._returnUntil :: number then
		self:Cancel()
		return
	end
	self._position += offset.Unit * self._options.Velocity.Magnitude * STEP
end

local function step(self: Projectile)
	self._steps += 1
	if self._returnUntil then
		flyBack(self)
		return
	end
	local options = self._options
	local now = self._steps * STEP
	local from = self._position
	local to = options.From + options.Velocity * now - Vector3.yAxis * options.Gravity * now * now / 2
	local path = to - from
	local surface = findSurface(options, from, path)
	local body, distance = findBody(options, from, path)
	if body and (not surface or distance <= surface.Distance) then
		land(self, { Position = from + path.Unit * distance, Normal = -path.Unit, Body = body })
		return
	elseif surface then
		land(self, { Position = surface.Position, Normal = surface.Normal, Surface = surface.Instance :: BasePart })
		return
	end
	self._position = to
	if now < options.MaxTime then
		return
	end
	if options.Returns then
		self._returnUntil = self._steps + RETURN_TIME / STEP
	else
		self:Cancel()
	end
	if options.Expired then
		options.Expired(to)
	end
end

function Projectiles.Launch(options: Options, owner: Tracker.Tracker): Projectile
	assert(options.Velocity.Magnitude > 0 and options.Velocity.Magnitude < math.huge, "Bad projectile velocity")
	local part = Instance.new("Part")
	part.Name = options.Name
	part.Size = options.Size
	part.Shape = options.Shape or Enum.PartType.Block
	part.Color = options.Color
	part.Anchored = true
	part.CanCollide = false
	part.CanTouch = false
	part.CanQuery = false
	local dir = options.Velocity.Unit
	local up = if math.abs(dir.Y) > 0.99 then Vector3.xAxis else Vector3.yAxis
	part.CFrame = CFrame.lookAt(options.From, options.From + dir, up)
	KitModels.Dress(part, options.Caster.Character, options.Name)
	local tracker = Tracker.new()
	tracker:TrackInstance(part)
	part.Parent = workspace
	local self = setmetatable(
		{
			_options = options,
			_tracker = tracker,
			_part = part,
			_steps = 0,
			_pending = 0,
			_position = options.From,
			_returnUntil = nil,
		} :: Fields,
		Projectile
	)
	flying[self] = true
	tracker:OnClean(function()
		flying[self] = nil
	end)
	owner:Own(tracker)
	return self
end

-- Computes launch velocity to hit `to` from `from` at `speed` under `gravity` (prefers the flatter arc).
-- Defaults to a 45-degree max-range launch if out of reach, or straight-line velocity when vertical/zero-gravity.
function Projectiles.ArcVelocity(from: Vector3, to: Vector3, speed: number, gravity: number): Vector3
	local offset = to - from
	local flat = Vector3.new(offset.X, 0, offset.Z)
	local across, up = flat.Magnitude, offset.Y
	if gravity <= 0 or across < 0.01 then
		return if offset.Magnitude > 0.01 then offset.Unit * speed else Vector3.yAxis * speed
	end
	local speed2 = speed * speed
	local room = speed2 * speed2 - gravity * (gravity * across * across + 2 * up * speed2)
	local angle = if room >= 0 then math.atan((speed2 - math.sqrt(room)) / (gravity * across)) else math.rad(45)
	return (flat.Unit * math.cos(angle) + Vector3.yAxis * math.sin(angle)) * speed
end

RunService.PostSimulation:Connect(function(deltaTime)
	for projectile in table.clone(flying) do
		projectile._pending += deltaTime
		while flying[projectile] and projectile._pending >= STEP do
			projectile._pending -= STEP
			step(projectile)
		end
		if flying[projectile] then
			local part = projectile._part
			part.CFrame = part.CFrame.Rotation + projectile._position -- update CFrame directly (not Position) so welded KitModels follow
		end
	end
end)

return Projectiles
