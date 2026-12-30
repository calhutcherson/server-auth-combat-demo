--!strict
-- Shared helper utilities used across character kits.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerScriptService = game:GetService("ServerScriptService")

local KitToolConfig = require(ReplicatedStorage.ExampleGame.Configs.KitToolConfig)
local MoveSim = require(ReplicatedStorage.Core.Shared.MoveSim)
local Rewind = require(ReplicatedStorage.Core.Shared.Rewind)
local Skins = require(ReplicatedStorage.ExampleGame.Shared.Skins)
local Announcer = require(ServerScriptService.ExampleGame.Presentation.Announcer)
local CharacterBody = require(ServerScriptService.Core.CharacterBody)
local KitSessions = require(ServerScriptService.Core.KitSessions)
local Smoke = require(ServerScriptService.ExampleGame.Combat.Smoke)
local SurvivorHealth = require(ServerScriptService.ExampleGame.Combat.SurvivorHealth)
local Tracker = require(ServerScriptService.Core.Tracker)

type Body = CharacterBody.CharacterBody

local FLAT = Vector3.new(1, 0, 1)
local INVISIBLE = KitToolConfig.CharacterAttributes.Invisible

local KitTools = {}

KitTools.Announce = Announcer.Announce
KitTools.ColorOf = Skins.ColorOf -- skin-aware color lookup
KitTools.LookOf = Skins.LookOf

function KitTools.IsKiller(body: Body): boolean
	return body.Config.Role == "Killer"
end

-- Returns CharacterBodies for all Alive Survivors.
function KitTools.Survivors(): { Body }
	local bodies = {}
	for _, character in SurvivorHealth.InState("Alive") do
		local body = CharacterBody.Get(character)
		if body then
			table.insert(bodies, body)
		end
	end
	return bodies
end

-- Returns true if the Survivor is Alive or Downed.
function KitTools.IsSurvivorInPlay(body: Body): boolean
	local state = SurvivorHealth.StateOf(body.Character)
	return SurvivorHealth.IsSurvivor(body.Character) and (state == "Alive" or state == "Downed")
end

-- Returns true only for Alive Survivors (excludes Killers with health).
function KitTools.IsUprightSurvivor(body: Body): boolean
	return SurvivorHealth.IsSurvivor(body.Character) and SurvivorHealth.IsAlive(body.Character)
end

-- Raycasts world geometry while ignoring character models.
local function raycast(from: Vector3, path: Vector3): RaycastResult?
	local params = RaycastParams.new()
	params.FilterDescendantsInstances = CharacterBody.GetAllCharacters()
	params.RespectCanCollide = true
	return workspace:Raycast(from, path, params)
end

-- Returns true if no world geometry blocks the line between two points.
function KitTools.IsClear(from: Vector3, to: Vector3): boolean
	return raycast(from, to - from) == nil
end

-- Returns true if line of sight is clear of both walls and smoke clouds.
function KitTools.InSight(from: Vector3, to: Vector3): boolean
	return KitTools.IsClear(from, to) and not Smoke.Blocks(from, to)
end

-- Raycasts downward up to `reach` studs to find the floor below `from`.
function KitTools.FindFloor(from: Vector3, reach: number): Vector3?
	local floor = raycast(from, -Vector3.yAxis * reach)
	return if floor then floor.Position else nil
end

-- Returns the nearest valid target directly in front of the attacker with clear LOS.
function KitTools.FindInFront(
	player: Player,
	own: Body,
	range: number,
	angle: number, -- degrees to either side
	accepts: (body: Body) -> boolean
): Body?
	local from, ahead = own.Root.Position, own.Root.CFrame.LookVector * FLAT
	local found: Body?, nearest = nil, range
	for _, body in CharacterBody.GetAll() do
		if body == own or not accepts(body) then
			continue
		end
		local position = Rewind.Seen(player, body.Root).Position
		local offset = position - from
		local flat = offset * FLAT
		local isAhead = flat.Magnitude == 0 or math.deg(ahead:Angle(flat)) <= angle
		if isAhead and offset.Magnitude <= nearest and KitTools.IsClear(from, position) then
			found, nearest = body, offset.Magnitude
		end
	end
	return found
end

-- Returns the world point under the player's cursor (or screen center fallback), up to `range` studs ahead.
-- Casts from the camera past the player's own character so nearby walls/non-colliding parts don't block aim.
function KitTools.CursorPoint(player: Player, body: Body, range: number): Vector3
	local camera = player:GetCameraState().CFrame
	local direction = MoveSim.AimDirection(player) or camera.LookVector
	local from = camera.Position + direction * math.max((body.Root.Position - camera.Position):Dot(direction), 0)
	local reach = direction * range
	local params = RaycastParams.new()
	local ignored: { Instance } = { body.Character }
	while true do
		params.FilterDescendantsInstances = ignored
		local hit = workspace:Raycast(from, reach, params)
		if not hit then
			return from + reach
		end
		local part = hit.Instance
		local model = part:FindFirstAncestorOfClass("Model")
		local isCharacter = model ~= nil and model:FindFirstChildOfClass("Humanoid") ~= nil
		if part.CanCollide or isCharacter then
			return hit.Position
		end
		table.insert(ignored, part)
	end
