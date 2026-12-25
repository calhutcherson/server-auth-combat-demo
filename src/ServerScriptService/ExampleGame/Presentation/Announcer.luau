--!strict
-- Broadcasts one-off events to clients for VFX/SFX and plays replicated animations on the server.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local AnimationPlayer = require(ReplicatedStorage.Core.Shared.AnimationPlayer)
local MoveSim = require(ReplicatedStorage.Core.Shared.MoveSim)
local Remotes = require(ServerScriptService.ExampleGame.Systems.Remotes)

local shared: { [string]: RemoteEvent } = { Movement = Remotes.MovementEvent, Combat = Remotes.CombatEvent }

local Announcer = {}

-- group is "Movement", "Combat", or a kit name; moment is a key in AnimationConfig.
function Announcer.Announce(character: Model, group: string, moment: string)
	if shared[group] then
		shared[group]:FireAllClients(character, moment)
	else
		Remotes.KitEvent:FireAllClients(character, group, moment)
	end
	if not MoveSim.KitOf(moment) then -- MoveSim already played the animation
		AnimationPlayer.Play(character, group, moment)
	end
end

-- Sends VFX/SFX event to a single player without playing an animation.
function Announcer.Tell(player: Player, group: string, moment: string)
	Remotes.KitEvent:FireClient(player, player.Character, group, moment)
end

return Announcer
