--!strict
-- Server-side character cloaking: hides BaseParts, nametags, and particle/light effects while caching originals in attributes.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local KitToolConfig = require(ReplicatedStorage.ExampleGame.Configs.KitToolConfig)
local SHOWN, NAME_TAG, EFFECT = KitToolConfig.ShownTransparency, KitToolConfig.ShownNameTag, KitToolConfig.ShownEffect
-- Visual effect classes hidden alongside parts so custom models don't leak position while cloaked.
local EFFECTS =
	{ "ParticleEmitter", "Beam", "Trail", "Light", "Fire", "Smoke", "Sparkles", "Highlight", "LayerCollector" }

local Cloak = {}

local function isEffect(item: Instance): boolean
	for _, class in EFFECTS do
		if item:IsA(class) then
			return true
		end
	end
	return false
end

function Cloak.HideOne(item: Instance, transparency: number?)
	if (item:IsA("BasePart") or item:IsA("Decal")) and not item:GetAttribute(SHOWN) then
		item:SetAttribute(SHOWN, item.Transparency)
		item.Transparency = math.max(item.Transparency, transparency or 1)
	elseif item:IsA("Humanoid") and not item:GetAttribute(NAME_TAG) then
		item:SetAttribute(NAME_TAG, item.DisplayDistanceType.Name)
		item.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
	elseif not transparency and isEffect(item) and (item :: any).Enabled then
		item:SetAttribute(EFFECT, true);
		(item :: any).Enabled = false
	end
end

function Cloak.Hide(character: Model, transparency: number?)
	for _, item in character:GetDescendants() do
		Cloak.HideOne(item, transparency)
	end
end

-- Restores original visibility on a cloaked character (no-op if not cloaked).
function Cloak.Show(character: Model)
	for _, item in character:GetDescendants() do
		local shown = item:GetAttribute(SHOWN) :: number?
		local nameTag = item:GetAttribute(NAME_TAG) :: string?
		if shown and (item:IsA("BasePart") or item:IsA("Decal")) then
			item.Transparency = shown
			item:SetAttribute(SHOWN, nil)
		elseif nameTag and item:IsA("Humanoid") then
			item.DisplayDistanceType = (Enum.HumanoidDisplayDistanceType :: any)[nameTag]
			item:SetAttribute(NAME_TAG, nil)
		elseif item:GetAttribute(EFFECT) then
			item:SetAttribute(EFFECT, nil);
			(item :: any).Enabled = true
		end
	end
end

return Cloak
