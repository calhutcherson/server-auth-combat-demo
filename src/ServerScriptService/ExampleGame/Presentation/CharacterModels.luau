--!strict
-- Swaps character rigs/skins from ReplicatedStorage.CharacterModels (Skin > Character > default avatar).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local MovementConfig = require(ReplicatedStorage.Core.Configs.MovementConfig)
local Hitbox = require(ReplicatedStorage.Core.Shared.Hitbox)
local Roster = require(ReplicatedStorage.ExampleGame.Shared.Roster)
local Skins = require(ReplicatedStorage.ExampleGame.Shared.Skins)
local CharacterBody = require(ServerScriptService.Core.CharacterBody)
local CharacterExpressions = require(ServerScriptService.ExampleGame.Presentation.CharacterExpressions)
local Cloak = require(ServerScriptService.ExampleGame.Combat.Cloak)

local FOLDER = "CharacterModels"
local ANIMATE = "Animate"
local SWAPPED_IN = MovementConfig.Attributes.SwappedIn
local RETRY_TIME = 5 -- seconds between attempts to get the standard animations
local FLAT = Vector3.new(1, 0, 1)
-- Runtime attributes/children added by CharacterBody (preserved across model swaps).
local BODY_PARTS = {
	BodyAttachment = true,
	BodyForce = true,
	BodyDrift = true,
	BodyLaunch = true,
	MoveRules = true,
	MoveEffects = true,
	MoveGates = true,
	MoveState = true,
}

type SwapListener = (player: Player, old: Model, new: Model) -> ()

local playing: { [Player]: { name: string, skin: string? } } = {} -- selected character/skin per player (even when using default avatar)
local avatars: { [Player]: Model } = {} -- cached default avatars while wearing custom models
local madeFrom: { [Model]: Model } = setmetatable({}, { __mode = "k" }) :: any -- maps custom character models back to their source template
local animates: { [Enum.HumanoidRigType]: Instance } = {}
local listeners: { SwapListener } = {}
local warned: { [Instance]: true } = setmetatable({}, { __mode = "k" }) :: any

local CharacterModels = {}

-- Validates that a template model has a Humanoid and HumanoidRootPart.
local function isUsable(model: Instance): boolean
	local root = model:FindFirstChild("HumanoidRootPart")
	if model:IsA("Model") and model:FindFirstChildOfClass("Humanoid") and root and root:IsA("BasePart") then
		return true
	elseif not warned[model] then
		warned[model] = true
		warn(
			`[CharacterModels] {model:GetFullName()} is not a Model with a Humanoid and a HumanoidRootPart, so it is not used`
		)
	end
	return false
end

-- Looks up the model template for a character and optional skin (nil if none exists).
local function templateFor(name: string, skin: string?): Model?
	local folder = ReplicatedStorage:FindFirstChild(FOLDER)
	local base: Model? = nil
	for _, item in if folder then folder:GetChildren() else {} do
		if item.Name ~= name then
			continue
		end
		local ofSkin = if skin then item:FindFirstChild(skin) else nil
		if ofSkin and ofSkin:IsA("Model") and isUsable(ofSkin) then
			return ofSkin
		elseif not base and not item:IsA("Folder") and isUsable(item) then
			base = item :: Model
		end
	end
	return base
end

local function cloneOf(model: Model): Model
	local wasArchivable = model.Archivable
	model.Archivable = true
	local copy = model:Clone()
	model.Archivable = wasArchivable
	return copy
end

