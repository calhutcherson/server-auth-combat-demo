--!strict
-- Shared movement rules; per-character speeds live in each character's config.
-- Units: studs, seconds.

local MovementConfig = {
	-- CharacterBody picks Downed > Crouch > Sprint > Walk. An override (Downed, or a state an ability
	-- registers) beats the input states, and is only replaced by one of equal or higher Priority.
	-- SpeedStat names a stat in the character's Movement table; a state can use a fixed Speed instead.
	-- Omit HitboxHeight when standing.
	States = {
		Walk = { Priority = 0, SpeedStat = "WalkSpeed", CanJump = true, CanLandingRoll = true },
		Sprint = { Priority = 0, SpeedStat = "SprintSpeed", CanJump = true, CanLandingRoll = true },
		Crouch = {
			Priority = 0,
			SpeedStat = "CrouchSpeed",
			CanJump = false,
			CanLandingRoll = false,
			HitboxHeight = 2.6, -- floor to hitbox top; low passages need slightly more clearance
		},
		ForcedRun = { -- runs toward the camera direction; see ForcedRun
			Priority = 40,
			SpeedStat = "SprintSpeed",
			CanJump = true,
			CanLandingRoll = false,
		},
		Downed = {
			Priority = 100,
			SpeedStat = "DownedSpeed",
			CanJump = false,
			CanLandingRoll = false,
			HitboxHeight = 2.6, -- same as Crouch
		},
		Stunned = {
			Priority = 50,
			Speed = 0,
			CanJump = false,
			CanLandingRoll = false,
			KeepsHitbox = true, -- preserves crouched hitbox if stunned while crouching so low ceilings don't block it
		},
	},

	LandingRoll = {
		MinFallHeight = 20, -- a plain jump on flat ground peaks at about 17
		SpeedScale = 1.05,
		Duration = 1,
	},

	-- Ground acceleration, braking, and turn-rate curve; see MoveSim. Slow applies at standstill and Fast at
	-- FullSpeed+, making high-speed movement harder to stop or turn. Per-character InertiaScale scales
	-- response time (>1 slower, <1 faster, 0 instant).
	Momentum = {
		FullSpeed = 26,
		Acceleration = { Slow = 90, Fast = 35 }, -- studs/s^2 (~0.9s to full sprint)
		Deceleration = { Slow = 140, Fast = 70 }, -- studs/s^2 (~0.5s to stop from sprint)
		TurnRate = { Slow = 720, Fast = 220 }, -- degrees/second
		FreeTurnSpeed = 8, -- turns on the spot up to this speed, so walking stays precise
		BrakeAngle = 110, -- turning past this angle brakes to a stop before accelerating in the new direction
	},

	-- Stamina rules for characters with MaxStamina > 0 (0 or nil allows unlimited sprinting).
	-- Drains while sprinting or during moves with StaminaDrain. Rates quantize to 1/64 per second after scaling.
	Stamina = {
		DrainPerSecond = 10,
		RegenPerSecond = 20,
		RegenDelay = 1, -- seconds after stopping drain before stamina regenerates
		SprintFrom = 0.2, -- once exhausted, stamina must reach this fraction before sprinting again
	},

	-- Used while traction is below 1, in place of Momentum.
	Drift = {
		Acceleration = 400, -- studs/second^2 at TractionScale 1, so 0.1 stops a sprint in 1.25s
		MaxForce = 1e6,
		WallProbe = 0.5, -- stops drifting into walls within this distance ahead
		WallMaxSlope = 0.5, -- max abs(normal.Y) to treat a surface as a wall rather than a ramp
	},

	-- Vertical launch (e.g. from a Spring): holds launch velocity for Duration, then lets gravity take over.
	Launch = {
		Duration = 0.1,
		MaxForce = 1e6,
	},

	-- Linear pull toward a target point (e.g. grapple); see MoveSim.Pull.
	Pull = {
		LeadTime = 0.15, -- minimum start delay in seconds (uses ping + LeadMargin if higher)
		LeadMargin = 0.06, -- extra lead buffer for jitter and step alignment
		MaxLeadTime = 0.35, -- max lead delay; higher-ping players may see a snap
		ArriveRange = 2, -- studs; distance considered arrived
		Easing = 12, -- per second; damps speed proportionally to remaining distance
		ExtraTime = 0.5, -- grace seconds past expected travel time before canceling
	},

	-- Orbital movement around a point; see MoveSim.Orbit.
	Orbit = {
		ApproachShare = 0.3, -- fraction of orbit duration spent reaching the target radius
		MaxSpeed = 240,
	},

	-- Solid only to Killers; see Barriers. Body parts use the role's collision group, and roots match unless the character can use vents.
	BarrierCollisionGroup = "SurvivorOnlyBarrier",
	BodyCollisionGroups = {
		Survivor = { Body = "SurvivorBody", VentRoot = "VentUser" },
		Killer = { Body = "KillerBody", VentRoot = "KillerVentUser" },
	},
	CharactersCollide = false, -- players, Killer included, walk through each other
	-- Rebinds Roblox shift lock off Shift (used for sprinting); see ShiftLockClient. Requires StarterPlayer.EnableMouseLockOption.
	ShiftLockKeys = { Enum.KeyCode.LeftControl },
	VentGateCollisionGroup = "VentGate", -- solid to everything except vent-capable roots and LowHitbox
	VentUserCollisionGroup = "VentUser", -- root collision group for non-Killer characters with CanUseVents
	LowHitboxCollisionGroup = "LowHitbox", -- body parts above a lowered hitbox; collides with nothing
	NoGripTag = "NoGrip", -- tag for un-grippable map parts (e.g. boundary walls); see Hitbox.NearestWall
	StandingRoomMargin = 0.1, -- inset from box check sides/top so flush walls don't block

	Attributes = { -- on the character, for UI, sound and animation to read
		State = "MovementState",
		SwappedIn = "SwappedIn", -- true if this character replaced another rather than spawning fresh; see CharacterModels
	},

	Predicted = { -- predicted on both client and server; see MoveSim
		Inputs = { -- keys from InputConfig
			"Sprint",
			"Crouch",
			"Jump",
			"Ability1",
			"Ability2",
			"Ability3",
			"Ability4",
			"BasicAttack",
		},
		InputContext = "PredictedInputs",
		TouchInput = "Touch", -- virtual input held by the client while a move is in contact with a bounce/strike target
		AimInput = "Aim", -- virtual 3D direction from camera through cursor, updated by AimClient
		AimBinding = "Script", -- scriptable binding name
		AimTolerance = 0.002, -- min aim delta in radians (~0.1 deg) before sending an update
		KillerTag = "Killer", -- on characters, for moves that bounce off them
		StrikableTag = "Strikable", -- on Survivors who can be hit right now
		CarryTag = "BodyCarry", -- tag on the weld between a carried character and their carrier
		TurnTie = 0.05, -- tie-breaker sine threshold when turning 180 deg (prefers left unless right is shorter by this amount)
		MinAirTime = 0.1, -- min air time before airborne moves can start, preventing instant activation on jump
		TakeoffTime = 0.3, -- takeoff grace period before grounded checks end a Flight
		DiveFloorReach = 0.5, -- extra downward raycast distance in studs to detect dive landings early
		VelocityTolerance = 4, -- studs/s tolerance between actual and stored velocity before resyncing
		SameMoment = 0.1, -- min time delta (s) before re-triggering a move start after a mispredict
	},
}

return MovementConfig
