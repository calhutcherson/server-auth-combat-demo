--!strict
-- Per-player ability session manager: handles ability slots, cooldowns, global locks, and resource cleanup.
-- Character-agnostic; kits track created instances/connections on the returned ability handle or session.Tracker.
--
-- Typical ability flow: session:BeginAbility(slot) -> track effects -> session:EndAbility(ability, outcome).
-- `outcome` ("hit", "miss", "interrupted", etc.) selects the cooldown duration from the character's config.
-- `session.Data` stores per-session kit state.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local KitConfig = require(ReplicatedStorage.Core.Configs.KitConfig)
local Lifecycle = require(ReplicatedStorage.Core.Shared.Lifecycle)
local Tracker = require(ServerScriptService.Core.Tracker)

-- If IgnoresLock is true, the ability bypasses and does not trigger the global ability lock.
export type AbilityConfig = { Cooldowns: { [string]: number }, IgnoresLock: boolean?, [string]: any }
export type CharacterConfig = {
	Kit: { SlotCount: number, GlobalAbilityLock: number, ExclusiveAbilities: boolean },
	Slots: { string },
	Abilities: { [string]: AbilityConfig },
	[string]: any,
}

export type Ability = {
	Id: string,
	Slot: number,
	Config: AbilityConfig,
	Tracker: Tracker.Tracker, -- cleaned when the ability ends
}

-- All callbacks are optional; tracked resources are cleaned up even if a callback errors.
export type Kit = {
	Start: ((session: Session) -> ())?,
	Activate: ((session: Session, slot: number, payload: unknown) -> ())?, -- payload is unchecked client data
	-- Called on any slot key press (even while on cooldown). Return true to consume the input.
	Press: ((session: Session, slot: number) -> boolean)?,
	Reactivate: ((session: Session, slot: number) -> ())?, -- called on slot press while that ability is active (runs even if silenced)
	Release: ((session: Session, slot: number) -> ())?, -- called when the slot's key is released
	-- Intercepts movement/revive keys. Return true to suppress default handling.
	Input: ((session: Session, input: string, pressed: boolean) -> boolean)?,
	-- Fired when MoveSim starts or ends a predicted move for this character.
	Moved: ((session: Session, move: string, phase: string) -> ())?,
	Interrupted: ((session: Session, ability: Ability) -> ())?,
	CharacterLost: ((session: Session) -> ())?,
	Stop: ((session: Session, reason: string) -> ())?,
}

type Fields = {
	Player: Player,
	Config: CharacterConfig,
	Tracker: Tracker.Tracker, -- cleaned when the session ends
	Ended: boolean,
	Data: { [string]: any },
	_silences: { [string]: number }, -- [source] = os.clock() end timestamp
	_kit: Kit,
	_slots: { string },
	_active: { [string]: Ability }, -- by ability id
	_readyAt: { [string]: number }, -- by ability id, os.clock()
	_lockedUntil: number,
	_missing: { [string]: string }, -- [abilityId] = UI lock reason string
}

local Attributes = KitConfig.Attributes
local DEFAULT_SILENCE = "default"

local Session = {}
Session.__index = Session
export type Session = typeof(setmetatable({} :: Fields, Session))

local sessions: { [Player]: Session } = {}
local gates: { (player: Player, character: Model) -> string? } = {}
local abilityGates: { (player: Player, character: Model) -> string? } = {}
local beginListeners: { (player: Player) -> () } = {}

local function abilityGateReason(player: Player): string?
	local character = player.Character
	if not character then
		return nil
	end
	for _, gate in abilityGates do
		local reason = gate(player, character)
		if reason then
			return reason
		end
	end
	return nil
end

local function call(callback: any, ...: any)
	if callback then
		local ok, message = pcall(callback, ...)
		if not ok then
			warn(`[KitSessions] kit callback failed: {message}`)
		end
	end
end

-- Tracking ----------------------------------------------------------------------------

function Session.TrackInstance<T>(self: Session, instance: T & Instance): T
	return self.Tracker:TrackInstance(instance)
end

function Session.TrackConnection(self: Session, connection: RBXScriptConnection): RBXScriptConnection
	return self.Tracker:TrackConnection(connection)
end

function Session.TrackTask(self: Session, thread: thread): thread
	return self.Tracker:TrackTask(thread)
end

-- Abilities ---------------------------------------------------------------------------

-- Rebinds a slot to a different ability ID (existing cooldowns stay with each ability ID).
function Session.BindSlot(self: Session, slot: number, abilityId: string)
	assert(slot % 1 == 0 and slot >= 1 and slot <= self.Config.Kit.SlotCount, `No ability slot {slot}`)
	assert(self.Config.Abilities[abilityId], `Unknown ability "{abilityId}"`)
	self._slots[slot] = abilityId
	self.Player:SetAttribute(Attributes.Slot .. slot, abilityId)