-- Returns a clean clone of the character model without CharacterBody or kit additions.
function CharacterModels.CleanCopy(character: Model): Model
	local copy = cloneOf(character)
	Cloak.Show(copy) -- ensure cloaked parts are visible on the clean copy
	for _, item in copy:GetDescendants() do
		local part1 = item:IsA("NoCollisionConstraint") and item.Part1
		if
			BODY_PARTS[item.Name] or (item:IsA("NoCollisionConstraint") and not (part1 and part1:IsDescendantOf(copy)))
		then
			item:Destroy()
		elseif item:IsA("BasePart") then
			item.CollisionGroup = "Default"
		end
	end
	for _, instance in { copy, copy:FindFirstChild("HumanoidRootPart") } :: { Instance } do
		for attribute in instance:GetAttributes() do
			instance:SetAttribute(attribute, nil)
		end
		for _, tag in instance:GetTags() do
			instance:RemoveTag(tag)
		end
	end
	local humanoid = copy:FindFirstChildOfClass("Humanoid")
	local body = CharacterBody.Get(character)
	if humanoid then
		humanoid.PlatformStand = false
		humanoid.AutoRotate = true
		humanoid.HipHeight = if body then body:GetStandingHipHeight() else humanoid.HipHeight
	end
	return copy
end

-- Clones a template model and transfers the player's identity/rig basics (or nil avatar for dummies).
local function build(template: Model, avatar: Model?): Model
	local model = cloneOf(template)
	for _, item in model:GetChildren() do
		if item:IsA("Model") and item:FindFirstChildOfClass("Humanoid") then
			item:Destroy() -- strip nested character rigs from skin templates
		end
	end
	local humanoid = model:FindFirstChildOfClass("Humanoid") :: Humanoid
	humanoid.Name = "Humanoid"
	if not humanoid:FindFirstChildOfClass("Animator") then
		Instance.new("Animator").Parent = humanoid
	end
	local hasNeck = false
	for _, item in model:GetDescendants() do
		if item:IsA("BasePart") then
			item.Anchored = false
			item.CollisionGroup = "Default"
		elseif item.Name == "Neck" and (item:IsA("JointInstance") or item:IsA("Constraint")) then
			hasNeck = true
		end
	end
	humanoid.RequiresNeck = humanoid.RequiresNeck and hasNeck -- avoid instant death if template lacks a Neck joint
	model.PrimaryPart = model:FindFirstChild("HumanoidRootPart") :: BasePart

	local theirs = if avatar then avatar:FindFirstChildOfClass("Humanoid") else nil
	if theirs then
		humanoid.DisplayName = theirs.DisplayName
		humanoid.DisplayDistanceType = theirs.DisplayDistanceType
		humanoid.NameDisplayDistance = theirs.NameDisplayDistance
		humanoid.HealthDisplayDistance = theirs.HealthDisplayDistance
		humanoid.HealthDisplayType = theirs.HealthDisplayType
		humanoid.NameOcclusion = theirs.NameOcclusion
		humanoid.MaxSlopeAngle = theirs.MaxSlopeAngle
		humanoid.AutoJumpEnabled = theirs.AutoJumpEnabled
	end
	local animate = model:FindFirstChild(ANIMATE)
	if not (animate and animate:IsA("ModuleScript")) then
		if animate then
			animate:Destroy() -- remove client-owned Animate scripts; server authority handles movement
		end
		local standard = animates[humanoid.RigType]
		if standard then
			standard:Clone().Parent = model
		end
	end
	for _, item in if avatar then avatar:GetChildren() else {} do -- copy any other default character scripts
		if item:IsA("BaseScript") and not model:FindFirstChild(item.Name) then
			item:Clone().Parent = model
		end
	end
	return model
end

-- Swaps player.Character to the new model at the same position and facing direction.
local function swap(player: Player, body: CharacterBody.CharacterBody, new: Model)
	local old = body.Character
	local humanoid = new:FindFirstChildOfClass("Humanoid") :: Humanoid
	local root = new:FindFirstChild("HumanoidRootPart") :: BasePart
	local hitbox, size = body:GetHitbox()
	local look = body.Root.CFrame.LookVector * FLAT
	local velocity = body.Root.AssemblyLinearVelocity
	local spot = CFrame.lookAlong(
		Vector3.new(body.Root.Position.X, hitbox.Position.Y - size.Y / 2, body.Root.Position.Z),
		if look.Magnitude > 0 then look.Unit else -Vector3.zAxis
	)
	new:PivotTo(spot) -- align new root so feet stay at the old hitbox floor
	local newHitbox, newSize = Hitbox.Get(new, humanoid, root, false)
	new:PivotTo(spot + Vector3.yAxis * (root.Position.Y - (newHitbox.Position.Y - newSize.Y / 2)))

	new.Name = player.Name
	new:SetAttribute(SWAPPED_IN, true)
	player.Character = new
	new.Parent = workspace
	root.AssemblyLinearVelocity = velocity
	body:HandOver(new)
	CharacterExpressions.Attach(new)
	for _, listener in listeners do
		task.spawn(listener, player, old, new)
	end
	old:Destroy()
