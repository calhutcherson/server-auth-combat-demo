--!strict
-- Found You: 0.7s windup, then lunges 8 studs. On hit, deals 15 damage and grabs the survivor:
--   * M1 (Throw): throws the survivor as a projectile, dealing +10 damage and 1s ragdoll/stun to them and any survivor hit.
--   * Re-press ability (Slam): slams them into the floor/wall for +20 damage + Silenced (5s), with 0.8s endlag.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerScriptService = game:GetService("ServerScriptService")

local HunterKit = require(ReplicatedStorage.ExampleGame.Configs.Characters.HunterKit)
local CharacterBody = require(ServerScriptService.Core.CharacterBody)
local HitResolver = require(ServerScriptService.Core.HitResolver)
local KitSessions = require(ServerScriptService.Core.KitSessions)
local Tracker = require(ServerScriptService.Core.Tracker)
local KitTools = require(ServerScriptService.ExampleGame.Combat.KitTools)
local Status = require(ServerScriptService.ExampleGame.Combat.Statuses).HunterKit

local ID = "FoundYou"
local FREEZE_STATE, CARRY_STATE = "HunterFreeze", "HunterCarry"
local Config = HunterKit.Abilities.FoundYou
local FLAT = Vector3.new(1, 0, 1)

type Session = KitSessions.Session
type Body = CharacterBody.CharacterBody

local FoundYou = {}

local function trackThrownVictim(session: Session, character: Model, victim: Body)
	local flightTracker = Tracker.new()
	session.Tracker:Own(flightTracker)
	local hitSurvivors: { [Model]: boolean } = {}
	local victimDamaged = false

	local function hitTarget(target: Body)
		if hitSurvivors[target.Character] then
			return
		end
		hitSurvivors[target.Character] = true
		HitResolver.Damage({
			Target = target.Character,
			Amount = Config.ThrowDamage,
			Tags = { "Melee" },
			Source = character,
			Ability = ID,
		})
		HitResolver.Stun({
			Target = target.Character,
			Duration = Config.RagdollDuration,
			Source = character,
			Ability = ID,
		})
		KitTools.Announce(target.Character, "HunterKit", "FoundYouRagdoll")
	end

	flightTracker:TrackConnection(RunService.PostSimulation:Connect(function()
		if not victim.Root.Parent or not character.Parent then
			flightTracker:Clean()
			return
		end
		for _, other in KitTools.Survivors() do
			if other == victim or hitSurvivors[other.Character] then
				continue
			end
			local offset = other.Root.Position - victim.Root.Position
			if (offset * FLAT).Magnitude <= Config.ThrowRadius and math.abs(offset.Y) <= 6 then
				hitTarget(other)
				local away = (other.Root.Position - victim.Root.Position) * FLAT
				local kbDir = if away.Magnitude > 0.01 then away.Unit else Vector3.zAxis
				other:Throw(kbDir * 32 + Vector3.yAxis * 12, 0.35)
				if not victimDamaged then
					victimDamaged = true
					hitTarget(victim)
				end
			end
		end
	end))

	flightTracker:Delay(Config.ThrowMaxTime, function()
		if not victimDamaged and victim.Character.Parent then
			victimDamaged = true
			hitTarget(victim)
		end
		flightTracker:Clean()
	end)
end