end

-- Returns the ability ID currently bound to `slot`, or nil.
function Session.AbilityIn(self: Session, slot: number): string?
	return self._slots[slot]
end

function Session.CooldownLeft(self: Session, abilityId: string): number
	return math.max((self._readyAt[abilityId] or 0) - os.clock(), 0)
end

-- Returns the os.clock() timestamp when the ability's cooldown ends (0 if never cooled down).
function Session.CooldownEndsAt(self: Session, abilityId: string): number
	return self._readyAt[abilityId] or 0
end

function Session.GlobalLockLeft(self: Session): number
	return math.max(self._lockedUntil - os.clock(), 0)
end

-- Starts a cooldown for `id` (also supports custom passive IDs).
function Session.StartCooldown(self: Session, id: string, seconds: number)
	self._readyAt[id] = os.clock() + seconds
	self.Player:SetAttribute(Attributes.CooldownEndsAt .. id, workspace:GetServerTimeNow() + seconds)
end

function Session.IsActive(self: Session, abilityId: string): boolean
	return self._active[abilityId] ~= nil
end

-- Enforces a minimum remaining cooldown (never shortens an active cooldown).
function Session.SetMinCooldown(self: Session, abilityId: string, seconds: number)
	assert(self.Config.Abilities[abilityId], `Unknown ability "{abilityId}"`)
	if self:CooldownLeft(abilityId) < seconds then
		self:StartCooldown(abilityId, seconds)
	end
end

-- Clears all cooldowns, the global ability lock, and any active silence.
function Session.ResetCooldowns(self: Session)
	for id in self._readyAt do
		self.Player:SetAttribute(Attributes.CooldownEndsAt .. id, nil)
	end
	table.clear(self._readyAt)
	self._lockedUntil = 0
	table.clear(self._silences)
	self.Player:SetAttribute(Attributes.LockEndsAt, nil)
	self.Player:SetAttribute(Attributes.SilenceEndsAt, nil)
end

-- Returns true if any ability is currently active.
function Session.IsBusy(self: Session): boolean
	return next(self._active) ~= nil
end

local function syncSilence(self: Session)
	local now = os.clock()
	local endsAt = 0
	for key, expiry in self._silences do
		if expiry > now then
			endsAt = math.max(endsAt, expiry)
		else
			self._silences[key] = nil
		end
	end
	if endsAt > now then
		self.Player:SetAttribute(Attributes.SilenceEndsAt, workspace:GetServerTimeNow() + (endsAt - now))
	else
		self.Player:SetAttribute(Attributes.SilenceEndsAt, nil)
	end
end

-- Silences abilities for `seconds` under `source` (does not block basic attacks or passives; never shortens an active silence for `source`).
function Session.Silence(self: Session, seconds: number, source: string?)
	local character = self.Player.Character
	if character and character:GetAttribute("StatusImmune") == true then
		return
	end
	if seconds <= 0 then
		return
	end
	local now = os.clock()
	local key = source or DEFAULT_SILENCE
	local current = self._silences[key]
	if current and current > now and now + seconds <= current then
		return
	end
	self._silences[key] = now + seconds
	syncSilence(self)
end

-- Clears one silence source (or all active silences if `source` is omitted) without resetting cooldowns.
function Session.ClearSilence(self: Session, source: string?)
	if source ~= nil then
		if self._silences[source] == nil then
			return
		end
		self._silences[source] = nil
	elseif next(self._silences) == nil then
		return
	else
		table.clear(self._silences)
	end
	syncSilence(self)
end

function Session.SilenceLeft(self: Session): number
	local now = os.clock()
	local endsAt = 0
	for key, expiry in self._silences do
		if expiry > now then
			endsAt = math.max(endsAt, expiry)
		else
			self._silences[key] = nil
		end
	end
	return math.max(endsAt - now, 0)
end

-- Multiplies the remaining cooldown of `abilityId` by `scale`.
function Session.ScaleCooldown(self: Session, abilityId: string, scale: number)
	self:StartCooldown(abilityId, self:CooldownLeft(abilityId) * scale)
end

-- Shifts cooldowns of all slotted abilities by `deltaSeconds` (skips currently running abilities).
function Session.AdjustCooldowns(self: Session, deltaSeconds: number, excludeIds: { string }?)
	for _, id in table.clone(self._slots) do
		local left = self:CooldownLeft(id)
		local new = math.max(left + deltaSeconds, 0)
		if new ~= left and not self._active[id] and not (excludeIds and table.find(excludeIds, id)) then
			self:StartCooldown(id, new)
		end
	end
end

-- Blocks an ability with a UI-visible requirement label (e.g. insufficient meter). Pass nil to clear.
function Session.SetMissing(self: Session, abilityId: string, missing: string?)
	assert(self.Config.Abilities[abilityId], `Unknown ability "{abilityId}"`)
	self._missing[abilityId] = missing :: any
	self.Player:SetAttribute(Attributes.LockedBy .. abilityId, missing)
