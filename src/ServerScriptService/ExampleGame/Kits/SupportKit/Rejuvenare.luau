--!strict
-- Rejuvenare (E): aimed healing orb.
-- Direct Survivor hit: heals 15 HP + Regeneration I (1 HP/s for 5s).
-- Surface hit: spawns a small healing area; heals 10 HP + Regeneration I (5s) to the first Survivor who enters.
-- Regeneration I is removed early if that Survivor takes damage.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Config = require(ReplicatedStorage.ExampleGame.Configs.Characters.SupportKit)
local CharacterBody = require(ServerScriptService.Core.CharacterBody)
local HitResolver = require(ServerScriptService.Core.HitResolver)
local KitSessions = require(ServerScriptService.Core.KitSessions)
local KitTools = require(ServerScriptService.ExampleGame.Combat.KitTools)
local Projectiles = require(ServerScriptService.ExampleGame.Combat.Projectiles)
local TimedEffects = require(ServerScriptService.ExampleGame.Combat.TimedEffects)
local Zones = require(ServerScriptService.ExampleGame.Combat.Zones)

local C = Config.Abilities.Rejuvenare
local MOD_CAST_SLOW = "SupportKit_RejuvenareCast"
local REGEN_EFFECT = "SupportKitRegeneration"

type Body = CharacterBody.CharacterBody
type Session = KitSessions.Session

local Rejuvenare = {}

local function applyRegen(targetBody: Body, casterChar: Model, owner: any)
	local targetChar = targetBody.Character
	local regenTracker = TimedEffects.Start(targetChar, REGEN_EFFECT, C.RegenDuration, owner)

	-- Remove Regeneration early if the Survivor takes damage
	regenTracker:TrackConnection(HitResolver.OnDamaged(function(hit)
		if hit.Target == targetChar then
			regenTracker:Clean()
		end
	end))

	local ticks = math.floor(C.RegenDuration)
	for i = 1, ticks do
		regenTracker:Delay(i, function()
			if targetChar.Parent then
				HitResolver.Heal({
					Target = targetChar,
					Amount = C.RegenPerSecond,
					Source = casterChar,
					Ability = "Rejuvenare",
				})
			end
		end)
	end
end

local function spawnHealingPool(at: Vector3, casterChar: Model, casterBody: Body, session: Session)
	local consumed = false
	local poolTracker: any = nil
	poolTracker = Zones.Create({
		Name = "SupportKitRejuvenarePool",
		At = at,
		Shape = "Disc",
		Radius = C.PoolRadius,
		Height = 6,
		Color = C.Color,
		Transparency = 0.45,
		Duration = C.PoolDuration,
		Wearer = casterChar,
		Accepts = function(other: Body)
			return other ~= casterBody and KitTools.IsSurvivorInPlay(other)
		end,
		Enter = function(other: Body)
			if consumed then
				return
			end
			consumed = true
			HitResolver.Heal({
				Target = other.Character,
				Amount = C.PoolHeal,
				Source = casterChar,
				Ability = "Rejuvenare",
			})
			applyRegen(other, casterChar, session.Tracker)
			if poolTracker then
				poolTracker:Clean()
			end
		end,
	}, session.Tracker)
end

function Rejuvenare.Use(session: Session, slot: number)
	local body = session.Data.Body :: Body
	local character = session.Data.Character :: Model
	local ability = session:BeginAbility(slot)
	if not ability then
		return
	end

	body:SetModifier(MOD_CAST_SLOW, { SpeedScale = C.CastSlowScale }, C.Windup)
	KitTools.Announce(character, "SupportKit", "RejuvenareWindup")

	ability.Tracker:Delay(C.Windup, function()
		if not character.Parent or not body.Root.Parent then
			session:EndAbility(ability, "interrupted")
			return
		end

		local dir = KitTools.AimDirection(session.Player, body, C.Range)
		local origin = body.Root.Position + dir * 2
		Projectiles.Launch({
			Name = "SupportKitRejuvenareOrb",
			Size = Vector3.one * (C.Radius * 2),
			Color = C.Color,
			Shape = Enum.PartType.Ball,
			Caster = body,
			From = origin,
			Velocity = dir * C.Speed,
			Gravity = 0,
			Radius = C.Radius,
			MaxTime = C.Range / C.Speed,
			Behavior = "DirectImpact",
			Hits = function(other: Body)
				return other ~= body and KitTools.IsSurvivorInPlay(other)
			end,
			Landed = function(hit)
				if hit.Body then
					HitResolver.Heal({
						Target = hit.Body.Character,
						Amount = C.DirectHeal,
						Source = character,
						Ability = "Rejuvenare",
					})
					applyRegen(hit.Body, character, session.Tracker)
					KitTools.Announce(character, "SupportKit", "RejuvenareHit")
				else
					local floor = KitTools.FindFloor(hit.Position + Vector3.new(0, 1, 0), 10) or hit.Position
					spawnHealingPool(floor, character, body, session)
					KitTools.Announce(character, "SupportKit", "RejuvenarePool")
				end
			end,
		}, session.Tracker)

		KitTools.Announce(character, "SupportKit", "RejuvenareCast")
		session:EndAbility(ability, "cast")
	end)
end

return Rejuvenare