function FoundYou.Use(session: Session, slot: number)
	local body = session.Data.Body :: Body
	local character = session.Data.Character :: Model
	local ability = session:BeginAbility(slot)
	if not ability then
		return
	end

	local windupTracker = Tracker.new()
	ability.Tracker:Own(windupTracker)
	if not KitTools.EnterState(body, FREEZE_STATE, windupTracker) then
		session:EndAbility(ability, "interrupted")
		return
	end

	KitTools.Announce(character, "HunterKit", ID)

	ability.Tracker:Delay(Config.Windup, function()
		windupTracker:Clean()
		if not character.Parent then
			session:EndAbility(ability, "interrupted")
			return
		end

		local look = body.Root.CFrame.LookVector * FLAT
		local dir = if look.Magnitude > 0.01 then look.Unit else Vector3.zAxis
		body:Throw(dir * (Config.LungeDistance / Config.LungeDuration), Config.LungeDuration)

		local contact = KitTools.NewContact(body, Config.HitRadius, session.Player)
		local grabbed: Body? = nil
		local lungeDone = false

		local lungeConn: RBXScriptConnection
		lungeConn = ability.Tracker:TrackConnection(RunService.PostSimulation:Connect(function()
			if lungeDone or not character.Parent then
				return
			end
			for _, victim in KitTools.Touching(contact, KitTools.IsUprightSurvivor) do
				lungeDone = true
				lungeConn:Disconnect()

				local res = HitResolver.Damage({
					Target = victim.Character,
					Amount = Config.GrabDamage,
					Tags = { "Melee" },
					Source = character,
					Ability = ID,
				})
				if
					not res.Applied
					or not victim.Character.Parent
					or not victim.Root.Parent
					or not KitTools.IsUprightSurvivor(victim)
				then
					session:EndAbility(ability, "missed")
					return
				end

				grabbed = victim
				if not KitTools.EnterState(body, CARRY_STATE, ability.Tracker) then
					session:EndAbility(ability, "interrupted")
					return
				end
				if not victim:AttachTo(body, Config.CarryOffset, true) then
					session:EndAbility(ability, "interrupted")
					return
				end
				KitSessions.Interrupt(victim.Character)
				KitTools.Announce(character, "HunterKit", "FoundYouGrab")

				local resolved = false
				ability.Tracker:OnClean(function()
					session.Data.OnBasicAttack = nil
					session.Data.FoundYouSlam = nil
					if victim:GetCarrier() == body then
						victim:Detach()
					end
				end)

				local function doSlam()
					if resolved then
						return
					end
					resolved = true
					session.Data.OnBasicAttack = nil
					session.Data.FoundYouSlam = nil
					if victim:GetCarrier() == body then
						victim:Detach()
					end
					KitTools.Announce(character, "HunterKit", "FoundYouSlam")
					if victim.Character.Parent then
						local slamLook = body.Root.CFrame.LookVector * FLAT
						local slamDir = if slamLook.Magnitude > 0.01 then slamLook.Unit else Vector3.zAxis
						HitResolver.Damage({
							Target = victim.Character,
							Amount = Config.SlamDamage,
							Tags = { "Melee" },
							Source = character,
							Ability = ID,
						})
						Status.Silenced(victim.Character, Config.SilenceDuration, session.Tracker)
						victim:Throw(slamDir * 22 + Vector3.yAxis * 6, 0.25)
					end
					local endlagTracker = Tracker.new()
					ability.Tracker:Own(endlagTracker)
					KitTools.EnterState(body, FREEZE_STATE, endlagTracker)
					ability.Tracker:Delay(Config.SlamEndlag, function()
						endlagTracker:Clean()
						session:EndAbility(ability, "slammed")
					end)
				end

				session.Data.FoundYouSlam = doSlam
				session.Data.OnBasicAttack = function(): boolean
					if resolved then
						return false
					end
					resolved = true
					session.Data.OnBasicAttack = nil
					session.Data.FoundYouSlam = nil
					if victim:GetCarrier() == body then
						victim:Detach()
					end
					KitTools.Announce(character, "HunterKit", "FoundYouThrow")
					local throwLook = body.Root.CFrame.LookVector * FLAT
					local throwDir = if throwLook.Magnitude > 0.01 then throwLook.Unit else Vector3.zAxis
					if victim.Character.Parent then
						KitTools.Announce(victim.Character, "HunterKit", "FoundYouRagdoll")
						victim:Throw(
							throwDir * Config.ThrowSpeed + Vector3.yAxis * Config.ThrowUpSpeed,
							Config.ThrowMaxTime
						)
						trackThrownVictim(session, character, victim)
					end
					session:EndAbility(ability, "thrown")
					return true
				end

				ability.Tracker:Delay(Config.HoldDuration, doSlam)
				return
			end
		end))

		ability.Tracker:Delay(Config.LungeDuration, function()
			if not lungeDone and not grabbed then
				lungeDone = true
				lungeConn:Disconnect()
				session:EndAbility(ability, "missed")
			end
		end)
	end)
end

return FoundYou
