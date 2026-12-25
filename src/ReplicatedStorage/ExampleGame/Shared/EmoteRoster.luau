--!strict
-- Resolves available emotes per character (character-specific entries merged over Default from EmoteConfig).

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Configs = ReplicatedStorage:WaitForChild("ExampleGame"):WaitForChild("Configs")
local EmoteConfig = require(Configs:WaitForChild("EmoteConfig"))
local RoundConfig = require(Configs:WaitForChild("RoundConfig"))

local DEFAULT = "Default"
local CHARACTER = RoundConfig.Attributes.Character

export type Emotes = { [string]: EmoteConfig.Emote }

local emotesOf: { [string]: Emotes } = {} -- by character
for character, own in EmoteConfig.Emotes do
	local all = table.clone(EmoteConfig.Emotes[DEFAULT])
	for name, emote in own do
		all[name] = emote
	end
	emotesOf[character] = all
	if RunService:IsServer() and character ~= DEFAULT and not Configs.Characters:FindFirstChild(character) then
		warn(`[EmoteRoster] there is no character named "{character}"`)
	end
end

local EmoteRoster = {}

-- Returns the emotes table for a character name (falls back to Default if nil or unknown).
function EmoteRoster.Of(character: string?): Emotes
	return emotesOf[character or DEFAULT] or emotesOf[DEFAULT]
end

-- Looks up an emote by name on a character model (accepts untrusted client input; returns nil if invalid).
function EmoteRoster.Find(model: Instance?, name: unknown): EmoteConfig.Emote?
	if not model or type(name) ~= "string" then
		return nil
	end
	return EmoteRoster.Of(model:GetAttribute(CHARACTER) :: string?)[name]
end

-- Returns sorted emote names available to a character model.
function EmoteRoster.NamesFor(model: Instance): { string }
	local names = {}
	for name in EmoteRoster.Of(model:GetAttribute(CHARACTER) :: string?) do
		table.insert(names, name)
	end
	table.sort(names)
	return names
end

return EmoteRoster
