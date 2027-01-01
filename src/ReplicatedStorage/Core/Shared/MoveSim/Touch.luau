--!strict
-- Contact detection (Bounces/Strikes/Grabs) and client-side virtual Touch input updater with replay guard.
-- Tags are passed in via TouchConfig rather than hardcoded.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Hitbox = require(ReplicatedStorage:WaitForChild("Core"):WaitForChild("Shared"):WaitForChild("Hitbox"))
local Rewind = require(ReplicatedStorage:WaitForChild("Core"):WaitForChild("Shared"):WaitForChild("Rewind"))
local Types = require(script.Parent:WaitForChild("Types"))

export type TouchConfig = {
	KillerTag: string,
	StrikableTag: string,
	InputContext: string,
	TouchInput: string,
}

export type TouchStepParams = {
	IsServer: boolean,
	Player: Player,
	Root: BasePart,
	Move: Types.Move?,
	Touches: boolean,
	Now: number,
	BodyGroup: string,
	Config: TouchConfig,
	Get: Types.GetFn,
	Keep: Types.KeepFn,
	Throw: (root: BasePart, velocity: Vector3, duration: number) -> (),
	Launch: (root: BasePart, speed: number) -> (),
	SetTouched: (root: BasePart, target: Model) -> (),
	Begin: (name: string, direction: Vector3) -> (),
	Finish: (phase: Types.Phase) -> (),
	Report: (phase: Types.Phase) -> (),
}

local Touch = {}

-- Client-only replay guard state (single module upvalue; never duplicated across callers).
local newestStep = 0

-- Client check: finds the first tagged character within `range` with line-of-sight.
function Touch.findTouched(root: BasePart, tag: string, range: number, bodyGroup: string): Model?
	for _, character in CollectionService:GetTagged(tag) do
		local target = character:FindFirstChild("HumanoidRootPart") :: BasePart?
		if target and target ~= root then
			local position = target.Position
			if
				(position - root.Position).Magnitude <= range and Hitbox.CanReach(root.Position, position, bodyGroup)
			then
				return character :: Model
			end
		end
	end
	return nil
end

-- Server check: finds the closest tagged character valid under Rewind.CouldTouch and line-of-sight.
function Touch.checkTouch(player: Player, root: BasePart, tag: string, range: number, bodyGroup: string): Model?
	local found: Model?, nearest = nil, math.huge
	for _, character in CollectionService:GetTagged(tag) do
		local target = character:FindFirstChild("HumanoidRootPart") :: BasePart?
		local distance = if target and target ~= root then Rewind.CouldTouch(player, root, target, range) else nil
		if
			target
			and distance
			and distance < nearest
			and Hitbox.CanReach(root.Position, Rewind.Seen(player, target, true).Position, bodyGroup)
		then
			found, nearest = character :: Model, distance
		end
	end
	return found
end

-- Resolves Bounces, Strikes, and Grabs for the active move on the current simulation step.
function Touch.resolveMoveTouch(params: TouchStepParams)
	local move = params.Move
	if not move or not params.Touches then
		return
	end
	local isServer = params.IsServer
	local player = params.Player
	local root = params.Root
	local now = params.Now
	local bodyGroup = params.BodyGroup
	local cfg = params.Config
	local get = params.Get

	if move.Bounces and now >= get("BounceReadyAt", 0) then
		local range = move.Bounces.ContactRange
		local killer = if isServer then Touch.checkTouch(player, root, cfg.KillerTag, range, bodyGroup) else nil
		if killer or not isServer then
			local bounce = move.Bounces.Bounce
			params.Keep(root, "BounceReadyAt", now + (move.Bounces.RehitTime or 0))
			params.Throw(root, -get("MoveDirection") * bounce.Speed, bounce.Duration)
			params.Launch(root, bounce.UpSpeed)
			if isServer and killer then
				params.SetTouched(root, killer)
			end
			if move.Bounces.Ends then
				params.Finish("Bounce")
			else
				params.Report("Bounce")
			end
		end
	end

	if move.Strikes and now - get("MoveStartedAt") >= (move.Strikes.After or 0) then
		local range = move.Strikes.ContactRange
		local tag = if move.Strikes.Killers then cfg.KillerTag else cfg.StrikableTag
		local struck = if isServer then Touch.checkTouch(player, root, tag, range, bodyGroup) else nil
		if struck or not isServer then
			if struck then
				params.SetTouched(root, struck)
			end
			params.Finish("Strike")
		end
	end

	if move.Grabs then
		local grabs = move.Grabs
		local killer = if isServer
			then Touch.checkTouch(player, root, cfg.KillerTag, grabs.ContactRange, bodyGroup)
			else nil
		if killer or not isServer then
			if killer then
				params.SetTouched(root, killer)
			end
			params.Begin(grabs.Next, get("MoveDirection"))
		end
	end
end

-- Client PostSimulation: updates virtual Touch input for active Bounce/Grab/Strike moves.
-- Skips mispredict replay steps where local player is rewound while remote characters remain at current positions.
function Touch.updateTouch(
	currentMoveOf: (root: BasePart) -> Types.Move?,
	bodyGroupOf: (root: BasePart) -> string,
	cfg: TouchConfig
)
	local now = time()
	if now <= newestStep then
		return
	end
	newestStep = now
	local player = Players.LocalPlayer
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	local inputs = player:FindFirstChild(cfg.InputContext)
	local touch = inputs and inputs:FindFirstChild(cfg.TouchInput)
	if not touch or not touch:IsA("InputAction") then
		return
	end
	local move = if root then currentMoveOf(root) else nil
	local touching = false
	if root and move and move.Bounces then
		touching = Touch.findTouched(root, cfg.KillerTag, move.Bounces.ContactRange, bodyGroupOf(root)) ~= nil
	elseif root and move and move.Grabs then
		touching = Touch.findTouched(root, cfg.KillerTag, move.Grabs.ContactRange, bodyGroupOf(root)) ~= nil
	elseif root and move and move.Strikes then
		local tag = if move.Strikes.Killers then cfg.KillerTag else cfg.StrikableTag
		touching = Touch.findTouched(root, tag, move.Strikes.ContactRange, bodyGroupOf(root)) ~= nil
	end
	if touch:GetState() ~= touching then
		-- globalTypes marks InputAction:Fire deprecated, though Server Authority requires it for virtual inputs.
		(touch :: any):Fire(touching)
	end
end

return Touch
