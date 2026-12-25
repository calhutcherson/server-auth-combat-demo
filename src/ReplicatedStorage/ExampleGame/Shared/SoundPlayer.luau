--!strict
-- Plays local client sound slots from SoundConfig, emote configs, and skin overrides. Blank slots are skipped silently.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")

local Configs = ReplicatedStorage:WaitForChild("ExampleGame"):WaitForChild("Configs")
local EmoteConfig = require(Configs:WaitForChild("EmoteConfig"))
local SoundConfig = require(Configs:WaitForChild("SoundConfig"))
local EmoteRoster =
	require(ReplicatedStorage:WaitForChild("ExampleGame"):WaitForChild("Shared"):WaitForChild("EmoteRoster"))
local Skins = require(ReplicatedStorage:WaitForChild("ExampleGame"):WaitForChild("Shared"):WaitForChild("Skins"))

local TERROR = "Terror"

local SoundPlayer = {}

local function newPlayer(): AudioPlayer
	local player = Instance.new("AudioPlayer")
	local output = Instance.new("AudioDeviceOutput")
	local wire = Instance.new("Wire")
	wire.SourceInstance = player
	wire.TargetInstance = output
	output.Parent = player
	wire.Parent = player
	return player
end

local function baseOf(group: string, moment: string): { Id: string, Global: boolean }?
	local slots = (SoundConfig :: any)[group]
	return slots and slots[moment]
end

-- Returns (soundId, isGlobal) for a slot on `character` (or "" if empty). For Terror, `character` is the killer.
function SoundPlayer.SlotOf(character: Instance?, group: string, moment: string): (string, boolean)
	if group == EmoteConfig.Group then
		local emote = EmoteRoster.Find(character, moment)
		if not emote then
			return "", false
		end
		return Skins.Find(character, nil, "Emotes", moment, "SoundId") or emote.SoundId, emote.Global
	end
	local base = baseOf(group, moment)
	if not base then
		return "", false
	end
	local own = if group == TERROR
		then Skins.Find(character, nil, TERROR, moment)
		else Skins.Find(character, group, "Sounds", group, moment)
	if not own then
		return base.Id, base.Global
	end
	return own.Id, if own.Global == nil then base.Global else own.Global
end

function SoundPlayer.Play(soundId: string)
	if soundId == "" then
		return
	end
	local player = newPlayer()
	player.Ended:Once(function()
		player:Destroy()
	end)
	task.delay(SoundConfig.LoadTimeout, function()
		if not player.IsReady then -- clean up stalled loads since Ended won't fire
			player:Destroy()
		end
	end)
	player.Asset = soundId
	player.Parent = SoundService
	player:Play()
end

-- Plays a sound (looped if `isLooped`) and returns a stop function to destroy the AudioPlayer.
function SoundPlayer.Start(soundId: string, isLooped: boolean): () -> ()
	if soundId == "" then
		return function() end
	end
	local player = newPlayer()
	player.Looping = isLooped
	player.Asset = soundId
	player.Parent = SoundService
	player:Play()
	return function()
		player:Destroy()
	end
end

return SoundPlayer
