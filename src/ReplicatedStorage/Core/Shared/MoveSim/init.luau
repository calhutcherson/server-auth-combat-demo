--!strict
-- Shared client/server movement simulation (60Hz fixed step with client prediction & server rewind).
-- Must be deterministic and non-yielding; uses time() and stores state as attributes on HumanoidRootPart.
--
-- Attribute buckets (split to stay under Roblox's 1024-byte per-instance attribute limit):
--   MoveRules: core movement speeds/scales owned by CharacterBody
--   MoveEffects: transient modifiers (orbits, inverted controls, ignored inputs, stamina overrides)
--   MoveGates: non-predicted cooldowns/permissions (replicated without triggering mispredicts)
--
-- Modes (set by CharacterBody):
--   Free: normal Walk/Sprint/Crouch and client-triggered Moves
--   Forced: forced forward movement toward camera direction
--   State: custom movement state with fixed speed
--   Carried: attached to another character; simulation paused

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local CollectionService = game:GetService("CollectionService")

local Configs = ReplicatedStorage:WaitForChild("Core"):WaitForChild("Configs")
local InputConfig = require(Configs:WaitForChild("InputConfig"))
local MovementConfig = require(Configs:WaitForChild("MovementConfig"))
local PresentationConfig = require(Configs:WaitForChild("PresentationConfig"))
local AnimationPlayer =
	require(ReplicatedStorage:WaitForChild("Core"):WaitForChild("Shared"):WaitForChild("AnimationPlayer"))
local Hitbox = require(ReplicatedStorage:WaitForChild("Core"):WaitForChild("Shared"):WaitForChild("Hitbox"))
local Rewind = require(ReplicatedStorage:WaitForChild("Core"):WaitForChild("Shared"):WaitForChild("Rewind"))
local Surroundings = require(script:WaitForChild("Surroundings"))

local Drift = MovementConfig.Drift
local Launch = MovementConfig.Launch
local Momentum = MovementConfig.Momentum
local Orbit = MovementConfig.Orbit
local Predicted = MovementConfig.Predicted
local Stamina = MovementConfig.Stamina
local STEPS = 60 -- simulation tick rate (Hz)
local Pull = MovementConfig.Pull
local FLAT = Vector3.new(1, 0, 1)
local RULES = "MoveRules"
local EFFECTS = "MoveEffects"
local GATES = "MoveGates"
local STATE = "MoveState"
-- Attribute bucket overrides (default is RULES). GATES attributes replicate with normal latency without mispredicts,
-- so use GATES only for start checks, not continuous movement (UsesGimmicks only changes at round end).
local PLACES: { [string]: string } = {
	OrbitCenter = EFFECTS,
	OrbitFrom = EFFECTS,
	OrbitShape = EFFECTS,
	OrbitStartsAt = EFFECTS,
	OrbitEndsAt = EFFECTS,
	InvertedFrom = EFFECTS,
	InvertedUntil = EFFECTS,
	IgnoredKeys = EFFECTS,
	IgnoredUntil = EFFECTS,
	MoveKit = GATES,
	Allowed = GATES,
	CanAttack = GATES,
	AttackCooldown = GATES,
	AttackWindup = GATES,
	AttackTapTime = GATES,
	HeldCooldown = GATES,
	CanSpring = GATES,
	SpringCooldown = GATES,
	UsesGimmicks = GATES,
	MaxStamina = EFFECTS, -- stored in EFFECTS due to RULES attribute space limits
	StaminaDrainScale = EFFECTS,
	StaminaGainScale = EFFECTS,
}
-- Quantization units for MoveState attributes. Fuel drains/refills per step in whole units to prevent rounding drift.
local VELOCITY_UNIT = 1 / 1024 -- studs/second
local FUEL_UNIT = 1 / STEPS / 64 -- seconds
local STAMINA_RATE = 64 -- fixed-point stamina sub-units per step (at 1/s rate)
local STAMINA_UNITS = STEPS * STAMINA_RATE -- total sub-units per 1.0 stamina
local FACING_TOLERANCE = math.rad(2)
local CLING_STEERING = 0.3 -- min dot product of steering direction into wall normal to cling
local KICK_STEERING = 0.2 -- min dot product into wall normal to wall-kick (shallower angles slide)
local ATTACK = "BasicAttack"
local isServer = RunService:IsServer()

-- Flight/glide config (replaces gravity). Hold Jump to climb; release to sink/hover. Ends on landing or empty fuel.
-- Uses a single shared fuel tank per character via SetFlight.
export type Flight = {
	HorizontalSpeed: number, -- overrides movement state speed
	AscentSpeed: number,
	DescentRate: number, -- studs/second; 0 hovers
	DiveSpeed: number?, -- downward speed while holding Crouch
	VerticalAcceleration: number, -- studs/second^2
	MaxFuel: number,
	BaseDrainRate: number, -- per second
	ClimbDrainMultiplier: number, -- drain multiplier and horizontal speed divisor while climbing
	FillsOnStart: boolean?, -- refills tank on move start; otherwise recharges while grounded
	RechargeRate: number?, -- fuel restored per second while grounded
	RechargeDelay: number?, -- grounded delay in seconds before recharge starts
}

type Range = { Min: number, Max: number } -- interpolated from Min to Max using the previous move's charge

-- Input-triggered movement ability from a character's Moves config; uses the matching States entry for speed, height, and jump.
export type Move = {
	Input: string?, -- input key that triggers this move (nil if chained from another move)
	Grounded: boolean?, -- requires grounded
	Moving: boolean?, -- requires movement input; travels in that direction
	Airborne: boolean?, -- requires airborne
	MaxPerAir: number?, -- max uses before landing
	Pop: number?, -- initial upward launch speed on start
	StaminaDrain: number?, -- stamina drain multiplier relative to sprint; cancels on exhaustion and requires enough stamina to sprint (ignored if MaxStamina is unset)
	EndsOnKey: boolean?, -- pressing Input again cancels the move
	KeepsCourse: boolean?, -- preserves the previous move's direction when chained
	AsUsual: boolean?, -- uses normal walk/sprint/crouch/jump movement; no custom States entry needed
	Wall: { WallRange: number, WallMaxSlope: number, MinAirTime: number, MaxJumps: number }?, -- wall-start requirement:
	-- must be airborne near a wall (max uses per airtime); sets direction away from the wall
	Cooldown: number?,
	Duration: number | Range,
	Next: string?, -- move chained when duration expires
	NextOnRelease: boolean?, -- transitions to Next immediately on key release
	Tap: { Time: number, Next: string }?, -- with NextOnRelease: releasing within Time chains to Tap.Next instead
	Into: {
		[string]: { -- input-key transitions to other allowed moves
			Next: string,
			WallRange: number?, -- requires a wall/ramp within this many studs ahead
			Away: { Speed: number, UpSpeed: number, Duration: number }?, -- impulse applied along current move direction
		},
	}?,
	Clings: { -- chains into another move (facing away from wall) when steered into a wall midair
		Range: number,
		MaxSlope: number,
		Max: number, -- max wall clings before landing
		After: number, -- min elapsed move time before clinging
		Ahead: boolean?, -- check along move direction instead of input direction
		-- Spherecasts forward with Radius (catches seams/corners) and snaps root Offset studs from the wall, facing away. Requires Ahead.
		Flush: { Radius: number, Offset: number }?,
		Next: string,
	}?, -- ignores non-solid, invisible, or NoGripTag parts; see Hitbox.NearestWall
	NextOnLand: boolean?, -- chains to Next only on landing; if duration expires midair, the move simply ends
	Taps: number?, -- tap count for full Next charge instead of hold duration
	Steer: string?, -- "Keys" uses normal input, "Camera" turns toward camera at TurnRate; nil locks direction
	TurnRate: number?, -- degrees/second
	Grip: number?, -- drift acceleration limit in studs/s^2
	LaunchSpeedScale: Range?, -- speed multiplier during the first LaunchTime seconds
	LaunchTime: number?,
	Ramp: { From: number, To: number, Time: number }?, -- linearly interpolates speed multiplier over Time
	Hovers: boolean?, -- locks vertical velocity to 0
	-- Wall-hold check: ends if no grippable wall is within Range behind the character (spherecast Radius bridges small seams)
	-- or if a floor (normal.Y > MaxSlope) is within FloorReach below feet after Predicted.TakeoffTime.
	Holds: { Range: number, Radius: number, FloorReach: number, MaxSlope: number }?,
	Falls: number?, -- constant downward speed (studs/s)
	FacesAhead: boolean?, -- starts along character LookVector instead of camera direction
	Flight: Flight?,
	Bounces: { -- bounces backward off contacted Killers
		ContactRange: number,
		RehitTime: number?, -- cooldown before bouncing again (default 0)
		Ends: boolean?, -- ends the move on bounce
		Bounce: { Speed: number, UpSpeed: number, Duration: number },
	}?,
	Strikes: { -- ends upon contacting the first valid target
		ContactRange: number,
		Killers: boolean?, -- target Killers instead of Strikable Survivors
		After: number?, -- min elapsed move time before strike detection activates
		[string]: any,
	}?,
	Grabs: { ContactRange: number, Next: string }?, -- chains to Next upon contacting a Killer
	StopsAtWall: number?, -- cancels move if a wall is within this distance ahead
	Crashes: { -- ends with "Crash" on wall impact
		MinSpeed: number, -- min impact speed into the wall normal (glancing hits don't crash)
		Grace: number?, -- delay before crashing, allowing an Into transition to cancel it
	}?,
	Ricochets: { -- reflects off walls and extends move duration
		WallBounceExtension: number,
		MaxDuration: number,
		BounceSteerDelay: number, -- steering lockout after reflecting
	}?,
	Kicks: { -- reflects off walls with an upward/away impulse (at least MinAway off the normal)
		Range: number, -- lookahead distance beyond the current step
		Max: number, -- max wall kicks before landing
		MinAway: number, -- min normal component of reflected direction (0 to 1)
		Speed: number, -- horizontal kick speed
		Duration: number, -- horizontal impulse duration
		UpSpeed: number,
		SteerDelay: number, -- steering lockout after kicking so camera doesn't turn back into the wall
		StaminaGain: number?, -- stamina restored per kick
	}?,
	Leap: { AwaySpeed: number, UpSpeed: number, AwayDuration: number }?, -- pressing Input again triggers a leap impulse and ends the move
	Dives: Dive?, -- 3D camera-aimed dive affected by gravity
}
-- With NextOnLand, ends upon landing once falling.
export type Dive = {
	Speed: number,
	MinRise: number, -- min Y component of dive direction (-1 = straight down)
	MaxRise: number, -- max Y component of dive direction (1 = straight up)
	Gravity: number, -- studs/second^2
	UpScale: number?, -- upward Y-velocity multiplier when aiming above horizontal (default 1)
}
-- Terminal phases: End, Release, Leap, Strike, Crash (chaining to Next skips End).
-- In-progress phases: Bounce (unless Bounces.Ends), Ricochet, Kick.
export type Phase = "Start" | "End" | "Release" | "Leap" | "Strike" | "Crash" | "Bounce" | "Ricochet" | "Kick"

-- Pressed is false on key release. Held is true for wound-up BasicAttacks.
export type Event = { Player: Player, Input: string, Pressed: boolean, Held: boolean? }

local MoveSim = {}
local modeOf = { Walk = "Free", Sprint = "Free", Crouch = "Free", ForcedRun = "Forced" }
MoveSim.OwnSources = Surroundings.Sources -- environment modifiers handled natively by MoveSim
export type Surroundings = Surroundings.Surroundings
export type SurroundingsProvider = Surroundings.Provider

local bits: { [string]: number } = {} -- bitmask index for each input in the Held attribute
for index, input in Predicted.Inputs do
	bits[input] = bit32.lshift(1, index - 1)
end

local moves: { [string]: Move } = {} -- registered moves across all kits
local states: { [string]: any } = {} -- movement state config per move
local kitOf: { [string]: string } = {} -- owning kit name per move
local startedBy: { [string]: { string } } = {} -- move names indexed by trigger input
local moveBits: { [string]: number } = {} -- bitmask per move in the Allowed attribute (scoped per kit)
local moveAnimations: { [string]: true } = {} -- all move animation IDs across all skins
local isLocked = false

-- Number of consecutive steps required to span `seconds` (first step counts as 0s).
local function stepsFor(seconds: number): number
	return math.ceil(seconds * STEPS - 1e-6) + 1
end

-- Max airtime threshold needed by any move or FallDelay; AirborneSteps clamps to this (computed in Lock).
local longestInAir = 0

local moveEvents: { { player: Player, move: string, phase: Phase } } = {} -- queued move phase events flushed on PostSimulation
local moveListeners: { (player: Player, move: string, phase: Phase) -> () } = {}
local events: { Event } = {} -- queued input events flushed on PostSimulation
local listeners: { (event: Event) -> () } = {}
local touched: { [BasePart]: Model } = setmetatable({}, { __mode = "k" }) :: any -- last target bounced off or struck by a root
local springs: { [BasePart]: Instance } = setmetatable({}, { __mode = "k" }) :: any -- last spring instance that launched a root

-- Registers a kit's Moves and States configs. Must match identically on client and server before MoveSim.Lock.
function MoveSim.Register(
	kit: string,
	config: { Moves: { [string]: Move }?, States: { [string]: any }?, [string]: any }
)
	assert(not isLocked, "Register moves before MoveSim.Lock")
	for name, move in config.Moves or {} :: { [string]: Move } do
		assert(not moves[name], `Two characters have a move named "{name}"`)
		moves[name] = move
		kitOf[name] = kit
		states[name] = config.States and config.States[name]
		assert(states[name] or move.AsUsual, `Move "{name}" has no movement state`)
	end
end

-- Finalizes registration (call after all Register/AnimationPlayer calls and before Start).
-- Sorts move names so client and server assign identical bitmasks regardless of registration order.
function MoveSim.Lock()
	assert(not isLocked, "MoveSim is locked already")
	isLocked = true
	local names = {}
	local needsLeave: { [string]: boolean } = {} -- moves reachable via input keys (need Allowed bitmasks)
	for name, move in moves do
		table.insert(names, name)
		for _, animationId in AnimationPlayer.AllIdsOf(kitOf[name], name) do
			moveAnimations[animationId] = true
		end
		needsLeave[name] = needsLeave[name] or move.Input ~= nil
		for _, into in move.Into or {} :: any do
			needsLeave[into.Next] = true
		end
	end
	table.sort(names) -- deterministic order for client/server bitmask agreement
	local used: { [string]: number } = {} -- bit count used per kit
	for _, name in names do
		if needsLeave[name] then
			local kit = kitOf[name]
			local index = used[kit] or 0
			assert(index < 32, `{kit} has more moves a key can lead to than fit in the Allowed attribute`)
			moveBits[name] = bit32.lshift(1, index)
			used[kit] = index + 1
		end
		local input = moves[name].Input
		if input then
			startedBy[input] = startedBy[input] or {}
			table.insert(startedBy[input], name)
		end
	end
	local longest = math.max(Predicted.MinAirTime, PresentationConfig.Movement.FallDelay)
	for _, move in moves do
		longest = if move.Wall then math.max(longest, move.Wall.MinAirTime) else longest
	end
	longestInAir = stepsFor(longest)
end

-- Registers an environment modifier provider on client and server before Lock; see Surroundings.
function MoveSim.AddSurroundings(provider: SurroundingsProvider)
	Surroundings.Add(provider)
end

function MoveSim.IsEnabled(): boolean
	return workspace.AuthorityMode == Enum.AuthorityMode.Server
end

function MoveSim.Reads(input: string): boolean
	return bits[input] ~= nil
end

-- Returns the owning kit name for a move, or nil if unregistered.
function MoveSim.KitOf(move: string): string?
	return kitOf[move]
end

local function set(instance: Instance, name: string, value: any)
	if instance:GetAttribute(name) ~= value then
		instance:SetAttribute(name, value)
	end
end

-- Returns the welded MoveState child part used for predicted/rewound attributes (keeps root free for Animate).
-- NPCs without MoveState fall back to their root.
local function stateOf(root: BasePart): BasePart
	return (root:FindFirstChild(STATE) or root) :: BasePart
end

local function keep(root: BasePart, name: string, value: any)
	set(stateOf(root), name, value)
end

-- Reads a MoveState attribute by name.
function MoveSim.StateOf(root: BasePart, name: string): any
	return stateOf(root):GetAttribute(name)
end

-- Returns true if airborne for at least `seconds` (capped at FallDelay / max Wall.MinAirTime), or nil if untracked.
function MoveSim.InAirFor(root: BasePart, seconds: number): boolean?
	local steps = stateOf(root):GetAttribute("AirborneSteps") :: number?
	return if steps then steps >= stepsFor(seconds) else nil
end

-- For the server ------------------------------------------------------------------------------------

-- Creates the InputContext and actions under Player for Server Authority simulation.
function MoveSim.AddInputs(player: Player)
	local context = Instance.new("InputContext")
	context.Name = Predicted.InputContext
	for _, group in InputConfig :: any do
		for input, keyCodes in group.Inputs do
			if not bits[input] then
				continue
			end
			local action = Instance.new("InputAction")
			action.Name = input
			action.Type = Enum.InputActionType.Bool
			for _, keyCode in keyCodes do
				local binding = Instance.new("InputBinding")
				binding.Name = keyCode.Name
				binding.KeyCode = keyCode
				binding.Parent = action
			end
			action.Parent = context
		end
	end
	local touch = Instance.new("InputAction")
	touch.Name = Predicted.TouchInput
	touch.Type = Enum.InputActionType.Bool
	touch.Parent = context
	local aim = Instance.new("InputAction")
	aim.Name = Predicted.AimInput
	aim.Type = Enum.InputActionType.Direction3D
	local binding = Instance.new("InputBinding")
	binding.Name = Predicted.AimBinding
	binding.Type = Enum.InputBindingType.Scriptable
	binding.Parent = aim
	aim.Parent = context
	context.Parent = player
end

-- Returns the player's latest replicated aim direction (camera through cursor/screen center), or nil if unset.
function MoveSim.AimDirection(player: Player): Vector3?
	local inputs = player:FindFirstChild(Predicted.InputContext)
	local aim = inputs and inputs:FindFirstChild(Predicted.AimInput) :: InputAction?
	local direction = if aim then aim:GetState() else nil
	if typeof(direction) ~= "Vector3" then
		return nil
	end
	local mag = direction.Magnitude
	return if mag > 0.5 and mag < math.huge then direction / mag else nil
end

-- Subscribes to predicted input events (excludes presses consumed by moves or BasicAttack cooldowns).
function MoveSim.OnEvent(listener: (event: Event) -> ())
	table.insert(listeners, listener)
end

-- Subscribes to move phase transitions (Start, End, Bounce, etc.).
function MoveSim.OnMove(listener: (player: Player, move: string, phase: Phase) -> ())
	table.insert(moveListeners, listener)
end

-- Maps a movement state name to its simulation mode ("Move", "Free", "Forced", or "State").
function MoveSim.ModeOf(state: string): string
	return if states[state] then "Move" else modeOf[state] or "State"
end

-- Creates MoveRules/MoveEffects/MoveGates configs and the welded MoveState part on `root`.
function MoveSim.Attach(root: BasePart)
	for _, name in { RULES, EFFECTS, GATES } do
		local holder = Instance.new("Configuration")
		holder.Name = name
		holder.Parent = root
	end

	local state = Instance.new("Part")
	state.Name = STATE
	state.Size = Vector3.one * 0.1
	state.Transparency = 1
	state.CanCollide = false
	state.CanTouch = false
	state.CanQuery = false
	state.Massless = true
	state.CFrame = root.CFrame
	local weld = Instance.new("WeldConstraint")
	weld.Part0 = root
	weld.Part1 = state
	weld.Parent = state
	state.Parent = root
end

-- Returns the attribute holder for `name` (see PLACES), or nil before Attach.
local function holderOf(root: Instance, name: string): Instance?
	return root:FindFirstChild(PLACES[name] or RULES)
end

-- Reads a rule attribute from its designated holder.
local function ruleOf(root: Instance, name: string): any
	local holder = holderOf(root, name)
	return if holder then holder:GetAttribute(name) else nil
end

function MoveSim.Publish(root: BasePart, numbers: { [string]: any })
	for name, value in numbers do
		local holder = holderOf(root, name)
		if holder then
			set(holder, name, value)
		end
	end
end

-- Suppresses presses for `inputs` for `seconds` (prevents minigame finish inputs from also triggering moves/listeners).
-- Overwrites any previous suppression window.
function MoveSim.IgnorePresses(root: BasePart, inputs: { string }, seconds: number)
	local ignored = 0
	for _, input in inputs do
		assert(bits[input], `MoveSim does not read "{input}"`)
		ignored = bit32.bor(ignored, bits[input])
	end
	MoveSim.Publish(root, { IgnoredKeys = ignored, IgnoredUntil = time() + seconds })
end

-- Sets the allowed moves bitmask for `root` (all moves must belong to the same kit).
function MoveSim.Allow(root: BasePart, names: { string })
	local kit = if names[1] then kitOf[names[1]] else (ruleOf(root, "MoveKit") or "") :: string
	local allowed = 0
	for _, name in names do
		assert(kitOf[name] == kit, `"{name}" is not a move of {kit}`)
		allowed = bit32.bor(allowed, moveBits[name])
	end
	MoveSim.Publish(root, { MoveKit = kit, Allowed = allowed })
end

function MoveSim.CurrentMove(root: BasePart): string?
	local name = stateOf(root):GetAttribute("Move") :: string?
	return if name ~= "" then name else nil
end

-- Returns the current horizontal move direction.
function MoveSim.MoveDirection(root: BasePart): Vector3
	return (stateOf(root):GetAttribute("MoveDirection") or Vector3.zero) :: Vector3
end

-- Returns the previous move's normalized charge (0 to 1).
function MoveSim.MoveCharge(root: BasePart): number
	return (stateOf(root):GetAttribute("MoveCharge") or 0) :: number
end

-- Returns true while winding up a basic attack.
function MoveSim.IsWinding(root: BasePart): boolean
	return ((stateOf(root):GetAttribute("WindingAt") or 0) :: number) > 0
end

-- Returns remaining BasicAttack cooldown in seconds, or nil if the character has no basic attack.
function MoveSim.AttackCooldownLeft(root: BasePart): number?
	if (ruleOf(root, "AttackCooldown") or 0) :: number <= 0 then
		return nil
	end
	return math.max(((stateOf(root):GetAttribute("AttackReadyAt") or 0) :: number) - time(), 0)
end

-- Silently clears the active move (matching `name`, or any move if `name` is nil) without firing OnMove.
function MoveSim.StopMove(root: BasePart, name: string?)
	if not name or stateOf(root):GetAttribute("Move") == name then
		keep(root, "Move", "")
	end
end

function MoveSim.Throw(root: BasePart, velocity: Vector3, duration: number)
	keep(root, "ThrowVelocity", velocity)
	keep(root, "ThrowEndsAt", time() + duration)
end

function MoveSim.IsThrown(root: BasePart): boolean
	return time() < ((stateOf(root):GetAttribute("ThrowEndsAt") or 0) :: number)
end

-- Computes replication lead delay (~ping + margin, clamped to Pull.MaxLeadTime) so client and server start server-initiated pulls/orbits together.
function MoveSim.LeadTime(root: BasePart): number
	local parent = root.Parent
	local player = if parent and parent:IsA("Model") then Players:GetPlayerFromCharacter(parent) else nil
	local ping = if player then player:GetNetworkPing() else 0
	return math.clamp(ping + Pull.LeadMargin, Pull.LeadTime, Pull.MaxLeadTime)
end

-- Pulls `root` linearly toward `to` after LeadTime (overrides state/input; still blocked by walls).
function MoveSim.Pull(root: BasePart, to: Vector3, speed: number)
	keep(root, "PullTo", to)
	keep(root, "PullSpeed", speed)
	local startsAt = time() + MoveSim.LeadTime(root)
	keep(root, "PullStartsAt", startsAt)
	keep(root, "PullEndsAt", startsAt + (to - root.Position).Magnitude / speed + Pull.ExtraTime)
end

-- True during both lead-in and active pull.
function MoveSim.IsPulled(root: BasePart): boolean
	return time() < ((stateOf(root):GetAttribute("PullEndsAt") or 0) :: number)
end

function MoveSim.HasPullStarted(root: BasePart): boolean
	return time() >= ((stateOf(root):GetAttribute("PullStartsAt") or 0) :: number)
end

function MoveSim.StopPull(root: BasePart)
	keep(root, "PullEndsAt", 0)
end

-- Inverts movement keys for `seconds` (never shortens an active inversion).
-- Pass `startsAt` (e.g. `time() + MoveSim.LeadTime(root)`) to sync client/server start; omitting it starts immediately.
function MoveSim.Invert(root: BasePart, seconds: number, startsAt: number?)
	local now = time()
	local from = startsAt or now
	local before = (ruleOf(root, "InvertedUntil") or 0) :: number
	local beforeFrom = (ruleOf(root, "InvertedFrom") or 0) :: number
	MoveSim.Publish(root, {
		InvertedFrom = if before > now then math.min(beforeFrom, from) else from,
		InvertedUntil = math.max(before, from + seconds),
	})
end

function MoveSim.InvertedLeft(root: BasePart): number
	return math.max(((ruleOf(root, "InvertedUntil") or 0) :: number) - time(), 0)
end

-- Registers the character's FlightMove for fuel recharge (pass nil to clear).
function MoveSim.SetFlight(root: BasePart, move: string?)
	MoveSim.Publish(root, { FlightMove = move or "" })
	keep(root, "FuelUsed", 0)
end

-- Returns (remainingFuel, maxFuel), or (nil, nil) if the character has no FlightMove.
function MoveSim.Fuel(root: BasePart): (number?, number?)
	local rules = root:FindFirstChild(RULES)
	local move = moves[(rules and rules:GetAttribute("FlightMove") or "") :: string]
	if not move or not move.Flight then
		return nil, nil
	end
	local used = (stateOf(root):GetAttribute("FuelUsed") or 0) :: number
	return math.max(move.Flight.MaxFuel - used, 0), move.Flight.MaxFuel
end

-- Returns (remainingStamina, maxStamina), or (nil, nil) if MaxStamina is unset.
function MoveSim.Stamina(root: BasePart): (number?, number?)
	local most = (ruleOf(root, "MaxStamina") or 0) :: number
	if most <= 0 then
		return nil, nil
	end
	local used = (stateOf(root):GetAttribute("StaminaUsed") or 0) :: number
	return math.max(most - used / STAMINA_UNITS, 0), most
end

function MoveSim.GiveStamina(root: BasePart, amount: number)
	local state = stateOf(root)
	local used = (state:GetAttribute("StaminaUsed") or 0) :: number
	if used > 0 and amount > 0 then
		keep(root, "StaminaUsed", math.max(used - math.round(amount * STAMINA_UNITS), 0))
	end
end

-- Drains stamina by `amount` (in stamina units, e.g. rate * dt) and resets regen delay.
function MoveSim.DrainStamina(root: BasePart, amount: number)
	local most = (ruleOf(root, "MaxStamina") or 0) :: number
	if most <= 0 or amount <= 0 then
		return
	end
	local state = stateOf(root)
	local maxUnits = math.round(most * STAMINA_UNITS)
	local used =
		math.min((state:GetAttribute("StaminaUsed") or 0) :: number + math.round(amount * STAMINA_UNITS), maxUnits)
	keep(root, "StaminaUsed", used)
	keep(root, "StaminaRest", 0)
	if used >= maxUnits then
		keep(root, "Winded", true)
	end
end

-- Returns true if exhausted and waiting to reach Stamina.SprintFrom.
function MoveSim.IsWinded(root: BasePart): boolean
	return stateOf(root):GetAttribute("Winded") == true
end

-- Only reset characters that have used stamina, avoiding extra attributes on others.
local function refillStamina(root: BasePart)
	if stateOf(root):GetAttribute("StaminaUsed") then
		keep(root, "StaminaUsed", 0)
		keep(root, "StaminaRest", 0)
		keep(root, "Winded", false)
	end
end

function MoveSim.Launch(root: BasePart, speed: number)
	keep(root, "LaunchSpeed", speed)
	keep(root, "LaunchEndsAt", time() + Launch.Duration)
end

function MoveSim.IsLaunching(root: BasePart): boolean
	return time() < ((stateOf(root):GetAttribute("LaunchEndsAt") or 0) :: number)
end

function MoveSim.IsLow(root: BasePart): boolean
	return stateOf(root):GetAttribute("Low") == true
end

-- Orbits `root` around a static `center` after LeadTime (overrides state/input).
-- `shape` specifies target Radius, total Rise, and number of Turns.
function MoveSim.Orbit(
	root: BasePart,
	center: Vector3,
	shape: { Radius: number, Rise: number, Turns: number },
	duration: number
)
	local startsAt = time() + MoveSim.LeadTime(root)
	MoveSim.Publish(root, {
		OrbitCenter = center,
		OrbitFrom = root.Position - center,
		OrbitShape = Vector3.new(shape.Radius, shape.Rise, shape.Turns),
		OrbitStartsAt = startsAt,
		OrbitEndsAt = startsAt + duration,
	})
end

-- True during both lead-in and active orbit.
function MoveSim.IsOrbiting(root: BasePart): boolean
	return time() < ((ruleOf(root, "OrbitEndsAt") or 0) :: number)
end

function MoveSim.StopOrbit(root: BasePart)
	MoveSim.Publish(root, { OrbitEndsAt = 0 })
end

function MoveSim.StopThrow(root: BasePart)
	keep(root, "ThrowEndsAt", 0)
	keep(root, "LaunchEndsAt", 0)
	keep(root, "PullEndsAt", 0)
end

-- Stops all active impulses, orbits, and velocity before teleporting or resetting position.
function MoveSim.Halt(root: BasePart)
	MoveSim.StopThrow(root)
	MoveSim.StopOrbit(root)
	keep(root, "Drifting", false)
	keep(root, "Velocity", Vector3.zero)
	root.AssemblyLinearVelocity = Vector3.zero
end

-- Resets stamina and all movement/ability cooldowns.
function MoveSim.ResetCooldowns(root: BasePart)
	refillStamina(root)
	for _, name in
		{ "MoveReadyAt", "AttackReadyAt", "JumpReadyAt", "SpringReadyAt", "WallsUsed", "AirMoves", "FuelUsed" }
	do
		keep(root, name, 0)
	end
end

-- Clears all active moves, impulses, and cooldowns while keeping held input state.
function MoveSim.Reset(root: BasePart)
	refillStamina(root)
	MoveSim.StopMove(root)
	MoveSim.StopThrow(root)
	MoveSim.Publish(root, { InvertedFrom = 0, InvertedUntil = 0, OrbitEndsAt = 0 })
	keep(root, "MoveReadyAt", 0)
	keep(root, "WallsUsed", 0)
	keep(root, "AirMoves", 0)
	keep(root, "FuelUsed", 0)
	keep(root, "WindingAt", 0)
	keep(root, "SpringReadyAt", 0)
	keep(root, "JumpReadyAt", 0)
	keep(root, "Drifting", false)
end

-- Consumes and returns the last Spring instance that launched `root`, if any.
function MoveSim.TakeSpring(root: BasePart): Instance?
	local spring = springs[root]
	springs[root] = nil
	return spring
end

-- Consumes and returns the last target bounced off or struck by `root`, if any.
function MoveSim.TakeTouched(root: BasePart): Model?
	local character = touched[root]
	touched[root] = nil
	return character
end

-- For both ---------------------------------------------------------------------------------------------

-- Rotates horizontal unit vector `from` toward `to` by at most `most` radians.
function MoveSim.TurnToward(from: Vector3, to: Vector3, most: number): Vector3
	if from:Angle(to) <= most then
		return to
	end
	-- Break ~180-degree turns consistently so floating-point noise doesn't split client/server direction.
	local side = if from:Cross(to).Y >= -Predicted.TurnTie then 1 else -1
	return CFrame.fromAxisAngle(Vector3.yAxis, most * side) * from
end

local function bySpeed(range: { Slow: number, Fast: number }, speed: number): number
	return range.Slow + (range.Fast - range.Slow) * math.clamp(speed / Momentum.FullSpeed, 0, 1)
end

-- Quantize persistent state to prevent client/server float drift from cascading into mispredicts.
local function rounded(value: number, unit: number): number
	return math.round(value / unit) * unit
end

local function roundedVector(velocity: Vector3): Vector3
	return Vector3.new(
		rounded(velocity.X, VELOCITY_UNIT),
		rounded(velocity.Y, VELOCITY_UNIT),
		rounded(velocity.Z, VELOCITY_UNIT)
	)
end

-- Advances horizontal velocity `from` toward `goal` by one step using Momentum rules.
function MoveSim.ApplyMomentum(
	from: Vector3,
	goal: Vector3,
	inertiaScale: number,
	deltaTime: number,
	accelerationScale: number?
): Vector3
	if inertiaScale <= 0 then
		return goal
	end
	local time = deltaTime / inertiaScale
	local speed, goalSpeed = from.Magnitude, goal.Magnitude
	local turnsFreely = speed <= Momentum.FreeTurnSpeed
	local braking = bySpeed(Momentum.Deceleration, speed) * time
	if goalSpeed == 0 or (not turnsFreely and from:Angle(goal) > math.rad(Momentum.BrakeAngle)) then
		return if speed <= braking then Vector3.zero else from.Unit * (speed - braking)
	end
	local direction = goal.Unit
	if not turnsFreely then
		direction = MoveSim.TurnToward(from.Unit, direction, math.rad(bySpeed(Momentum.TurnRate, speed)) * time)
	end
	local most = if goalSpeed > speed
		then bySpeed(Momentum.Acceleration, speed) * (accelerationScale or 1) * time
		else braking
	speed += math.clamp(goalSpeed - speed, -most, most)
	return if speed == goalSpeed and direction == goal.Unit then goal else direction * speed
end

local function pick(value: number | Range, charge: number): number
	return if type(value) == "number" then value else value.Min + (value.Max - value.Min) * charge
end

-- Lowers HipHeight and moves non-root body parts to LowHitboxCollisionGroup so only root collides.
local function setLow(
	character: Model,
	humanoid: Humanoid,
	root: BasePart,
	isLow: boolean,
	hipHeight: number,
	group: string
)
	keep(root, "Low", isLow)
	humanoid.HipHeight = hipHeight
	for _, part in character:GetDescendants() do
		if part:IsA("BasePart") and part ~= root then
			part.CollisionGroup = if isLow then MovementConfig.LowHitboxCollisionGroup else group
		end
	end
end

-- Returns the character's BodyGroup attribute; see CharacterBody.
local function bodyGroup(root: BasePart): string
	local rules = root:FindFirstChild(RULES)
	return (rules and rules:GetAttribute("BodyGroup") or "Default") :: string
end

-- Client check: finds the first tagged character within `range` with line-of-sight.
local function findTouched(root: BasePart, tag: string, range: number): Model?
	for _, character in CollectionService:GetTagged(tag) do
		local target = character:FindFirstChild("HumanoidRootPart") :: BasePart?
		if target and target ~= root then
			local position = target.Position
			if
				(position - root.Position).Magnitude <= range
				and Hitbox.CanReach(root.Position, position, bodyGroup(root))
			then
				return character :: Model
			end
		end
	end
	return nil
end

-- Server check: finds the closest tagged character valid under Rewind.CouldTouch and line-of-sight.
local function checkTouch(player: Player, root: BasePart, tag: string, range: number): Model?
	local found: Model?, nearest = nil, math.huge
	for _, character in CollectionService:GetTagged(tag) do
		local target = character:FindFirstChild("HumanoidRootPart") :: BasePart?
		local distance = if target and target ~= root then Rewind.CouldTouch(player, root, target, range) else nil
		if
			target
			and distance
			and distance < nearest
			and Hitbox.CanReach(root.Position, Rewind.Seen(player, target, true).Position, bodyGroup(root))
		then
			found, nearest = character :: Model, distance
		end
	end
	return found
end

local function cameraDirection(player: Player, root: BasePart): Vector3
	local look = player:GetCameraState().CFrame.LookVector * FLAT
	return if look.Magnitude > 0 then look.Unit else (root.CFrame.LookVector * FLAT).Unit
end

-- Computes initial dive velocity clamped between MinRise and MaxRise.
local function diveVelocity(player: Player, root: BasePart, dive: Dive): Vector3
	local rise = math.clamp(player:GetCameraState().CFrame.LookVector.Y, dive.MinRise, dive.MaxRise)
	local ahead = cameraDirection(player, root) * math.sqrt(1 - rise * rise)
	local up = if rise > 0 then dive.UpScale or 1 else 1
	return (ahead + Vector3.yAxis * rise * up) * dive.Speed
end

local function step(player: Player, deltaTime: number)
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	local inputs = player:FindFirstChild(Predicted.InputContext) :: any
	if not character or not humanoid or not root or not inputs then
		return
	end
	local drift = root:FindFirstChild("BodyDrift") :: LinearVelocity?
	local launch = root:FindFirstChild("BodyLaunch") :: LinearVelocity?
	local force = root:FindFirstChild("BodyForce") :: VectorForce?
	local rules = root:FindFirstChild(RULES)
	local effects = root:FindFirstChild(EFFECTS)
	local gates = root:FindFirstChild(GATES)
	local state = root:FindFirstChild(STATE)
	if not state or not drift or not launch or not force or not rules or not rules:GetAttribute("Mode") then
		return
	end
	local function get(name: string, default: any?): any
		local value = state:GetAttribute(name)
		return if value == nil then default else value
	end

	local function rule(name: string): any
		local place = PLACES[name]
		local holder = if place == EFFECTS then effects elseif place == GATES then gates else rules
		return if holder then holder:GetAttribute(name) else nil
	end

	local now = time()
	local mode: string = rule("Mode")
	local wanted = humanoid.MoveDirection * FLAT
	local isInverted = now < (rule("InvertedUntil") or 0) and now >= (rule("InvertedFrom") or 0)
	if isInverted then
		wanted = -wanted
	end
	if isInverted or get("Inverted", false) then
		keep(root, "Inverted", isInverted)
		humanoid.AutoRotate = not isInverted -- prevent AutoRotate from facing inverted direction (re-applied every step because rewinds reset it)
	end

	-- Keys ---------------------------------------------------------------------------------------------
	local before: number = get("Held", 0)
	local held = 0
	for input, bit in bits do
		local action = inputs:FindFirstChild(input) :: any
		if action and action:GetState() then
			held += bit
		end
	end
	keep(root, "Held", held)
	local function isHeld(input: string): boolean
		return bit32.btest(held, bits[input])
	end
	local changed = bit32.bxor(before, held)

	-- Step counters are clamped to max needed thresholds so transient floor mismatches resync quickly.
	local grounded = humanoid.FloorMaterial ~= Enum.Material.Air
	local resting = moves[rule("FlightMove") or ""]
	local tank = if resting then resting.Flight else nil
	local rechargeSteps = if tank and tank.RechargeRate then stepsFor(tank.RechargeDelay or 0) else 0
	keep(root, "GroundedSteps", if grounded then math.min(get("GroundedSteps", 0) + 1, rechargeSteps) else 0)
	keep(root, "AirborneSteps", if grounded then 0 else math.min(get("AirborneSteps", 0) + 1, longestInAir))
	if grounded and now >= get("LaunchEndsAt", 0) then -- avoid resetting while a launch is still lifting off
		keep(root, "WallsUsed", 0)
		keep(root, "AirMoves", 0)
	end

	-- Moves --------------------------------------------------------------------------------------------
	local moveName: string = get("Move", "")
	local move: Move? = moves[moveName]
	if move and not isServer and now < get("MoveStartedAt", 0) - deltaTime / 2 then
		-- During client mispredict replay, ignore a Move attribute that hasn't started yet at the current step time.
		move = nil
	end
	local function report(phase: Phase)
		if isServer then
			table.insert(moveEvents, { player = player, move = moveName, phase = phase })
		end
	end
	local function begin(name: string, direction: Vector3)
		moveName, move = name, moves[name]
		keep(root, "Move", name)
		keep(root, "MoveStartedAt", now)
		keep(root, "MoveDirection", direction)
		keep(root, "BounceReadyAt", 0)
		keep(root, "SteersAt", 0)
		keep(root, "ExtraTime", 0)
		keep(root, "MoveTaps", 0)
		keep(root, "CrashAt", 0)
		local dive = moves[name].Dives
		if dive then
			keep(root, "DiveVelocity", diveVelocity(player, root, dive))
		end
		local flight = moves[name].Flight
		if flight and flight.FillsOnStart then
			keep(root, "FuelUsed", 0)
		end
		if moves[name].Pop then
			MoveSim.Launch(root, moves[name].Pop :: number)
		end
		AnimationPlayer.Play(character, kitOf[name], name)
		report("Start")
	end
	local function finish(phase: Phase)
		report(phase)
		moveName, move = "", nil
		keep(root, "Move", "")
	end
	local function isAllowed(name: string): boolean
		return rule("MoveKit") == kitOf[name] and bit32.btest(rule("Allowed") or 0, moveBits[name])
	end
	-- Initial horizontal direction for starting a move.
	local function directionOf(name: string): Vector3
		if moves[name].KeepsCourse and move then
			return get("MoveDirection")
		end
		local ahead = root.CFrame.LookVector * FLAT
		return if moves[name].FacesAhead and ahead.Magnitude > 0 then ahead.Unit else cameraDirection(player, root)
	end
	-- Validates start conditions for `name` and returns its initial direction, or nil.
	local function canStart(name: string): Vector3?
		local new = moves[name]
		if not isAllowed(name) then
			return nil
		elseif new.Cooldown and get("LastMove") == name and now < get("MoveReadyAt", 0) then
			return nil -- local cooldown check covers Allowed replication lag
		elseif (new.Grounded and not grounded) or (new.Moving and wanted.Magnitude == 0) then
			return nil
		elseif new.MaxPerAir and get("AirMoves", 0) >= new.MaxPerAir then
			return nil
		elseif new.Flight and not new.Flight.FillsOnStart and get("FuelUsed", 0) >= new.Flight.MaxFuel then
			return nil
		elseif new.StaminaDrain and get("Winded", false) then
			return nil
		elseif new.Airborne then
			if get("AirborneSteps", 0) < stepsFor(Predicted.MinAirTime) then
				return nil
			end
		elseif new.Wall then
			local wall = new.Wall
			if get("AirborneSteps", 0) < stepsFor(wall.MinAirTime) or get("WallsUsed", 0) >= wall.MaxJumps then
				return nil
			end
			return Hitbox.NearestWall(character, root, wall.WallRange, wall.WallMaxSlope)
		end
		return if new.Moving then wanted.Unit else directionOf(name)
	end
	local function tryStart(input: string): boolean
		for _, name in startedBy[input] or {} do
			local direction = canStart(name)
			if direction then
				keep(root, "MoveCharge", 0)
				begin(name, direction)
				if moves[name].Cooldown then
					keep(root, "LastMove", name)
					keep(root, "MoveReadyAt", now + moves[name].Cooldown :: number)
				end
				if moves[name].Wall then
					keep(root, "WallsUsed", get("WallsUsed", 0) + 1)
				end
				if moves[name].MaxPerAir then
					keep(root, "AirMoves", get("AirMoves", 0) + 1)
				end
				return true
			end
		end
		return false
	end

	-- Humanoid floor detection lags during fast downward dives, so raycast ahead for landing.
	local function hasLanded(dive: Dive, elapsed: number): boolean
		local falling = (get("DiveVelocity") :: Vector3).Y - dive.Gravity * elapsed
		if grounded or falling > 0 then
			return grounded and falling <= 0
		end
		local hitbox, size = Hitbox.Get(character, humanoid, root, get("Low", false))
		local params = RaycastParams.new()
		params.FilterDescendantsInstances = { character }
		params.RespectCanCollide = true
		params.CollisionGroup = root.CollisionGroup
		local reach = size.Y / 2 + Predicted.DiveFloorReach - falling * deltaTime
		return workspace:Raycast(hitbox.Position, -Vector3.yAxis * reach, params) ~= nil
	end

	-- Verifies the character still has a grippable wall behind them and no floor underneath.
	local function holdsOn(holds: any, elapsed: number): boolean
		local away = get("MoveDirection") :: Vector3
		if away.Magnitude == 0 or not Hitbox.CastWall(character, root, -away, holds.Range, holds.Radius, true) then
			return false
		elseif elapsed < Predicted.TakeoffTime then
			return true
		end
		-- Sample slightly behind and ahead of center to catch narrow ledges and sloped walls.
		local hitbox, size = Hitbox.Get(character, humanoid, root, get("Low", false))
		local reach = size.Y / 2 + holds.FloorReach
		for side = -1, 1 do
			local from = hitbox.Position + away * holds.Radius * side
			if Hitbox.HasFloor(character, root, from, reach, holds.MaxSlope) then
				return false
			end
		end
		return true
	end

	local free = mode == "Free"
	if move then
		local elapsed = now - get("MoveStartedAt")
		local duration = pick(move.Duration, get("MoveCharge", 0)) + get("ExtraTime", 0)
		local flight = move.Flight
		-- elapsed > 0 guards against negative values during mispredict replay.
		local released = elapsed > 0
			and elapsed < duration
			and move.NextOnRelease == true
			and not isHeld(move.Input :: string)
		if not free then
			finish("End")
		-- Intentional duplicate branch: keep flight termination separate from tap/hold checks below.
		elseif flight and (get("FuelUsed", 0) >= flight.MaxFuel or (grounded and elapsed >= Predicted.TakeoffTime)) then
			finish("End")
		elseif released and move.Tap and elapsed < move.Tap.Time then
			begin(move.Tap.Next, directionOf(move.Tap.Next))
		elseif
			elapsed >= duration
			or released
			or (move.Holds and not holdsOn(move.Holds, elapsed))
			or (move.NextOnLand and grounded and not move.Dives and (not move.Pop or elapsed >= Predicted.TakeoffTime))
			or (move.Dives and move.NextOnLand and hasLanded(move.Dives, elapsed))
		then
			if move.Dives and move.NextOnLand and elapsed < duration then -- clear vertical dive momentum on landing, preserving horizontal velocity
				root.AssemblyLinearVelocity *= FLAT
			end
			if move.Next and (grounded or not move.NextOnLand) then
				local charge = if move.Taps then get("MoveTaps", 0) / move.Taps else elapsed / duration
				keep(root, "MoveCharge", math.clamp(charge, 0, 1))
				begin(move.Next, directionOf(move.Next))
			else
				finish(if released then "Release" else "End")
			end
		end
	end
	local function swing(isHeldSwing: boolean)
		keep(root, "SwungAt", now)
		keep(root, "AttackReadyAt", now + rule(if isHeldSwing then "HeldCooldown" else "AttackCooldown"))
		keep(root, "SwingAlt", not get("SwingAlt", false))
		AnimationPlayer.Play(character, "Combat", ATTACK)
		if isServer then
			table.insert(events, { Player = player, Input = ATTACK, Pressed = true, Held = isHeldSwing })
		end
	end
	local crouching: boolean = get("Crouching", false)
	local ignored: number = if now < (rule("IgnoredUntil") or 0) then rule("IgnoredKeys") or 0 else 0
	for _, input in Predicted.Inputs do
		if not bit32.btest(changed, bits[input]) then
			continue
		end
		local pressed = isHeld(input)
		if pressed and bit32.btest(ignored, bits[input]) then -- see MoveSim.IgnorePresses
			continue
		end
		if input == ATTACK and pressed and (rule("AttackCooldown") or 0) > 0 then -- characters without AttackCooldown handle BasicAttack as a normal key
			if move or not rule("CanAttack") or now < get("AttackReadyAt", 0) then
				continue
			end
			if (rule("AttackWindup") or 0) > 0 then
				keep(root, "WindingAt", now) -- windup completes below on release or max windup time
				AnimationPlayer.Play(character, "Combat", "BasicAttackWindup")
			else
				swing(false)
			end
			continue
		end
		if pressed and move then
			local into = if move.Into then move.Into[input] else nil
			if into and free and isAllowed(into.Next) and (grounded or not moves[into.Next].Grounded) then
				if into.WallRange then
					local course = get("MoveDirection")
					if course.Magnitude < 1e-3 then
						course = root.AssemblyLinearVelocity * FLAT
					end
					if course.Magnitude < 1e-3 then
						continue
					end
					local hitbox, size = Hitbox.Get(character, humanoid, root, get("Low", false))
					if not Hitbox.FindWall(root, hitbox, size, course, { character }, true, into.WallRange) then
						continue
					end
				end
				if into.Away then
					MoveSim.Throw(root, get("MoveDirection") * into.Away.Speed, into.Away.Duration)
					if into.Away.UpSpeed > 0 then -- 0 preserves current vertical velocity
						MoveSim.Launch(root, into.Away.UpSpeed)
					end
				end
				begin(into.Next, directionOf(into.Next))
				continue
			end
			if move.Taps and input == move.Input then
				keep(root, "MoveTaps", get("MoveTaps", 0) + 1)
			end
			if move.Leap and input == move.Input then
				MoveSim.Throw(root, get("MoveDirection") * move.Leap.AwaySpeed, move.Leap.AwayDuration)
				MoveSim.Launch(root, move.Leap.UpSpeed)
				finish("Leap")
				continue
			end
			if move.EndsOnKey and input == move.Input then
				finish("End")
				continue
			end
		elseif pressed and free and tryStart(input) then
			continue
		end
		if input == "Crouch" then
			crouching = pressed
			keep(root, "Crouching", crouching)
		end
		if isServer then
			table.insert(events, { Player = player, Input = input, Pressed = pressed })
		end
	end
	local windingAt: number = get("WindingAt", 0)
	if windingAt > 0 then
		local woundFor = now - windingAt
		if move or not rule("CanAttack") then
			keep(root, "WindingAt", 0) -- canceled by move or inability to attack
		elseif not isHeld(ATTACK) or woundFor >= rule("AttackWindup") then
			keep(root, "WindingAt", 0)
			swing(woundFor > rule("AttackTapTime"))
		end
	end
	if next(moveAnimations) then -- stop looping move animations once the move ends
		local current = if moveName ~= "" then AnimationPlayer.IdOf(character, kitOf[moveName], moveName) else nil
		AnimationPlayer.StopLoops(character, moveAnimations, current)
	end
	if mode == "Carried" then
		return
	end

	-- Client drives contact timing via the virtual Touch input so bounces/strikes trigger on the exact same step
	-- for both sides (preventing rubber-banding); the server validates the hit with Rewind.
	local touch = inputs:FindFirstChild(Predicted.TouchInput)
	local touches = touch ~= nil and touch:GetState()
	if move and move.Bounces and touches and now >= get("BounceReadyAt", 0) then
		local range = move.Bounces.ContactRange
		local killer = if isServer then checkTouch(player, root, Predicted.KillerTag, range) else nil
		if killer or not isServer then
			local bounce = move.Bounces.Bounce
			keep(root, "BounceReadyAt", now + (move.Bounces.RehitTime or 0))
			MoveSim.Throw(root, -get("MoveDirection") * bounce.Speed, bounce.Duration)
			MoveSim.Launch(root, bounce.UpSpeed)
			if isServer then
				touched[root] = killer
			end
			if move.Bounces.Ends then
				finish("Bounce")
			else
				report("Bounce")
			end
		end
	end

	if move and move.Strikes and touches and now - get("MoveStartedAt") >= (move.Strikes.After or 0) then
		local range = move.Strikes.ContactRange
		local tag = if move.Strikes.Killers then Predicted.KillerTag else Predicted.StrikableTag
		local struck = if isServer then checkTouch(player, root, tag, range) else nil
		if struck or not isServer then
			if struck then
				touched[root] = struck
			end
			finish("Strike")
		end
	end

	if move and move.Grabs and touches then
		local grabs = move.Grabs
		local killer = if isServer then checkTouch(player, root, Predicted.KillerTag, grabs.ContactRange) else nil
		if killer or not isServer then
			if killer then
				touched[root] = killer
			end
			begin(grabs.Next, get("MoveDirection"))
		end
	end

	local heading: Vector3 = if move and move.Clings and move.Clings.Ahead then get("MoveDirection") else wanted
	local clings = if move and not grounded and heading.Magnitude > 0 then move.Clings else nil
	if clings and now - get("MoveStartedAt") >= clings.After and now >= get("ThrowEndsAt", 0) then
		local flush = clings.Flush
		local away: Vector3?, at: Vector3? = nil, nil
		if get("WallsUsed", 0) >= clings.Max then
			away = nil
		elseif flush then
			local wall = Hitbox.CastWall(character, root, heading * FLAT, clings.Range, flush.Radius, true)
			if wall and math.abs(wall.Normal.Y) <= clings.MaxSlope then
				away, at = (wall.Normal * FLAT).Unit, wall.Position
			end
		else
			away = Hitbox.NearestWall(character, root, clings.Range, clings.MaxSlope, true)
		end
		if away and heading.Unit:Dot(away) < -CLING_STEERING then
			keep(root, "WallsUsed", get("WallsUsed", 0) + 1)
			if flush and at then -- snap against the spherecast hit point since nearby geometry may not match
				local beside = Vector3.new(at.X, root.Position.Y, at.Z)
				root.CFrame = CFrame.lookAlong(beside + away * flush.Offset, away)
				root.AssemblyLinearVelocity = Vector3.zero
			end
			begin(clings.Next, away)
		end
	end

	-- Flight -------------------------------------------------------------------------------------------
	local flight = if move then move.Flight else nil
	local climbing = flight ~= nil and isHeld("Jump")
	if flight then
		local drain = flight.BaseDrainRate * (if climbing then flight.ClimbDrainMultiplier else 1)
		keep(root, "FuelUsed", rounded(math.min(get("FuelUsed", 0) + drain * deltaTime, flight.MaxFuel), FUEL_UNIT))
	elseif get("FuelUsed", 0) > 0 and rechargeSteps > 0 and get("GroundedSteps", 0) >= rechargeSteps then
		local refill = (tank :: Flight).RechargeRate :: number * deltaTime
		keep(root, "FuelUsed", rounded(math.max(get("FuelUsed", 0) - refill, 0), FUEL_UNIT))
	end

	-- Stamina ------------------------------------------------------------------------------------------
	local maxStamina: number = (rule("MaxStamina") or 0) * STAMINA_UNITS
	local isWinded: boolean = get("Winded", false)
	if maxStamina > 0 then
		local used: number = get("StaminaUsed", 0)
		local sprints = free
			and (not move or move.AsUsual == true)
			and isHeld("Sprint")
			and not isWinded
			and not (get("Low", false) or crouching or rule("Rooted"))
			and wanted.Magnitude > 0
			and rule("SprintSpeed") > rule("WalkSpeed")
		local drain: number = if move and move.StaminaDrain then move.StaminaDrain elseif sprints then 1 else 0
		if drain > 0 then
			local rate = Stamina.DrainPerSecond * drain * (rule("StaminaDrainScale") or 1)
			used = math.min(used + math.round(rate * STAMINA_RATE), maxStamina)
			keep(root, "StaminaRest", 0)
			if used >= maxStamina then
				isWinded = true
				if move and move.StaminaDrain then
					finish("End")
				end
			end
		else
			local restSteps = stepsFor(Stamina.RegenDelay)
			local rested = math.min(get("StaminaRest", 0) + 1, restSteps)
			keep(root, "StaminaRest", rested)
			if rested >= restSteps then
				used = math.max(
					used - math.round(Stamina.RegenPerSecond * STAMINA_RATE * (rule("StaminaGainScale") or 1)),
					0
				)
			end
			if maxStamina - used >= maxStamina * Stamina.SprintFrom then
				isWinded = false
			end
		end
		keep(root, "StaminaUsed", used)
		keep(root, "Winded", isWinded)
	end

	local pull: Vector3? = nil
	if now >= get("PullStartsAt", 0) and now < get("PullEndsAt", 0) then
		local offset = get("PullTo") - root.Position
		if offset.Magnitude > Pull.ArriveRange then
			pull = offset.Unit * math.min(get("PullSpeed"), offset.Magnitude * Pull.Easing)
		else
			keep(root, "PullEndsAt", 0)
		end
	end

	if now >= (rule("OrbitStartsAt") or 0) and now < (rule("OrbitEndsAt") or 0) then
		local from: Vector3, shape: Vector3 = rule("OrbitFrom"), rule("OrbitShape")
		local out = from * FLAT
		local share =
			math.clamp((now + deltaTime - rule("OrbitStartsAt")) / (rule("OrbitEndsAt") - rule("OrbitStartsAt")), 0, 1)
		local arrived = math.min(share / Orbit.ApproachShare, 1)
		local radius = out.Magnitude + (shape.X - out.Magnitude) * arrived
		local turn = CFrame.fromAxisAngle(Vector3.yAxis, shape.Z * 2 * math.pi * share)
		local direction = turn * (if out.Magnitude > 0 then out.Unit else Vector3.zAxis)
		local goal = rule("OrbitCenter") + direction * radius + Vector3.yAxis * (from.Y + (shape.Y - from.Y) * share)
		local needed = (goal - root.Position) / deltaTime
		pull = if needed.Magnitude > Orbit.MaxSpeed then needed.Unit * Orbit.MaxSpeed else needed
	end

	-- Height -------------------------------------------------------------------------------------------
	local moveState = if move and not move.AsUsual then states[moveName] else nil
	local low: boolean = get("Low", false)
	local wantsLow = low -- KeepsHeight states preserve current low state
	if moveState then
		wantsLow = moveState.HitboxHeight ~= nil
	elseif free then
		wantsLow = crouching
	elseif not rule("KeepsHeight") then
		wantsLow = rule("StateLow")
	end
	if wantsLow ~= low and (wantsLow or Hitbox.CanStand(character, humanoid, root, rule("StandingHipHeight"))) then
		low = wantsLow
		setLow(
			character,
			humanoid,
			root,
			low,
			rule(if low then "LowHipHeight" else "StandingHipHeight"),
			rule("BodyGroup")
		)
	end

	local hitbox, size = Hitbox.Get(character, humanoid, root, low)
	local around = Surroundings.Read(character, hitbox, size, rule("UsesGimmicks"))

	-- Speed --------------------------------------------------------------------------------------------
	local speed: number
	if moveState then
		speed = moveState.Speed or rule(moveState.SpeedStat)
	elseif free then
		speed = if rule("Rooted")
			then 0
			elseif low then rule("CrouchSpeed")
			elseif isHeld("Sprint") and not isWinded then rule("SprintSpeed")
			else rule("WalkSpeed")
	else
		speed = rule("StateSpeed")
	end
	if flight then
		speed = flight.HorizontalSpeed / (if climbing then flight.ClimbDrainMultiplier else 1)
	end
	-- Expire timed speed modifiers locally at SpeedChangesAt without waiting for server cleanup.
	local changesAt: number = rule("SpeedChangesAt") or 0
	local isChanged = changesAt > 0 and now >= changesAt
	local scale: number = rule(if isChanged then "SpeedScaleAfter" else "SpeedScale") * around.SpeedScale
	if move then
		if move.LaunchSpeedScale and now - get("MoveStartedAt") < move.LaunchTime :: number then
			scale *= pick(move.LaunchSpeedScale, get("MoveCharge", 0))
		end
		if move.Ramp then
			local share = math.clamp((now - get("MoveStartedAt")) / move.Ramp.Time, 0, 1)
			scale *= move.Ramp.From + (move.Ramp.To - move.Ramp.From) * share
		end
	end
	-- Zero-speed states (e.g. Stunned) ignore additive speed modifiers.
	speed = if speed > 0
		then math.max((speed + rule(if isChanged then "SpeedAddAfter" else "SpeedAdd")) * scale, 0)
		else 0
	humanoid.WalkSpeed = speed
	humanoid.AutoRotate = not (move ~= nil and move.Holds ~= nil)

	-- Jumping ------------------------------------------------------------------------------------------
	-- Humanoid handles jump execution; apply JumpCooldown only after entering the Jumping state.
	local jumping = humanoid:GetState() == Enum.HumanoidStateType.Jumping
	if jumping and not get("WasJumping", false) and humanoid.JumpPower > 0 then
		keep(root, "JumpReadyAt", now + rule("JumpCooldown"))
	end
	keep(root, "WasJumping", jumping)
	local canJump = if moveState
		then moveState.CanJump
		elseif free then not (low or rule("Rooted"))
		else rule("StateJump")
	canJump = canJump and (jumping or now >= get("JumpReadyAt", 0))
	humanoid.JumpPower = if canJump then rule("JumpPower") else 0

	-- Up and down --------------------------------------------------------------------------------------
	local launchEndsAt: number = get("LaunchEndsAt", 0)
	if around.Spring and rule("CanSpring") and now >= launchEndsAt and now >= get("SpringReadyAt", 0) then
		launchEndsAt = now + Launch.Duration
		keep(root, "LaunchSpeed", around.SpringSpeed)
		keep(root, "LaunchEndsAt", launchEndsAt)
		keep(root, "SpringReadyAt", now + rule("SpringCooldown"))
		if isServer then
			springs[root] = around.Spring
		end
	end
	local vertical: number? = nil
	if move then
		vertical = if move.Hovers then 0 elseif move.Falls then -move.Falls else nil
		if move.Dives then
			vertical = (get("DiveVelocity") :: Vector3).Y - move.Dives.Gravity * (now - get("MoveStartedAt"))
		end
	end
	if flight then
		local goal = if climbing
			then flight.AscentSpeed
			elseif flight.DiveSpeed and isHeld("Crouch") then -flight.DiveSpeed
			else -flight.DescentRate
		local from = root.AssemblyLinearVelocity.Y
		local most = flight.VerticalAcceleration * deltaTime
		vertical = from + math.clamp(goal - from, -most, most)
	end
	if now < launchEndsAt then
		vertical = get("LaunchSpeed")
	end
	if pull then
		vertical = (pull :: Vector3).Y
	end
	launch.LineVelocity = vertical or 0
	launch.Enabled = vertical ~= nil
	local push: Vector3 = (rule("Push") + around.Push) * rule("PushScale")
	local lift = workspace.Gravity * (1 - rule("GravityScale") * around.GravityScale) + push.Y
	force.Force = Vector3.yAxis * lift * root.AssemblyMass
	force.Enabled = lift ~= 0
	push *= FLAT

	-- Sideways -----------------------------------------------------------------------------------------
	-- Humanoid overrides external forces/friction, so custom movement controls horizontal velocity via LinearVelocity.
	if move and move.Steer == "Camera" and now >= get("SteersAt", 0) then
		local most = math.rad(move.TurnRate :: number) * deltaTime
		keep(root, "MoveDirection", MoveSim.TurnToward(get("MoveDirection"), cameraDirection(player, root), most))
	end
	-- Use stored Velocity unless Humanoid physics (slopes, walls, ladders) diverged past VelocityTolerance;
	-- ignore small differences (float noise) and never resync during active drift (client velocity may lag).
	local measured = root.AssemblyLinearVelocity * FLAT
	local from: Vector3 = get("Velocity", measured)
	if not get("Drifting", false) and (from - measured).Magnitude > Predicted.VelocityTolerance then
		from = measured
	end
	if move and move.StopsAtWall then
		local course = if move.Grip and get("Drifting", false) then from else get("MoveDirection")
		if
			course.Magnitude > 0 and Hitbox.FindWall(root, hitbox, size, course, { character }, true, move.StopsAtWall)
		then
			finish("End")
		end
	end
	if move and move.Crashes then
		local crashAt: number = get("CrashAt", 0)
		if crashAt == 0 and now >= get("ThrowEndsAt", 0) and from.Magnitude >= move.Crashes.MinSpeed then
			local wall = Hitbox.FindWall(root, hitbox, size, from, { character }, true, from.Magnitude * deltaTime)
			if wall and -from:Dot(wall) >= move.Crashes.MinSpeed then
				crashAt = now + (move.Crashes.Grace or 0)
				keep(root, "CrashAt", crashAt)
			end
		end
		if crashAt > 0 and now >= crashAt then
			finish("Crash")
		end
	end
	if move and move.Kicks and now >= get("ThrowEndsAt", 0) and get("WallsUsed", 0) < move.Kicks.Max then
		local kicks = move.Kicks
		-- Check actual velocity first, then intended MoveDirection (in case already pressed flush against a wall).
		for _, course in { from, get("MoveDirection") :: Vector3 } do
			if course.Magnitude < 1e-3 then
				continue
			end
			local travel = kicks.Range + math.max(from.Magnitude, speed) * deltaTime
			local wall = Hitbox.FindWall(root, hitbox, size, course, { character }, true, travel)
			local into = if wall then -course.Unit:Dot(wall) else 0
			if not wall or into < KICK_STEERING then
				continue
			end
			local along = course.Unit + wall * into
			local out = math.max(into, kicks.MinAway)
			local away = if along.Magnitude > 1e-3
				then along.Unit * math.sqrt(1 - math.min(out, 1) ^ 2) + wall * out
				else wall
			away = roundedVector(away).Unit
			keep(root, "MoveDirection", away)
			keep(root, "SteersAt", now + kicks.SteerDelay)
			keep(root, "WallsUsed", get("WallsUsed", 0) + 1)
			MoveSim.Throw(root, away * kicks.Speed, kicks.Duration)
			MoveSim.Launch(root, kicks.UpSpeed)
			if kicks.StaminaGain and kicks.StaminaGain > 0 then
				keep(
					root,
					"StaminaUsed",
					math.max(0, get("StaminaUsed", 0) - math.round(kicks.StaminaGain * STAMINA_UNITS))
				)
			end
			root.CFrame = CFrame.lookAlong(root.Position, away)
			report("Kick")
			break
		end
	end
	if move and move.Ricochets then
		local ricochets = move.Ricochets
		local direction: Vector3 = get("MoveDirection")
		local passes = rule("PassesCharacters")
		local wall = Hitbox.FindWall(root, hitbox, size, direction, { character }, passes, speed * deltaTime)
		if wall and direction:Dot(wall) < 0 then
			keep(root, "MoveDirection", (direction - 2 * direction:Dot(wall) * wall).Unit)
			keep(root, "SteersAt", now + ricochets.BounceSteerDelay)
			local most = ricochets.MaxDuration - pick(move.Duration, get("MoveCharge", 0))
			keep(root, "ExtraTime", math.min(get("ExtraTime", 0) + ricochets.WallBounceExtension, most))
			report("Ricochet")
		end
	end
	local velocity: Vector3
	local sliding = true -- false lets Humanoid drive velocity normally
	if pull then
		velocity = pull * FLAT
	elseif now < get("ThrowEndsAt", 0) then
		velocity = get("ThrowVelocity") * FLAT
	elseif move and move.Dives then
		velocity = get("DiveVelocity") * FLAT + push
		if (root.CFrame.LookVector * FLAT):Angle(get("MoveDirection")) > FACING_TOLERANCE then
			root.CFrame = CFrame.lookAlong(root.Position, get("MoveDirection"))
		end
	elseif move and move.Steer ~= "Keys" then
		velocity = get("MoveDirection") * speed + push
		if move.Grip then
			local change = velocity - from
			local most = move.Grip * deltaTime
			velocity = from + if change.Magnitude > most then change.Unit * most else change
		end
		-- Humanoid only auto-rotates when walking; manually align facing for locked-direction moves.
		-- Also keep wall-holding moves facing away from the wall so Shift Lock cannot wedge the rig into it.
		if
			(speed > 0 or move.Holds)
			and (root.CFrame.LookVector * FLAT):Angle(get("MoveDirection")) > FACING_TOLERANCE
		then
			root.CFrame = CFrame.lookAlong(root.Position, get("MoveDirection"))
		end
	elseif mode == "Forced" then
		velocity = cameraDirection(player, root) * speed + push
	else
		local traction = rule("Traction") * around.Traction
		local goal = wanted * speed
		if traction < 1 then
			local change = goal + push - from
			local most = Drift.Acceleration * traction * deltaTime
			velocity = from + if change.Magnitude > most then change.Unit * most else change
		else
			-- Zero-speed states (e.g. Stunned) stop immediately with zero inertia.
			local inertiaScale = if speed > 0 then rule("InertiaScale") else 0
			velocity = MoveSim.ApplyMomentum(from - push, goal, inertiaScale, deltaTime, rule("AccelerationScale"))
				+ push
		end
		sliding = isInverted or traction < 1 or push ~= Vector3.zero or velocity ~= goal
		if isInverted then -- manually rotate toward inverted direction so Humanoid faces properly
			if speed > 0 and wanted.Magnitude > 0 then
				local look = (root.CFrame.LookVector * FLAT).Unit
				local most = math.rad(Momentum.TurnRate.Slow) * deltaTime
				root.CFrame = CFrame.lookAlong(root.Position, MoveSim.TurnToward(look, wanted.Unit, most))
			end
		end
	end
	if sliding and velocity.Magnitude > 0 then
		local wall = Hitbox.FindWall(root, hitbox, size, velocity, { character }, rule("PassesCharacters"))
		if wall then
			velocity -= wall * math.min(velocity:Dot(wall), 0)
		end
	end
	velocity = roundedVector(velocity)
	keep(root, "Velocity", velocity)
	keep(root, "Drifting", sliding)
	drift.PlaneVelocity = Vector2.new(velocity.X, velocity.Z)
	drift.Enabled = sliding
end

-- Client PostSimulation: updates virtual Touch input for active Bounce/Grab/Strike moves.
-- Skips mispredict replay steps where local player is rewound while remote characters remain at current positions.
local newestStep = 0
local function updateTouch()
	local now = time()
	if now <= newestStep then
		return
	end
	newestStep = now
	local player = Players.LocalPlayer
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	local inputs = player:FindFirstChild(Predicted.InputContext)
	local touch = inputs and inputs:FindFirstChild(Predicted.TouchInput) :: any
	if not touch then
		return
	end
	local move = root and moves[MoveSim.CurrentMove(root) or ""]
	local touching = false
	if root and move and move.Bounces then
		touching = findTouched(root, Predicted.KillerTag, move.Bounces.ContactRange) ~= nil
	elseif root and move and move.Grabs then
		touching = findTouched(root, Predicted.KillerTag, move.Grabs.ContactRange) ~= nil
	elseif root and move and move.Strikes then
		local tag = if move.Strikes.Killers then Predicted.KillerTag else Predicted.StrikableTag
		touching = findTouched(root, tag, move.Strikes.ContactRange) ~= nil
	end
	if touch:GetState() ~= touching then
		touch:Fire(touching)
	end
end

-- Client: enables PredictionMode.On for MoveRules, MoveEffects, and MoveState (Roblox doesn't auto-predict
-- Configuration/welded parts, so plain replication would overwrite local state).
-- MoveGates stays unpredicted since only the server writes it, avoiding mispredicts.
local function predictOwnState()
	local function watchRoot(root: Instance)
		local function predict(child: Instance)
			if child.Name == RULES or child.Name == EFFECTS or child.Name == STATE then
				RunService:SetPredictionMode(child, Enum.PredictionMode.On)
			end
		end
		root.ChildAdded:Connect(predict)
		for _, child in root:GetChildren() do
			predict(child)
		end
	end
	local function watchCharacter(character: Model)
		local root = character:FindFirstChild("HumanoidRootPart")
		if root then
			watchRoot(root)
			return
		end
		local connection: RBXScriptConnection?
		connection = character.ChildAdded:Connect(function(child)
			if child.Name == "HumanoidRootPart" then
				if connection then
					connection:Disconnect()
				end
				watchRoot(child)
			end
		end)
	end
	local player = Players.LocalPlayer
	player.CharacterAdded:Connect(watchCharacter)
	if player.Character then
		watchCharacter(player.Character)
	end
end

-- Client: clears residual prediction ownership when a CarryTag weld is removed.
-- Roblox keeps predicting the previously carried character even after un-welding;
-- cycling PredictionMode Off -> Automatic on the model, Humanoid, and BaseParts resets it.
local function stopPredictingCarried()
	local others: { [Instance]: Model } = {}
	local function watch(weld: Instance)
		local character = Players.LocalPlayer.Character
		local part0, part1 = (weld :: Weld).Part0, (weld :: Weld).Part1
		if not character or not part0 or not part1 then
			return
		end
		local other = if part1.Parent == character
			then part0.Parent
			elseif part0.Parent == character then part1.Parent
			else nil
		if other and other:IsA("Model") then
			others[weld] = other
		end
	end
	local function forget(other: Model)
		local predicted: { Instance } = { other }
		for _, descendant in other:GetDescendants() do
			if descendant:IsA("BasePart") or descendant:IsA("Humanoid") then
				table.insert(predicted, descendant)
			end
		end
		for _, mode in { Enum.PredictionMode.Off, Enum.PredictionMode.Automatic } do
			for _, instance in predicted do
				RunService:SetPredictionMode(instance, mode)
			end
		end
	end
	CollectionService:GetInstanceAddedSignal(Predicted.CarryTag):Connect(watch)
	CollectionService:GetInstanceRemovedSignal(Predicted.CarryTag):Connect(function(weld)
		local other = others[weld]
		others[weld] = nil
		if not other then
			return
		end
		RunService.PostSimulation:Wait() -- wait a step so physics unlinks the characters
		for _, still in others do
			if still == other then
				return -- picked up again
			end
		end
		forget(other)
	end)
	for _, weld in CollectionService:GetTagged(Predicted.CarryTag) do
		watch(weld)
	end
end

-- Starts the MoveSim loop (call once after Lock).
function MoveSim.Start()
	assert(isLocked, "MoveSim.Lock comes first")
	Surroundings.Start()
	if not isServer then
		predictOwnState()
		stopPredictingCarried()
	end
	-- Run after default player controls (RenderPriority.Last) for deterministic ordering.
	RunService:BindToSimulation(function(deltaTime)
		if isServer then
			Rewind.Record()
			for _, player in Players:GetPlayers() do
				step(player, deltaTime)
			end
		else
			step(Players.LocalPlayer, deltaTime)
		end
	end, Enum.StepFrequency.Hz60, Enum.RenderPriority.Last.Value + 1)
	if isServer then
		RunService.PostSimulation:Connect(function()
			local taken, takenMoves = events, moveEvents
			events, moveEvents = {}, {}
			for _, event in takenMoves do
				for _, listener in moveListeners do
					task.spawn(listener, event.player, event.move, event.phase)
				end
			end
			for _, event in taken do
				for _, listener in listeners do
					task.spawn(listener, event)
				end
			end
		end)
	else
		RunService.PostSimulation:Connect(updateTouch)
	end
end

return MoveSim
