--!strict
-- Lag-compensation position history for HumanoidRootParts.
-- Server records root CFrames every simulation step and rewinds targets by the attacker's latency (up to a cap);
-- on clients, Rewind.Seen returns the current CFrame directly.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Config =
	require(ReplicatedStorage:WaitForChild("Core"):WaitForChild("Configs"):WaitForChild("CombatConfig")).Rewind

export type Moment = { at: number, cframe: CFrame }

local isServer = RunService:IsServer()
local history: { [BasePart]: { Moment } } = setmetatable({}, { __mode = "k" }) :: any -- oldest first
local delays: { [Player]: number } = {}

local Rewind = {}

-- Starts recording position history for `root` (auto-cleans on destroy).
function Rewind.Track(root: BasePart)
	history[root] = {}
end

-- Captures a position snapshot for all tracked roots (called once per server simulation step).
function Rewind.Record()
	local now = time()
	for root, moments in history do
		table.insert(moments, { at = now, cframe = root.CFrame })
		while moments[1].at < now - Config.Kept do
			table.remove(moments, 1)
		end
	end
end

-- Clamps a rewind delay to the configured max for swings or touch checks.
function Rewind.Limit(delay: number, isTouch: boolean?): number
	return math.min(delay, if isTouch then Config.TouchMax else Config.Max)
end

-- Samples the recorded CFrame closest to `at` (or oldest sample if `at` predates history). Returns nil if empty.
function Rewind.At(moments: { Moment }, at: number): CFrame?
	for index = #moments, 1, -1 do
		if moments[index].at <= at then
			return moments[index].cframe
		end
	end
	return if moments[1] then moments[1].cframe else nil
end

-- Returns the clamped rewind latency in seconds for `player`.
function Rewind.DelayOf(player: Player, isTouch: boolean?): number
	return Rewind.Limit(delays[player] or 0, isTouch)
end

-- Returns `root`'s CFrame as seen by `player` (or current CFrame on client / when player is nil).
function Rewind.Seen(player: Player?, root: BasePart, isTouch: boolean?): CFrame
	local moments = history[root]
	local delay = if player then Rewind.DelayOf(player, isTouch) else 0
	if not moments or delay <= 0 then
		return root.CFrame
	end
	return Rewind.At(moments, time() - delay) or root.CFrame
end

-- Server-side check for minimum distance between `root` and `other` accounting for `player`'s rewind delay;
-- returns nil if out of range.
function Rewind.CouldTouch(player: Player, root: BasePart, other: BasePart, range: number): number?
	local mine, theirs = history[root], history[other]
	if not mine or not theirs then
		return nil
	end
	local nearest: number? = nil
	local earliest = time() - Config.ReportTime
	local delay = Rewind.DelayOf(player, true)
	for _, moment in mine do
		if moment.at < earliest then
			continue
		end
		local seenAt = moment.at - delay
		for _, seen in theirs do
			if math.abs(seen.at - seenAt) <= Config.Jitter then
				local distance = (seen.cframe.Position - moment.cframe.Position).Magnitude
				if distance <= range + Config.Margin and distance < (nearest or math.huge) then
					nearest = distance
				end
			end
		end
	end
	return nearest
end

if isServer then
	RunService.PreSimulation:Connect(function()
		for _, player in Players:GetPlayers() do
			delays[player] = player:GetNetworkPing() + Config.ViewDelay
		end
	end)
	Players.PlayerRemoving:Connect(function(player)
		delays[player] = nil
	end)
end

return Rewind
