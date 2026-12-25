--!strict
-- Oasis Aestiva (R): creates a small spherical healing zone (Radius = 4 studs).
-- Heals any Survivor inside at 1 HP/s.
-- Despawns if no Survivor steps on it for 15s, or immediately if the Killer enters.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerScriptService = game:GetService("ServerScriptService")

local Config = require(ReplicatedStorage.ExampleGame.Configs.Characters.SupportKit)
local CharacterBody = require(ServerScriptService.Core.CharacterBody)
local HitResolver = require(ServerScriptService.Core.HitResolver)
local KitSessions = require(ServerScriptService.Core.KitSessions)
local KitTools = require(ServerScriptService.ExampleGame.Combat.KitTools)
local Zones = require(ServerScriptService.ExampleGame.Combat.Zones)

local C = Config.Abilities.OasisAestiva

type Body = CharacterBody.CharacterBody
type Session = KitSessions.Session

local OasisAestiva = {}

function OasisAestiva.Use(session: Session, slot: number)
	local body = session.Data.Body :: Body
	local character = session.Data.Character :: Model
	local ability = session:BeginAbility(slot)
	if not ability then
		return
	end

	KitTools.Announce(character, "SupportKit", "OasisPlace")

	ability.Tracker:Delay(C.Windup, function()
		if not character.Parent or not body.Root.Parent then
			session:EndAbility(ability, "interrupted")
			return
		end

		local center = body.Root.Position
		local survivorsInside: { [Body]: true } = {}
		local survivorCount = 0
		local emptyElapsed = 0
		local healElapsed = 0

		local zoneTracker: any = nil
		zoneTracker = Zones.Create({
			Name = "SupportKitOasisAestiva",
			At = center,
			Shape = "Ball",
			Radius = C.Radius,
			Color = C.Color,
			Transparency = 0.65,
			Wearer = character,
			Accepts = function(other: Body)
				return KitTools.IsKiller(other) or KitTools.IsSurvivorInPlay(other)
			end,
			Enter = function(other: Body)
				if KitTools.IsKiller(other) then
					KitTools.Announce(character, "SupportKit", "OasisBroken")
					if zoneTracker then
						zoneTracker:Clean()
					end
					return
				end
				if not survivorsInside[other] then
					survivorsInside[other] = true
					survivorCount += 1
					emptyElapsed = 0
				end
			end,
			Exit = function(other: Body)
				if survivorsInside[other] then
					survivorsInside[other] = nil
					survivorCount = math.max(0, survivorCount - 1)
				end
			end,
		}, session.Tracker)

		zoneTracker:TrackConnection(RunService.Heartbeat:Connect(function(dt: number)
			if survivorCount == 0 then
				emptyElapsed += dt
				if emptyElapsed >= C.EmptyDespawnTime then
					zoneTracker:Clean()
				end
				return
			end
			emptyElapsed = 0
			healElapsed += dt
			if healElapsed >= 1 then
				healElapsed -= 1
				for surv in table.clone(survivorsInside) do
					if surv.Character.Parent then
						HitResolver.Heal({
							Target = surv.Character,
							Amount = C.HealPerSecond,
							Source = character,
							Ability = "OasisAestiva",
						})
					end
				end
			end
		end))

		session:EndAbility(ability, "placed")
	end)
end

return OasisAestiva
