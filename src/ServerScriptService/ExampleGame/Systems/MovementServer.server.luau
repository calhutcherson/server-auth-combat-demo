--!strict
-- Attaches a CharacterBody to each player's character and routes movement input.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Characters = ReplicatedStorage.ExampleGame.Configs.Characters
local RoundConfig = require(ReplicatedStorage.ExampleGame.Configs.RoundConfig)
local MoveSim = require(ReplicatedStorage.Core.Shared.MoveSim)
local RoundState = require(ReplicatedStorage.ExampleGame.Shared.RoundState)
local CharacterBody = require(ServerScriptService.Core.CharacterBody)
local CharacterModels = require(ServerScriptService.ExampleGame.Presentation.CharacterModels)
local KitSessions = require(ServerScriptService.Core.KitSessions)
local Remotes = require(ServerScriptService.ExampleGame.Systems.Remotes)
local Roles = require(ServerScriptService.ExampleGame.Rounds.Roles)

require(ReplicatedStorage.ExampleGame.Shared.GameSetup) -- before MoveSim starts

local HELD_INPUTS = { Sprint = true, Crouch = true }

local defaultConfig = (require :: any)(Characters:WaitForChild(RoundConfig.LobbyCharacter))
local intents: { [Player]: CharacterBody.Intents } = {} -- held inputs persisted across respawns

local function onCharacterAdded(player: Player, character: Model)
	local humanoid = character:WaitForChild("Humanoid") :: Humanoid
	character:WaitForChild("HumanoidRootPart")
	if player.Character == character and humanoid.Health > 0 and not CharacterBody.Get(character) then
		local session = KitSessions.Get(player) -- preserve active kit character across mid-round respawns
		CharacterBody.new(character, if session then session.Config :: any else defaultConfig, intents[player])
		if not session or CharacterModels.IsSwappedIn(character) then
			return
		end
		local name = player:GetAttribute(RoundConfig.Attributes.Character)
		if session.Config.HealthByLife and type(name) == "string" then
			-- Only reached for characters given health outside a normal round (e.g. via admin), since dying in-round
			-- ends the session. Reassigns role/kit cleanly for the newly spawned character.
			Roles.Assign(player, name)
		else
			CharacterModels.WearAgain(player)
		end
	end
end

local function onPlayerAdded(player: Player)
	if intents[player] then
		return
	end
	intents[player] = {}
	if MoveSim.IsEnabled() then
		MoveSim.AddInputs(player)
	end
	player.CharacterAdded:Connect(function(character)
		onCharacterAdded(player, character)
	end)
	player.CharacterRemoving:Connect(function(character)
		local body = CharacterBody.Get(character)
		if body then
			body:Destroy()
		end
	end)
	if player.Character then
		task.spawn(onCharacterAdded, player, player.Character)
	end
end

local function onInput(player: Player, input: unknown, pressed: unknown)
	local held = intents[player]
	if not held or type(input) ~= "string" or type(pressed) ~= "boolean" then
		return
	end
	local body = player.Character and CharacterBody.Get(player.Character)
	if HELD_INPUTS[input] then
		if KitSessions.OfferInput(player, input, pressed) then
			pressed = false
		end
		held[input] = pressed
		if body then
			body:SetIntent(input :: any, pressed)
		end
	elseif input == "Jump" and pressed and body then
		if not KitSessions.OfferInput(player, input, pressed) then
			body:HandleJumpInput()
		end
	end
end
Remotes.MovementInput.OnServerEvent:Connect(function(player: Player, input: unknown, pressed: unknown)
	-- Ignore RemoteEvent inputs for keys already managed by MoveSim so clients cannot desync them.
	if type(input) == "string" and not (MoveSim.IsEnabled() and MoveSim.Reads(input)) then
		onInput(player, input, pressed)
	end
end)

-- Route MoveSim-managed inputs and moves to CharacterBody and KitSessions.
if MoveSim.IsEnabled() then
	MoveSim.Start()
	MoveSim.OnEvent(function(event)
		onInput(event.Player, event.Input, event.Pressed)
	end)
	MoveSim.OnMove(KitSessions.FollowMove)
end

RoundState.OnRoundEnd(function()
	for _, player in Players:GetPlayers() do
		local body = player.Character and CharacterBody.Get(player.Character)
		if body then
			body:SetConfig(defaultConfig)
		end
	end
end)

Players.PlayerAdded:Connect(onPlayerAdded)
for _, player in Players:GetPlayers() do
	onPlayerAdded(player)
end
Players.PlayerRemoving:Connect(function(player)
	intents[player] = nil
end)
