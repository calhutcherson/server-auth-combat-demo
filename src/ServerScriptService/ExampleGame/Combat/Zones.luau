--!strict
-- Cylindrical area-of-effect zones (damage, buffs, auras, smoke). Cleans up on expiry or when `owner` cleans.

local RunService = game:GetService("RunService")
local ServerScriptService = game:GetService("ServerScriptService")

local CharacterBody = require(ServerScriptService.Core.CharacterBody)
local KitModels = require(ServerScriptService.ExampleGame.Presentation.KitModels)
local Tracker = require(ServerScriptService.Core.Tracker)

type Body = CharacterBody.CharacterBody

export type Zone = {
	Name: string,
	At: Vector3, -- floor position for Disc, center position for Ball
	Shape: "Disc" | "Ball",
	Radius: number,
	Height: number?, -- vertical detection height above Disc
	Color: Color3,
	Transparency: number,
	Duration: number?, -- seconds until auto-cleanup (nil = lasts until owner cleans)
	Follow: (() -> Vector3?)?, -- optional callback returning updated position each step
	Wearer: Instance?, -- creator player or character model, used by KitModels
	Accepts: ((body: Body) -> boolean)?, -- target predicate (nil = ignores all characters)
	Enter: ((body: Body) -> ())?,
	Exit: ((body: Body) -> ())?, -- also fired for everyone inside when the zone ends
}

local DISC_THICKNESS = 0.3
local ON_SIDE = CFrame.Angles(0, 0, math.pi / 2) -- rotates Cylinder so its flat face lies on the ground
local UPRIGHT = ON_SIDE:Inverse()
local FLAT = Vector3.new(1, 0, 1)
local BELOW = 2 -- vertical tolerance below a Disc for uneven ground

local Zones = {}

local function place(part: BasePart, zone: Zone, at: Vector3)
	part.CFrame = if zone.Shape == "Disc" then CFrame.new(at) * ON_SIDE else CFrame.new(at)
end

local function isInside(zone: Zone, at: Vector3, body: Body): boolean
	local offset = body.Root.Position - at
	if zone.Shape == "Ball" then
		return offset.Magnitude <= zone.Radius
	end
	return (offset * FLAT).Magnitude <= zone.Radius and offset.Y >= -BELOW and offset.Y <= (zone.Height or math.huge)
end

-- Creates a zone and returns (zoneTracker, zonePart). Cleaning the returned tracker ends it early.
function Zones.Create(zone: Zone, owner: Tracker.Tracker): (Tracker.Tracker, BasePart)
	local tracker = Tracker.new()
	owner:Own(tracker)
	local at = zone.At
	local part = Instance.new("Part")
	part.Name = zone.Name
	part.Shape = if zone.Shape == "Disc" then Enum.PartType.Cylinder else Enum.PartType.Ball
	part.Size = if zone.Shape == "Disc"
		then Vector3.new(DISC_THICKNESS, zone.Radius * 2, zone.Radius * 2)
		else Vector3.one * zone.Radius * 2
	part.Color = zone.Color
	part.Transparency = zone.Transparency
	part.Anchored = true
	part.CanCollide = false
	part.CanTouch = false
	part.CanQuery = false
	part.CastShadow = false
	place(part, zone, at)
	KitModels.Dress(part, zone.Wearer, zone.Name, if zone.Shape == "Disc" then UPRIGHT else nil)
	tracker:TrackInstance(part)
	part.Parent = workspace

	local alive = true
	local inside: { [Body]: true } = {}
	local function leave(body: Body)
		inside[body] = nil
		if zone.Exit then
			zone.Exit(body)
		end
	end
	tracker:OnClean(function()
		alive = false
		for body in table.clone(inside) do
			leave(body)
		end
	end)
	tracker:TrackConnection(RunService.PostSimulation:Connect(function()
		if not alive then
			return
		end
		if zone.Follow then
			at = zone.Follow() or at
			place(part, zone, at)
		end
		if not zone.Accepts then
			return
		end
		for body in table.clone(inside) do
			if not alive then
				return
			end
			if CharacterBody.Get(body.Character) ~= body or not zone.Accepts(body) or not isInside(zone, at, body) then
				leave(body)
			end
		end
		for _, body in CharacterBody.GetAll() do
			if not alive then
				return
			end
			if not inside[body] and zone.Accepts(body) and isInside(zone, at, body) then
				inside[body] = true
				if zone.Enter then
					zone.Enter(body)
				end
			end
		end
	end))
	if zone.Duration then
		tracker:Delay(zone.Duration, function()
			tracker:Clean()
		end)
	end
	return tracker, part
end

return Zones
