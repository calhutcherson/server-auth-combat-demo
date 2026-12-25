--!strict
-- Blooming Vine: Hunter slows by 55% during a 0.45s windup, then lashes forward 15 studs,
-- dealing 15 damage, pulling hit survivors closer, and applying Shackled 1 for 3s.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local HunterKit = require(ReplicatedStorage.ExampleGame.Configs.Characters.HunterKit)
local Rewind = require(ReplicatedStorage.Core.Shared.Rewind)
local CharacterBody = require(ServerScriptService.Core.CharacterBody)
local HitResolver = require(ServerScriptService.Core.HitResolver)
local KitSessions = require(ServerScriptService.Core.KitSessions)
local KitTools = require(ServerScriptService.ExampleGame.Combat.KitTools)
local Status = require(ServerScriptService.ExampleGame.Combat.Statuses).HunterKit

local ID = "BloomingVine"
local MOD_SLOW = "HunterKitVineSlow"
local Config = HunterKit.Abilities.BloomingVine
local FLAT = Vector3.new(1, 0, 1)

type Session = KitSessions.Session
type Body = CharacterBody.CharacterBody

local BloomingVine = {}

function BloomingVine.Use(session: Session, slot: number)
	local body = session.Data.Body :: Body
	local character = session.Data.Character :: Model
	local ability = session:BeginAbility(slot)
	if not ability then
		return
	end

	body:SetModifier(MOD_SLOW, { SpeedScale = Config.SpeedScale })
	ability.Tracker:OnClean(function()
		body:RemoveModifier(MOD_SLOW)
	end)
	KitTools.Announce(character, "HunterKit", ID)

	ability.Tracker:Delay(Config.Windup, function()
		if not character.Parent then
			session:EndAbility(ability, "interrupted")
			return
		end

		local look = body.Root.CFrame.LookVector * FLAT
		local dir = if look.Magnitude > 0.01 then look.Unit else Vector3.zAxis
		local origin = body.Root.Position
		local hitAny = false

		for _, survivor in KitTools.Survivors() do
			local seenPos = Rewind.Seen(session.Player, survivor.Root).Position
			local offset = (seenPos - origin) * FLAT
			local forward = offset:Dot(dir)
			local lateral = (offset - dir * forward).Magnitude
			if
				forward >= 0
				and forward <= Config.Range
				and lateral <= Config.Width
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
					Status.Shackled(survivor, Config.ShackledDuration, Config.ShackledSpeedScale, session.Tracker)
					local pull = (origin - survivor.Root.Position) * FLAT
					if pull.Magnitude > 0.5 then
						survivor:Throw(
							pull.Unit * Config.PullSpeed + Vector3.yAxis * Config.PullUpSpeed,
							Config.PullDuration
						)
					end
				end
			end
		end

		session:EndAbility(ability, if hitAny then "hit" else "missed")
	end)
end

return BloomingVine
