--!strict
-- Broadcasts movement animations for all characters (including clones); see MovementAnimations.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local MovementAnimations = require(ReplicatedStorage.ExampleGame.Shared.MovementAnimations)
local MoveSim = require(ReplicatedStorage.Core.Shared.MoveSim)
local CharacterBody = require(ServerScriptService.Core.CharacterBody)

if MoveSim.IsEnabled() then
	MovementAnimations.Start(CharacterBody.GetAllCharacters)
end
