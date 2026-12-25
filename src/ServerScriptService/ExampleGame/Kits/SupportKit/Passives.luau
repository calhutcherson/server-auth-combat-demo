--!strict
-- SupportKit passive — Auxilium Venit:
-- Grants a slight speed boost when near an injured Survivor.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerScriptService = game:GetService("ServerScriptService")

local Config = require(ReplicatedStorage.ExampleGame.Configs.Characters.SupportKit)
local CharacterBody = require(ServerScriptService.Core.CharacterBody)
local KitSessions = require(ServerScriptService.Core.KitSessions)
local KitTools = require(ServerScriptService.ExampleGame.Combat.KitTools)

local MOD_SPEED = "SupportKit_Auxilium"
local P = Config.Passives

type Body = CharacterBody.CharacterBody
type Session = KitSessions.Session

local Passives = {}

local function isInjuredSurvivor(other: Body, selfBody: Body): boolean
	if other == selfBody or not KitTools.IsSurvivorInPlay(other) then
		return false
	end
	local hp = other.Character:GetAttribute("HP")
	local maxHp = other.Character:GetAttribute("MaxHP")
	return type(hp) == "number" and type(maxHp) == "number" and hp < maxHp
end

function Passives.Start(session: Session)
	local body = session.Data.Body :: Body
	local character = session.Data.Character :: Model
	local active = false
	local elapsed = 0

	session:TrackConnection(RunService.Heartbeat:Connect(function(dt: number)
		if not character.Parent or not body.Root.Parent then
			return
		end
		elapsed += dt
		if elapsed < P.PollInterval then
			return
		end
		elapsed = 0

		local near = KitTools.InRadius(body.Root.Position, P.AuxiliumRange, function(other: Body)
			return isInjuredSurvivor(other, body)
		end)
		local shouldBoost = #near > 0
		if shouldBoost and not active then
			active = true
			body:SetModifier(MOD_SPEED, { SpeedScale = P.AuxiliumSpeedScale })
		elseif not shouldBoost and active then
			active = false
			body:RemoveModifier(MOD_SPEED)
		end
	end))

	session.Tracker:OnClean(function()
		if active then
			body:RemoveModifier(MOD_SPEED)
		end
	end)
end

return Passives
