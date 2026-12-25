--!strict
-- Smoke clouds that block server-side LOS (Smoke.Blocks) and trigger SmokeClient screen cover for players inside.

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local TAG = require(ReplicatedStorage.ExampleGame.Configs.KitToolConfig).Smoke.Tag
local Tracker = require(ServerScriptService.Core.Tracker)
local Zones = require(ServerScriptService.ExampleGame.Combat.Zones)

export type Cloud = { Radius: number, Duration: number, Color: Color3, Transparency: number }

local Smoke = {}

-- `wearer` is optional and used to resolve custom skin models via KitModels.
function Smoke.Create(at: Vector3, cloud: Cloud, owner: Tracker.Tracker, wearer: Instance?)
	local _, part = Zones.Create({
		Name = "SmokeCloud",
		At = at,
		Shape = "Ball",
		Radius = cloud.Radius,
		Color = cloud.Color,
		Transparency = cloud.Transparency,
		Duration = cloud.Duration,
		Wearer = wearer,
	}, owner)
	part:AddTag(TAG)
end

-- Returns true if the segment from `from` to `to` intersects any active smoke cloud.
function Smoke.Blocks(from: Vector3, to: Vector3): boolean
	local path = to - from
	for _, part in CollectionService:GetTagged(TAG) do
		local cloud = part :: BasePart
		local along = if path.Magnitude > 0
			then math.clamp((cloud.Position - from):Dot(path) / path:Dot(path), 0, 1)
			else 0
		if (from + path * along - cloud.Position).Magnitude <= cloud.Size.X / 2 then
			return true
		end
	end
	return false
end

return Smoke
