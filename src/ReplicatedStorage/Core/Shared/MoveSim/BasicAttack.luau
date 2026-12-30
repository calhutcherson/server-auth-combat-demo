--!strict
-- BasicAttack input press, windup completion, and swing logic.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local AnimationPlayer =
	require(ReplicatedStorage:WaitForChild("Core"):WaitForChild("Shared"):WaitForChild("AnimationPlayer"))

local ATTACK = "BasicAttack"

local BasicAttack = {}
BasicAttack.INPUT = ATTACK

export type Event = { Player: Player, Input: string, Pressed: boolean, Held: boolean? }

local function swing(
	player: Player,
	character: Model,
	root: BasePart,
	now: number,
	isHeldSwing: boolean,
	isServer: boolean,
	get: (name: string, default: any?) -> any,
	keep: (root: BasePart, name: string, value: any) -> (),
	rule: (name: string) -> any,
	events: { Event }
)
	keep(root, "SwungAt", now)
	keep(root, "AttackReadyAt", now + rule(if isHeldSwing then "HeldCooldown" else "AttackCooldown"))
	keep(root, "SwingAlt", not get("SwingAlt", false))
	AnimationPlayer.Play(character, "Combat", ATTACK)
	if isServer then
		table.insert(events, { Player = player, Input = ATTACK, Pressed = true, Held = isHeldSwing })
	end
end

-- Handles a BasicAttack press when the character has AttackCooldown > 0.
-- Returns true when the input was consumed by BasicAttack handling.
function BasicAttack.handlePress(
	player: Player,
	character: Model,
	root: BasePart,
	now: number,
	move: any?,
	isServer: boolean,
	get: (name: string, default: any?) -> any,
	keep: (root: BasePart, name: string, value: any) -> (),
	rule: (name: string) -> any,
	events: { Event }
): boolean
	if (rule("AttackCooldown") or 0) <= 0 then
		return false -- characters without AttackCooldown handle BasicAttack as a normal key
	end
	if move or not rule("CanAttack") or now < get("AttackReadyAt", 0) then
		return true
	end
	if (rule("AttackWindup") or 0) > 0 then
		keep(root, "WindingAt", now) -- windup completes in stepWindup on release or max windup time
		AnimationPlayer.Play(character, "Combat", "BasicAttackWindup")
	else
		swing(player, character, root, now, false, isServer, get, keep, rule, events)
	end
	return true
end

-- Completes or cancels an active BasicAttack windup on the current simulation step.
function BasicAttack.stepWindup(
	player: Player,
	character: Model,
	root: BasePart,
	now: number,
	move: any?,
	isHeldAttack: boolean,
	isServer: boolean,
	get: (name: string, default: any?) -> any,
	keep: (root: BasePart, name: string, value: any) -> (),
	rule: (name: string) -> any,
	events: { Event }
)
	local windingAt: number = get("WindingAt", 0)
	if windingAt <= 0 then
		return
	end
	local woundFor = now - windingAt
	if move or not rule("CanAttack") then
		keep(root, "WindingAt", 0) -- canceled by move or inability to attack
	elseif not isHeldAttack or woundFor >= rule("AttackWindup") then
		keep(root, "WindingAt", 0)
		swing(player, character, root, now, woundFor > rule("AttackTapTime"), isServer, get, keep, rule, events)
	end
end

return BasicAttack
