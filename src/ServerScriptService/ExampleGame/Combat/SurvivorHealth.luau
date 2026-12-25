--!strict
-- Health, lives, and Downed/Eliminated/Escaped provider for HitResolver (killers skip Downed).

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerScriptService = game:GetService("ServerScriptService")

local CombatConfig = require(ReplicatedStorage.Core.Configs.CombatConfig)
local MovementConfig = require(ReplicatedStorage.Core.Configs.MovementConfig)
local SurvivorConfig = require(ReplicatedStorage.ExampleGame.Configs.SurvivorConfig)
local RoundState = require(ReplicatedStorage.ExampleGame.Shared.RoundState)
local Announcer = require(ServerScriptService.ExampleGame.Presentation.Announcer)
local CharacterBody = require(ServerScriptService.Core.CharacterBody)
local CombatBuffs = require(ServerScriptService.Core.CombatBuffs)
local Health = require(ServerScriptService.Core.Health)
local KitSessions = require(ServerScriptService.Core.KitSessions)

local Attributes = CombatConfig.Attributes
local Downed = SurvivorConfig.Downed
local STRIKABLE = MovementConfig.Predicted.StrikableTag
local RESISTANCE = "Resistance" -- CombatBuffs key for passive DamageTaken / DamageTakenLastLife reduction

export type Overheal = Health.Overheal
export type LifeState = "Alive" | "Downed" | "Eliminated" | "Escaped"
export type ChangedCallback = (character: Model, state: LifeState, previous: LifeState, reason: string) -> ()

type Record = {
	isSurvivor: boolean,
	state: LifeState,
	health: number,
	maxHealth: number,
	healthByLife: { number },
	damageTaken: { number? }, -- { defaultDamageScale, lastLifeDamageScale }
	overheal: Overheal?,
	extraHealth: number, -- current overheal HP (absorbed before health)
	extraPending: number, -- pending overheal HP yet to tick in
	lives: number,
	livesUsed: number,
	bleedOutLeft: number, -- seconds left before bleed-out (ticks only while Downed)
	bleedOutPaused: boolean,
	invulnerableUntil: number, -- os.clock()
	connections: { RBXScriptConnection },
}

local records: { [Model]: Record } = {}
local changedCallbacks: { ChangedCallback } = {}

local SurvivorHealth = {}

-- Updates client-readable tag so predicted abilities know whether hits pass through this target.
local function updateTag(character: Model, record: Record)
	local isStrikable = record.isSurvivor and record.state == "Alive" and os.clock() >= record.invulnerableUntil
	if isStrikable ~= character:HasTag(STRIKABLE) then
		if isStrikable then
			character:AddTag(STRIKABLE)
		else
			character:RemoveTag(STRIKABLE)
		end
	end
end

local function publish(character: Model, record: Record)
	local damageTaken = if record.lives <= 1
		then record.damageTaken[2] or record.damageTaken[1]
		else record.damageTaken[1]
	if damageTaken then
		CombatBuffs.Set(character, RESISTANCE, { DamageTaken = damageTaken })
	end
	character:SetAttribute(Attributes.Health, record.health)
	character:SetAttribute(Attributes.MaxHealth, record.maxHealth)
	local extra = math.ceil(record.extraHealth)
	character:SetAttribute(Attributes.Overheal, if extra > 0 then extra else nil)
	character:SetAttribute(Attributes.Lives, record.lives)
	character:SetAttribute(Attributes.LifeState, record.state)
	updateTag(character, record)
	character:SetAttribute(
		Attributes.BleedOutLeft,
		if record.state == "Downed" then math.ceil(record.bleedOutLeft) else nil
	)
end

local function dropOverheal(record: Record)
	local dropped = record.overheal
	record.overheal = nil
	record.extraHealth = 0
	record.extraPending = 0
	if dropped and dropped.Ended then
		task.spawn(dropped.Ended)
	end
end

local function setState(character: Model, record: Record, state: LifeState, reason: string)
	local previous = record.state
	record.state = state
	if state ~= "Alive" then
		dropOverheal(record)
	end
	local body = CharacterBody.Get(character)
	if body then
		if state == "Downed" then
			body:SetOverride("Downed")
		else
			body:Detach() -- only Downed characters can be carried
			body:ClearOverride("Downed")
		end
	end
	publish(character, record)
	if state ~= "Alive" then
		KitSessions.Interrupt(character)
	end
	for _, callback in changedCallbacks do
		task.spawn(callback, character, state, previous, reason)
	end
end

local function isInPlay(record: Record?): boolean
	return record ~= nil and (record.state == "Alive" or record.state == "Downed")
end

-- Reading --------------------------------------------------------------------------------

-- Returns the character's current LifeState, or nil if not tracked in this round.
function SurvivorHealth.StateOf(character: Model): LifeState?
	local record = records[character]
	return if record then record.state else nil
end

function SurvivorHealth.IsAlive(character: Model): boolean
	return SurvivorHealth.StateOf(character) == "Alive"
end

-- Returns true if the character is a tracked Survivor in this round (any state).
function SurvivorHealth.IsSurvivor(character: Model): boolean
	local record = records[character]
	return record ~= nil and record.isSurvivor
