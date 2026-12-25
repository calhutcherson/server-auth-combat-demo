--!strict
-- No Escape: Hunter freezes for 0.55s, stomps to spawn a 10-stud vine zone for 5s that roots
-- stepping survivors for 2s and highlights them for 2s, followed by 0.3s endlag.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local HunterKit = require(ReplicatedStorage.ExampleGame.Configs.Characters.HunterKit)
local CharacterBody = require(ServerScriptService.Core.CharacterBody)
local KitSessions = require(ServerScriptService.Core.KitSessions)
local AuraReveal = require(ServerScriptService.ExampleGame.Presentation.AuraReveal)
local KitTools = require(ServerScriptService.ExampleGame.Combat.KitTools)
local Zones = require(ServerScriptService.ExampleGame.Combat.Zones)
local Status = require(ServerScriptService.ExampleGame.Combat.Statuses).HunterKit

local ID, FREEZE_STATE = "NoEscape", "HunterFreeze"
local Config = HunterKit.Abilities.NoEscape
local FLAT = Vector3.new(1, 0, 1)

type Session = KitSessions.Session
type Body = CharacterBody.CharacterBody

local NoEscape = {}

function NoEscape.Use(session: Session, slot: number)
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

		local look = body.Root.CFrame.LookVector * FLAT
		local dir = if look.Magnitude > 0.01 then look.Unit else Vector3.zAxis
		local radius = Config.Length * 0.5
		local center = body.Root.Position + dir * radius - Vector3.new(0, body.Root.Size.Y, 0)
		local trapped: { [Model]: boolean } = {}

		Zones.Create({
			Name = "HunterKitNoEscapeVines",
			At = center,
			Shape = "Disc",
			Radius = radius,
			Height = 6,
			Color = KitTools.ColorOf(character, "Abilities.NoEscape.Color", Config.Color),
			Transparency = 0.35,
			Duration = Config.Duration,
			Wearer = character,
			Accepts = KitTools.IsUprightSurvivor,
			Enter = function(victimBody)
				if trapped[victimBody.Character] then
					return
				end
				trapped[victimBody.Character] = true
				Status.Rooted(victimBody, Config.RootDuration, session.Tracker)
				AuraReveal.Reveal({ session.Player }, { victimBody.Character }, Config.HighlightDuration)
			end,
		}, session.Tracker)

		ability.Tracker:Delay(Config.Endlag, function()
			session:EndAbility(ability, "placed")
		end)
	end)
end

return NoEscape
