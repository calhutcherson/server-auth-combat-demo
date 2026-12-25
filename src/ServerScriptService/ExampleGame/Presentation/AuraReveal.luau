--!strict
-- Per-player aura/highlight reveal system.
-- Server tracks viewers and durations; AuraRevealClient renders local Highlights so reveals stay private.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerScriptService = game:GetService("ServerScriptService")

local AuraConfig = require(ReplicatedStorage.ExampleGame.Configs.AuraConfig)
local KitToolConfig = require(ReplicatedStorage.ExampleGame.Configs.KitToolConfig)
local RoundState = require(ReplicatedStorage.ExampleGame.Shared.RoundState)
local Remotes = require(ServerScriptService.ExampleGame.Systems.Remotes)
local Tracker = require(ServerScriptService.Core.Tracker)

local REVEALED_TO = KitToolConfig.RevealedTo

type Reveal = {
	target: Instance,
	source: string,
	endsAt: number, -- os.clock()
	style: string,
}

local remote = Remotes.AuraReveal
-- Keyed by reveal ID (clients use this ID; targets may be destroyed before expiration).
local reveals: { [Player]: { [number]: Reveal } } = {}
local lastId = 0

local AuraReveal = {}

-- Hides a reveal by ID (no-op if already replaced or expired).
local function hide(viewer: Player, id: number)
	if not reveals[viewer] or not reveals[viewer][id] then
		return
	end
	reveals[viewer][id] = nil
	if not next(reveals[viewer]) then
		reveals[viewer] = nil
	end
	remote:FireClient(viewer, "Hide", id)
end
AuraReveal.HideId = hide

-- Hides `target` for `viewer` (optionally filtered to a specific `source`).
function AuraReveal.Hide(viewer: Player, target: Instance, source: string?)
	for id, reveal in table.clone(reveals[viewer] or {}) do
		if reveal.target == target and (not source or reveal.source == source) then
			hide(viewer, id)
		end
	end
end

-- Reveals `targets` to `viewers` for `duration` seconds using an AuraConfig.Styles key. Returns created reveal IDs.
-- Same target + source refreshes duration/style; different sources stack until the last one expires.
function AuraReveal.Reveal(
	viewers: { Player },
	targets: { Instance },
	duration: number,
	style: string?,
	source: string?
): { number }
	local ids: { number } = {}
	local styleName = style or "Default"
	assert((AuraConfig.Styles :: any)[styleName], `Unknown reveal style "{styleName}"`)
	if RoundState.IsRoundOver() then
		return ids
	end
	for _, viewer in viewers do
		if viewer.Parent ~= Players then
			continue
		end
		for _, target in targets do
			if not target:IsDescendantOf(workspace) then
				continue
			end
			AuraReveal.Hide(viewer, target, source or "")
			lastId += 1
			reveals[viewer] = reveals[viewer] or {}
			reveals[viewer][lastId] = {
				target = target,
				source = source or "",
				endsAt = os.clock() + duration,
				style = styleName,
			}
			remote:FireClient(viewer, "Show", lastId, target, styleName)
			table.insert(ids, lastId)
		end
	end
	return ids
end

-- Reveals `targets` until `tracker` is cleaned and sets `RevealedTo` attribute on each target.
local seenBy: { [Instance]: { [string]: number } } = setmetatable({}, { __mode = "k" }) :: any -- viewer count per role
local function countViewers(target: Instance, role: string, change: number)
	local counts = seenBy[target] or {}
	seenBy[target] = counts
	local count = (counts[role] or 0) + change
	counts[role] = if count > 0 then count else nil :: any
	local roles = {}
	for name in counts do
		table.insert(roles, name)
	end
	table.sort(roles)
	target:SetAttribute(REVEALED_TO, if #roles > 0 then table.concat(roles, ", ") else nil)
end
function AuraReveal.RevealWhile(
	viewers: { Player },
	targets: { Instance },
	style: string,
	role: string, -- viewers' role
	source: string,
	tracker: Tracker.Tracker
)
	for _, viewer in viewers do
		local ids = AuraReveal.Reveal({ viewer }, targets, math.huge, style, source)
		tracker:OnClean(function()
			for _, id in ids do
				hide(viewer, id)
			end
		end)
	end
	if #viewers == 0 then
		return
	end
	for _, target in targets do
		countViewers(target, role, 1)
		tracker:OnClean(function()
			countViewers(target, role, -1)
		end)
	end
end

function AuraReveal.IsRevealed(viewer: Player, target: Instance): boolean
	for _, reveal in reveals[viewer] or {} do
		if reveal.target == target then
			return true
		end
	end
	return false
end

-- Clears all active reveals for `target` across all players.
function AuraReveal.ClearTarget(target: Instance)
	for viewer in table.clone(reveals) do
		AuraReveal.Hide(viewer, target)
	end
end

function AuraReveal.ClearViewer(viewer: Player)
	for id in table.clone(reveals[viewer] or {}) do
		hide(viewer, id)
	end
end

function AuraReveal.ClearAll()
	for viewer in table.clone(reveals) do
		AuraReveal.ClearViewer(viewer)
	end
end

-- Cleans up reveals if a target leaves Workspace.
RunService.PostSimulation:Connect(function()
	local now = os.clock()
	for viewer, shown in table.clone(reveals) do
		for id, reveal in table.clone(shown) do
			if now >= reveal.endsAt or not reveal.target:IsDescendantOf(workspace) then
				hide(viewer, id)
			end
		end
	end
end)

-- Handles client re-request when a target streamed in after the reveal packet arrived.
remote.OnServerEvent:Connect(function(player: Player, id: unknown)
	local reveal = if type(id) == "number" and reveals[player] then reveals[player][id] else nil
	if reveal then
		remote:FireClient(player, "Show", id, reveal.target, reveal.style)
	end
end)

Players.PlayerRemoving:Connect(function(player)
	reveals[player] = nil
end)

RoundState.OnRoundEnd(AuraReveal.ClearAll)

return AuraReveal