end

-- Returns all valid targets within `range` studs (checks LOS unless `throughWalls` is true).
function KitTools.InRadius(
	at: Vector3,
	radius: number,
	accepts: (body: Body) -> boolean,
	throughWalls: boolean?
): { Body }
	local found = {}
	for _, body in CharacterBody.GetAll() do
		local position = body.Root.Position
		if
			accepts(body)
			and (position - at).Magnitude <= radius
			and (throughWalls or KitTools.IsClear(at, position))
		then
			table.insert(found, body)
		end
	end
	return found
end

-- Returns the valid target with LOS closest to the player's aim vector (within max angle in degrees), or nil.
function KitTools.FindAimedAt(
	player: Player,
	own: Body,
	range: number,
	angle: number,
	accepts: (body: Body) -> boolean,
	toward: Vector3?
): Body?
	local from = own.Root.Position
	local look = (toward or player:GetCameraState().CFrame.LookVector) * FLAT
	local found: Body?, best = nil, angle
	for _, body in CharacterBody.GetAll() do
		if body == own or not accepts(body) then
			continue
		end
		local position = Rewind.Seen(player, body.Root).Position
		local offset = position - from
		if offset.Magnitude > range then
			continue
		end
		local flat = offset * FLAT
		local off = if flat.Magnitude > 0 and look.Magnitude > 0 then math.deg(look:Angle(flat)) else 0
		if off <= best and KitTools.InSight(from, position) then
			found, best = body, off
		end
	end
	return found
end

-- Returns the unit direction from the character's root toward CursorPoint.
function KitTools.AimDirection(player: Player, body: Body, range: number): Vector3
	local offset = KitTools.CursorPoint(player, body, range) - body.Root.Position
	return if offset.Magnitude > 0.01 then offset.Unit else body.Root.CFrame.LookVector
end

-- Periodic client proximity warning while a Killer is nearby.
export type Warning = { Range: number, CueInterval: number, SensesInvisible: boolean }
function KitTools.WarnOfKiller(
	session: KitSessions.Session,
	body: Body,
	warning: Warning,
	kit: string,
	moment: string,
	changed: ((isNear: boolean) -> ())?
)
	local nextCueAt = 0
	session:TrackConnection(RunService.PostSimulation:Connect(function()
		local isNear = false
		for _, other in CharacterBody.GetAll() do
			if
				KitTools.IsKiller(other)
				and (warning.SensesInvisible or not other.Character:GetAttribute(INVISIBLE))
				and (other.Root.Position - body.Root.Position).Magnitude <= warning.Range
			then
				isNear = true
				break
			end
		end
		if changed then
			changed(isNear)
		end
		if isNear and os.clock() >= nextCueAt then
			nextCueAt = os.clock() + warning.CueInterval
			Announcer.Tell(session.Player, kit, moment)
		end
	end))
end

-- Returns the session's current CharacterBody (updates on respawn), or nil if none.
function KitTools.BodyOf(session: KitSessions.Session): Body?
	local character = session.Player.Character
	return if character then CharacterBody.Get(character) else nil
end

-- Puts the character into a custom movement state until `tracker` is cleaned.
function KitTools.EnterState(body: Body, state: string, tracker: Tracker.Tracker): boolean
	if not body:SetOverride(state) then
		return false
	end
	tracker:OnClean(function()
		body:ClearOverride(state)
	end)
	return true
end

-- Syncs a MoveSim move with its matching CharacterBody state; cleaning `tracker` ends both.
-- Returns false and cancels the move if the state cannot be entered.
function KitTools.FollowMove(body: Body, move: string, tracker: Tracker.Tracker): boolean
	if not KitTools.EnterState(body, move, tracker) then
		MoveSim.StopMove(body.Root, move)
		return false
	end
	tracker:OnClean(function()
		MoveSim.StopMove(body.Root, move)
	end)
	return true
end

-- Helper for multi-stage MoveSim abilities: cleans the previous stage's tracker before entering the next move.
function KitTools.MoveChain(body: Body, tracker: Tracker.Tracker): (move: string) -> boolean
	local current: Tracker.Tracker? = nil
	tracker:OnClean(function()
		if current then
			current:Clean()
		end
	end)
	return function(move)
		local last, new = current, Tracker.new()
		current = new
		local isFollowing = KitTools.FollowMove(body, move, new)
		if last then
			last:Clean()
		end
		return isFollowing
	end
end

-- Config for client-predicted MoveSim abilities keyed by ability ID.
export type MoveAbility = {
	Moves: { string }, -- MoveSim move names that trigger this ability
	Start: (session: KitSessions.Session, ability: KitSessions.Ability, move: string) -> (),
	CanStart: ((session: KitSessions.Session) -> boolean)?,
}