end

function SurvivorHealth.IsInvulnerable(character: Model): boolean
	local record = records[character]
	return record ~= nil and os.clock() < record.invulnerableUntil
end

-- Returns (currentHP, maxHP), or (0, 0) if the character has no health record.
function SurvivorHealth.HealthOf(character: Model): (number, number)
	local record = records[character]
	if not record then
		return 0, 0
	end
	return record.health, record.maxHealth
end

function SurvivorHealth.SetMaxHealth(character: Model, maxHealth: number)
	local record = records[character]
	if not record then
		return
	end
	record.maxHealth = math.max(maxHealth, 1)
	if record.health > record.maxHealth then
		record.health = record.maxHealth
	end
	publish(character, record)
end

function SurvivorHealth.IsInjured(character: Model): boolean
	local health, most = SurvivorHealth.HealthOf(character)
	return SurvivorHealth.IsAlive(character) and health < most
end

-- Returns all Survivors currently in the given LifeState (excludes Killers).
function SurvivorHealth.InState(state: LifeState): { Model }
	local found = {}
	for character, record in records do
		if record.isSurvivor and record.state == state then
			table.insert(found, character)
		end
	end
	return found
end

-- Registers a callback fired on any LifeState change (permanent for the server lifetime).
function SurvivorHealth.OnStateChanged(callback: ChangedCallback)
	table.insert(changedCallbacks, callback)
end

-- Changing -------------------------------------------------------------------------------

function SurvivorHealth.Eliminate(character: Model, reason: string)
	local record = records[character]
	if record and isInPlay(record) then
		record.health = 0
		record.lives = 0
		setState(character, record, "Eliminated", reason)
	end
end

local function beginNextLife(record: Record)
	record.lives -= 1
	record.livesUsed += 1
	record.maxHealth = record.healthByLife[record.livesUsed + 1] or SurvivorConfig.ExtraLifeHealth
	record.health = record.maxHealth
	record.invulnerableUntil = os.clock() + Downed.ReviveInvulnerability
end

-- Called by HitResolver. Applies damage and returns the amount actually dealt.
function SurvivorHealth.ApplyDamage(character: Model, amount: number): number
	local record = records[character]
	if not record or record.state ~= "Alive" then
		return 0
	end
	local fromExtra = math.min(amount, record.extraHealth)
	record.extraHealth -= fromExtra
	local fromHealth = math.min(amount - fromExtra, record.health)
	record.health -= fromHealth
	if record.health > 0 then
		publish(character, record)
	elseif record.lives > 1 and not record.isSurvivor then
		beginNextLife(record)
		publish(character, record)
		Announcer.Announce(character, "Combat", "Revived")
	elseif record.lives > 1 then
		record.bleedOutLeft = Downed.BleedOutTime
		record.bleedOutPaused = false
		setState(character, record, "Downed", "downed")
		Announcer.Announce(character, "Combat", "Downed")
	else
		SurvivorHealth.Eliminate(character, "last life")
	end
	return fromExtra + fromHealth
end

-- Called by HitResolver. Restores HP to an Alive character and returns the amount healed.
function SurvivorHealth.Heal(character: Model, amount: number): number
	local record = records[character]
	if not record or record.state ~= "Alive" then
		return 0
	end
	local gained = math.min(amount, record.maxHealth - record.health)
	record.health += gained
	publish(character, record)
	return gained
end

-- Called by HitResolver. Grants temporary bonus HP that drains over time and absorbs damage first.
-- Calling again resets the cap/timer. Returns a cancel callback, or nil if the target is not Alive.
function SurvivorHealth.Overheal(character: Model, overheal: Overheal): (() -> ())?
	local record = records[character]
	if not record or record.state ~= "Alive" then
		return nil
	end
	local mine, replaced = table.clone(overheal), record.overheal
	record.overheal = mine
	record.extraHealth = math.min(record.extraHealth, mine.Amount)
	record.extraPending = mine.Amount
	if replaced and replaced.Ended then
		task.spawn(replaced.Ended)
	end
	return function()
		if record.overheal == mine then
			dropOverheal(record)
			if records[character] == record then
				publish(character, record)
			end
		end
	end
end

-- Revives a Downed Survivor onto their next life.
function SurvivorHealth.Revive(character: Model): boolean
	local record = records[character]
	if not record or record.state ~= "Downed" then
		return false
	end
	beginNextLife(record)
	setState(character, record, "Alive", "revived")
	Announcer.Announce(character, "Combat", "Revived")
	return true
end

-- Returns true if the character is active and below MaxLives.
function SurvivorHealth.CanGrantLife(character: Model): boolean
	local record = records[character]
	return record ~= nil and isInPlay(record) and record.lives < SurvivorConfig.MaxLives
end

function SurvivorHealth.GrantLife(character: Model): boolean
	local record = records[character]
	if not record or not SurvivorHealth.CanGrantLife(character) then
		return false
	end
	record.lives += 1
	publish(character, record)
	return true
end