end

function Session.CanActivate(self: Session, slot: number): (boolean, string?)
	local abilityId = self._slots[slot]
	if self.Ended then
		return false, "session ended"
	end
	local abilityBlocked = abilityGateReason(self.Player)
	if abilityBlocked then
		return false, abilityBlocked
	elseif not abilityId then
		return false, "empty slot"
	elseif self:SilenceLeft() > 0 then
		return false, "silenced"
	elseif self._active[abilityId] then
		return false, "already active"
	elseif self._missing[abilityId] then
		return false, self._missing[abilityId]
	elseif self.Config.Kit.ExclusiveAbilities and next(self._active) then
		return false, "another ability is active"
	elseif self:CooldownLeft(abilityId) > 0 then
		return false, "on cooldown"
	elseif self:GlobalLockLeft() > 0 and not self.Config.Abilities[abilityId].IgnoresLock then
		return false, "global lock"
	end
	return true, nil
end

function Session._startGlobalLock(self: Session)
	local left = math.max(self:GlobalLockLeft(), self.Config.Kit.GlobalAbilityLock)
	self._lockedUntil = os.clock() + left
	self.Player:SetAttribute(Attributes.LockEndsAt, workspace:GetServerTimeNow() + left)
end

function Session.BeginAbility(self: Session, slot: number): (Ability?, string?)
	local allowed, reason = self:CanActivate(slot)
	if not allowed then
		return nil, reason
	end
	local id = self._slots[slot]
	local ability: Ability = {
		Id = id,
		Slot = slot,
		Config = self.Config.Abilities[id],
		Tracker = Tracker.new(),
	}
	self._active[id] = ability
	self.Player:SetAttribute(Attributes.Active, id)
	if not ability.Config.IgnoresLock then
		self:_startGlobalLock()
	end
	for _, listener in beginListeners do
		listener(self.Player)
	end
	return ability, nil
end

-- Ends an active ability and applies the outcome cooldown (no-op if already ended/interrupted).
function Session.EndAbility(self: Session, ability: Ability, outcome: string)
	local cooldown = ability.Config.Cooldowns[outcome]
	assert(cooldown, `{ability.Id} has no "{outcome}" cooldown`)
	if self._active[ability.Id] ~= ability then
		return
	end
	self._active[ability.Id] = nil
	self.Player:SetAttribute(Attributes.Active, (next(self._active)))
	self:StartCooldown(ability.Id, cooldown)
	if KitConfig.LockRestartsOnEnd and not ability.Config.IgnoresLock then
		self:_startGlobalLock()
	end
	ability.Tracker:Clean()
end

-- Interrupts all active abilities (e.g., on stun or death).
function Session.InterruptAll(self: Session)
	for _, ability in table.clone(self._active) do
		self:EndAbility(ability, KitConfig.InterruptedOutcome)
		call(self._kit.Interrupted, self, ability)
	end
end

-- Lifecycle ----------------------------------------------------------------------------

function Session.End(self: Session, reason: string)
	if self.Ended then
		return
	end
	self:InterruptAll()
	self.Ended = true
	if (sessions[self.Player] :: any) == self then
		sessions[self.Player] = nil
	end
	call(self._kit.Stop, self, reason)
	self.Tracker:Clean()
	for id in self._readyAt do
		self.Player:SetAttribute(Attributes.CooldownEndsAt .. id, nil)
	end
	for id in self._missing do
		self.Player:SetAttribute(Attributes.LockedBy .. id, nil)
	end
	for slot in self._slots do
		self.Player:SetAttribute(Attributes.Slot .. slot, nil)
	end
	for _, attribute in { Attributes.Active, Attributes.LockEndsAt, Attributes.SilenceEndsAt } do
		self.Player:SetAttribute(attribute, nil)
	end
	table.clear(self._silences)
end

local function watchCharacter(self: Session, character: Model)
	local humanoid = character:WaitForChild("Humanoid") :: Humanoid
	self:TrackConnection(humanoid.Died:Once(function()
		self:InterruptAll()
		call(self._kit.CharacterLost, self)
	end))
end

local KitSessions = {}

function KitSessions.Get(player: Player): Session?
	return sessions[player]
end