-- Returns the list of MoveSim move names the player is currently eligible to start.
function KitTools.ReadyMoves(session: KitSessions.Session, body: Body, abilities: { [string]: MoveAbility }): { string }
	local ready = {}
	for slot = 1, session.Config.Kit.SlotCount do
		local module = abilities[session:AbilityIn(slot) or ""]
		if module and session:CanActivate(slot) and (not module.CanStart or module.CanStart(session)) then
			for _, move in module.Moves do
				if body:CanOverride(move) then
					table.insert(ready, move)
				end
			end
		end
	end
	return ready
end

-- Starts the MoveAbility matching a MoveSim move. Returns false if no matching ready ability exists.
function KitTools.BeginMoveAbility(
	session: KitSessions.Session,
	body: Body,
	abilities: { [string]: MoveAbility },
	move: string
): boolean
	for slot = 1, session.Config.Kit.SlotCount do
		local module = abilities[session:AbilityIn(slot) or ""]
		if module and table.find(module.Moves, move) then
			local ability = session:BeginAbility(slot)
			if ability then
				module.Start(session, ability, move)
			else
				MoveSim.StopMove(body.Root, move)
			end
			return true
		end
	end
	return false
end

-- Sets a temporary boolean attribute on an instance for `duration` seconds (re-calling resets the timer).
local flagVersions: { [Instance]: { [string]: number } } = setmetatable({}, { __mode = "k" }) :: any
function KitTools.Flag(instance: Instance, attribute: string, seconds: number)
	local versions = flagVersions[instance] or {}
	flagVersions[instance] = versions
	local version = (versions[attribute] or 0) + 1
	versions[attribute] = version
	instance:SetAttribute(attribute, true)
	task.delay(seconds, function()
		if versions[attribute] == version then
			instance:SetAttribute(attribute, nil)
		end
	end)
end

KitTools.TurnToward = MoveSim.TurnToward

-- Touching other characters ----------------------------------------------------------------------------

export type Contact = { body: Body, range: number, last: Vector3, seenBy: Player? }
export type TouchingCallback = (contact: Contact) -> ()
local touchingCallbacks: { TouchingCallback } = {}

-- Registers a permanent listener fired on every KitTools.Touching check (used for debug draw, etc.).
function KitTools.OnTouching(callback: TouchingCallback)
	table.insert(touchingCallbacks, callback)
end

-- Creates a contact detector for `body` within `range` studs. Uses client-predicted positions if `seenBy` is set.
function KitTools.NewContact(body: Body, range: number, seenBy: Player?): Contact
	return { body = body, range = range, last = body.Root.Position, seenBy = seenBy }
end

-- Returns all valid targets touched since the last call with clear LOS.
function KitTools.Touching(contact: Contact, accepts: (other: Body) -> boolean): { Body }
	for _, callback in touchingCallbacks do
		task.spawn(callback, contact)
	end
	local now = contact.body.Root.Position
	local from = contact.last
	contact.last = now
	if (now - from).Magnitude > KitToolConfig.MaxSweep then
		from = now
	end
	local path = now - from
	local touching = {}
	for _, other in CharacterBody.GetAll() do
		if other == contact.body or not accepts(other) then
			continue
		end
		local target = Rewind.Seen(contact.seenBy, other.Root).Position
		local along = if path.Magnitude > 0 then math.clamp((target - from):Dot(path) / path:Dot(path), 0, 1) else 0
		local nearest = from + path * along
		if (target - nearest).Magnitude <= contact.range then
			local params = RaycastParams.new()
			params.FilterDescendantsInstances = CharacterBody.GetAllCharacters()
			params.RespectCanCollide = true
			params.CollisionGroup = contact.body:GetBodyGroup()
			if not workspace:Raycast(nearest, target - nearest, params) then
				table.insert(touching, other)
			end
		end
	end
	return touching
end

-- Until `tracker` is cleaned, passes through characters and grabs the first Alive or Downed Survivor touched.
-- Drops them on cleanup; Alive Survivors can jump out early.
function KitTools.PickUpOnTouch(
	body: Body,
	player: Player,
	range: number,
	offset: Vector3,
	tracker: Tracker.Tracker,
	pickedUp: (teammate: Body) -> ()
)
	for _, other in CharacterBody.GetAll() do
		if other ~= body then
			tracker:OnClean(body:IgnoreCollisions(other))
		end
	end
	local contact = KitTools.NewContact(body, range, player)
	local carried = false
	tracker:TrackConnection(RunService.PostSimulation:Connect(function()
		if carried then
			return
		end
		for _, teammate in KitTools.Touching(contact, KitTools.IsSurvivorInPlay) do
			if teammate:AttachTo(body, offset) then
				carried = true
				KitSessions.Interrupt(teammate.Character)
				tracker:OnClean(function()
					if teammate:GetCarrier() == body then
						teammate:Detach()
					end
				end)
				pickedUp(teammate)
				return
			end
		end
	end))
end

return KitTools
