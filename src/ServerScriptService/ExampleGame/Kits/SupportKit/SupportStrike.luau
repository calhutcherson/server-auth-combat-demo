--!strict
-- SupportStrike (Q): swings staff 3.5 studs in facing direction.
-- Hits Killer: pushes back 3 studs + WalkOnly + Slowness I for 1s.
-- Miss: brief endlag.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Config = require(ReplicatedStorage.ExampleGame.Configs.Characters.SupportKit)
local CharacterBody = require(ServerScriptService.Core.CharacterBody)
local KitSessions = require(ServerScriptService.Core.KitSessions)
local KitTools = require(ServerScriptService.ExampleGame.Combat.KitTools)

local C = Config.Abilities.SupportStrike
local MOD_DEBUFF = "SupportKit_SupportStrike"
local MOD_ENDLAG = "SupportKit_SupportStrikeEndlag"
local FLAT = Vector3.new(1, 0, 1)

type Body = CharacterBody.CharacterBody
type Session = KitSessions.Session

local SupportStrike = {}

function SupportStrike.Use(session: Session, slot: number)
	local body = session.Data.Body :: Body
	local character = session.Data.Character :: Model
	local ability = session:BeginAbility(slot)
	if not ability then
		return
	end

	KitTools.Announce(character, "SupportKit", "SupportStrike")

	ability.Tracker:Delay(C.Windup, function()
		if not character.Parent or not body.Root.Parent then
			session:EndAbility(ability, "interrupted")
			return
		end

		local target = KitTools.FindInFront(session.Player, body, C.Range, 45, KitTools.IsKiller)
		if target then
			local delta = (target.Root.Position - body.Root.Position) * FLAT
			local look = body.Root.CFrame.LookVector * FLAT
			local dir = if delta.Magnitude > 0.01
				then delta.Unit
				elseif look.Magnitude > 0.01 then look.Unit
				else Vector3.zAxis
			target:Throw(dir * (C.PushDistance / C.PushDuration), C.PushDuration)
			target:SetModifier(MOD_DEBUFF, {
				WalkOnly = true,
				SpeedScale = C.SlowScale,
			}, C.DebuffDuration)
			KitTools.Announce(character, "SupportKit", "SupportStrikeHit")
			session:EndAbility(ability, "hit")
		else
			body:SetModifier(MOD_ENDLAG, { SpeedScale = C.MissEndlagSpeedScale }, C.MissEndlagDuration)
			KitTools.Announce(character, "SupportKit", "SupportStrikeMiss")
			session:EndAbility(ability, "missed")
		end
	end)
end

return SupportStrike