-- Creates a new kit session, ending any existing session for the player first.
function KitSessions.Create(player: Player, config: CharacterConfig, kit: Kit?): Session
	assert(player.Parent == Players, "The player has left")
	assert(#config.Slots <= config.Kit.SlotCount, "More abilities than slots")
	for id, ability in config.Abilities do
		assert(
			ability.Cooldowns[KitConfig.InterruptedOutcome],
			`{id} needs an "{KitConfig.InterruptedOutcome}" cooldown`
		)
	end
	KitSessions.End(player, "replaced")

	local fields: Fields = {
		Player = player,
		Config = config,
		Tracker = Tracker.new(),
		Ended = false,
		Data = {},
		_silences = {},
		_kit = kit or {},
		_slots = {},
		_active = {},
		_readyAt = {},
		_lockedUntil = 0,
		_missing = {},
	}
	local session = setmetatable(fields, Session)
	for slot, id in config.Slots do
		session:BindSlot(slot, id)
	end
	sessions[player] = session

	session:TrackConnection(player.CharacterAdded:Connect(function(character)
		watchCharacter(session, character)
	end))
	session:TrackConnection(player.CharacterRemoving:Connect(function()
		session:InterruptAll()
	end))
	if player.Character then
		session:TrackTask(task.spawn(watchCharacter, session, player.Character))
	end
	call(session._kit.Start, session)
	return session
end

function KitSessions.End(player: Player, reason: string)
	local session = sessions[player]
	if session then
		session:End(reason)
	end
end

function KitSessions.EndAll(reason: string)
	for _, session in table.clone(sessions) do
		session:End(reason)
	end
end

-- Registers a callback that can block ability activation by returning a reason string.
function KitSessions.AddGate(gate: (player: Player, character: Model) -> string?)
	table.insert(gates, gate)
end

-- Registers a callback that blocks ability activation without entering HeldBy / BlockReason.
function KitSessions.AddAbilityGate(gate: (player: Player, character: Model) -> string?)
	table.insert(abilityGates, gate)
end

-- Registers a non-yielding listener called whenever any ability starts.
function KitSessions.OnBegan(listener: (player: Player) -> ())
	table.insert(beginListeners, listener)
end

-- Returns the reason a player cannot act/use abilities right now, or nil if allowed.
function KitSessions.BlockReason(player: Player): string?
	return if Lifecycle.AllowsAbilities() then KitSessions.HeldBy(player) else "not during this phase"
end

-- Same as BlockReason, ignoring the current Lifecycle phase.
function KitSessions.HeldBy(player: Player): string?
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not character or not humanoid or humanoid.Health <= 0 then
		return "dead"
	end
	for _, gate in gates do
		local reason = gate(player, character)
		if reason then
			return reason
		end
	end
	return nil
end

-- Interrupts active abilities for the character's owning player (no-op for NPCs).
function KitSessions.Interrupt(character: Model)
	local player = Players:GetPlayerFromCharacter(character)
	local session = player and sessions[player]
	if session then
		session:InterruptAll()
	end
end

-- Entry point for client ability activation requests (validates untrusted arguments).
function KitSessions.RequestActivate(player: Player, slot: unknown, payload: unknown?): (boolean, string?)
	local session = sessions[player]
	if not session or type(slot) ~= "number" then
		return false, "invalid request"
	end
	local blocked = KitSessions.BlockReason(player)
	if blocked then
		return false, blocked
	end
	local abilityBlocked = abilityGateReason(player)
	if abilityBlocked then
		return false, abilityBlocked
	end
	local id = session._slots[slot]
	if id and session._kit.Press then
		local ok, used = pcall(session._kit.Press, session, slot)
		if not ok then
			warn(`[KitSessions] kit callback failed: {used}`)
		elseif used then
			return true, nil
		end
	end
	if id and session._kit.Reactivate and session:IsActive(id) then
		call(session._kit.Reactivate, session, slot)
		return true, nil
	end
	local allowed, reason = session:CanActivate(slot)
	if allowed then
		call(session._kit.Activate, session, slot, payload)
	end
	return allowed, reason
end

-- Entry point for client slot release events (validates untrusted arguments).
function KitSessions.RequestRelease(player: Player, slot: unknown)
	local session = sessions[player]
	if session and type(slot) == "number" then
		call(session._kit.Release, session, slot)
	end
end

-- Routes a movement input to the kit's Input callback; returns true if consumed.
function KitSessions.OfferInput(player: Player, input: string, pressed: boolean): boolean
	local session = sessions[player]
	if not session or not session._kit.Input or KitSessions.BlockReason(player) then
		return false
	end
	local ok, used = pcall(session._kit.Input, session, input, pressed)
	if not ok then
		warn(`[KitSessions] kit callback failed: {used}`)
	end
	return ok and used
end

-- Notifies the kit of MoveSim move transitions regardless of block state so cleanup always runs.
function KitSessions.FollowMove(player: Player, move: string, phase: string)
	local session = sessions[player]
	if session then
		call(session._kit.Moved, session, move, phase)
	end
end

Players.PlayerRemoving:Connect(function(player)
	KitSessions.End(player, "left")
end)

Lifecycle.OnReset(function()
	KitSessions.EndAll("round end")
end)

return KitSessions
