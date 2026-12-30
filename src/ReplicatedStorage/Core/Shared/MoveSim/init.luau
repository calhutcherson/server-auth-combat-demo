--!strict
-- Shared client/server movement simulation (60Hz fixed step with client prediction & server rewind).
-- Must be deterministic and non-yielding; uses time() and stores state as attributes on HumanoidRootPart.
--
-- Attribute buckets (split to stay within Server Authority's first 64 predicted attributes per instance, 50-char names/strings):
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

local Configs = ReplicatedStorage:WaitForChild("Core"):WaitForChild("Configs")
local InputConfig = require(Configs:WaitForChild("InputConfig"))
local MovementConfig = require(Configs:WaitForChild("MovementConfig"))
local PresentationConfig = require(Configs:WaitForChild("PresentationConfig"))
local AnimationPlayer =
	require(ReplicatedStorage:WaitForChild("Core"):WaitForChild("Shared"):WaitForChild("AnimationPlayer"))
local Hitbox = require(ReplicatedStorage:WaitForChild("Core"):WaitForChild("Shared"):WaitForChild("Hitbox"))
local Rewind = require(ReplicatedStorage:WaitForChild("Core"):WaitForChild("Shared"):WaitForChild("Rewind"))
local Moves = script:WaitForChild("Moves")
local Aerial = require(Moves:WaitForChild("Aerial"))
local BasicAttack = require(script:WaitForChild("BasicAttack"))
local Forces = require(Moves:WaitForChild("Forces"))
local Impacts = require(Moves:WaitForChild("Impacts"))
local Math = require(script:WaitForChild("Math"))
local Prediction = require(script:WaitForChild("Prediction"))
local State = require(script:WaitForChild("State"))
local Surroundings = require(script:WaitForChild("Surroundings"))
local Touch = require(script:WaitForChild("Touch"))

local Drift = MovementConfig.Drift
local Launch = MovementConfig.Launch
local Momentum = MovementConfig.Momentum
local Predicted = MovementConfig.Predicted
local Pull = MovementConfig.Pull
local Stamina = MovementConfig.Stamina
local FLAT = Vector3.new(1, 0, 1)
local RULES = State.RULES
local EFFECTS = State.EFFECTS
local GATES = State.GATES
local STATE = State.STATE
local PLACES = State.PLACES
local STAMINA_RATE = State.STAMINA_RATE
local STAMINA_UNITS = State.STAMINA_UNITS
local FACING_TOLERANCE = math.rad(2)
local ATTACK = BasicAttack.INPUT
local isServer = RunService:IsServer()
local TOUCH_CONFIG: Touch.TouchConfig = {
	KillerTag = Predicted.KillerTag,
	StrikableTag = Predicted.StrikableTag,
	InputContext = Predicted.InputContext,
	TouchInput = Predicted.TouchInput,
}
-- Reused per-step params table for Touch.resolveMoveTouch (every field overwritten before each call).
local touchParams = {} :: Touch.TouchStepParams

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

local bits = State.buildBits(Predicted.Inputs) -- bitmask index for each input in the Held attribute

local moves: { [string]: Move } = {} -- registered moves across all kits
local states: { [string]: any } = {} -- movement state config per move
local kitOf: { [string]: string } = {} -- owning kit name per move
local startedBy: { [string]: { string } } = {} -- move names indexed by trigger input
local moveBits: { [string]: number } = {} -- bitmask per move in the Allowed attribute (scoped per kit)
local moveAnimations: { [string]: true } = {} -- all move animation IDs across all skins
local isLocked = false

local stepsFor = State.stepsFor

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

local stateOf = State.stateOf
local keep = State.keep

-- Reads a MoveState attribute by name.
function MoveSim.StateOf(root: BasePart, name: string): any
	return stateOf(root):GetAttribute(name)
end

-- Returns true if airborne for at least `seconds` (capped at FallDelay / max Wall.MinAirTime), or nil if untracked.
function MoveSim.InAirFor(root: BasePart, seconds: number): boolean?
	local steps = stateOf(root):GetAttribute("AirborneSteps") :: number?
	return if steps then steps >= stepsFor(seconds) else nil
end

-- For the server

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
MoveSim.Attach = State.attach
local ruleOf = State.ruleOf
MoveSim.Publish = State.publish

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
MoveSim.LeadTime = Math.leadTime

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

-- For both

-- Rotates horizontal unit vector `from` toward `to` by at most `most` radians.
MoveSim.TurnToward = Math.turnToward

local roundedVector = State.roundedVector

-- Advances horizontal velocity `from` toward `goal` by one step using Momentum rules.
MoveSim.ApplyMomentum = Math.applyMomentum

local function pick(value: number | Range, charge: number): number
	return if type(value) == "number" then value else value.Min + (value.Max - value.Min) * charge
end

local setLow = Math.setLow

-- Returns the character's BodyGroup attribute; see CharacterBody.
local function bodyGroup(root: BasePart): string
	local rules = root:FindFirstChild(RULES)
	return (rules and rules:GetAttribute("BodyGroup") or "Default") :: string
end

local function cameraDirection(player: Player, root: BasePart): Vector3
	local look = player:GetCameraState().CFrame.LookVector * FLAT
	return if look.Magnitude > 0 then look.Unit else Math.safeUnit(root.CFrame.LookVector * FLAT, -Vector3.zAxis)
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

	-- Keys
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

	-- Moves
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
		-- Keep flight exit separate from tap/hold checks below.
		if
			not free
			or (
				flight ~= nil
				and (get("FuelUsed", 0) >= flight.MaxFuel or (grounded and elapsed >= Predicted.TakeoffTime))
			)
		then
			finish("End")
		elseif released and move.Tap and elapsed < move.Tap.Time then
			begin(move.Tap.Next, directionOf(move.Tap.Next))
		elseif
			elapsed >= duration
			or released
			or (move.Holds and not Aerial.holdsOn(character, humanoid, root, move.Holds, elapsed, get))
			or (move.NextOnLand and grounded and not move.Dives and (not move.Pop or elapsed >= Predicted.TakeoffTime))
			or (
				move.Dives
				and move.NextOnLand
				and Aerial.hasLanded(character, humanoid, root, move.Dives, elapsed, grounded, deltaTime, get)
			)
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
		if
			input == ATTACK
			and pressed
			and BasicAttack.handlePress(player, character, root, now, move, isServer, get, keep, rule, events)
		then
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
	BasicAttack.stepWindup(player, character, root, now, move, isHeld(ATTACK), isServer, get, keep, rule, events)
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
	touchParams.IsServer = isServer
	touchParams.Player = player
	touchParams.Root = root
	touchParams.Move = move
	touchParams.Touches = touches
	touchParams.Now = now
	touchParams.BodyGroup = bodyGroup(root)
	touchParams.Config = TOUCH_CONFIG
	touchParams.Get = get
	touchParams.Keep = keep
	touchParams.Throw = MoveSim.Throw
	touchParams.Launch = MoveSim.Launch
	touchParams.SetTouched = function(touchedRoot, target)
		touched[touchedRoot] = target
	end
	touchParams.Begin = begin
	touchParams.Finish = finish
	touchParams.Report = report
	Touch.resolveMoveTouch(touchParams)

	local heading: Vector3 = if move and move.Clings and move.Clings.Ahead then get("MoveDirection") else wanted
	Aerial.stepClings(character, root, move, grounded, heading, now, get, keep, begin)

	-- Flight
	local flight = if move then move.Flight else nil
	local climbing = flight ~= nil and isHeld("Jump")
	Aerial.stepFlight(root, flight, tank, rechargeSteps, climbing, deltaTime, get, keep)

	-- Stamina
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

	local pull = Forces.computePull(root, now, deltaTime, get, keep, rule)

	-- Height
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

	-- Speed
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
	humanoid.AutoRotate = not isInverted and not (move ~= nil and move.Holds ~= nil)

	-- Jumping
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

	-- Up and down
	local launchEndsAt: number = get("LaunchEndsAt", 0)
	if around.Spring and rule("CanSpring") and now >= launchEndsAt and now >= get("SpringReadyAt", 0) then
		launchEndsAt = now + Launch.Duration
		keep(root, "LaunchSpeed", around.SpringSpeed)
		keep(root, "LaunchEndsAt", launchEndsAt)
		keep(root, "SpringReadyAt", now + (rule("SpringCooldown") or 0))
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
		vertical = Forces.computeFlightVertical(root, flight, climbing, isHeld("Crouch"), deltaTime)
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

	-- Sideways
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
	Impacts.stepStopsAtWall(character, root, hitbox, size, move, from, get, finish)
	Impacts.stepCrashes(character, root, hitbox, size, move, from, now, deltaTime, get, keep, finish)
	Impacts.stepKicks(
		character,
		root,
		hitbox,
		size,
		move,
		from,
		speed,
		now,
		deltaTime,
		get,
		keep,
		MoveSim.Throw,
		MoveSim.Launch,
		report
	)
	Impacts.stepRicochets(character, root, hitbox, size, move, speed, now, deltaTime, get, keep, rule, pick, report)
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
				local look = Math.safeUnit(root.CFrame.LookVector * FLAT, wanted.Unit)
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

-- Starts the MoveSim loop (call once after Lock).
function MoveSim.Start()
	assert(isLocked, "MoveSim.Lock comes first")
	Surroundings.Start()
	if not isServer then
		Prediction.predictOwnState(RULES, EFFECTS, STATE)
		Prediction.stopPredictingCarried(Predicted.CarryTag)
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
		RunService.PostSimulation:Connect(function()
			Touch.updateTouch(function(root)
				return moves[MoveSim.CurrentMove(root) or ""]
			end, bodyGroup, TOUCH_CONFIG)
		end)
	end
end

return MoveSim
