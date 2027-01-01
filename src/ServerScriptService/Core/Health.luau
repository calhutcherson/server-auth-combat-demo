--!strict
-- Core health interface; only HitResolver should mutate health.
-- Uses a simple single-life pool by default (Start/Stop), or delegates to a custom Provider (e.g. SurvivorHealth).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local CombatConfig = require(ReplicatedStorage.Core.Configs.CombatConfig)
local MovementConfig = require(ReplicatedStorage.Core.Configs.MovementConfig)
local Lifecycle = require(ReplicatedStorage.Core.Shared.Lifecycle)

local Attributes = CombatConfig.Attributes
local STRIKABLE = MovementConfig.Predicted.StrikableTag

export type Overheal = {
	Amount: number, -- bonus HP added on top of health (also caps max overheal)
	GainTime: number, -- seconds to reach full overheal Amount
	DrainRate: number, -- HP lost per second once gained
	Ended: (() -> ())?, -- called when overheal expires, drains to 0, or is replaced
}
export type ChangedCallback = (character: Model, state: any, previous: any, reason: string) -> ()
export type Provider = {
	-- "Alive" if targetable by damage/heal/stun, another string if incapacitated/dead, or nil if healthless.
	read StateOf: (character: Model) -> string?,
	read HealthOf: (character: Model) -> (number, number), -- returns (current, max); (0, 0) if untracked
	read IsInvulnerable: (character: Model) -> boolean,
	read ApplyDamage: (character: Model, amount: number) -> number, -- returns actual damage dealt
	read Heal: (character: Model, amount: number) -> number, -- returns actual HP healed
	read Overheal: ((character: Model, overheal: Overheal) -> (() -> ())?)?, -- returns a cancel callback, or nil if unsupported
	read OnStateChanged: (callback: ChangedCallback) -> (),
}

type Record = { state: string, health: number, maxHealth: number }
local records: { [Model]: Record } = setmetatable({}, { __mode = "k" }) :: any
local changedCallbacks: { ChangedCallback } = {}
local provider: Provider? = nil

local function publish(character: Model, record: Record?)
	character:SetAttribute(Attributes.Health, if record then record.health else nil)
	character:SetAttribute(Attributes.MaxHealth, if record then record.maxHealth else nil)
	character:SetAttribute(Attributes.LifeState, if record then record.state else nil)
	if record and record.state == "Alive" then
		character:AddTag(STRIKABLE) -- lets attacker clients identify valid targets for hit prediction
	else
		character:RemoveTag(STRIKABLE)
	end
end

local function tell(character: Model, state: any, previous: any, reason: string)
	for _, callback in changedCallbacks do
		task.spawn(callback, character, state, previous, reason)
	end
end

local Health = {}

-- Registers a custom health Provider once before any characters spawn.
function Health.Use(new: Provider)
	assert(not provider, "Something else keeps everybody's health already")
	assert(not next(records), "Somebody has health already")
	provider = new
	new.OnStateChanged(tell)
end

function Health.StateOf(character: Model): string?
	if provider then
		return provider.StateOf(character)
	end
	local record = records[character]
	return if record then record.state else nil
end

function Health.IsAlive(character: Model): boolean
	return Health.StateOf(character) == "Alive"
end

function Health.HealthOf(character: Model): (number, number)
	if provider then
		return provider.HealthOf(character)
	end
	local record = records[character]
	if not record then
		return 0, 0
	end
	return record.health, record.maxHealth
end

function Health.IsInvulnerable(character: Model): boolean
	return provider ~= nil and provider.IsInvulnerable(character)
end

-- Called by HitResolver.
function Health.ApplyDamage(character: Model, amount: number): number
	if provider then
		return provider.ApplyDamage(character, amount)
	end
	local record = records[character]
	if not record or record.state ~= "Alive" then
		return 0
	end
	local taken = math.min(amount, record.health)
	record.health -= taken
	if record.health <= 0 then
		record.state = "Eliminated"
	end
	publish(character, record)
	if record.state ~= "Alive" then
		tell(character, record.state, "Alive", "no health left")
	end
	return taken
end

-- Called by HitResolver.
function Health.Heal(character: Model, amount: number): number
	if provider then
		return provider.Heal(character, amount)
	end
	local record = records[character]
	if not record or record.state ~= "Alive" then
		return 0
	end
	local gained = math.min(amount, record.maxHealth - record.health)
	record.health += gained
	publish(character, record)
	return gained
end

-- Called by HitResolver. Returns a cancel callback, or nil if Overheal is unsupported.
function Health.Overheal(character: Model, overheal: Overheal): (() -> ())?
	return if provider and provider.Overheal then provider.Overheal(character, overheal) else nil
end

-- Registers a listener fired on any health state transition.
function Health.OnStateChanged(callback: ChangedCallback)
	table.insert(changedCallbacks, callback)
end

-- Default provider only: initializes health for a character.
function Health.Start(character: Model, maxHealth: number)
	assert(not provider, "Something else keeps everybody's health")
	assert(maxHealth > 0 and maxHealth < math.huge, "Bad health")
	local record = { state = "Alive", health = maxHealth, maxHealth = maxHealth }
	records[character] = record
	publish(character, record)
end

-- Default provider only: removes health tracking for a character.
function Health.Stop(character: Model)
	if records[character] then
		records[character] = nil
		publish(character, nil)
	end
end

Lifecycle.OnReset(function()
	for character in table.clone(records) do
		Health.Stop(character)
	end
end)

return Health
