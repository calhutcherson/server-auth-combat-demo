--!strict
-- MoveSim Surroundings provider for map terrain/gimmicks (ice, water, wind, springs); registered in GameSetup.
-- Non-movement gimmick logic (MapGimmickService) is omitted from this demo extract.

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local GimmickConfig =
	require(ReplicatedStorage:WaitForChild("ExampleGame"):WaitForChild("Configs"):WaitForChild("GimmickConfig"))
local MapProp = require(ReplicatedStorage:WaitForChild("ExampleGame"):WaitForChild("Shared"):WaitForChild("MapProp"))
local MapSetting =
	require(ReplicatedStorage:WaitForChild("ExampleGame"):WaitForChild("Shared"):WaitForChild("MapSetting"))
local MoveSim = require(ReplicatedStorage:WaitForChild("Core"):WaitForChild("Shared"):WaitForChild("MoveSim"))

local Ice, Water, Wind, Spring =
	GimmickConfig.IceFloor, GimmickConfig.WaterZone, GimmickConfig.ForceZone, GimmickConfig.Spring
local FLOOR_PROBE = GimmickConfig.Detection.FloorProbe

local touchable = OverlapParams.new() -- water, wind and springs only
touchable.FilterType = Enum.RaycastFilterType.Include
local propsOf: { [Instance]: { Instance } } = {} -- maps each touch part back to its tagged prop(s); see MapProp

local Module = {}

Module.Sources = { Ice.Tag, Water.Tag, Wind.Tag } -- gimmick tags that apply movement modifiers

function Module.Start()
	local watched: { [Instance]: RBXScriptConnection } = {} -- Models whose PrimaryPart may replicate later
	local function update()
		local parts: { Instance } = {}
		table.clear(propsOf)
		for _, gimmick in { Water, Wind, Spring } :: { any } do
			for _, prop in CollectionService:GetTagged(gimmick.Tag) do
				local part = MapProp.TouchPart(prop)
				if part then
					local props = propsOf[part] or {}
					propsOf[part] = props
					if not table.find(props, prop) then
						table.insert(props, prop)
					end
					table.insert(parts, part)
				end
			end
		end
		touchable.FilterDescendantsInstances = parts
	end
	local function added(prop: Instance)
		if prop:IsA("Model") and not watched[prop] then
			watched[prop] = prop:GetPropertyChangedSignal("PrimaryPart"):Connect(update)
		end
	end
	local function hasAnyGimmickTag(prop: Instance): boolean
		for _, gimmick in { Water, Wind, Spring } :: { any } do
			if prop:HasTag(gimmick.Tag) then
				return true
			end
		end
		return false
	end
	for _, gimmick in { Water, Wind, Spring } :: { any } do
		CollectionService:GetInstanceAddedSignal(gimmick.Tag):Connect(function(prop)
			added(prop)
			update()
		end)
		CollectionService:GetInstanceRemovedSignal(gimmick.Tag):Connect(function(prop)
			if watched[prop] and (not prop:IsDescendantOf(game) or not hasAnyGimmickTag(prop)) then
				watched[prop]:Disconnect()
				watched[prop] = nil
			end
			update()
		end)
		for _, prop in CollectionService:GetTagged(gimmick.Tag) do
			added(prop)
		end
	end
	update()
end

function Module.Read(found: MoveSim.Surroundings, character: Model, hitbox: CFrame, size: Vector3)
	local params = RaycastParams.new()
	params.FilterDescendantsInstances = { character }
	params.RespectCanCollide = true
	local floor = workspace:Raycast(hitbox.Position, -Vector3.yAxis * (size.Y / 2 + FLOOR_PROBE), params)
	local ice = if floor then MapProp.FindTagged(floor.Instance, Ice.Tag) else nil
	if ice then
		found.Traction = (MapSetting.Read(ice, Ice.Part, "TractionScale"))
	end
	for _, part in workspace:GetPartBoundsInBox(hitbox, size, touchable) do
		for _, prop in propsOf[part] or {} do
			if prop:HasTag(Water.Tag) then
				-- When water zones overlap, use the slowest SpeedScale so query order doesn't matter.
				local speedScale = (MapSetting.Read(prop, Water.Part, "SpeedScale"))
				if speedScale <= found.SpeedScale then
					found.SpeedScale = speedScale
					found.GravityScale = (MapSetting.Read(prop, Water.Part, "GravityScale"))
				end
			end
			if prop:HasTag(Wind.Tag) then
				found.Push += (MapSetting.Read(prop, Wind.Part, "Push"))
			end
			if prop:HasTag(Spring.Tag) then
				found.Spring = prop
				found.SpringSpeed = (MapSetting.Read(prop, Spring.Part, "LaunchSpeed"))
			end
		end
	end
end

return Module
