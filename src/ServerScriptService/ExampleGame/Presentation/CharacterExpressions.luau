--!strict
-- Dynamic facial expressions for character models that have a Faces folder and Face.SurfaceGui.ImageLabel.
-- Priority: Dead/Downed > DamageTaken > Emote > Working > Injured (<= 50% HP) > Normal.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local CombatConfig = require(ReplicatedStorage.Core.Configs.CombatConfig)
local EmoteConfig = require(ReplicatedStorage.ExampleGame.Configs.EmoteConfig)
local HitResolver = require(ServerScriptService.Core.HitResolver)
local Tracker = require(ServerScriptService.Core.Tracker)

local Attributes = CombatConfig.Attributes
local DAMAGE_FLASH_DURATION = 0.8
local INJURED_HEALTH_RATIO = 0.5

local CharacterExpressions = {}

local function formatAssetId(value: unknown): string?
	if type(value) == "number" and value > 0 then
		return `rbxassetid://{value}`
	elseif type(value) == "string" and value ~= "" then
		if string.find(value, "^rbxassetid://") then
			return value
		elseif tonumber(value) then
			return `rbxassetid://{value}`
		end
		return value
	end
	return nil
end

local function findFaceImage(character: Model): ImageLabel?
	local facePart = character:FindFirstChild("Face")
	if not facePart then
		return nil
	end
	local gui = facePart:FindFirstChildOfClass("SurfaceGui")
	if not gui then
		return nil
	end
	local named = gui:FindFirstChild("Face")
	if named and named:IsA("ImageLabel") then
		return named
	end
	return gui:FindFirstChildOfClass("ImageLabel")
end

local function readFaceMap(character: Model): { [string]: string }?
	local folder = character:FindFirstChild("Faces")
	if not folder then
		return nil
	end
	local map: { [string]: string } = {}
	for _, child in folder:GetChildren() do
		if child:IsA("IntValue") or child:IsA("NumberValue") or child:IsA("StringValue") then
			local id = formatAssetId(child.Value)
			if id then
				map[child.Name] = id
			end
		elseif child:IsA("Decal") or child:IsA("Texture") then
			local id = formatAssetId(child.Texture)
			if id then
				map[child.Name] = id
			end
		elseif child:IsA("ImageLabel") or child:IsA("ImageButton") then
			local id = formatAssetId(child.Image)
			if id then
				map[child.Name] = id
			end
		end
	end
	return if next(map) then map else nil
end

-- Attaches dynamic expression listeners to a character model if it has Faces and a Face SurfaceGui.
function CharacterExpressions.Attach(character: Model)
	local image = findFaceImage(character)
	local faces = readFaceMap(character)
	if not image or not faces then
		return
	end

	local tracker = Tracker.new()
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local damageUntil = 0

	local function pickExpression(): string?
		local lifeState = character:GetAttribute(Attributes.LifeState)
		if lifeState == "Eliminated" or lifeState == "Downed" or (humanoid and humanoid.Health <= 0) then
			return faces.Dead or faces.Injured or faces.Normal
		end
		if os.clock() < damageUntil and faces.DamageTaken then
			return faces.DamageTaken :: string?
		end
		if character:GetAttribute(EmoteConfig.Attribute) and faces.Emote then
			return faces.Emote :: string?
		end
		if character:GetAttribute("Working") and faces.Working then
			return faces.Working :: string?
		end
		local hp = character:GetAttribute(Attributes.Health)
		local maxHp = character:GetAttribute(Attributes.MaxHealth)
		if type(hp) == "number" and type(maxHp) == "number" and maxHp > 0 and hp <= maxHp * INJURED_HEALTH_RATIO then
			return faces.Injured or faces.Normal
		end
		return faces.Normal
	end

	local function refresh()
		local nextImage = pickExpression()
		if nextImage and image.Image ~= nextImage then
			image.Image = nextImage
		end
	end

	for _, attr in { Attributes.Health, Attributes.MaxHealth, Attributes.LifeState, EmoteConfig.Attribute, "Working" } do
		tracker:TrackConnection(character:GetAttributeChangedSignal(attr):Connect(refresh))
	end
	if humanoid then
		tracker:TrackConnection(humanoid.Died:Connect(refresh))
	end
	tracker:TrackConnection(HitResolver.OnDamaged(function()
		damageUntil = os.clock() + DAMAGE_FLASH_DURATION
		refresh()
		tracker:Delay(DAMAGE_FLASH_DURATION + 0.05, refresh)
	end, character))

	tracker:TrackConnection(character.Destroying:Connect(function()
		tracker:Clean()
	end))

	refresh()
end

return CharacterExpressions
