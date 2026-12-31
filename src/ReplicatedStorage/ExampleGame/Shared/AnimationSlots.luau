--!strict
-- Registers all animation slots from AnimationConfig, skin overrides, and emotes with AnimationPlayer, and sets up
-- the resolver priority: skin override, then character-specific, then shared default. Required by GameSetup.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Configs = ReplicatedStorage:WaitForChild("ExampleGame"):WaitForChild("Configs")
local AnimationConfig = require(Configs:WaitForChild("AnimationConfig")) :: { [string]: { [string]: any } }
local EmoteConfig = require(Configs:WaitForChild("EmoteConfig"))
local RoundConfig = require(Configs:WaitForChild("RoundConfig"))
local Shared = ReplicatedStorage:WaitForChild("ExampleGame"):WaitForChild("Shared")
local AnimationPlayer =
	require(ReplicatedStorage:WaitForChild("Core"):WaitForChild("Shared"):WaitForChild("AnimationPlayer"))
local EmoteRoster = require(Shared:WaitForChild("EmoteRoster"))
local MoveSim = require(ReplicatedStorage:WaitForChild("Core"):WaitForChild("Shared"):WaitForChild("MoveSim"))
local Skins = require(Shared:WaitForChild("Skins"))

local MOVEMENT, MOVEMENT_OF, LANDING_ROLL = AnimationPlayer.Movement, "MovementOf", "LandingRoll"
local EMOTES = EmoteConfig.Group
local CHARACTER = RoundConfig.Attributes.Character

for group, slots in AnimationConfig do
	if group == MOVEMENT_OF then
		for _, own in slots do
			for moment, animationId in own do
				AnimationPlayer.AddOther(MOVEMENT, moment, animationId, moment ~= LANDING_ROLL)
			end
		end
		continue
	end
	local character = Configs.Characters:FindFirstChild(group)
	local moves = if character then (require :: any)(character).Moves or {} else {}
	for moment, animationId in slots do
		local isLasting = moves[moment] ~= nil
			or string.sub(moment, -4) == "Loop"
			or (group == MOVEMENT and moment ~= LANDING_ROLL)
		if character and (moment == "BasicAttack" or moment == "BasicAttackWindup" or moment == "Stunned") then
			AnimationPlayer.AddOther("Combat", moment, animationId, false)
		elseif character and moment == "ClawAlt" then
			AnimationPlayer.AddOther("Combat", "BasicAttack", animationId, false)
		else
			AnimationPlayer.AddSlot(group, moment, animationId, isLasting)
		end
		for _, ofSkin in Skins.AnimationsIn(group, moment) do
			if character and (moment == "BasicAttack" or moment == "BasicAttackWindup" or moment == "Stunned") then
				AnimationPlayer.AddOther("Combat", moment, ofSkin, false)
			elseif character and moment == "ClawAlt" then
				AnimationPlayer.AddOther("Combat", "BasicAttack", ofSkin, false)
			else
				AnimationPlayer.AddOther(group, moment, ofSkin, isLasting)
			end
		end
	end
end
AnimationPlayer.SetLooped(EMOTES, Enum.AnimationPriority.Action) -- loops until stopped; Action priority overrides movement
for _, emotes in EmoteConfig.Emotes do
	for name, emote in emotes do
		AnimationPlayer.AddOther(EMOTES, name, emote.AnimationId, true)
	end
end
for name, animationIds in Skins.EmoteAnimations() do
	for _, animationId in animationIds do
		AnimationPlayer.AddOther(EMOTES, name, animationId, true)
	end
end

AnimationPlayer.UseResolver(function(character, group, moment)
	if group == EMOTES then
		local emote = EmoteRoster.Find(character, moment)
		return Skins.Find(character, nil, "Emotes", moment, "AnimationId") or (emote and emote.AnimationId)
	end
	local ofSkin = Skins.Find(character, group, "Animations", group, moment)
	if ofSkin then
		return ofSkin
	end
	if group == MOVEMENT then
		local own = AnimationConfig[MOVEMENT_OF][(character:GetAttribute(CHARACTER) or "") :: string]
		return own and own[moment]
	elseif group == "Combat" then
		local own = AnimationConfig[(character:GetAttribute(CHARACTER) or "") :: string]
		if moment == "BasicAttack" and own and own.ClawAlt and own.ClawAlt ~= "" then
			local root = character:FindFirstChild("HumanoidRootPart") :: BasePart?
			if root and MoveSim.StateOf(root, "SwingAlt") == true then
				return own.ClawAlt :: string
			end
		end
		local id = own and own[moment]
		return if type(id) == "string" and id ~= "" then id else nil
	end
	return nil
end)

AnimationPlayer.Preload()

return true
