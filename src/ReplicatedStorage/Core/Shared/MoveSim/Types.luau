--!strict
-- Shared type definitions for MoveSim and its submodules (pure types, no runtime requires).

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

export type Range = { Min: number, Max: number } -- interpolated from Min to Max using the previous move's charge

export type Wall = { WallRange: number, WallMaxSlope: number, MinAirTime: number, MaxJumps: number }

export type Tap = { Time: number, Next: string }

export type Into = {
	Next: string,
	WallRange: number?, -- requires a wall/ramp within this many studs ahead
	Away: { Speed: number, UpSpeed: number, Duration: number }?, -- impulse applied along current move direction
}

export type Clings = {
	Range: number,
	MaxSlope: number,
	Max: number, -- max wall clings before landing
	After: number, -- min elapsed move time before clinging
	Ahead: boolean?, -- check along move direction instead of input direction
	-- Spherecasts forward with Radius (catches seams/corners) and snaps root Offset studs from the wall, facing away. Requires Ahead.
	Flush: { Radius: number, Offset: number }?,
	Next: string,
}

export type Ramp = { From: number, To: number, Time: number }

export type Holds = { Range: number, Radius: number, FloorReach: number, MaxSlope: number }

export type Bounces = {
	ContactRange: number,
	RehitTime: number?, -- cooldown before bouncing again (default 0)
	Ends: boolean?, -- ends the move on bounce
	Bounce: { Speed: number, UpSpeed: number, Duration: number },
}

export type Strikes = {
	ContactRange: number,
	Killers: boolean?, -- target Killers instead of Strikable Survivors
	After: number?, -- min elapsed move time before strike detection activates
	[string]: any,
}

export type Grabs = { ContactRange: number, Next: string }

export type Crashes = {
	MinSpeed: number, -- min impact speed into the wall normal (glancing hits don't crash)
	Grace: number?, -- delay before crashing, allowing an Into transition to cancel it
}

export type Ricochets = {
	WallBounceExtension: number,
	MaxDuration: number,
	BounceSteerDelay: number, -- steering lockout after reflecting
}

export type Kicks = {
	Range: number, -- lookahead distance beyond the current step
	Max: number, -- max wall kicks before landing
	MinAway: number, -- min normal component of reflected direction (0 to 1)
	Speed: number, -- horizontal kick speed
	Duration: number, -- horizontal impulse duration
	UpSpeed: number,
	SteerDelay: number, -- steering lockout after kicking so camera doesn't turn back into the wall
	StaminaGain: number?, -- stamina restored per kick
}

export type Leap = { AwaySpeed: number, UpSpeed: number, AwayDuration: number }

-- With NextOnLand, ends upon landing once falling.
export type Dive = {
	Speed: number,
	MinRise: number, -- min Y component of dive direction (-1 = straight down)
	MaxRise: number, -- max Y component of dive direction (1 = straight up)
	Gravity: number, -- studs/second^2
	UpScale: number?, -- upward Y-velocity multiplier when aiming above horizontal (default 1)
}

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
	Wall: Wall?, -- wall-start requirement: must be airborne near a wall (max uses per airtime); sets direction away from the wall
	Cooldown: number?,
	Duration: number | Range,
	Next: string?, -- move chained when duration expires
	NextOnRelease: boolean?, -- transitions to Next immediately on key release
	Tap: Tap?, -- with NextOnRelease: releasing within Time chains to Tap.Next instead
	Into: { [string]: Into }?, -- input-key transitions to other allowed moves
	Clings: Clings?, -- chains into another move (facing away from wall) when steered into a wall midair; ignores non-solid, invisible, or NoGripTag parts (see Hitbox.NearestWall)
	NextOnLand: boolean?, -- chains to Next only on landing; if duration expires midair, the move simply ends
	Taps: number?, -- tap count for full Next charge instead of hold duration
	Steer: string?, -- "Keys" uses normal input, "Camera" turns toward camera at TurnRate; nil locks direction
	TurnRate: number?, -- degrees/second
	Grip: number?, -- drift acceleration limit in studs/s^2
	LaunchSpeedScale: Range?, -- speed multiplier during the first LaunchTime seconds
	LaunchTime: number?,
	Ramp: Ramp?, -- linearly interpolates speed multiplier over Time
	Hovers: boolean?, -- locks vertical velocity to 0
	-- Wall-hold check: ends if no grippable wall is within Range behind the character (spherecast Radius bridges small seams)
	-- or if a floor (normal.Y > MaxSlope) is within FloorReach below feet after Predicted.TakeoffTime.
	Holds: Holds?,
	Falls: number?, -- constant downward speed (studs/s)
	FacesAhead: boolean?, -- starts along character LookVector instead of camera direction
	Flight: Flight?,
	Bounces: Bounces?, -- bounces backward off contacted Killers
	Strikes: Strikes?, -- ends upon contacting the first valid target
	Grabs: Grabs?, -- chains to Next upon contacting a Killer
	StopsAtWall: number?, -- cancels move if a wall is within this distance ahead
	Crashes: Crashes?, -- ends with "Crash" on wall impact
	Ricochets: Ricochets?, -- reflects off walls and extends move duration
	Kicks: Kicks?, -- reflects off walls with an upward/away impulse (at least MinAway off the normal)
	Leap: Leap?, -- pressing Input again triggers a leap impulse and ends the move
	Dives: Dive?, -- 3D camera-aimed dive affected by gravity
}

-- Terminal phases: End, Release, Leap, Strike, Crash (chaining to Next skips End).
-- In-progress phases: Bounce (unless Bounces.Ends), Ricochet, Kick.
export type Phase = "Start" | "End" | "Release" | "Leap" | "Strike" | "Crash" | "Bounce" | "Ricochet" | "Kick"

-- Pressed is false on key release. Held is true for wound-up BasicAttacks.
export type Event = { Player: Player, Input: string, Pressed: boolean, Held: boolean? }

export type GetFn = (name: string, default: any?) -> any
export type KeepFn = (root: BasePart, name: string, value: any) -> ()
export type RuleFn = (name: string) -> any

return {}
