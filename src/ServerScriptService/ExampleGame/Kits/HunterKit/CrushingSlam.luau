--!strict
-- Crushing Slam: Hunter freezes during a 0.55s windup, slams for a 10-stud shockwave dealing 20 damage,
-- Shackled 1 (2s), and highlighting hit survivors for 2.5s, followed by 0.45s endlag.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local HunterKit = require(ReplicatedStorage.ExampleGame.Configs.Characters.HunterKit)
local Rewind = require(ReplicatedStorage.Core.Shared.Rewind)
local CharacterBody = require(ServerScriptService.Core.CharacterBody)
local HitResolver = require(ServerScriptService.Core.HitResolver)
local KitSessions = require(ServerScriptService.Core.KitSessions)
local AuraReveal = require(ServerScriptService.ExampleGame.Presentation.AuraReveal)
local KitTools = require(ServerScriptService.ExampleGame.Combat.KitTools)
local Status = require(ServerScriptService.ExampleGame.Combat.Statuses).HunterKit

local ID, FREEZE_STATE = "CrushingSlam", "HunterFreeze"
local Config = HunterKit.Abilities.CrushingSlam
local FLAT = Vector3.new(1, 0, 1)

type Session = KitSessions.Session
type Body = CharacterBody.CharacterBody

local CrushingSlam = {}

function CrushingSlam.Use(session: Session, slot: number)
	local body = session.Data.Body :: Body
	local character = session.Data.Character :: Model
	local ability = session:BeginAbility(slot)
	if not ability then
		return
	end
	if not KitTools.EnterState(body, FREEZE_STATE, ability.Tracker) then
		session:EndAbility(ability, "interrupted")
		return
	end

	KitTools.Announce(character, "HunterKit", ID)

	ability.Tracker:Delay(Config.Windup, function()
		if not character.Parent then
			session:EndAbility(ability, "interrupted")
			return
		end

		local origin = body.Root.Position
		local revealed = {}
		local hitAny = false

		for _, survivor in KitTools.Survivors() do
			local seenPos = Rewind.Seen(session.Player, survivor.Root).Position
			local flatDist = ((seenPos - origin) * FLAT).Magnitude
			if
				flatDist <= Config.Radius
				and math.abs(seenPos.Y - origin.Y) <= 6
				and KitTools.IsClear(origin, seenPos)
			then
				local res = HitResolver.Damage({
					Target = survivor.Character,
					Amount = Config.Damage,
					Tags = { "Melee" },
					Source = character,
					Ability = ID,
				})
				if res.Applied then
					hitAny = true
					Status.Shackled(
						survivor,
						Config.ShackledDuration,
						HunterKit.Abilities.BloomingVine.ShackledSpeedScale,
						session.Tracker
					)
					table.insert(revealed, survivor.Character)
				end
			end
		end

		if #revealed > 0 then
			AuraReveal.Reveal({ session.Player }, revealed, Config.HighlightDuration)
		end

		ability.Tracker:Delay(Config.Endlag, function()
			session:EndAbility(ability, if hitAny then "hit" else "missed")
		end)
	end)
end

return CrushingSlam
