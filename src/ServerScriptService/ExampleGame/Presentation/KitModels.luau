--!strict
-- Welds custom visuals from ReplicatedStorage.KitModels onto invisible kit collision parts (scripts stripped).

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local RoundConfig = require(ReplicatedStorage.ExampleGame.Configs.RoundConfig)
local Visibility = require(ServerScriptService.ExampleGame.Presentation.Visibility)

local FOLDER = "KitModels"
local FIT = "FitToPart"
local LOOK = "Look"
local CHARACTER, SKIN = RoundConfig.Attributes.Character, RoundConfig.Attributes.EquippedSkin

type Look = { model: PVInstance, show: (() -> ())? } -- restore callback while hidden

local looks: { [BasePart]: Look } = setmetatable({}, { __mode = "k" }) :: any -- keyed by collision part
local warned: { [Instance]: true } = setmetatable({}, { __mode = "k" }) :: any

local KitModels = {}

local function objectIn(folder: Instance?, name: string): PVInstance?
	for _, item in if folder then folder:GetChildren() else {} do
		if item.Name == name and (item:IsA("Model") or item:IsA("BasePart")) then
			if item:IsA("BasePart") or item:FindFirstChildWhichIsA("BasePart", true) then
				return item
			elseif not warned[item] then
				warned[item] = true
				warn(`[KitModels] {item:GetFullName()} has no parts, so it is not used`)
			end
		end
	end
	return nil
end

local function folderIn(parent: Instance?, name: unknown): Instance?
	for _, item in if parent and type(name) == "string" then parent:GetChildren() else {} do
		if item.Name == name and item:IsA("Folder") then
			return item
		end
	end
	return nil
end

-- Finds the custom model template for a wearer and object name, or nil if none exists.
function KitModels.Find(wearer: Instance?, name: string): PVInstance?
	local all = ReplicatedStorage:FindFirstChild(FOLDER)
	if not all or not wearer then
		return nil
	end
	local own = folderIn(all, wearer:GetAttribute(CHARACTER))
	return objectIn(folderIn(own, wearer:GetAttribute(SKIN)), name) or objectIn(own, name)
end

local function fit(model: PVInstance, size: Vector3)
	if model:IsA("BasePart") then
		model.Size = size
	elseif model:IsA("Model") then
		local extents = model:GetExtentsSize()
		local longest = math.max(extents.X, extents.Y, extents.Z)
		if longest > 0 then
			model:ScaleTo(model:GetScale() * math.max(size.X, size.Y, size.Z) / longest)
		end
	end
end

-- Attaches a matching custom/skin model onto a collision part (call once after positioning and sizing the part).
-- Move the part via CFrame afterward so the welded model follows; `turned` adjusts orientation if needed.
function KitModels.Dress(part: BasePart, wearer: Instance?, name: string, turned: CFrame?)
	local template = KitModels.Find(wearer, name)
	if not template then
		return
	end
	local at = turned or CFrame.identity
	local model = template:Clone()
	model.Name = LOOK
	if template:GetAttribute(FIT) == true then
		fit(model, at.Rotation:Inverse():VectorToWorldSpace(part.Size):Abs())
	end
	model:PivotTo(part.CFrame * at)

	local items = model:GetDescendants()
	table.insert(items, model)
	local held: { [Instance]: true } = {} -- parts already rigged by internal joints (preserved for animation)
	for _, item in items do
		if item:IsA("LuaSourceContainer") then
			item:Destroy()
		elseif item:IsA("JointInstance") and item.Part0 and item.Part1 then
			held[item.Part1 :: Instance] = true
		end
	end
	for _, item in items do
		if not item:IsA("BasePart") then
			continue
		end
		item.Anchored = false
		item.CanCollide = false
		item.CanTouch = false
		item.CanQuery = false
		item.Massless = true
		if not held[item] then
			local weld = Instance.new("Weld")
			weld.Name = "ToPart"
			weld.Part0 = part
			weld.Part1 = item
			weld.C0 = part.CFrame:ToObjectSpace(item.CFrame)
			weld.Parent = item
		end
	end
	model.Parent = part
	part.Transparency = 1
	looks[part] = { model = model, show = nil }
end

-- Toggles visibility of a collision part or its attached custom model.
function KitModels.SetShown(part: BasePart, isShown: boolean)
	local look = looks[part]
	if not look then
		part.Transparency = if isShown then 0 else 1
	elseif isShown and look.show then
		look.show()
		look.show = nil
	elseif not isShown and not look.show then
		look.show = Visibility.Hide(look.model)
	end
end

return KitModels
