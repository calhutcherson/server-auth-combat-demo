--!strict
-- Assigns a character config, model, health, and kit session to a player (safe to call mid-round).
-- Cleans up any previous character state before swapping; custom character models replace player.Character.

local PhysicsService = game:GetService("PhysicsService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local MovementConfig = require(ReplicatedStorage.Core.Configs.MovementConfig)
local RoundConfig = require(ReplicatedStorage.ExampleGame.Configs.RoundConfig)
local Roster = require(ReplicatedStorage.ExampleGame.Shared.Roster)
local BasicAttack = require(ServerScriptService.ExampleGame.Combat.BasicAttack)
local CharacterBody = require(ServerScriptService.Core.CharacterBody)
local CharacterModels = require(ServerScriptService.ExampleGame.Presentation.CharacterModels)
local Emotes = require(ServerScriptService.ExampleGame.Presentation.Emotes)
local HitResolver = require(ServerScriptService.Core.HitResolver)
local KitSessions = require(ServerScriptService.Core.KitSessions)
local Revives = require(ServerScriptService.ExampleGame.Combat.Revives)
local SurvivorHealth = require(ServerScriptService.ExampleGame.Combat.SurvivorHealth)

local Attributes = RoundConfig.Attributes

local function ensureGroup(name: string)
	for _, g in PhysicsService:GetRegisteredCollisionGroups() do
		if g.name == name then
			return
		end
	end
	PhysicsService:RegisterCollisionGroup(name)
end

local bodyGroups = MovementConfig.BodyCollisionGroups
local lowGroup = MovementConfig.LowHitboxCollisionGroup
-- CharacterBody owns registration of Body/VentRoot/LowHitbox groups; Roles only adds combat/role-specific groups
-- and keeps LowHitbox non-collidable with them regardless of module load order.
ensureGroup("KillerOnly")
ensureGroup("IgnoreProjectile")
ensureGroup("Projectile")
ensureGroup(lowGroup)
PhysicsService:CollisionGroupSetCollidable("KillerOnly", bodyGroups.Killer.Body, false)
PhysicsService:CollisionGroupSetCollidable("KillerOnly", bodyGroups.Killer.VentRoot, false)
PhysicsService:CollisionGroupSetCollidable("KillerOnly", bodyGroups.Survivor.Body, true)
PhysicsService:CollisionGroupSetCollidable("KillerOnly", bodyGroups.Survivor.VentRoot, true)
PhysicsService:CollisionGroupSetCollidable("Projectile", "IgnoreProjectile", false)
PhysicsService:CollisionGroupSetCollidable("Projectile", "KillerOnly", false)
PhysicsService:CollisionGroupSetCollidable(lowGroup, "KillerOnly", false)
PhysicsService:CollisionGroupSetCollidable(lowGroup, "IgnoreProjectile", false)
PhysicsService:CollisionGroupSetCollidable(lowGroup, "Projectile", false)

local Roles = {}

-- Assigns character/role to player. Returns false without changes if config or living character is missing.
function Roles.Assign(player: Player, name: string): boolean
	local config = Roster.ConfigOf(name)
	local character = player.Character
	local body = character and CharacterBody.Get(character)
	if not config or not character or not body then
		return false
	end
	Emotes.Cancel(player)
	KitSessions.End(player, "replaced")
	BasicAttack.Unlock(player)
	Revives.Cancel(character)
	HitResolver.ClearStun(character)
	SurvivorHealth.Stop(character)
	body:Reset() -- clear modifiers and states from previous kit
	CharacterModels.Wear(player, name)
	character = player.Character :: Model
	body = CharacterBody.Get(character) :: CharacterBody.CharacterBody
	body:SetConfig(config)

	player:SetAttribute(Attributes.Role, config.Role)
	player:SetAttribute(Attributes.Outcome, nil)
	SurvivorHealth.Start(character, config)
	local kit = ServerScriptService.ExampleGame.Kits:FindFirstChild(name)
	KitSessions.Create(player, config, if kit then (require :: any)(kit) else nil)
	return true
end

return Roles
