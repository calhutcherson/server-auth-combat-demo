--!strict
-- Plays local movement animations immediately without waiting for server replication; see MovementAnimations.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("ExampleGame"):WaitForChild("Shared")
local MovementAnimations = require(Shared:WaitForChild("MovementAnimations"))
local MoveSim = require(ReplicatedStorage:WaitForChild("Core"):WaitForChild("Shared"):WaitForChild("MoveSim"))

if MoveSim.IsEnabled() then
	MovementAnimations.Start(function()
		local character = Players.LocalPlayer.Character
		return if character then { character } else {}
	end)
end
