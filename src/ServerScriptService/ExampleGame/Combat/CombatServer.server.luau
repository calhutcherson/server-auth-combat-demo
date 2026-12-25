--!strict
-- Routes client combat input to kit handlers, Revives, and BasicAttack.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local MoveSim = require(ReplicatedStorage.Core.Shared.MoveSim)
local BasicAttack = require(ServerScriptService.ExampleGame.Combat.BasicAttack)
local KitSessions = require(ServerScriptService.Core.KitSessions)
local Remotes = require(ServerScriptService.ExampleGame.Systems.Remotes)
local Revives = require(ServerScriptService.ExampleGame.Combat.Revives)

local remote = Remotes.CombatInput
remote.OnServerEvent:Connect(function(player: Player, input: unknown, pressed: unknown)
	local character = player.Character
	if type(pressed) ~= "boolean" or not character then
		return
	end
	if input == "Revive" then -- kits can intercept this key for custom interactions
		if pressed and KitSessions.OfferInput(player, input, pressed) then
			return
		elseif pressed then
			Revives.Begin(character)
		else
			Revives.Cancel(character)
		end
	end
end)

-- MoveSim handles input and cooldown gating for BasicAttack.
MoveSim.OnEvent(function(event)
	if event.Input ~= "BasicAttack" or not event.Pressed then
		return
	elseif not KitSessions.OfferInput(event.Player, event.Input, true) then -- kits handle BasicAttack input for Survivors
		BasicAttack.Request(event.Player, event.Held)
	end
end)