-- Admin/test helper: directly sets HP and lives, reviving Downed Survivors if needed.
function SurvivorHealth.Set(character: Model, health: number, lives: number): boolean
	local record = records[character]
	if not record or not isInPlay(record) or not (health >= 0 and health < math.huge) then
		return false
	elseif not (lives >= 1 and lives <= SurvivorConfig.MaxLives) then
		return false
	end
	record.lives = math.floor(lives)
	dropOverheal(record)
	if health > 0 then
		record.health = health
		record.maxHealth = math.max(record.maxHealth, health)
	end
	if health > 0 and record.state == "Downed" then
		setState(character, record, "Alive", "set")
	else
		publish(character, record)
	end
	if health == 0 then
		SurvivorHealth.ApplyDamage(character, record.health)
	end
	return true
end

function SurvivorHealth.MarkEscaped(character: Model): boolean
	local record = records[character]
	if not record or record.state ~= "Alive" then
		return false
	end
	setState(character, record, "Escaped", "escaped")
	return true
end

-- Grants invulnerability for at least `seconds` (never shortens an existing timer).
function SurvivorHealth.SetInvulnerable(character: Model, seconds: number)
	local record = records[character]
	if record then
		record.invulnerableUntil = math.max(record.invulnerableUntil, os.clock() + seconds)
		updateTag(character, record)
	end
end

function SurvivorHealth.SetBleedOutPaused(character: Model, paused: boolean)
	local record = records[character]
	if record then
		record.bleedOutPaused = paused
	end
end

-- Lifecycle ---------------------------------------------------------------------------------

function SurvivorHealth.Stop(character: Model)
	local record = records[character]
	if not record then
		return
	end
	records[character] = nil
	dropOverheal(record)
	CombatBuffs.Remove(character, RESISTANCE)
	character:RemoveTag(STRIKABLE)
	for _, connection in record.connections do
		connection:Disconnect()
	end
	local body = CharacterBody.Get(character)
	if body then
		body:ClearOverride("Downed")
	end
	for _, attribute in { "Health", "MaxHealth", "Overheal", "Lives", "LifeState", "BleedOutLeft" } do
		character:SetAttribute((Attributes :: any)[attribute], nil)
	end
end

-- Initializes health tracking for a character if config.HealthByLife is defined.
function SurvivorHealth.Start(character: Model, config: { [string]: any })
	SurvivorHealth.Stop(character)
	if not config.HealthByLife then
		return
	end
	local humanoid = assert(character:FindFirstChildOfClass("Humanoid"), "The character has no Humanoid")
	local record: Record = {
		isSurvivor = config.Role == "Survivor",
		state = "Alive",
		health = config.HealthByLife[1],
		maxHealth = config.HealthByLife[1],
		healthByLife = config.HealthByLife,
		damageTaken = { config.DamageTaken, config.DamageTakenLastLife or config.DamageTaken },
		overheal = nil,
		extraHealth = 0,
		extraPending = 0,
		lives = config.Lives or #config.HealthByLife,
		livesUsed = 0,
		bleedOutLeft = 0,
		bleedOutPaused = false,
		invulnerableUntil = 0,
		connections = {
			humanoid.Died:Connect(function() -- fell out of map or player reset
				SurvivorHealth.Eliminate(character, "died")
			end),
			character.AncestryChanged:Connect(function()
				if not character:IsDescendantOf(workspace) then
					SurvivorHealth.Eliminate(character, "left")
					SurvivorHealth.Stop(character)
				end
			end),
		},
	}
	records[character] = record
	publish(character, record)
end

local function updateOverheal(character: Model, record: Record, overheal: Overheal, deltaTime: number)
	if record.extraPending > 0 then
		local step = math.min(overheal.Amount * deltaTime / overheal.GainTime, record.extraPending)
		record.extraPending -= step
		record.extraHealth = math.min(record.extraHealth + step, overheal.Amount)
	else
		record.extraHealth = math.max(record.extraHealth - overheal.DrainRate * deltaTime, 0)
		if record.extraHealth == 0 then
			dropOverheal(record)
		end
	end
	if math.ceil(record.extraHealth) ~= (character:GetAttribute(Attributes.Overheal) or 0) then
		publish(character, record)
	end
end

RunService.PostSimulation:Connect(function(deltaTime)
	for character, record in table.clone(records) do
		updateTag(character, record)
		if record.overheal then
			updateOverheal(character, record, record.overheal, deltaTime)
		end
		if record.state == "Downed" and not record.bleedOutPaused then
			record.bleedOutLeft -= deltaTime
			if record.bleedOutLeft <= 0 then
				SurvivorHealth.Eliminate(character, "bled out")
			else
				character:SetAttribute(Attributes.BleedOutLeft, math.ceil(record.bleedOutLeft))
			end
		end
	end
end)

KitSessions.AddGate(function(_, character)
	local state = SurvivorHealth.StateOf(character)
	return if state and state ~= "Alive" then string.lower(state) else nil
end)

RoundState.OnRoundEnd(function()
	for character in table.clone(records) do
		SurvivorHealth.Stop(character)
	end
end)

Health.Use(SurvivorHealth)

return SurvivorHealth
