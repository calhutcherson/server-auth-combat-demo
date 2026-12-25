--!strict
-- Handles admin panel commands. Validates sender permissions and all arguments.
-- Safe to delete alongside AdminPanel, TestDummies, and AdminConfig.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerScriptService = game:GetService("ServerScriptService")

local AdminConfig = require(ReplicatedStorage.ExampleGame.Configs.AdminConfig)
local MoveSim = require(ReplicatedStorage.Core.Shared.MoveSim)
local Roster = require(ReplicatedStorage.ExampleGame.Shared.Roster)
local RoundState = require(ReplicatedStorage.ExampleGame.Shared.RoundState)
local BasicAttack = require(ServerScriptService.ExampleGame.Combat.BasicAttack)
local CharacterBody = require(ServerScriptService.Core.CharacterBody)
local KitSessions = require(ServerScriptService.Core.KitSessions)
local Meter = require(ServerScriptService.ExampleGame.Rounds.Meter)
local Remotes = require(ServerScriptService.ExampleGame.Systems.Remotes)
local Roles = require(ServerScriptService.ExampleGame.Rounds.Roles)
local RoundControl = require(ServerScriptService.ExampleGame.Rounds.RoundControl)
local SurvivorHealth = require(ServerScriptService.ExampleGame.Combat.SurvivorHealth)
local TestDummies = require(ServerScriptService.ExampleGame.Debug.TestDummies)

local remote = Remotes.AdminCommand

local function isAdmin(player: Player): boolean
	return RunService:IsStudio() or table.find(AdminConfig.AdminUserIds, player.UserId) ~= nil
end

-- Swaps the character of a player right now, role included. Returns what to tell the admin.
local function swap(target: Player, name: string): string
	if RoundState.IsRoundOver() then
		return "Wait for the round to finish resetting"
	end
	local config = Roster.ConfigOf(name)
	if not config then
		return "No such character"
	elseif not Roles.Assign(target, name) then
		return `{target.Name} has no living character`
	end
	Roster.Select(target, name) -- Persist selection for the next round
	if RoundControl.Reassigned then
		RoundControl.Reassigned(target, target.Character :: Model, config.Role)
	end
	return `{target.Name} is now {name} ({config.Role})`
end

-- Runs a round request, starting a test round if none is active.
local function inRound(request: RoundControl.Request, what: string): string
	if RoundState.IsRoundOver() then
		return "Wait for the round to finish resetting"
	end
	local isActive = RoundState.Phase() == "Active"
	if not isActive then
		RoundControl.Request("StartTest")
	end
	RoundControl.Request(request)
	return if isActive then what else `Starting a test round: {what}`
end

-- Command handlers receive (admin, targetPlayer, argA, argB); args are unvalidated.
local commands: { [string]: (admin: Player, target: Player, a: unknown, b: unknown) -> string } = {}

function commands.Swap(_, target, name)
	return if type(name) == "string" then swap(target, name) else "No such character"
end

-- Swaps the target to the given character and skin (or default if nil).
function commands.Skin(_, target, name, skin)
	if RoundState.IsRoundOver() then
		return "Wait for the round to finish resetting"
	elseif not Roster.SelectSkin(target, name, skin) then
		return "No such skin"
	end
	return `{swap(target, name :: string)}, skin: {skin or "none"}`
end

-- Applies immediately and persists across rounds until reset to Auto.
function commands.ForceRole(_, target, role)
	if role == "Auto" then
		RoundControl.ForceRole(target, nil)
		return `{target.Name}'s role is up to chance again`
	elseif type(role) ~= "string" or not table.find(Roster.Roles, role) then
		return "No such role"
	end
	RoundControl.ForceRole(target, role)
	return `Forced {role}. {swap(target, Roster.SelectedBy(target, role))}`
end

function commands.SpawnDummy(admin, _, name, patrols)
	local config = Roster.ConfigOf(name)
	local body = admin.Character and CharacterBody.Get(admin.Character)
	if not config or type(patrols) ~= "boolean" then
		return "No such character"
	elseif not body then
		return "You need a living character to spawn one in front of"
	elseif RoundState.IsRoundOver() then
		return "Wait for the round to finish resetting"
	elseif not TestDummies.Spawn(admin, body.Root, name :: string, config, patrols) then
		return "Too many dummies"
	end
	return `Spawned a {if patrols then "patrolling" else "stationary"} {name}`
end

function commands.ClearDummies()
	return `Cleared {TestDummies.Clear()} dummies`
end

function commands.ResetCooldowns(_, target)
	local session = KitSessions.Get(target)
	if session then
		session:ResetCooldowns()
	end
	BasicAttack.Unlock(target)
	local character = target.Character
	local body = character and CharacterBody.Get(character)
	if character and body then
		MoveSim.ResetCooldowns(body.Root)
		Meter.ResetIn(character)
	end
	local playerGui = target:FindFirstChildOfClass("PlayerGui")
	if playerGui then
		Meter.ResetIn(playerGui)
	end
	return `Reset {target.Name}'s cooldowns and meters`
end

function commands.SetHealth(_, target, health, lives)
	local character = target.Character
	if type(health) ~= "number" or type(lives) ~= "number" then
		return "HP and lives must be numbers"
	elseif not character or not SurvivorHealth.StateOf(character) then
		return `{target.Name} has no HP`
	elseif not SurvivorHealth.Set(character, health, lives) then
		return "Out of range, or they are out of play (swap them back in first)"
	end
	return `{target.Name}: {health} HP, {lives} lives`
end

-- Toggles hitbox debug view for the admin; HitboxDebug handles rendering.
function commands.Hitboxes(admin)
	local isOn = not admin:GetAttribute(AdminConfig.HitboxesAttribute)
	admin:SetAttribute(AdminConfig.HitboxesAttribute, isOn or nil)
	return if isOn then "Hitboxes are shown" else "Hitboxes are hidden"
end

function commands.LMS()
	return inRound("LMS", "LMS is on")
end

function commands.Escape()
	return inRound("Escape", "skipped to the escape")
end

function commands.StartTest()
	if RoundState.Phase() == "Active" or RoundState.IsRoundOver() then
		return "A round is already running"
	end
	RoundControl.Request("StartTest")
	return "Starting a test round"
end

function commands.EndRound()
	if RoundState.Phase() ~= "Active" then
		return "No round is running"
	end
	RoundControl.Request("End")
	return "Ending the round"
end

remote.OnServerEvent:Connect(function(admin: Player, name: unknown, targetId: unknown, a: unknown, b: unknown)
	if not isAdmin(admin) then
		return
	end
	local command = if type(name) == "string" then commands[name] else nil
	local target = if type(targetId) == "number" then Players:GetPlayerByUserId(targetId) else nil
	if not command then
		return
	elseif not target then
		remote:FireClient(admin, "That player has left")
		return
	end
	local ok, message = xpcall(command, debug.traceback, admin, target, a, b)
	if not ok then
		warn(`[AdminServer] {name} failed: {message}`)
	end
	remote:FireClient(admin, if ok then message else `{name} failed; see the server log`)
end)

local function onPlayerAdded(player: Player)
	player:SetAttribute(AdminConfig.IsAdminAttribute, isAdmin(player) or nil)
	player:SetAttribute(AdminConfig.HitboxesAttribute, (isAdmin(player) and AdminConfig.HitboxesAtFirst) or nil)
end
Players.PlayerAdded:Connect(onPlayerAdded)
for _, player in Players:GetPlayers() do
	onPlayerAdded(player)
end
