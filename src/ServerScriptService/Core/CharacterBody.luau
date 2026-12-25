--!strict
-- Server-authoritative character movement/physics controller (works for both players and NPC dummies).
-- Only CharacterBody (and MoveSim for predicted players) should ever modify WalkSpeed, JumpPower, or HipHeight.
--
-- Modifiers are keyed by name and recomputed cleanly from base config so stacking/removing never drifts.
-- States: a single movement state is active at a time (Walk/Sprint/Crouch from input, or Downed/custom via SetOverride).

local PhysicsService = game:GetService("PhysicsService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerScriptService = game:GetService("ServerScriptService")

local MovementConfig = require(ReplicatedStorage.Core.Configs.MovementConfig)
local Hitbox = require(ReplicatedStorage.Core.Shared.Hitbox)
local Lifecycle = require(ReplicatedStorage.Core.Shared.Lifecycle)
local MoveSim = require(ReplicatedStorage.Core.Shared.MoveSim)
local Rewind = require(ReplicatedStorage.Core.Shared.Rewind)
local KitSessions = require(ServerScriptService.Core.KitSessions)

local Drift = MovementConfig.Drift
local Launch = MovementConfig.Launch
local LandingRoll = MovementConfig.LandingRoll
local Attributes = MovementConfig.Attributes
local LOW_GROUP = MovementConfig.LowHitboxCollisionGroup
local VENT_GATE_GROUP = MovementConfig.VentGateCollisionGroup
local VENT_USER_GROUP = MovementConfig.VentUserCollisionGroup
local DEFAULT_GROUP = "Default"
local BARRIER_GROUP = MovementConfig.BarrierCollisionGroup
local BODY_GROUPS = MovementConfig.BodyCollisionGroups :: { [string]: { Body: string, VentRoot: string } }
local KILLER_TAG = MovementConfig.Predicted.KillerTag
local CARRY_TAG = MovementConfig.Predicted.CarryTag

export type Modifier = {
	SpeedScale: number?,
	SpeedAdd: number?, -- studs/second, added before the scales apply
	JumpScale: number?, -- multiplier on JumpPower (jump height scales quadratically)
	GravityScale: number?,
	TractionScale: number?, -- below 1 causes drifting
	ForceZone: Vector3?, -- world push; X and Z in studs/second, Y in studs/second^2
	WalkOnly: boolean?, -- cannot sprint
	Rooted: boolean?, -- disables walking and jumping, while forced moves still apply
	StaminaDrainScale: number?, -- multiplier on all stamina drain (players only)
	StaminaGainScale: number?, -- multiplier on all stamina recovery (players only)
	Group: string?, -- modifiers sharing a Group do not stack SpeedScale (only the strongest applies)
	IgnoreImmunity: boolean?, -- applies even when character has StatusImmune = true
}

export type MovementStats = {
	WalkSpeed: number,
	SprintSpeed: number,
	CrouchSpeed: number,
	DownedSpeed: number,
	JumpPower: number,
	JumpCooldown: number,
	TractionScale: number,
	InertiaScale: number, -- multiplier on MovementConfig.Momentum (players only)
	AccelerationScale: number?, -- multiplier on acceleration rate (defaults to 1)
	MaxStamina: number?, -- max stamina for sprinting (see MovementConfig.Stamina); 0 or nil means unlimited (players only)
}
export type CharacterConfig = {
	Movement: MovementStats,
	Environment: { ForceZoneScale: number, CanUseVents: boolean, [string]: any },
	[string]: any,
}

export type StateConfig = {
	Priority: number,
	Speed: number?, -- fixed speed, or use SpeedStat
	SpeedStat: string?, -- key in character's Movement config
	CanJump: boolean,
	CanLandingRoll: boolean,
	HitboxHeight: number?, -- nil means standing
	KeepsHitbox: boolean?, -- keeps the previous state's hitbox height
}
export type StateDefinition = {
	Config: StateConfig,
	Enter: ((body: CharacterBody, context: any) -> ())?,
	Step: ((body: CharacterBody, deltaTime: number) -> ())?,
	Exit: ((body: CharacterBody, nextState: string) -> ())?,
	JumpInput: ((body: CharacterBody) -> ())?, -- called on jump press even if jumping is currently disallowed
}

export type Intent = "Sprint" | "Crouch"
export type Intents = { [string]: boolean }

type Fields = {
	Character: Model,
	Humanoid: Humanoid,
	Root: BasePart,
	Config: CharacterConfig,
	State: string,
	_intents: Intents,
	_override: { name: string, context: any }?,
	_changingState: boolean,
	_modifiers: { [string]: Modifier },
	_expiresAt: { [string]: number }, -- time() expiry for timed modifiers (synced so client prediction sees them end)
	_jumpReadyAt: number,
	_jumpCoolingDown: boolean,
	_airborneSince: number?, -- os.clock()
	_airbornePeak: number?, -- highest point since leaving the ground; nil while grounded
	_hitboxHeight: number?,
	_standingHipHeight: number,
	_originalGroups: { [BasePart]: string },
	_gravityScale: number,
	_traction: number,
	_push: Vector3,
	_driftVelocity: Vector3?, -- nil while the Humanoid moves normally
	_attachment: Attachment,
	_force: VectorForce,
	_drift: LinearVelocity,
	_launch: LinearVelocity,
	_launchEndsAt: number, -- os.clock()
	_throw: { velocity: Vector3, endsAt: number }?, -- horizontal
	_drive: { direction: Vector3, vertical: number? }?,
	_player: Player?, -- if set, MoveSim drives movement from published values
	_passing: { [Model]: number }, -- refcount of characters this body is currently ignoring collisions with
	_carrier: CharacterBody?,
	_isCaptive: boolean,
	_carryCleanup: (() -> ())?,
	_connections: { RBXScriptConnection },
	_destroyed: boolean,
}

local CharacterBody = {}
CharacterBody.__index = CharacterBody
export type CharacterBody = typeof(setmetatable({} :: Fields, CharacterBody))

local states: { [string]: StateDefinition } = {}
local bodies: { [Model]: CharacterBody } = {}
local landingCallbacks: { (body: CharacterBody) -> () } = {}

local MODIFIER_KEYS = {
	SpeedScale = "number",
	SpeedAdd = "number",
	JumpScale = "number",
	GravityScale = "number",
	TractionScale = "number",
	ForceZone = "Vector3",
	WalkOnly = "boolean",
	Rooted = "boolean",
	StaminaDrainScale = "number",
	StaminaGainScale = "number",
	Group = "string",
	IgnoreImmunity = "boolean",
}

local function flatten(vector: Vector3): Vector3
	return Vector3.new(vector.X, 0, vector.Z)
end

local function isFinite(value: any): boolean
	if typeof(value) == "Vector3" then
		return isFinite(value.X) and isFinite(value.Y) and isFinite(value.Z)
	elseif type(value) == "boolean" or type(value) == "string" then
		return true
	end
	return math.abs(value) < math.huge -- false for NaN too
end

-- Movement states --------------------------------------------------------------------------

-- Abilities register their states once, when their module loads.
function CharacterBody.RegisterState(name: string, definition: StateDefinition)
	assert(not states[name], `Movement state "{name}" is already registered`)
	local config = definition.Config
	assert(config.Speed or config.SpeedStat, `Movement state "{name}" needs a Speed or SpeedStat`)
	states[name] = definition
end

for name, config in MovementConfig.States :: any do
	CharacterBody.RegisterState(name, { Config = config })
end

-- Returns true if any active modifier sets this flag.
function CharacterBody._hasAny(self: CharacterBody, key: "WalkOnly" | "Rooted"): boolean
	for _, modifier in self._modifiers do
		if (modifier :: any)[key] then
			return true
		end
	end
	return false
end

function CharacterBody._wantedState(self: CharacterBody): string
	if self._override then
		return self._override.name
	elseif self._intents.Crouch then
		return "Crouch"
	elseif self._intents.Sprint and not self:_hasAny("WalkOnly") and not MoveSim.IsWinded(self.Root) then
		return "Sprint"
	end
	return "Walk"
end

-- Checks if the state's hitbox fits at the current position (only growing can fail).
function CharacterBody._fits(self: CharacterBody, stateName: string): boolean
	local current = self._hitboxHeight
	local wanted = states[stateName].Config.HitboxHeight
	if not current or states[stateName].Config.KeepsHitbox or (wanted and wanted <= current) then
		return true
	end
	return self:HasRoom(wanted)
end

-- Transitions to the requested input/override state, falling back to Crouch if there isn't room to stand (retried in _step).
function CharacterBody._updateState(self: CharacterBody)
	if self._changingState or self._destroyed then
		return
	end
	local target = self:_wantedState()
	if target ~= self.State and not self:_fits(target) then
		target = "Crouch"
	end
	if target == self.State or not self:_fits(target) then
		return
	end
	self._changingState = true -- callbacks may request another change; _step picks it up
	local exit = states[self.State].Exit
	if exit then
		task.spawn(exit, self, target)
	end
	self.State = target
	self._drive = nil -- clear drive owned by the previous state
	if not states[target].Config.KeepsHitbox then
		self:_setHitboxHeight(states[target].Config.HitboxHeight)
	end
	self.Character:SetAttribute(Attributes.State, target)
	local enter = states[target].Enter
	if enter then
		task.spawn(enter, self, if self._override then self._override.context else nil)
	end
	self._changingState = false
	self:_refresh()
end

-- Returns whether SetOverride(name) can currently succeed.
function CharacterBody.CanOverride(self: CharacterBody, name: string): boolean
	local definition = assert(states[name], `Unknown movement state "{name}"`)
	local current = self._override
	if current and states[current.name].Config.Priority > definition.Config.Priority then
		return false
	end
	return not self._destroyed and self:_fits(name)
end

-- Forces the character into a state regardless of input until ClearOverride(). Returns false if blocked by a higher-priority override or insufficient headroom.
function CharacterBody.SetOverride(self: CharacterBody, name: string, context: any): boolean
	if not self:CanOverride(name) then
		return false
	end
	self._override = { name = name, context = context }
	self:_updateState()
	return true
end

-- Clears the named override; no-op if another override replaced it.
function CharacterBody.ClearOverride(self: CharacterBody, name: string)
	if self._override and self._override.name == name then
		self._override = nil
		self:_updateState()
	end
end

-- Input --------------------------------------------------------------------------------------

function CharacterBody.SetIntent(self: CharacterBody, intent: Intent, active: boolean)
	self._intents[intent] = active
	self:_updateState()
end

-- Handles jump key presses for state JumpInput callbacks and detaching from a carrier (disallowed while Downed or captive); actual jumping is handled by Humanoid.
function CharacterBody.HandleJumpInput(self: CharacterBody)
	if self.State ~= "Downed" and not self._isCaptive then
		self:Detach()
	end
	local callback = states[self.State].JumpInput
	if callback then
		callback(self)
	end
end

-- Modifiers ------------------------------------------------------------------------------------

-- Sets a modifier keyed by source (replaces any existing one from that source). Persists until RemoveModifier if duration is nil.
function CharacterBody.SetModifier(self: CharacterBody, source: string, modifier: Modifier, duration: number?)
	for key, value in modifier :: any do
		assert(MODIFIER_KEYS[key] == typeof(value), `Bad modifier {key} from "{source}"`)
		assert(isFinite(value), `Modifier {key} from "{source}" is not finite`)
	end
	if self.Character:GetAttribute("StatusImmune") == true and not modifier.IgnoreImmunity then
		return
	end
	self._modifiers[source] = table.clone(modifier)
	self._expiresAt[source] = if duration then time() + duration else nil
	self:_refresh()
	self:_updateState() -- WalkOnly may have changed
end

function CharacterBody.RemoveModifier(self: CharacterBody, source: string)
	if self._modifiers[source] then
		self._modifiers[source] = nil
		self._expiresAt[source] = nil
		self:_refresh()
		self:_updateState()
	end
end

function CharacterBody.HasModifier(self: CharacterBody, source: string): boolean
	return self._modifiers[source] ~= nil
end

-- Returns the MoveSim mode for the current state.
function CharacterBody._mode(self: CharacterBody): string
	if self._carrier then
		return "Carried"
	end
	local mode = MoveSim.ModeOf(self.State)
	-- Player clients start and end their own moves; publishing "Move" back would trigger a misprediction correction.
	return if mode == "Move" then "Free" else mode
end

-- Returns true if movement is client-predicted via MoveSim.
function CharacterBody.IsPredicted(self: CharacterBody): boolean
	return self._player ~= nil
end

-- Returns true if another modifier in the same Group takes priority (optionally ignoring `ignoring`).
function CharacterBody._isOutdone(self: CharacterBody, source: string, modifier: Modifier, ignoring: string?): boolean
	local strength = math.abs((modifier.SpeedScale or 1) - 1)
	for otherSource, other in self._modifiers do
		if modifier.Group and other.Group == modifier.Group and otherSource ~= source and otherSource ~= ignoring then
			local otherStrength = math.abs((other.SpeedScale or 1) - 1)
			if otherStrength > strength or (otherStrength == strength and otherSource < source) then
				return true
			end
		end
	end
	return false
end

-- Returns the source and timestamp of the next expiring timed modifier, or nil.
function CharacterBody._nextExpiry(self: CharacterBody): (string?, number)
	local first: string?, at = nil, math.huge
	for source, expiresAt in self._expiresAt do
		if expiresAt < at or (expiresAt == at and first and source < first) then
			first, at = source, expiresAt
		end
	end
	return first, at
end

-- Recomputes final movement stats from base config, current state, and active modifiers.
function CharacterBody._refresh(self: CharacterBody)
	if self._destroyed then
		return
	end
	local stats = self.Config.Movement
	local state = states[self.State].Config
	local speedScale, speedAdd, jumpScale, gravityScale, traction = 1, 0, 1, 1, stats.TractionScale
	local staminaDrainScale, staminaGainScale = 1, 1
	local push = Vector3.zero
	-- Precompute post-expiry speed so client prediction switches on the exact tick the next timed modifier expires.
	local ending = self:_nextExpiry()
	local scaleAfter, addAfter = 1, 0
	for source, modifier in self._modifiers do
		if (self._player and MoveSim.OwnSources[source]) or self:_isOutdone(source, modifier, ending) then
			continue
		elseif source ~= ending then
			scaleAfter *= modifier.SpeedScale or 1
			addAfter += modifier.SpeedAdd or 0
		end
		if self:_isOutdone(source, modifier) then
			continue
		end
		speedScale *= modifier.SpeedScale or 1
		speedAdd += modifier.SpeedAdd or 0
		jumpScale *= modifier.JumpScale or 1
		gravityScale *= modifier.GravityScale or 1
		traction *= modifier.TractionScale or 1
		staminaDrainScale *= modifier.StaminaDrainScale or 1
		staminaGainScale *= modifier.StaminaGainScale or 1
		push += modifier.ForceZone or Vector3.zero
	end
	local baseSpeed = state.Speed or (stats :: any)[state.SpeedStat]
	self._traction = math.clamp(traction, 0, 1)
	self._push = push * self.Config.Environment.ForceZoneScale
	self._gravityScale = gravityScale
	if self._player then
		local height = state.HitboxHeight or MovementConfig.States.Crouch.HitboxHeight
		-- MoveSim only reads StateSpeed/StateJump/StateLow in State, Forced, and Carried modes; omit changes in Free/Move to avoid client corrections.
		local mode = MoveSim.ModeOf(self.State)
		local ownNumbers = mode ~= "Free" and mode ~= "Move"
		local _, endsAt = self:_nextExpiry()
		MoveSim.Publish(self.Root, {
			WalkSpeed = stats.WalkSpeed,
			SprintSpeed = if self:_hasAny("WalkOnly") then stats.WalkSpeed else stats.SprintSpeed,
			CrouchSpeed = stats.CrouchSpeed,
			Rooted = self:_hasAny("Rooted"),
			StateSpeed = if ownNumbers then baseSpeed else 0,
			StateJump = ownNumbers and state.CanJump,
			StateLow = ownNumbers and state.HitboxHeight ~= nil,
			KeepsHeight = ownNumbers and state.KeepsHitbox == true,
			LowHipHeight = math.min(Hitbox.HipHeightFor(self.Character, self.Root, height), self._standingHipHeight),
			SpeedScale = speedScale,
			SpeedAdd = speedAdd,
			SpeedChangesAt = if endsAt < math.huge then endsAt else 0, -- 0 means no pending expiry
			SpeedScaleAfter = scaleAfter,
			SpeedAddAfter = addAfter,
			JumpPower = math.max(stats.JumpPower * jumpScale, 0),
			JumpCooldown = stats.JumpCooldown,
			GravityScale = gravityScale,
			Traction = self._traction,
			InertiaScale = stats.InertiaScale,
			AccelerationScale = stats.AccelerationScale or 1,
			MaxStamina = stats.MaxStamina or 0,
			StaminaDrainScale = staminaDrainScale,
			StaminaGainScale = staminaGainScale,
			Push = push,
			PushScale = self.Config.Environment.ForceZoneScale,
			BodyGroup = self:GetBodyGroup(),
		})
		self:_publishMode()
		return
	end
	local isRooted = self:_hasAny("Rooted")
	local canJump = state.CanJump and not self._jumpCoolingDown and not isRooted
	-- States with 0 base speed (e.g., Stunned) ignore SpeedAdd.
	self.Humanoid.WalkSpeed = if baseSpeed > 0 and not isRooted
		then math.max((baseSpeed + speedAdd) * speedScale, 0)
		else 0
	self.Humanoid.JumpPower = if canJump then math.max(stats.JumpPower * jumpScale, 0) else 0
end

-- Publishes dynamic MoveSim fields that can change independently of modifiers/states.
function CharacterBody._publishMode(self: CharacterBody)
	MoveSim.Publish(self.Root, {
		StandingHipHeight = self._standingHipHeight,
		PassesCharacters = next(self._passing) ~= nil,
		UsesGimmicks = not Lifecycle.IsOver(),
		Mode = self:_mode(),
	})
end

-- Hitbox ------------------------------------------------------------------------------------------

-- Lowers the root (keeping it collidable) and sets other parts to LOW_GROUP so they pass through geometry.
function CharacterBody._setHitboxHeight(self: CharacterBody, height: number?)
	if height == self._hitboxHeight then
		return
	elseif self._player then
		self._hitboxHeight = height -- MoveSim handles HipHeight/collisions on predicted clients
		return
	end
	if not self._hitboxHeight then
		self._standingHipHeight = self.Humanoid.HipHeight -- read now, as scaling can change it after spawning
		for _, part in self.Character:GetDescendants() do
			if part:IsA("BasePart") and part ~= self.Root then
				self._originalGroups[part] = part.CollisionGroup
				part.CollisionGroup = LOW_GROUP
			end
		end
	end
	self._hitboxHeight = height
	if height then
		self.Humanoid.HipHeight =
			math.min(Hitbox.HipHeightFor(self.Character, self.Root, height), self._standingHipHeight)
	else
		self.Humanoid.HipHeight = self._standingHipHeight
		for part, group in self._originalGroups do
			part.CollisionGroup = group
		end
		table.clear(self._originalGroups)
	end
end

-- Returns whether a lowered character has clearance to expand to `height` (nil = standing).
function CharacterBody.HasRoom(self: CharacterBody, height: number?): boolean
	if not self._hitboxHeight then
		return true
	end
	if height then
		return Hitbox.IsClearAbove(self.Character, self.Root, height - self._hitboxHeight)
	end
	return Hitbox.CanStand(self.Character, self.Humanoid, self.Root, self._standingHipHeight)
end

-- Returns the character's current hitbox CFrame and size.
function CharacterBody.GetHitbox(self: CharacterBody): (CFrame, Vector3)
	return Hitbox.Get(self.Character, self.Humanoid, self.Root, self._hitboxHeight ~= nil)
end

-- Launching -----------------------------------------------------------------------------------------

-- Launches the character straight up using a constraint (client-owned characters ignore direct server velocity writes).
function CharacterBody.Launch(self: CharacterBody, speed: number)
	assert(speed >= 0 and speed < math.huge, "Bad launch speed")
	if self._player then
		MoveSim.Launch(self.Root, speed)
		return
	end
	self._launch.LineVelocity = speed
	self._launch.Enabled = true
	self._launchEndsAt = os.clock() + Launch.Duration
end

function CharacterBody.IsLaunching(self: CharacterBody): boolean
	return if self._player then MoveSim.IsLaunching(self.Root) else os.clock() < self._launchEndsAt
end

-- Launches the character upward (if Y > 0) and applies constant horizontal velocity for `duration` regardless of state/input (still collides with walls).
function CharacterBody.Throw(self: CharacterBody, velocity: Vector3, duration: number)
	assert(isFinite(velocity) and isFinite(duration), "Bad throw")
	if velocity.Y > 0 then
		self:Launch(velocity.Y)
	end
	if self._player then
		MoveSim.Throw(self.Root, flatten(velocity), duration)
	else
		self._throw = { velocity = flatten(velocity), endsAt = os.clock() + duration }
	end
end

-- Pulls the character toward `to` in a straight line at `speed`, overriding state/input.
function CharacterBody.Pull(self: CharacterBody, to: Vector3, speed: number)
	assert(isFinite(to) and speed > 0 and speed < math.huge, "Bad pull")
	local offset = to - self.Root.Position
	if self._player then
		MoveSim.Pull(self.Root, to, speed)
	elseif offset.Magnitude > 0 then -- NPC dummies use a horizontal Throw to reach the target
		self:Throw(offset.Unit * speed, offset.Magnitude / speed)
	end
end

-- Moves a player along an orbit around `center` (see MoveSim.Orbit).
function CharacterBody.Orbit(
	self: CharacterBody,
	center: Vector3,
	shape: { Radius: number, Rise: number, Turns: number },
	duration: number
)
	assert(self._player, "Only players can orbit")
	assert(isFinite(center) and duration > 0 and duration < math.huge, "Bad orbit")
	MoveSim.Orbit(self.Root, center, shape, duration)
end

function CharacterBody.IsPulled(self: CharacterBody): boolean
	return if self._player then MoveSim.IsPulled(self.Root) else self:IsThrown()
end

-- Inverts a player's movement controls for `seconds` (see MoveSim.Invert). Delayed by client lead time unless `now` is true.
function CharacterBody.InvertControls(self: CharacterBody, seconds: number, now: boolean?)
	assert(isFinite(seconds) and seconds >= 0, "Bad inversion")
	MoveSim.Invert(self.Root, seconds, if now then nil else time() + MoveSim.LeadTime(self.Root))
end

-- Zeroes velocity and cancels active throws, launches, pulls, and orbits (use before teleporting).
function CharacterBody.Halt(self: CharacterBody)
	self._driftVelocity = nil
	self._throw = nil
	self._launchEndsAt = 0
	MoveSim.Halt(self.Root)
end

-- Returns true if the character's hitbox is currently lowered.
function CharacterBody.IsLowered(self: CharacterBody): boolean
	return self._hitboxHeight ~= nil
end

function CharacterBody.IsThrown(self: CharacterBody): boolean
	return if self._player then MoveSim.IsThrown(self.Root) else self._throw ~= nil
end

-- NPC/dummy movement drive (players use MoveSim). Moves in `direction` at current speed until state changes;
-- optional `vertical` overrides Y velocity (nil uses gravity).
function CharacterBody.SetDrive(self: CharacterBody, direction: Vector3, vertical: number?)
	assert(isFinite(direction) and (not vertical or isFinite(vertical)), "Bad drive")
	local flat = flatten(direction)
	self._drive = { direction = if flat.Magnitude > 0 then flat.Unit else Vector3.zero, vertical = vertical }
end

-- Seconds since the character left the ground (0 if grounded).
function CharacterBody.AirTime(self: CharacterBody): number
	return if self._airborneSince then os.clock() - self._airborneSince else 0
end

-- Disables collisions between two characters until the returned cleanup callback is called. Only creates constraints for part pairs whose collision groups currently collide.
function CharacterBody.IgnoreCollisions(self: CharacterBody, other: CharacterBody): () -> ()
	local constraints: { Instance } = {}
	self._passing[other.Character] = (self._passing[other.Character] or 0) + 1
	other._passing[self.Character] = (other._passing[self.Character] or 0) + 1
	for _, mine in self.Character:GetDescendants() do
		if mine:IsA("BasePart") and mine.CanCollide then
			for _, theirs in other.Character:GetDescendants() do
				if
					theirs:IsA("BasePart")
					and theirs.CanCollide
					and PhysicsService:CollisionGroupsAreCollidable(mine.CollisionGroup, theirs.CollisionGroup)
				then
					local constraint = Instance.new("NoCollisionConstraint")
					constraint.Part0 = mine
					constraint.Part1 = theirs
					constraint.Parent = mine
					table.insert(constraints, constraint)
				end
			end
		end
	end
	local undone = false
	return function()
		if undone then
			return
		end
		undone = true
		for _, constraint in constraints do
			constraint:Destroy()
		end
		for body, character in { [self] = other.Character, [other] = self.Character } do
			local count = body._passing[character] - 1
			body._passing[character] = if count > 0 then count else nil
		end
	end
end

-- Carrying ------------------------------------------------------------------------------------------

function CharacterBody.GetCarrier(self: CharacterBody): CharacterBody?
	return self._carrier
end

-- Welds/attaches this character onto `carrier` until Detach(). Returns false if either is already carrying/carried.
function CharacterBody.AttachTo(
	self: CharacterBody,
	carrier: CharacterBody,
	offset: Vector3,
	isCaptive: boolean?
): boolean
	if self._destroyed or carrier._destroyed or self == carrier or self._carrier or carrier._carrier then
		return false
	end
	for _, body in bodies do
		if body._carrier == carrier or body._carrier == self then
			return false
		end
	end
	local changed: { [BasePart]: { massless: boolean, group: string } } = {}
	for _, part in self.Character:GetDescendants() do
		if part:IsA("BasePart") then
			changed[part] = { massless = part.Massless, group = part.CollisionGroup }
			part.Massless = true
			part.CollisionGroup = LOW_GROUP
		end
	end
	self._carrier = carrier
	self._isCaptive = isCaptive == true
	self._throw = nil
	MoveSim.StopThrow(self.Root)
	self:Halt() -- clear momentum so it doesn't resume on detach
	self._drift.Enabled = false
	self._force.Enabled = false
	self._launch.Enabled = false
	if self._player then
		self:_publishMode() -- publish immediately so MoveSim doesn't simulate another frame
	end
	self.Humanoid.PlatformStand = true
	self.Character:PivotTo(carrier.Root.CFrame * CFrame.new(offset))
	local weld = Instance.new("Weld")
	weld.Name = "BodyCarry"
	weld.Part0 = carrier.Root
	weld.Part1 = self.Root
	weld.C0 = CFrame.new(offset)
	weld:AddTag(CARRY_TAG) -- MoveSim stops carry prediction once this tag/weld is removed
	weld.Parent = self.Root

	self._carryCleanup = function()
		weld:Destroy()
		for part, before in changed do
			part.Massless = before.massless
			part.CollisionGroup = before.group
		end
		self.Humanoid.PlatformStand = false
	end
	return true
end

-- Detaches from the current carrier (no-op if not carried).
function CharacterBody.Detach(self: CharacterBody)
	local cleanup = self._carryCleanup
	if cleanup then
		self._carrier = nil
		self._carryCleanup = nil
		cleanup()
	end
end

-- Every frame ---------------------------------------------------------------------------------------

-- Registers a callback fired when any character triggers a landing roll (per MovementConfig.LandingRoll).
function CharacterBody.OnLandingRoll(callback: (body: CharacterBody) -> ())
	table.insert(landingCallbacks, callback)
end

function CharacterBody.IsGrounded(self: CharacterBody): boolean
	return self.Humanoid.FloorMaterial ~= Enum.Material.Air
end

function CharacterBody._stepLanding(self: CharacterBody)
	local height = self.Root.Position.Y
	if not self:IsGrounded() then
		self._airborneSince = self._airborneSince or os.clock()
		self._airbornePeak = math.max(self._airbornePeak or height, height)
		return
	end
	local peak = self._airbornePeak
	self._airbornePeak = nil
	self._airborneSince = nil
	if peak and peak - height >= LandingRoll.MinFallHeight and states[self.State].Config.CanLandingRoll then
		self:SetModifier("LandingRoll", { SpeedScale = LandingRoll.SpeedScale }, LandingRoll.Duration)
		for _, callback in landingCallbacks do
			task.spawn(callback, self)
		end
	end
end

-- Returns the horizontal normal of a wall directly ahead in `direction`, or nil.
function CharacterBody.FindWall(self: CharacterBody, direction: Vector3): Vector3?
	local hitbox, size = self:GetHitbox()
	local passable: { Instance } = { self.Character }
	for character in self._passing do
		table.insert(passable, character)
	end
	return Hitbox.FindWall(self.Root, hitbox, size, direction, passable)
end

-- Projects velocity onto any wall ahead so the character slides instead of sticking. Uses a hitbox trace rather than measured velocity, which lags and jitters against walls.
function CharacterBody._stopAtWalls(self: CharacterBody, velocity: Vector3): Vector3
	local normal = if velocity.Magnitude > 0 then self:FindWall(velocity) else nil
	return if normal then velocity - normal * math.min(velocity:Dot(normal), 0) else velocity
end

-- Humanoid overrides outside horizontal forces and friction, so active drift/pushes take full control via LinearVelocity.
function CharacterBody._stepDrift(self: CharacterBody, deltaTime: number)
	local push = flatten(self._push)
	if self._throw and os.clock() >= self._throw.endsAt then
		self._throw = nil
	end
	local forced: Vector3? = nil
	if self._throw then
		forced = self._throw.velocity
	elseif self._drive then
		forced = self._drive.direction * self.Humanoid.WalkSpeed + push
	end
	if forced then
		local velocity = self:_stopAtWalls(forced)
		self._driftVelocity = velocity
		self._drift.PlaneVelocity = Vector2.new(velocity.X, velocity.Z)
		self._drift.Enabled = true
		return
	end
	if self._traction >= 1 and push == Vector3.zero then
		self._driftVelocity = nil
		self._drift.Enabled = false
		return
	end
	local velocity = self._driftVelocity or flatten(self.Root.AssemblyLinearVelocity)
	local change = flatten(self.Humanoid.MoveDirection) * self.Humanoid.WalkSpeed + push - velocity
	local maxChange = Drift.Acceleration * self._traction * deltaTime
	velocity += if change.Magnitude > maxChange then change.Unit * maxChange else change
	velocity = self:_stopAtWalls(velocity)
	self._driftVelocity = velocity
	self._drift.PlaneVelocity = Vector2.new(velocity.X, velocity.Z)
	self._drift.Enabled = true
end

function CharacterBody._stepForce(self: CharacterBody)
	if not self:IsLaunching() then
		local vertical = self._drive and self._drive.vertical
		self._launch.Enabled = vertical ~= nil
		self._launch.LineVelocity = vertical or 0
	end
	local lift = workspace.Gravity * (1 - self._gravityScale) + self._push.Y
	self._force.Enabled = lift ~= 0
	self._force.Force = Vector3.yAxis * lift * self.Root.AssemblyMass
end

function CharacterBody._step(self: CharacterBody, deltaTime: number)
	local now = time()
	for source, expiresAt in table.clone(self._expiresAt) do
		if now >= expiresAt then
			self:RemoveModifier(source)
		end
	end
	if self._jumpCoolingDown and os.clock() >= self._jumpReadyAt then
		self._jumpCoolingDown = false
		self:_refresh()
	end
	self:_stepLanding()
	self:_updateState()
	local step = states[self.State].Step
	if step then
		step(self, deltaTime)
	end
	if self._player and not self._destroyed then
		if not MoveSim.IsLow(self.Root) and not self._hitboxHeight then
			self._standingHipHeight = self.Humanoid.HipHeight -- scaling can change it after spawning
		end
		self:_publishMode()
	elseif not self._destroyed and not self._carrier then
		self:_stepDrift(deltaTime)
		self:_stepForce()
	end
end

-- Lifecycle ----------------------------------------------------------------------------------------------

-- Resets state, modifiers, and active forces to defaults while preserving held input intents.
function CharacterBody.Reset(self: CharacterBody)
	self._override = nil
	if self._player then
		MoveSim.Reset(self.Root)
	end
	table.clear(self._modifiers)
	table.clear(self._expiresAt)
	self._jumpCoolingDown = false
	self._jumpReadyAt = 0
	self:Detach()
	self._driftVelocity = nil
	self._throw = nil
	self._drive = nil
	self._launchEndsAt = 0
	self._launch.Enabled = false
	self:_updateState()
	self:_refresh()
end

-- Returns the CollisionGroup for non-root body parts (also use for body raycasts).
function CharacterBody.GetBodyGroup(self: CharacterBody): string
	local groups = BODY_GROUPS[self.Config.Role]
	return if groups then groups.Body else DEFAULT_GROUP
end

-- Only the root part can pass vent gates; other body parts collide while standing, requiring crouch.
function CharacterBody._applyCollisionGroups(self: CharacterBody)
	local groups = BODY_GROUPS[self.Config.Role]
	local body = self:GetBodyGroup()
	local ventRoot = if groups then groups.VentRoot else VENT_USER_GROUP
	self.Root.CollisionGroup = if self.Config.Environment.CanUseVents then ventRoot else body
	for _, part in self.Character:GetDescendants() do
		if part:IsA("BasePart") and part ~= self.Root and part.CollisionGroup ~= LOW_GROUP then
			part.CollisionGroup = body
		end
	end
	for part in self._originalGroups do
		self._originalGroups[part] = body
	end
end

function CharacterBody.SetConfig(self: CharacterBody, config: CharacterConfig)
	self.Config = config
	self:_applyCollisionGroups()
	if config.Role == "Killer" then
		self.Character:AddTag(KILLER_TAG)
	else
		self.Character:RemoveTag(KILLER_TAG)
	end
	self:_refresh()
end

function CharacterBody.Destroy(self: CharacterBody)
	if self._destroyed then
		return
	end
	self:Detach()
	for _, body in table.clone(bodies) do
		if body._carrier == self then
			body:Detach()
		end
	end
	self._destroyed = true
	bodies[self.Character] = nil
	for _, connection in self._connections do
		connection:Disconnect()
	end
	local exit = states[self.State].Exit
	if exit then
		task.spawn(exit, self, self.State)
	end
	self:_setHitboxHeight(nil)
	self._force:Destroy()
	self._drift:Destroy()
	self._launch:Destroy()
	self._attachment:Destroy()
end

-- Transfers control to a replacement character model (must already be assigned to the player), preserving Config and held intents.
function CharacterBody.HandOver(self: CharacterBody, character: Model): CharacterBody
	self:Destroy()
	return bodies[character] or CharacterBody.new(character, self.Config, self._intents)
end

-- Returns the standing HipHeight even while the hitbox is lowered.
function CharacterBody.GetStandingHipHeight(self: CharacterBody): number
	return self._standingHipHeight
end

function CharacterBody.Get(character: Model): CharacterBody?
	return bodies[character]
end

function CharacterBody.GetAll(): { CharacterBody }
	local all = {}
	for _, body in bodies do
		table.insert(all, body)
	end
	return all
end

-- Returns all active character models (useful for raycast Exclude lists).
function CharacterBody.GetAllCharacters(): { Instance }
	local characters = {}
	for character in bodies do
		table.insert(characters, character)
	end
	return characters
end

-- `intents` is stored by reference (not cloned) so held inputs survive character swaps.
function CharacterBody.new(character: Model, config: CharacterConfig, intents: Intents?): CharacterBody
	assert(not bodies[character], "This character already has a body")
	local humanoid = assert(character:FindFirstChildOfClass("Humanoid"), "The character has no Humanoid")
	local root = assert(character:FindFirstChild("HumanoidRootPart"), "The character has no root") :: BasePart

	local attachment = Instance.new("Attachment")
	attachment.Name = "BodyAttachment"
	attachment.Parent = root

	local force = Instance.new("VectorForce")
	force.Name = "BodyForce"
	force.Attachment0 = attachment
	force.RelativeTo = Enum.ActuatorRelativeTo.World
	force.ApplyAtCenterOfMass = true
	force.Enabled = false
	force.Parent = root

	local drift = Instance.new("LinearVelocity")
	drift.Name = "BodyDrift"
	drift.Attachment0 = attachment
	drift.RelativeTo = Enum.ActuatorRelativeTo.World
	drift.VelocityConstraintMode = Enum.VelocityConstraintMode.Plane -- leave Y/gravity unaffected
	drift.PrimaryTangentAxis = Vector3.xAxis
	drift.SecondaryTangentAxis = Vector3.zAxis
	drift.MaxForce = Drift.MaxForce
	drift.Enabled = false
	drift.Parent = root

	local launch = Instance.new("LinearVelocity")
	launch.Name = "BodyLaunch"
	launch.Attachment0 = attachment
	launch.RelativeTo = Enum.ActuatorRelativeTo.World
	launch.VelocityConstraintMode = Enum.VelocityConstraintMode.Line -- leave horizontal movement unaffected
	launch.LineDirection = Vector3.yAxis
	launch.MaxForce = Launch.MaxForce
	launch.Enabled = false
	launch.Parent = root

	local fields: Fields = {
		Character = character,
		Humanoid = humanoid,
		Root = root,
		Config = config,
		State = "Walk",
		_intents = intents or {},
		_override = nil,
		_changingState = false,
		_modifiers = {},
		_expiresAt = {},
		_jumpReadyAt = 0,
		_jumpCoolingDown = false,
		_airbornePeak = nil,
		_hitboxHeight = nil,
		_standingHipHeight = humanoid.HipHeight,
		_originalGroups = {},
		_gravityScale = 1,
		_traction = 1,
		_push = Vector3.zero,
		_driftVelocity = nil,
		_attachment = attachment,
		_force = force,
		_drift = drift,
		_launch = launch,
		_launchEndsAt = 0,
		_throw = nil,
		_drive = nil,
		_player = if MoveSim.IsEnabled() then Players:GetPlayerFromCharacter(character) else nil,
		_passing = {},
		_carrier = nil,
		_isCaptive = false,
		_carryCleanup = nil,
		_airborneSince = nil,
		_connections = {},
		_destroyed = false,
	}
	local self = setmetatable(fields, CharacterBody)
	bodies[character] = self
	Rewind.Track(root)
	if self._player then
		MoveSim.Attach(root)
	end

	humanoid.UseJumpPower = true
	self._connections = {
		humanoid.StateChanged:Connect(function(old, new)
			-- Wait until the Jumping state exits before zeroing JumpPower for cooldown, otherwise the jump is cancelled immediately. Ignore attempts when JumpPower is 0 (e.g. crouched).
			if new == Enum.HumanoidStateType.Jumping and humanoid.JumpPower > 0 then
				self._jumpReadyAt = os.clock() + self.Config.Movement.JumpCooldown
			elseif old == Enum.HumanoidStateType.Jumping and os.clock() < self._jumpReadyAt then
				self._jumpCoolingDown = true
				self:_refresh()
			end
		end),
		humanoid.Died:Connect(function()
			self:Destroy()
		end),
		character.Destroying:Connect(function()
			self:Destroy()
		end),
		character.DescendantAdded:Connect(function(part)
			if part:IsA("BasePart") and part ~= root and part.CollisionGroup == DEFAULT_GROUP then
				part.CollisionGroup = self:GetBodyGroup()
			end
		end),
	}
	character:SetAttribute(Attributes.State, self.State)
	self:SetConfig(config)
	self:Reset()
	return self
end

local groupNames = { LOW_GROUP, VENT_GATE_GROUP, VENT_USER_GROUP, BARRIER_GROUP }
for _, groups in BODY_GROUPS do
	table.insert(groupNames, groups.Body)
	table.insert(groupNames, groups.VentRoot)
end
for _, group in groupNames do
	if not PhysicsService:IsCollisionGroupRegistered(group) then
		PhysicsService:RegisterCollisionGroup(group)
	end
end
PhysicsService:CollisionGroupSetCollidable(VENT_GATE_GROUP, VENT_USER_GROUP, false)
for _, groups in BODY_GROUPS do
	PhysicsService:CollisionGroupSetCollidable(VENT_GATE_GROUP, groups.VentRoot, false)
end
-- Configure character-to-character collisions across Body and VentRoot groups (leaves map, barriers, vents, and distance/wall checks unaffected).
local characterGroups = {}
for _, groups in BODY_GROUPS do
	table.insert(characterGroups, groups.Body)
	table.insert(characterGroups, groups.VentRoot)
end
for _, a in characterGroups do
	for _, b in characterGroups do
		PhysicsService:CollisionGroupSetCollidable(a, b, MovementConfig.CharactersCollide)
	end
end
-- A barrier is solid to the Killer only.
for _, group in PhysicsService:GetRegisteredCollisionGroups() do
	local killer = BODY_GROUPS.Killer
	local isSolid = group.name == killer.Body or group.name == killer.VentRoot
	PhysicsService:CollisionGroupSetCollidable(BARRIER_GROUP, group.name, isSolid)
end
-- The low hitbox group collides with nothing, including groups registered before this module loaded.
for _, group in PhysicsService:GetRegisteredCollisionGroups() do
	PhysicsService:CollisionGroupSetCollidable(LOW_GROUP, group.name, false)
end

RunService.PreSimulation:Connect(function(deltaTime)
	for _, body in table.clone(bodies) do
		if not body._destroyed then
			body:_step(deltaTime)
		end
	end
end)

-- Prevent carried characters from activating abilities (detaching via jump is handled in HandleJumpInput).
KitSessions.AddGate(function(_, character)
	local body = bodies[character]
	return if body and body._carrier then "carried" else nil
end)

Lifecycle.OnReset(function()
	for _, body in table.clone(bodies) do
		body:Reset()
	end
end)

return CharacterBody
