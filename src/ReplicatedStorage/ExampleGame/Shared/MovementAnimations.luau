--!strict
-- Drives movement animation slots from AnimationConfig (plus character/skin overrides) on top of Roblox's Animate.
-- Stateless and read-only: runs after MoveSim on both server and local client so predictions/rewinds stay synced.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Configs = ReplicatedStorage:WaitForChild("Core"):WaitForChild("Configs")
local MovementConfig = require(Configs:WaitForChild("MovementConfig"))
local Config = require(Configs:WaitForChild("PresentationConfig")).Movement
local Shared = ReplicatedStorage:WaitForChild("Core"):WaitForChild("Shared")
local AnimationPlayer = require(Shared:WaitForChild("AnimationPlayer"))
local MoveSim = require(Shared:WaitForChild("MoveSim"))

local STATE = MovementConfig.Attributes.State
local INPUTS = MovementConfig.Predicted.InputContext
local RULES = "MoveRules" -- see MoveSim
local STILL = "Idle" -- suffix appended to a slot name when stationary
local FLAT = Vector3.new(1, 0, 1)
local AFTER_MOVES = Enum.RenderPriority.Last.Value + 2 -- runs immediately after MoveSim
local AFTER_ANIMATE = 5000 -- Roblox's Animate is at 4000
local isServer = RunService:IsServer()
local LIKE_WALKING = { -- Humanoid states handled by movement slots; other states use default Roblox animations
	[Enum.HumanoidStateType.Running] = true,
	[Enum.HumanoidStateType.RunningNoPhysics] = true,
	[Enum.HumanoidStateType.Landed] = true,
	[Enum.HumanoidStateType.Jumping] = true,
	[Enum.HumanoidStateType.Freefall] = true,
}

local MovementAnimations = {}

-- Returns whether a character is sprinting (uses live Sprint input on the server and owning client for step-accurate sync).
local function isSprinting(character: Model, root: BasePart, rules: Instance?): boolean
	local state = character:GetAttribute(STATE)
	if state == "ForcedRun" or (MoveSim.StateOf(root, "Move") or "") ~= "" then
		return true
	end
	local player = Players:GetPlayerFromCharacter(character)
	if not player or not rules or not (isServer or player == Players.LocalPlayer) then
		return state == "Sprint"
	end
	local inputs = player:FindFirstChild(INPUTS)
	local sprint = inputs and inputs:FindFirstChild("Sprint") :: any
	return sprint ~= nil
		and sprint:GetState() == true
		and not MoveSim.IsWinded(root)
		and (rules:GetAttribute("SprintSpeed") or 0) :: number > (rules:GetAttribute("WalkSpeed") or 0) :: number
end

-- Returns the active movement animation slot and speed multiplier relative to normal speed, or nil if carried/climbing/swimming/seated/dead.
function MovementAnimations.SlotOf(character: Model): (string?, number)
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local root = character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not humanoid or not root then
		return nil, 1
	end
	local rules = root:FindFirstChild(RULES)
	if not LIKE_WALKING[humanoid:GetState()] or (rules and rules:GetAttribute("Mode") == "Carried") then
		return nil, 1
	end
	local state = character:GetAttribute(STATE)
	local speed = (humanoid:GetRelativeVelocityAtFloor() * FLAT).Magnitude
	local isStill = speed <= Config.StillSpeed
	local function at(slot: string, stat: string): (string, number)
		local normal = (if rules then rules:GetAttribute(stat) else humanoid.WalkSpeed) :: number?
		return slot, if normal and normal > 0 then speed / normal else 1
	end

	if state == "Downed" then
		if isStill then
			return "Downed" .. STILL, 1
		end
		return at("Downed", "StateSpeed")
	end
	-- FloorMaterial can lag on remote clients; use MoveSim.InAirFor when available.
	local inAir = MoveSim.InAirFor(root, 0)
	if inAir == nil then
		inAir = humanoid.FloorMaterial == Enum.Material.Air
	end
	if inAir then
		if root.AssemblyLinearVelocity.Y > Config.RisingSpeed then
			return "Jump", 1
		elseif MoveSim.InAirFor(root, Config.FallDelay) ~= false then
			return "Fall", 1
		end
	end
	local low = MoveSim.StateOf(root, "Low")
	if low == nil then
		low = state == "Crouch"
	end
	if low then
		if isStill then
			return "Crouch" .. STILL, 1
		end
		return at("Crouch", "CrouchSpeed")
	elseif isStill then
		return STILL, 1
	elseif isSprinting(character, root, rules) then
		return at("Sprint", "SprintSpeed")
	end
	return at("Walk", "WalkSpeed")
end

local function playbackOf(speed: number): number
	local rounded = math.round(speed / Config.PlaybackStep) * Config.PlaybackStep
	return math.clamp(rounded, Config.MinPlayback, Config.MaxPlayback)
end

-- Skips characters whose Animator has Enum.PredictionStatus.None.
local function isSimulated(character: Model): boolean
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local animator = humanoid and humanoid:FindFirstChildOfClass("Animator")
	return animator ~= nil and RunService:GetPredictionStatus(animator) ~= Enum.PredictionStatus.None
end

local function step(character: Model)
	local slot, speed = MovementAnimations.SlotOf(character)
	local playback = playbackOf(speed)
	if
		slot
		and slot ~= STILL
		and slot:sub(-#STILL) == STILL
		and not AnimationPlayer.IdOf(character, "Movement", slot)
	then
		slot, playback = slot:sub(1, -#STILL - 1), 0
	end
	AnimationPlayer.SetMovement(character, slot, playback)
end

-- Binds simulation and animation steps on client/server; `charactersOf` returns the characters to animate.
function MovementAnimations.Start(charactersOf: () -> { Instance })
	local function forEach(act: (character: Model) -> ())
		for _, character in charactersOf() do
			if isSimulated(character :: Model) then
				act(character :: Model)
			end
		end
	end
	RunService:BindToSimulation(function()
		forEach(step)
	end, Enum.StepFrequency.Hz60, AFTER_MOVES)
	RunService:BindToAnimation(function()
		forEach(AnimationPlayer.Trim)
	end, Enum.StepFrequency.Hz60, AFTER_ANIMATE)
end

return MovementAnimations
