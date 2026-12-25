--!strict
-- Starts client-side predicted movement (MoveSim) for the local player.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local MoveSim = require(ReplicatedStorage:WaitForChild("Core"):WaitForChild("Shared"):WaitForChild("MoveSim"))
require(ReplicatedStorage:WaitForChild("ExampleGame"):WaitForChild("Shared"):WaitForChild("GameSetup"))

if MoveSim.IsEnabled() then
	MoveSim.Start()
end
