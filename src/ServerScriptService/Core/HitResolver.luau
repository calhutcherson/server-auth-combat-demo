--!strict
-- Central combat resolver for all damage, healing, and stuns.
-- Kits modify outcomes via hooks (OnBeforeDamage, OnBeforeHeal, OnStunned) without coupling to each other.
--
-- Hooks run in CombatConfig.HookOrder priority and may adjust Amount/Duration or call Cancel().
-- Hooks must not yield (yielding or erroring hooks are skipped with a warning).
-- Pass a target character to filter a hook to that character only.
--
-- At HookOrder "Redirect", a hook can call context:Redirect(protector, damageTaken) to transfer the hit
-- before resistance is applied, or subtract from a shield reserve and call Cancel().
--
-- OnStunApplied / OnDamaged run after a stun or hit has resolved and cannot modify the result.
-- Self-inflicted ability costs go through Drain() instead of Damage().

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerScriptService = game:GetService("ServerScriptService")

local CombatConfig = require(ReplicatedStorage.Core.Configs.CombatConfig)
local Lifecycle = require(ReplicatedStorage.Core.Shared.Lifecycle)
local CharacterBody = require(ServerScriptService.Core.CharacterBody)
local CombatBuffs = require(ServerScriptService.Core.CombatBuffs)
local Health = require(ServerScriptService.Core.Health)
local KitSessions = require(ServerScriptService.Core.KitSessions)

local DamageTags = CombatConfig.DamageTags :: { [string]: { Interceptable: boolean, RespectsInvulnerability: boolean } }
local STUNNED = CombatConfig.Attributes.Stunned

