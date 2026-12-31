--!strict
-- Registers this game's character configs, animations, and map surroundings with MoveSim and AnimationPlayer.
-- Required by both client and server before MoveSim.Start so both sides share identical definitions (see MoveSimClient and MovementServer).

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

if not RunService:IsServer() and not game:IsLoaded() then
	game.Loaded:Wait() -- ensure all character configs are replicated before reading
end

local Shared = ReplicatedStorage:WaitForChild("ExampleGame"):WaitForChild("Shared")
local MapSurroundings = require(Shared:WaitForChild("MapSurroundings"))
local MoveSim = require(ReplicatedStorage:WaitForChild("Core"):WaitForChild("Shared"):WaitForChild("MoveSim"))
require(Shared:WaitForChild("AnimationSlots"))

for _, module in ReplicatedStorage.ExampleGame.Configs.Characters:GetChildren() do
	MoveSim.Register(module.Name, (require :: any)(module))
end
MoveSim.AddSurroundings(MapSurroundings :: any)
MoveSim.Lock()

return true
