--!strict
-- Server-side emote manager: validates activation, applies movement rules, and cancels on interruption.
-- Active emote name is replicated via character attribute for client SFX and UI (definitions in EmoteConfig).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerScriptService = game:GetService("ServerScriptService")

local EmoteConfig = require(ReplicatedStorage.ExampleGame.Configs.EmoteConfig)
local AnimationPlayer = require(ReplicatedStorage.Core.Shared.AnimationPlayer)
local EmoteRoster = require(ReplicatedStorage.ExampleGame.Shared.EmoteRoster)
local MoveSim = require(ReplicatedStorage.Core.Shared.MoveSim)
local RoundState = require(ReplicatedStorage.ExampleGame.Shared.RoundState)
local Announcer = require(ServerScriptService.ExampleGame.Presentation.Announcer)
local BasicAttack = require(ServerScriptService.ExampleGame.Combat.BasicAttack)
local CharacterBody = require(ServerScriptService.Core.CharacterBody)
local HitResolver = require(ServerScriptService.Core.HitResolver)
local KitSessions = require(ServerScriptService.Core.KitSessions)
local Tracker = require(ServerScriptService.Core.Tracker)

local GROUP, ATTRIBUTE = EmoteConfig.Group, EmoteConfig.Attribute
local SOURCE = "Emote" -- CharacterBody modifier key
local FLAT = Vector3.new(1, 0, 1)

type Body = CharacterBody.CharacterBody
type Playing = { name: string, emote: EmoteConfig.Emote, body: Body, from: Vector3, tracker: Tracker.Tracker }

local playing: { [Player]: Playing } = {}

local Emotes = {}

local function bodyOf(player: Player): Body?
	return if player.Character then CharacterBody.Get(player.Character) else nil
end

-- Returns a block reason string if the player cannot emote, or nil if allowed.
local function blockReason(player: Player, body: Body): string?
	local session = KitSessions.Get(player)
	if RoundState.IsRoundOver() then
		return "round over"
	elseif body:GetCarrier() then
		return "carried"
	elseif MoveSim.ModeOf(body.State) ~= "Free" or (MoveSim.StateOf(body.Root, "Move") or "") ~= "" then
		return "busy" -- includes Stunned and Downed modes
	elseif session and session:IsBusy() then
		return "using an ability"
	elseif MoveSim.IsWinding(body.Root) then
		return "attacking"
	elseif body:IsLowered() then
		return "crouching"
	elseif body:IsThrown() or body:IsPulled() then
		return "in flight"
	end
	return KitSessions.HeldBy(player) -- dead, trapped, reviving, or outside active round
end

-- Returns true if the character is moving, airborne, or moved past CancelDistance.
local function hasMoved(body: Body, from: Vector3): boolean
	return body.Humanoid.MoveDirection.Magnitude > 0
		or not body:IsGrounded()
		or (body.Root.Position - from).Magnitude > EmoteConfig.CancelDistance
end

-- Cancels the player's active emote, if any.
function Emotes.Cancel(player: Player)
	local current = playing[player]
	if current then
		current.tracker:Clean()
	end
end

-- Returns the player's active emote ID, or nil.
function Emotes.Current(player: Player): string?
	local current = playing[player]
	return current and current.name
end

-- Starts an emote (replacing any active one) from unvalidated client input. Returns (success, reason).
function Emotes.Start(player: Player, name: unknown): (boolean, string?)
	local emote = EmoteRoster.Find(player.Character, name)
	local body = bodyOf(player)
	if not emote then
		return false, "not an emote of their character"
	elseif not body then
		return false, "dead"
	end
	local reason = blockReason(player, body)
	if reason then
		return false, reason
	elseif not body:IsGrounded() then
		return false, "in the air"
	elseif
		emote.Movement == "Stationary"
		and (
			hasMoved(body, body.Root.Position)
			or (body.Root.AssemblyLinearVelocity * FLAT).Magnitude > EmoteConfig.MaxStartSpeed
		)
	then
		return false, "moving"
	end
	Emotes.Cancel(player)

	local id = name :: string
	local character = body.Character
	local tracker = Tracker.new()
	playing[player] = { name = id, emote = emote, body = body, from = body.Root.Position, tracker = tracker }
	tracker:OnClean(function()
		playing[player] = nil
		body:RemoveModifier(SOURCE)
		character:SetAttribute(ATTRIBUTE, nil)
		AnimationPlayer.Stop(character, GROUP, id)
	end)
	if emote.Movement == "WalkOnly" then
		body:SetModifier(SOURCE, { WalkOnly = true })
	end -- Stationary emotes allow movement, which cancels the emote
	character:SetAttribute(ATTRIBUTE, id)
	Announcer.Announce(character, GROUP, id)
	return true, nil
end

RunService.PostSimulation:Connect(function()
	for player, current in table.clone(playing) do
		if
			bodyOf(player) ~= current.body
			or blockReason(player, current.body)
			or (current.emote.Movement == "Stationary" and hasMoved(current.body, current.from))
		then
			current.tracker:Clean()
		end
	end
end)

-- Cancel immediately on instant actions that may finish between simulation steps.
KitSessions.OnBegan(Emotes.Cancel)
MoveSim.OnMove(Emotes.Cancel)
BasicAttack.OnSwing(Emotes.Cancel)

HitResolver.OnDamaged(function(hit)
	local player = Players:GetPlayerFromCharacter(hit.Target)
	local current = player and playing[player]
	if current and current.emote.CancelOnDamage then
		current.tracker:Clean()
	end
end)

RoundState.OnRoundEnd(function()
	for _, current in table.clone(playing) do
		current.tracker:Clean()
	end
end)

Players.PlayerRemoving:Connect(Emotes.Cancel)

return Emotes