export type Hit = {
	Target: Model,
	Amount: number,
	Tags: { string }, -- keys of CombatConfig.DamageTags
	Source: Model?, -- the attacker's character
	Ability: string?,
	DamageTaken: number?, -- override DamageTaken multiplier (used instead of target's buff if lower)
	RedirectedFrom: Model?, -- original target before redirection
}
export type Stun = {
	Target: Model,
	Duration: number,
	Source: Model?,
	Ability: string?,
	Unblockable: boolean?, -- bypasses OnStunned hooks
}
export type Healing = {
	Target: Model,
	Amount: number,
	Source: Model?, -- the healer's character
	Ability: string?,
}
export type DamageContext = Hit & {
	Cancelled: string?, -- cancellation reason
	Cancel: (self: DamageContext, reason: string) -> (),
	Redirect: (self: DamageContext, protector: Model, damageTaken: number?) -> (),
	HasTag: (self: DamageContext, tag: string) -> boolean,
}
export type HealContext = Healing & {
	Cancelled: string?,
	Cancel: (self: HealContext, reason: string) -> (),
}
export type StunContext = Stun & {
	Cancelled: string?,
	Cancel: (self: StunContext, reason: string) -> (),
}
export type Result = {
	Applied: boolean,
	Amount: number, -- damage taken, HP gained or seconds stunned
	Reason: string?, -- refusal/cancellation reason
}

type Hook = {
	Connected: boolean,
	Disconnect: (self: Hook) -> (),
	callback: (context: any) -> (),
	target: Model?,
	order: number,
}

local damageHooks: { Hook } = {}
local stunHooks: { Hook } = {}
local healHooks: { Hook } = {}
local damagedHooks: { Hook } = {}
local stunAppliedHooks: { Hook } = {}
type ActiveStun = { source: Model?, ability: string?, endsAt: number }
local stuns: { [Model]: { ActiveStun } } = {} -- active stuns per character
local stunnedUntil: { [Model]: number } = {} -- os.clock() timestamp when the longest active stun expires

local HitResolver = {}

-- Hooks ---------------------------------------------------------------------------------------

local function addHook(
	hooks: { Hook },
	callback: (context: any) -> (),
	target: Model?,
	order: string?
): RBXScriptConnection
	local orderNumber = assert((CombatConfig.HookOrder :: any)[order or "Default"], `Unknown hook order "{order}"`)
	local hook: Hook = {
		Connected = true,
		Disconnect = function(self)
			self.Connected = false
			local index = table.find(hooks, self)
			if index then
				table.remove(hooks, index)
			end
		end,
		callback = callback,
		target = target,
		order = orderNumber,
	}
	local index = #hooks + 1
	while index > 1 and hooks[index - 1].order > orderNumber do
		index -= 1
	end
	table.insert(hooks, index, hook)
	return hook :: any -- duck-typed as RBXScriptConnection for Tracker compatibility
end

function HitResolver.OnBeforeDamage(
	callback: (context: DamageContext) -> (),
	target: Model?,
	order: string?
): RBXScriptConnection
	return addHook(damageHooks, callback, target, order)
end

function HitResolver.OnBeforeHeal(
	callback: (context: HealContext) -> (),
	target: Model?,
	order: string?
): RBXScriptConnection
	return addHook(healHooks, callback, target, order)
end

function HitResolver.OnDamaged(callback: (hit: Hit) -> (), target: Model?): RBXScriptConnection
	return addHook(damagedHooks, callback, target)
end

function HitResolver.OnStunned(callback: (context: StunContext) -> (), target: Model?): RBXScriptConnection
	return addHook(stunHooks, callback, target)
end

function HitResolver.OnStunApplied(callback: (context: StunContext) -> (), target: Model?): RBXScriptConnection
	return addHook(stunAppliedHooks, callback, target)
end

-- Runs hooks in HookOrder priority until one cancels.
local function runHooks(hooks: { Hook }, context: any, valueKey: string)
	for _, hook in table.clone(hooks) do
		if not hook.Connected or (hook.target and hook.target ~= context.Target) then
			continue
		end
		local before = context[valueKey]
		local thread = coroutine.create(hook.callback)
		local ok, message = coroutine.resume(thread, context)
		if coroutine.status(thread) ~= "dead" then
			task.cancel(thread)
			ok, message = false, "hooks must not yield"
		end
		local value = context[valueKey]
		if ok and not (type(value) == "number" and value >= 0 and value < math.huge) then -- refuses NaN too
			ok, message = false, `set {valueKey} to {value}`
		end
		if not ok then
			warn(`[HitResolver] hook skipped: {message}`)
			context[valueKey] = before
		end
		if context.Cancelled then
			return
		end
	end
end

local function cancel(self: any, reason: string)
	self.Cancelled = reason
end

local function refuse(reason: string): Result
	return { Applied = false, Amount = 0, Reason = reason }
end

-- Damage ----------------------------------------------------------------------------------------

local function resolveDamage(hit: Hit, visited: { [Model]: true }): Result
	assert(hit.Amount >= 0 and hit.Amount < math.huge, "Bad damage amount")
	assert(#hit.Tags > 0, "A hit needs a tag")
	local interceptable, respectsInvulnerability = true, true
	for _, tag in hit.Tags do
		local rules = assert(DamageTags[tag], `Unknown damage tag "{tag}"`)
		interceptable = interceptable and rules.Interceptable
		respectsInvulnerability = respectsInvulnerability and rules.RespectsInvulnerability
	end

	local target = hit.Target
	if visited[target] then
		return refuse("redirect cycle")
	elseif Lifecycle.IsOver() then
		return refuse("round over")
	elseif not Health.IsAlive(target) then
		return refuse("not upright")
	elseif respectsInvulnerability and Health.IsInvulnerable(target) then
		return refuse("invulnerable")
	end

	local context = table.clone(hit) :: any
	context.Cancel = cancel
	local redirected: Hit? = nil
	context.Redirect = function(_, protector: Model, damageTaken: number?)
		redirected = table.clone(hit)
		redirected.Target = protector
		redirected.Amount = context.Amount
		redirected.DamageTaken = damageTaken
		redirected.RedirectedFrom = target
		cancel(context, "redirected")
	end
	context.HasTag = function(_, tag: string)
		return table.find(hit.Tags, tag) ~= nil
	end
	if interceptable then
		runHooks(damageHooks, context, "Amount")
	end
	if redirected then
		visited[target] = true
		return resolveDamage(redirected, visited)
	elseif context.Cancelled then
		return refuse(context.Cancelled)
	end
	local taken = Health.ApplyDamage(target, context.Amount) -- 0 if a hook killed/incapacitated the target
	if taken > 0 then
		local dealt = table.clone(hit)
		dealt.Amount = taken
		for _, hook in table.clone(damagedHooks) do
			if hook.Connected and (not hook.target or hook.target == target) then
				task.spawn(hook.callback, dealt)
			end
		end
	end
	return { Applied = taken > 0, Amount = taken, Reason = nil }
end

function HitResolver.Damage(hit: Hit): Result
	return resolveDamage(hit, {})
end

-- Applies final damage resistance and vulnerability multipliers after flat bonuses.
addHook(damageHooks, function(context: DamageContext)
	local resistance = math.min(CombatBuffs.Get(context.Target, "DamageTaken"), context.DamageTaken or 1)
	local vulnerability = math.max(CombatBuffs.Get(context.Target, "DamageVulnerability"), 1)
	context.Amount *= resistance * vulnerability
end, nil, "Reduction")

-- Applies an unmitigated ability HP cost, always leaving at least CombatConfig.DrainLeaves HP.
function HitResolver.Drain(character: Model, amount: number): Result
	assert(amount >= 0 and amount < math.huge, "Bad drain amount")
	if Lifecycle.IsOver() then
		return refuse("round over")
	end
	local health = Health.HealthOf(character)
	local taken = Health.ApplyDamage(character, math.clamp(health - CombatConfig.DrainLeaves, 0, amount))
	return { Applied = taken > 0, Amount = taken, Reason = nil }
end

-- Healing -----------------------------------------------------------------------------------------

-- Uses the higher healing multiplier between healer and target (does not stack both).
function HitResolver.Heal(healing: Healing): Result
	assert(healing.Amount >= 0 and healing.Amount < math.huge, "Bad healing amount")
	if Lifecycle.IsOver() then
		return refuse("round over")
	elseif not Health.IsAlive(healing.Target) then
		return refuse("not upright")
	end
	local multiplier = CombatBuffs.Get(healing.Target, "Healing")
	if healing.Source then
		multiplier = math.max(multiplier, CombatBuffs.Get(healing.Source, "Healing"))
	end
	local context = table.clone(healing) :: any
	context.Cancel = cancel
	context.Amount = healing.Amount * multiplier
	runHooks(healHooks, context, "Amount")
	if context.Cancelled then
		return refuse(context.Cancelled)
	end
	local gained = Health.Heal(healing.Target, context.Amount) -- 0 if a hook killed/incapacitated the target
	return { Applied = gained > 0, Amount = gained, Reason = nil }
end

-- Grants temporary bonus HP above max health (ignores healing multipliers). Returns a cancel callback or nil.
function HitResolver.Overheal(character: Model, overheal: Health.Overheal): (() -> ())?
	assert(overheal.Amount > 0 and overheal.Amount < math.huge, "Bad overheal amount")
	assert(overheal.GainTime > 0 and overheal.DrainRate > 0, "Overheal has to come and go")
	return if Lifecycle.IsOver() then nil else Health.Overheal(character, overheal)
end

-- Stuns ------------------------------------------------------------------------------------------

local function clearStun(character: Model)
	stuns[character] = nil
	stunnedUntil[character] = nil
	character:SetAttribute(STUNNED, nil)
	local body = CharacterBody.Get(character)
	if body then
		body:ClearOverride("Stunned")
	end
end

-- Ends active stuns early (filtered by source/ability if provided, or all stuns if omitted).
function HitResolver.ClearStun(character: Model, source: Model?, ability: string?)
	if not stunnedUntil[character] then
		return
	end
	local rest, endsAt = {}, 0
	for _, stun in if source then stuns[character] else {} do
		if stun.source ~= source or (ability ~= nil and stun.ability ~= ability) then
			table.insert(rest, stun)
			endsAt = math.max(endsAt, stun.endsAt)
		end
	end
	if endsAt > os.clock() then
		stuns[character], stunnedUntil[character] = rest, endsAt
	else
		clearStun(character)
	end
end

function HitResolver.IsStunned(character: Model): boolean
	return stunnedUntil[character] ~= nil
end

-- Stuns any character with a CharacterBody; never shortens a longer active stun.
function HitResolver.Stun(stun: Stun): Result
	assert(stun.Duration >= 0 and stun.Duration < math.huge, "Bad stun duration")
	local target = stun.Target
	local lifeState = Health.StateOf(target)
	if Lifecycle.IsOver() then
		return refuse("round over")
	elseif not CharacterBody.Get(target) or (lifeState and lifeState ~= "Alive") then
		return refuse("cannot be stunned")
	end

	local context = table.clone(stun) :: any
	context.Cancel = cancel
	local targetBody = CharacterBody.Get(target)
	if stun.Source and targetBody and targetBody.Config.Role == "Killer" then
		context.Duration *= CombatBuffs.Get(stun.Source, "StunDuration")
	end
	if not stun.Unblockable then
		runHooks(stunHooks, context, "Duration")
	end
	if context.Cancelled then
		return refuse(context.Cancelled)
	end
	local body = CharacterBody.Get(target)
	if not body or context.Duration == 0 or not body:SetOverride("Stunned") then
		return refuse("cannot be stunned")
	end
	local now = os.clock()
	local active = { { source = stun.Source, ability = stun.Ability, endsAt = now + context.Duration } }
	for _, other in stuns[target] or {} do
		if other.endsAt > now then
			table.insert(active, other)
		end
	end
	stuns[target] = active
	stunnedUntil[target] = math.max(stunnedUntil[target] or 0, now + context.Duration)
	target:SetAttribute(STUNNED, true)
	KitSessions.Interrupt(target)
	for _, hook in table.clone(stunAppliedHooks) do
		if hook.Connected and (not hook.target or hook.target == target) then
			task.spawn(hook.callback, context)
		end
	end
	return { Applied = true, Amount = context.Duration, Reason = nil }
end

RunService.PostSimulation:Connect(function()
	local now = os.clock()
	for character, endsAt in table.clone(stunnedUntil) do
		if now >= endsAt or not CharacterBody.Get(character) then
			clearStun(character)
		end
	end
end)

Health.OnStateChanged(function(character, state)
	if state ~= "Alive" and stunnedUntil[character] then
		clearStun(character)
	end
end)

KitSessions.AddGate(function(_, character)
	return if stunnedUntil[character] then "stunned" else nil
end)

Lifecycle.OnReset(function()
	for character in table.clone(stunnedUntil) do
		clearStun(character)
	end
end)

return HitResolver
