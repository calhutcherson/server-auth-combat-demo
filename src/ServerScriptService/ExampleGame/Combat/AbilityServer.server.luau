--!strict
-- Passes ability keys from clients to their kit sessions, which decide what happens.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local MoveSim = require(ReplicatedStorage.Core.Shared.MoveSim)
local KitSessions = require(ServerScriptService.Core.KitSessions)
local Remotes = require(ServerScriptService.ExampleGame.Systems.Remotes)

local function onInput(player: Player, input: unknown, pressed: unknown)
	if type(input) ~= "string" or type(pressed) ~= "boolean" then
		return
	end
	local slot = tonumber(string.match(input, "^Ability(%d)$"))
	if slot and pressed then
		KitSessions.RequestActivate(player, slot)
	elseif slot then
		KitSessions.RequestRelease(player, slot)
	end
end
Remotes.AbilityInput.OnServerEvent:Connect(function(player: Player, input: unknown, pressed: unknown)
	-- Keys managed by MoveSim are only processed via MoveSim events.
	if type(input) == "string" and not (MoveSim.IsEnabled() and MoveSim.Reads(input)) then
		onInput(player, input, pressed)
	end
end)

if MoveSim.IsEnabled() then -- MoveSim reads these keys itself
	MoveSim.OnEvent(function(event)
		onInput(event.Player, event.Input, event.Pressed)
	end)
end