end

-- Applies the player's selected character/skin model if not already wearing it.
local function dress(player: Player)
	local current = playing[player]
	local character = player.Character
	local body = character and CharacterBody.Get(character)
	local template = templateFor(current.name, current.skin)
	if character and body and madeFrom[character] ~= template then
		if not avatars[player] then -- keep existing cached avatar on respawn since the new avatar may still be loading
			avatars[player] = CharacterModels.CleanCopy(character)
		end
		if template then
			local model = build(template, avatars[player])
			madeFrom[model] = template
			Skins.Mark(model, current.name, current.skin)
			swap(player, body, model)
		else
			local avatar = avatars[player]
			avatars[player] = nil
			swap(player, body, avatar)
		end
	end
	Skins.Mark(player, current.name, current.skin)
	if player.Character then
		Skins.Mark(player.Character, current.name, current.skin)
	end
end

-- Builds a standalone character model for a test dummy (nil if no template exists).
function CharacterModels.BuildDummy(name: string, skin: string?): Model?
	local template = templateFor(name, skin)
	if not template then
		return nil
	end
	local model = build(template, nil)
	model.Name = `Dummy_{name}`
	return model
end

-- Equips a character model/skin for the player. May replace player.Character, so re-read player.Character afterward.
function CharacterModels.Wear(player: Player, name: string)
	playing[player] = { name = name, skin = Roster.SkinFor(player, name) }
	dress(player)
end

-- Re-applies the player's active character/skin after respawning into their default avatar.
function CharacterModels.WearAgain(player: Player)
	if playing[player] then
		dress(player)
	end
end

-- Restores the player's default Roblox avatar (e.g. when returning to the lobby after a round).
function CharacterModels.Restore(player: Player)
	playing[player] = nil
	local character = player.Character
	local body = character and CharacterBody.Get(character)
	local avatar = avatars[player]
	avatars[player] = nil
	Skins.Mark(player)
	if character then
		Skins.Mark(character)
	end
	if avatar and character and body and madeFrom[character] then
		swap(player, body, avatar)
	elseif avatar then
		avatar:Destroy() -- character is dead; respawn will recreate the default avatar
	end
end

-- Returns true if the character is a swapped-in custom model rather than a freshly spawned avatar.
function CharacterModels.IsSwappedIn(character: Model): boolean
	return character:GetAttribute(SWAPPED_IN) == true
end

-- Registers a listener invoked after a model swap completes (before the old model is destroyed).
function CharacterModels.OnSwapped(listener: SwapListener)
	table.insert(listeners, listener)
end

Players.PlayerRemoving:Connect(function(player)
	playing[player] = nil
	local avatar = avatars[player]
	avatars[player] = nil
	if avatar then
		avatar:Destroy()
	end
end)

-- Server Authority requires Roblox's default Animate script, copied from a generated rig.
for _, rigType in { Enum.HumanoidRigType.R6, Enum.HumanoidRigType.R15 } do
	task.spawn(function()
		while not animates[rigType] do
			local ok, model = pcall(function()
				return Players:CreateHumanoidModelFromDescriptionAsync(Instance.new("HumanoidDescription"), rigType)
			end)
			local animate = ok and model:FindFirstChild(ANIMATE)
			if animate then
				animate.Parent = nil
				animates[rigType] = animate
			end
			if ok then
				model:Destroy()
			end
			if not animate then
				task.wait(RETRY_TIME)
			end
		end
	end)
end

return CharacterModels
