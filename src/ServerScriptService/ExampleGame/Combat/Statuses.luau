--!strict
-- Shared timed status helpers for HunterKit.

local Players = game:GetService("Players")
local ServerScriptService = game:GetService("ServerScriptService")

local CharacterBody = require(ServerScriptService.Core.CharacterBody)
local KitSessions = require(ServerScriptService.Core.KitSessions)
local Tracker = require(ServerScriptService.Core.Tracker)
local TimedEffects = require(ServerScriptService.ExampleGame.Combat.TimedEffects)

type Body = CharacterBody.CharacterBody

local SHACKLED_EFFECT = "Shackled"
local SHACKLED_MODIFIER = "HunterKitShackled"
local SILENCED_EFFECT = "Silenced"
local SILENCED_SOURCE = "HunterKitSilenced"
local ROOTED_EFFECT = "NoEscapeRoot"
local ROOTED_MODIFIER = "HunterKitNoEscapeRoot"

local Statuses = {}

local HunterKit = {}
function HunterKit.Shackled(targetBody: Body, duration: number, speedScale: number, owner: Tracker.Tracker?)
	local character = targetBody.Character
	if not character.Parent or character:GetAttribute("StatusImmune") == true then
		return
	end
	local tracker = TimedEffects.Start(character, SHACKLED_EFFECT, duration, owner)
	targetBody:SetModifier(SHACKLED_MODIFIER, { SpeedScale = speedScale }, duration)
	tracker:OnClean(function()
		targetBody:RemoveModifier(SHACKLED_MODIFIER)
	end)
	TimedEffects.OnReduced(character, SHACKLED_EFFECT, function(newRemaining)
		targetBody:SetModifier(SHACKLED_MODIFIER, { SpeedScale = speedScale }, newRemaining)
	end)
end

function HunterKit.Silenced(targetCharacter: Model, duration: number, owner: Tracker.Tracker?)
	if not targetCharacter.Parent or targetCharacter:GetAttribute("StatusImmune") == true then
		return
	end
	local tracker = TimedEffects.Start(targetCharacter, SILENCED_EFFECT, duration, owner)
	local player = Players:GetPlayerFromCharacter(targetCharacter)
	local victimSession = if player then KitSessions.Get(player) else nil
	if victimSession then
		victimSession:Silence(duration, SILENCED_SOURCE)
		tracker:OnClean(function()
			victimSession:ClearSilence(SILENCED_SOURCE)
		end)
		TimedEffects.OnReduced(targetCharacter, SILENCED_EFFECT, function(newRemaining)
			victimSession:ClearSilence(SILENCED_SOURCE)
			victimSession:Silence(newRemaining, SILENCED_SOURCE)
		end)
	end
end

function HunterKit.Rooted(targetBody: Body, duration: number, owner: Tracker.Tracker?)
	local character = targetBody.Character
	if not character.Parent or character:GetAttribute("StatusImmune") == true then
		return
	end
	local tracker = TimedEffects.Start(character, ROOTED_EFFECT, duration, owner)
	targetBody:SetModifier(ROOTED_MODIFIER, { Rooted = true }, duration)
	tracker:OnClean(function()
		targetBody:RemoveModifier(ROOTED_MODIFIER)
	end)
	TimedEffects.OnReduced(character, ROOTED_EFFECT, function(newRemaining)
		targetBody:SetModifier(ROOTED_MODIFIER, { Rooted = true }, newRemaining)
	end)
end
Statuses.HunterKit = HunterKit

return Statuses
