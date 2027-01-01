--!strict
-- Handles basic attacks for characters with a BasicAttack config.
-- MoveSim handles client-side input/cooldown prediction; this validates swings and resolves hits using rewind.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerScriptService = game:GetService("ServerScriptService")

local MoveSim = require(ReplicatedStorage.Core.Shared.MoveSim)
local Rewind = require(ReplicatedStorage.Core.Shared.Rewind)
local CharacterBody = require(ServerScriptService.Core.CharacterBody)
local HitResolver = require(ServerScriptService.Core.HitResolver)
local KitSessions = require(ServerScriptService.Core.KitSessions)
local Remotes = require(ServerScriptService.ExampleGame.Systems.Remotes)
local SurvivorHealth = require(ServerScriptService.ExampleGame.Combat.SurvivorHealth)
local Tracker = require(ServerScriptService.Core.Tracker)

local combatEvent = Remotes.CombatEvent
local lockedUntil: { [Player]: number } = {} -- os.clock()
local blocks: { [Player]: number } = {} -- active block count
local requestGen: { [Player]: number } = {} -- guards delayed startup callbacks against kit swaps/unlocks
type PendingStartup = { gen: number, session: KitSessions.Session }
local pendingStartup: { [Player]: PendingStartup } = {} -- active startup window that blocks ability activation

export type SwingCallback = (player: Player, character: Model, hitbox: CFrame, size: Vector3, isHeld: boolean?) -> ()
local swingCallbacks: { SwingCallback } = {}

local BasicAttack = {}

-- Returns the nearest Alive Survivor inside the hitbox with clear LOS.
local function findTarget(player: Player, root: BasePart, size: Vector3, forwardOffset: number): Model?
	local walls = RaycastParams.new()
	walls.FilterDescendantsInstances = CharacterBody.GetAllCharacters()
	walls.RespectCanCollide = true
	local body = CharacterBody.Get(root.Parent :: Model)
	walls.CollisionGroup = if body then body:GetBodyGroup() else "Default"

	local nearest: Model?, nearestDistance = nil, math.huge
	local hitbox = root.CFrame * CFrame.new(0, 0, -forwardOffset)
	local overlap = OverlapParams.new()
	overlap.FilterType = Enum.RaycastFilterType.Include
	for _, character in SurvivorHealth.InState("Alive") do
		local targetRoot = character:FindFirstChild("HumanoidRootPart") :: BasePart?
		if not targetRoot then
			continue
		end
		local seen = Rewind.Seen(player, targetRoot)
		local offset = seen.Position - root.Position
		overlap.FilterDescendantsInstances = { character }
		-- Transform hitbox into the target's current space to test against their live parts.
		local moved = targetRoot.CFrame * seen:ToObjectSpace(hitbox)
		if
			offset.Magnitude < nearestDistance
			and #workspace:GetPartBoundsInBox(moved, size, overlap) > 0
			and not workspace:Raycast(root.Position, offset, walls)
		then
			nearest, nearestDistance = character, offset.Magnitude
		end
	end
	return nearest
end

-- Registers a permanent listener fired on every swing (used for destructible map props, debug draw, etc.).
function BasicAttack.OnSwing(callback: SwingCallback)
	table.insert(swingCallbacks, callback)
end

-- Locks basic attacks for at least `seconds` (never shortens an active lock).
function BasicAttack.Lock(player: Player, seconds: number)
	lockedUntil[player] = math.max(lockedUntil[player] or 0, os.clock() + seconds)
end

-- Clears timed attack locks (does not clear Tracker-based Blocks).
function BasicAttack.Unlock(player: Player)
	lockedUntil[player] = nil
	requestGen[player] = (requestGen[player] or 0) + 1
	pendingStartup[player] = nil
end

-- Blocks basic attacks until `tracker` is cleaned.
function BasicAttack.Block(player: Player, tracker: Tracker.Tracker)
	blocks[player] = (blocks[player] or 0) + 1
	tracker:OnClean(function()
		local left = blocks[player] - 1
		blocks[player] = if left > 0 then left else nil
	end)
