--!strict
-- Server-authoritative Survivor revives: client sends hold state; server validates range, progress, and completion.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerScriptService = game:GetService("ServerScriptService")

local CombatConfig = require(ReplicatedStorage.Core.Configs.CombatConfig)
local SurvivorConfig = require(ReplicatedStorage.ExampleGame.Configs.SurvivorConfig)
local RoundState = require(ReplicatedStorage.ExampleGame.Shared.RoundState)
local KitSessions = require(ServerScriptService.Core.KitSessions)
local SurvivorHealth = require(ServerScriptService.ExampleGame.Combat.SurvivorHealth)

local Downed = SurvivorConfig.Downed
local Attributes = CombatConfig.Attributes

type Revive = { target: Model, progress: number } -- seconds so far

local revives: { [Model]: Revive } = {} -- by reviver

local Revives = {}

-- Returns distance between roots, or math.huge if either character lacks a HumanoidRootPart.
local function distance(a: Model, b: Model): number
	local rootA = a:FindFirstChild("HumanoidRootPart") :: BasePart?
	local rootB = b:FindFirstChild("HumanoidRootPart") :: BasePart?
	return if rootA and rootB then (rootA.Position - rootB.Position).Magnitude else math.huge
end

local function isBeingRevived(target: Model): boolean
	for _, revive in revives do
		if revive.target == target then
			return true
		end
	end
	return false
end

function Revives.Cancel(reviver: Model)
	local revive = revives[reviver]
	if revive then
		revives[reviver] = nil
		SurvivorHealth.SetBleedOutPaused(revive.target, false)
		reviver:SetAttribute(Attributes.ReviveProgress, nil)
		revive.target:SetAttribute(Attributes.ReviveProgress, nil)
	end
end

-- Starts reviving the nearest unassisted Downed Survivor in range (blocked while using an ability).
function Revives.Begin(reviver: Model): boolean
	if not SurvivorHealth.IsSurvivor(reviver) or not SurvivorHealth.IsAlive(reviver) then
		return false
	elseif revives[reviver] or reviver:GetAttribute(Attributes.Stunned) then
		return false
	end
	local player = Players:GetPlayerFromCharacter(reviver)
	local session = player and KitSessions.Get(player)
	if session and session:IsBusy() then
		return false
	end
	local nearest: Model?, nearestDistance = nil, Downed.ReviveRange
	for _, target in SurvivorHealth.InState("Downed") do
		local away = distance(reviver, target)
		if away <= nearestDistance and not isBeingRevived(target) then
			nearest, nearestDistance = target, away
		end
	end
	if not nearest then
		return false
	end
	revives[reviver] = { target = nearest, progress = 0 }
	SurvivorHealth.SetBleedOutPaused(nearest, true)
	return true
end

RunService.PostSimulation:Connect(function(deltaTime)
	for reviver, revive in table.clone(revives) do
		local target = revive.target
		if
			not SurvivorHealth.IsAlive(reviver)
			or reviver:GetAttribute(Attributes.Stunned)
			or SurvivorHealth.StateOf(target) ~= "Downed"
			or not (distance(reviver, target) <= Downed.ReviveRange)
		then
			Revives.Cancel(reviver)
			continue
		end
		revive.progress += deltaTime
		if revive.progress >= Downed.ReviveTime then
			Revives.Cancel(reviver)
			SurvivorHealth.Revive(target)
		else
			local shown = math.floor(revive.progress / Downed.ReviveTime * 100) / 100
			reviver:SetAttribute(Attributes.ReviveProgress, shown)
			target:SetAttribute(Attributes.ReviveProgress, shown)
		end
	end
end)

KitSessions.AddGate(function(_, character)
	return if revives[character] then "reviving" else nil
end)

Players.PlayerRemoving:Connect(function(player)
	if player.Character then
		Revives.Cancel(player.Character)
	end
end)

RoundState.OnRoundEnd(function()
	for reviver in table.clone(revives) do
		Revives.Cancel(reviver)
	end
end)

return Revives
