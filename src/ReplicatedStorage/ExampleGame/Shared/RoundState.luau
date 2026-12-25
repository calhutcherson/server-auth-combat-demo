--!strict
-- Tracks the current round phase and state via replicated attributes on ReplicatedStorage.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local RoundConfig =
	require(ReplicatedStorage:WaitForChild("ExampleGame"):WaitForChild("Configs"):WaitForChild("RoundConfig"))
local Lifecycle = require(ReplicatedStorage:WaitForChild("Core"):WaitForChild("Shared"):WaitForChild("Lifecycle"))

export type Phase = "Waiting" | "Intermission" | "Active" | "RoundEnd"

local Attributes = RoundConfig.Attributes

local RoundState = {}

function RoundState.Phase(): Phase
	return (ReplicatedStorage:GetAttribute(Attributes.Phase) or RoundConfig.InitialPhase) :: Phase
end

-- Seconds remaining in the current phase (0 if untimed).
function RoundState.TimeLeft(): number
	local endsAt = ReplicatedStorage:GetAttribute(Attributes.PhaseEndsAt) :: number?
	return if endsAt then math.max(endsAt - workspace:GetServerTimeNow(), 0) else 0
end

-- True during RoundEnd while results are shown.
function RoundState.IsRoundOver(): boolean
	return RoundState.Phase() == "RoundEnd"
end

-- Display string describing how the last round ended.
function RoundState.Result(): string
	return (ReplicatedStorage:GetAttribute(Attributes.Result) or "") :: string
end

function RoundState.IsPortalOpen(): boolean
	return ReplicatedStorage:GetAttribute(Attributes.PortalOpen) == true
end

-- True when Last Man Standing is active (1 Survivor left from a multi-Survivor round; cleared on RoundEnd).
-- Kits react via LMSChanged.
function RoundState.IsLMS(): boolean
	return ReplicatedStorage:GetAttribute(Attributes.LMS) == true
end

-- Fires with true when LMS activates and false when it clears.
function RoundState.LMSChanged(callback: (isLMS: boolean) -> ()): RBXScriptConnection
	return ReplicatedStorage:GetAttributeChangedSignal(Attributes.LMS):Connect(function()
		callback(RoundState.IsLMS())
	end)
end

function RoundState.AllowsAbilities(): boolean
	return RoundState.Phase() ~= "Intermission" and not RoundState.IsRoundOver()
end

function RoundState.Changed(callback: () -> ()): RBXScriptConnection
	return ReplicatedStorage:GetAttributeChangedSignal(Attributes.Phase):Connect(callback)
end

-- Fires when the round enters RoundEnd so systems can reset round state.
function RoundState.OnRoundEnd(callback: () -> ()): RBXScriptConnection
	return RoundState.Changed(function()
		if RoundState.IsRoundOver() then
			callback()
		end
	end)
end

function RoundState.SetPhase(phase: Phase, duration: number?)
	assert(RunService:IsServer(), "Only the server sets the round phase")
	ReplicatedStorage:SetAttribute(
		Attributes.PhaseEndsAt,
		if duration then workspace:GetServerTimeNow() + duration else nil
	)
	ReplicatedStorage:SetAttribute(Attributes.Phase, phase)
end

function RoundState.AddTime(seconds: number)
	assert(RunService:IsServer(), "Only the server adds round time")
	local endsAt = ReplicatedStorage:GetAttribute(Attributes.PhaseEndsAt) :: number?
	if endsAt then
		ReplicatedStorage:SetAttribute(Attributes.PhaseEndsAt, endsAt + seconds)
	end
end

function RoundState.SetLMS(isLast: boolean)
	assert(RunService:IsServer(), "Only the server sets the round state")
	ReplicatedStorage:SetAttribute(Attributes.LMS, isLast)
end

function RoundState.SetResult(result: string)
	assert(RunService:IsServer(), "Only the server sets the round result")
	ReplicatedStorage:SetAttribute(Attributes.Result, result)
end

Lifecycle.Use({
	IsOver = RoundState.IsRoundOver,
	AllowsAbilities = RoundState.AllowsAbilities,
	OnOver = RoundState.OnRoundEnd,
})

return RoundState