end

local function canAttack(player: Player): boolean
	return not blocks[player] and os.clock() >= (lockedUntil[player] or 0) and not KitSessions.BlockReason(player)
end

-- Processes a client swing request validated by MoveSim. Returns true if the attack executed.
function BasicAttack.Request(player: Player, isHeld: boolean?): boolean
	local session = KitSessions.Get(player)
	local attack = session and session.Config.BasicAttack
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not session or not attack or not character or not root then
		return false
	elseif not canAttack(player) then
		return false
	end
	local onBasicAttack = session.Data.OnBasicAttack :: ((Player, boolean?) -> boolean)?
	if onBasicAttack and onBasicAttack(player, isHeld) then
		return true
	end
	combatEvent:FireAllClients(character, "BasicAttack") -- MoveSim already played the animation
	local function deliverSwing()
		for _, callback in swingCallbacks do
			local hitbox = root.CFrame * CFrame.new(0, 0, -attack.HitboxForwardOffset)
			task.spawn(callback, player, character, hitbox, attack.HitboxSize, isHeld)
		end
		local target = findTarget(player, root, attack.HitboxSize, attack.HitboxForwardOffset)
		if target then
			local result = HitResolver.Damage({
				Target = target,
				Amount = if isHeld and attack.HeldDamage then attack.HeldDamage else attack.Damage,
				Tags = { "Melee" },
				Source = character,
				Ability = "BasicAttack",
			})
			local targetBody = if result.Applied then CharacterBody.Get(target) else nil
			local kb = attack.Knockback
			if targetBody and kb then
				local flat = Vector3.new(1, 0, 1)
				local away = (targetBody.Root.Position - root.Position) * flat
				local dir = if away.Magnitude >= 1e-6 then away.Unit else (root.CFrame.LookVector * flat)
				local dirUnit = if dir.Magnitude >= 1e-6 then dir.Unit else -Vector3.zAxis
				targetBody:Throw(dirUnit * kb.Speed + Vector3.yAxis * (kb.UpSpeed or 0), kb.Duration)
			end
		end
	end
	if attack.StartupTime and attack.StartupTime > 0 then
		local gen = (requestGen[player] or 0) + 1
		local pending: PendingStartup = { gen = gen, session = session }
		requestGen[player] = gen
		pendingStartup[player] = pending
		BasicAttack.Lock(player, attack.StartupTime)
		task.delay(attack.StartupTime, function()
			if pendingStartup[player] == pending then
				pendingStartup[player] = nil
			end
			if
				requestGen[player] ~= gen
				or KitSessions.Get(player) ~= session
				or not character.Parent
				or not root.Parent
				or blocks[player]
				or KitSessions.BlockReason(player)
				or HitResolver.IsStunned(character)
			then
				return
			end
			deliverSwing()
		end)
	else
		deliverSwing()
	end
	return true
end

RunService.PreSimulation:Connect(function()
	for _, player in Players:GetPlayers() do
		local session = KitSessions.Get(player)
		local attack = session and session.Config.BasicAttack
		local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
		if root then
			MoveSim.Publish(root, {
				CanAttack = attack ~= nil and canAttack(player),
				AttackCooldown = if attack then attack.Cooldown else 0,
				-- Without WindupTime, pressing swings immediately without holding.
				AttackWindup = if attack then attack.WindupTime or 0 else 0,
				AttackTapTime = if attack then attack.TapTime or 0 else 0,
				HeldCooldown = if attack then attack.HeldCooldown or attack.Cooldown else 0,
			})
		end
	end
end)

KitSessions.AddAbilityGate(function(player)
	local pending = pendingStartup[player]
	if pending and pending.gen == requestGen[player] and pending.session == KitSessions.Get(player) then
		return "attacking"
	end
	return nil
end)

Players.PlayerRemoving:Connect(function(player)
	lockedUntil[player] = nil
	requestGen[player] = nil
	pendingStartup[player] = nil
end)

return BasicAttack
