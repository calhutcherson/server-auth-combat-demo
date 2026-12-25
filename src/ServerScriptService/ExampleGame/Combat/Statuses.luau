--!strict
-- Shared timed status helpers for HunterKit.

local Players = game:GetService("Players")
local ServerScriptService = game:GetService("ServerScriptService")

local CharacterBody = require(ServerScriptService.Core.CharacterBody)
local KitSessions = require(ServerScriptService.Core.KitSessions)
local Tracker = require(ServerScriptService.Core.Tracker)
local TimedEffects = require(ServerScriptService.ExampleGame.Combat.TimedEffects)

type Body = CharacterBody.CharacterBody

local Statuses = {}

local HunterKit = {}
function HunterKit.Shackled(targetBody: Body, duration: number, speedScale: number, owner: Tracker.Tracker)
	if not targetBody.Character.Parent then
		return
	end
	TimedEffects.Start(targetBody.Character, "Shackled", duration, owner)
	targetBody:SetModifier("HunterKitShackled", { SpeedScale = speedScale }, duration)
end

function HunterKit.Silenced(targetCharacter: Model, duration: number, owner: Tracker.Tracker)
	if not targetCharacter.Parent then
		return
	end
	TimedEffects.Start(targetCharacter, "Silenced", duration, owner)
	local player = Players:GetPlayerFromCharacter(targetCharacter)
	local victimSession = if player then KitSessions.Get(player) else nil
	if victimSession then
		victimSession:Silence(duration)
	end
end

function HunterKit.Rooted(targetBody: Body, duration: number, owner: Tracker.Tracker)
	if not targetBody.Character.Parent then
		return
	end
	TimedEffects.Start(targetBody.Character, "NoEscapeRoot", duration, owner)
	targetBody:SetModifier("HunterKitNoEscapeRoot", { Rooted = true }, duration)
end
Statuses.HunterKit = HunterKit

return Statuses
