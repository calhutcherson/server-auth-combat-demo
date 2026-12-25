--!strict
-- Toll Of The Bells: after every kill by Hunter, a bell chimes and highlights all survivors for 4.5s.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local HunterKit = require(ReplicatedStorage.ExampleGame.Configs.Characters.HunterKit)
local HitResolver = require(ServerScriptService.Core.HitResolver)
local KitSessions = require(ServerScriptService.Core.KitSessions)
local AuraReveal = require(ServerScriptService.ExampleGame.Presentation.AuraReveal)
local KitTools = require(ServerScriptService.ExampleGame.Combat.KitTools)
local SurvivorHealth = require(ServerScriptService.ExampleGame.Combat.SurvivorHealth)

local Config = HunterKit.Passives.TollOfTheBells

type Session = KitSessions.Session

local TollOfTheBells = {}

function TollOfTheBells.Start(session: Session)
	local character = session.Data.Character :: Model
	session.Tracker:TrackConnection(HitResolver.OnDamaged(function(context)
		if context.Amount <= 0 or context.Source ~= character then
			return
		end
		if not SurvivorHealth.IsSurvivor(context.Target) then
			return
		end
		if SurvivorHealth.StateOf(context.Target) ~= "Eliminated" then
			return
		end

		KitTools.Announce(character, "HunterKit", "TollOfTheBells")
		local targets = {}
		for _, survivor in KitTools.Survivors() do
			if SurvivorHealth.IsAlive(survivor.Character) then
				table.insert(targets, survivor.Character)
			end
		end
		if #targets > 0 then
			AuraReveal.Reveal({ session.Player }, targets, Config.HighlightDuration)
		end
	end))
end

return TollOfTheBells
