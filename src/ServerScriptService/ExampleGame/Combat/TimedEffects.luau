--!strict
-- Manages temporary buffs/debuffs on characters (replicated via `Effect_<Name>` attributes for the HUD).
-- Re-applying the same effect name replaces the previous timer. Auto-cleans on expiry, owner cleanup, or kit swap.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerScriptService = game:GetService("ServerScriptService")

local CombatConfig = require(ReplicatedStorage.Core.Configs.CombatConfig)
local Lifecycle = require(ReplicatedStorage.Core.Shared.Lifecycle)
local KitToolConfig = require(ReplicatedStorage.ExampleGame.Configs.KitToolConfig)
local KitSessions = require(ServerScriptService.Core.KitSessions)
local Tracker = require(ServerScriptService.Core.Tracker)

local STUNNED = CombatConfig.Attributes.Stunned
local PREFIX = KitToolConfig.EffectPrefix
local UNTIL_STUNNED = 0 -- attribute sentinel for "UntilStunned"

type ActiveEffect = { tracker: Tracker.Tracker, version: number, onReduced: { (newRemaining: number) -> () } }
local running: { [Model]: { [string]: ActiveEffect } } = setmetatable({}, { __mode = "k" }) :: any

local TimedEffects = {}

function TimedEffects.End(character: Model, name: string)
	local entry = running[character] and running[character][name]
	if entry then
		entry.tracker:Clean()
	end
end

-- Ends every active effect on character whose name satisfies predicate (or all of them if omitted).
function TimedEffects.ClearMatching(character: Model, predicate: ((name: string) -> boolean)?)
	local effects = running[character]
	if not effects then
		return
	end
	for name, entry in table.clone(effects) do
		if not predicate or predicate(name) then
			entry.tracker:Clean()
		end
	end
end

-- Shortens remaining durations of matching timed effects on character (for Witches Brew, etc.).
function TimedEffects.ReduceMatching(
	character: Model,
	predicate: (name: string) -> boolean,
	computeNewRemaining: (name: string, remaining: number) -> number
)
	local effects = running[character]
	if not effects then
		return
	end
	local now = workspace:GetServerTimeNow()
	for name, entry in table.clone(effects) do
		if predicate(name) then
			local expiresAt = character:GetAttribute(PREFIX .. name)
			if type(expiresAt) == "number" and expiresAt > 0 then
				local remaining = math.max(0, expiresAt - now)
				local newRemaining = math.max(0, computeNewRemaining(name, remaining))
				if newRemaining <= 0.05 then
					entry.tracker:Clean()
				else
					entry.version += 1
					local ver = entry.version
					character:SetAttribute(PREFIX .. name, now + newRemaining)
					entry.tracker:Delay(newRemaining, function()
						if entry.version == ver then
							entry.tracker:Clean()
						end
					end)
					for _, callback in table.clone(entry.onReduced) do
						task.spawn(callback, newRemaining)
					end
				end
			end
		end
	end
end

-- Registers a callback fired when ReduceMatching shortens the active effect above the cleanup threshold.
function TimedEffects.OnReduced(character: Model, name: string, callback: (newRemaining: number) -> ())
	local entry = running[character] and running[character][name]
	if entry then
		table.insert(entry.onReduced, callback)
	end
end

-- Starts a timed effect and returns its Tracker. `duration` is seconds or "UntilStunned" (ends on next stun).
-- `owner` is optional; when omitted, the effect stays owned by the victim's kit session (or round reset for NPCs).
function TimedEffects.Start(
	character: Model,
	name: string,
	duration: number | "UntilStunned",
	owner: Tracker.Tracker?,
	ignoreImmunity: boolean?
): Tracker.Tracker
	if character:GetAttribute("StatusImmune") == true and not ignoreImmunity then
		local blocked = Tracker.new()
		blocked:Clean() -- dispose anything callers attach to the ignored effect tracker
		return blocked
	end
	TimedEffects.End(character, name)
	local tracker = Tracker.new()
	local entry: ActiveEffect = { tracker = tracker, version = 1, onReduced = {} }
	local effects = running[character] or {}
	running[character] = effects
	effects[name] = entry
	local function clean()
		tracker:Clean()
	end
	tracker:OnClean(function()
		if effects[name] == entry then
			effects[name] = nil :: any
			if next(effects) == nil then
				running[character] = nil
			end
			character:SetAttribute(PREFIX .. name, nil)
		end
	end)
	if owner then
		owner:Own(tracker)
	end
	local player = Players:GetPlayerFromCharacter(character)
	local session = player and KitSessions.Get(player)
	if session and session.Tracker ~= owner then
		session.Tracker:Own(tracker)
	end
	tracker:TrackConnection(character.Destroying:Once(clean))
	if type(duration) == "number" then
		local ver = entry.version
		character:SetAttribute(PREFIX .. name, workspace:GetServerTimeNow() + duration)
		tracker:Delay(duration, function()
			if entry.version == ver then
				clean()
			end
		end)
	else
		character:SetAttribute(PREFIX .. name, UNTIL_STUNNED)
		local wasStunned = character:GetAttribute(STUNNED) == true
		tracker:TrackConnection(RunService.PostSimulation:Connect(function()
			local isStunned = character:GetAttribute(STUNNED) == true
			if isStunned and not wasStunned then
				clean()
			end
			wasStunned = isStunned
		end))
	end
	return tracker
end

Lifecycle.OnReset(function()
	for character in table.clone(running) do
		TimedEffects.ClearMatching(character)
	end
end)

return TimedEffects
