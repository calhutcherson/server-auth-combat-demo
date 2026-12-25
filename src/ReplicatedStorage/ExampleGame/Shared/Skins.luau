--!strict
-- Resolves skin overrides defined in Configs/Skins (blank/missing entries fall back to character defaults).
-- The server tags players and characters with their active character and skin attributes.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

if not RunService:IsServer() and not game:IsLoaded() then
	game.Loaded:Wait() -- ensure all skin configs are replicated
end

local Configs = ReplicatedStorage.ExampleGame.Configs
local AnimationConfig = require(Configs.AnimationConfig)
local EffectConfig = require(Configs.EffectConfig)
local RoundConfig = require(Configs.RoundConfig)
local SoundConfig = require(Configs.SoundConfig)
local EmoteRoster = require(ReplicatedStorage.ExampleGame.Shared.EmoteRoster)

local CHARACTER, EQUIPPED = RoundConfig.Attributes.Character, RoundConfig.Attributes.EquippedSkin

export type Skin = {
	Animations: { [string]: { [string]: string } }?,
	Sounds: { [string]: { [string]: { Id: string, Global: boolean? } } }?,
	Effects: { [string]: { [string]: { Effect: string, FieldOfView: number? } } }?,
	Terror: { [string]: { Id: string, Global: boolean? } }?,
	Emotes: { [string]: { AnimationId: string?, SoundId: string? } }?,
	Colors: { [string]: Color3 }?,
}

local skins: { [string]: { [string]: Skin } } = {} -- by character and name
local skinsFolder = Configs:FindFirstChild("Skins")
if skinsFolder then
	for _, module in skinsFolder:GetChildren() do
		skins[module.Name] = (require :: any)(module)
	end
end

local Skins = {}

-- Checks whether `skin` exists for `character` (safe for untrusted client input).
function Skins.Exists(character: unknown, skin: unknown): boolean
	local all = if type(character) == "string" then skins[character] else nil
	return all ~= nil and type(skin) == "string" and all[skin] ~= nil
end

-- Returns sorted skin names for a character.
function Skins.NamesOf(character: string): { string }
	local names = {}
	for name in skins[character] or {} do
		table.insert(names, name)
	end
	table.sort(names)
	return names
end

-- Server-side: tags an instance with its owner character and skin name (or clears them with nil).
function Skins.Mark(instance: Instance, character: string?, skin: string?)
	instance:SetAttribute(CHARACTER, character)
	instance:SetAttribute(EQUIPPED, skin)
end

function Skins.CopyMark(from: Instance, to: Instance)
	to:SetAttribute(CHARACTER, from:GetAttribute(CHARACTER))
	to:SetAttribute(EQUIPPED, from:GetAttribute(EQUIPPED))
end

local function skinOf(wearer: Instance?): Skin?
	local all = wearer and skins[(wearer:GetAttribute(CHARACTER) or "") :: string]
	return all and all[((wearer :: Instance):GetAttribute(EQUIPPED) or "") :: string]
end

local function find(skin: Skin?, path: { string }): any
	local found: any = skin
	for _, key in path do
		found = if type(found) == "table" then found[key] else nil
	end
	local id = if type(found) == "table" then found.Id or found.Effect else found
	return if id ~= "" and id ~= nil then found else nil
end

-- Looks up a skin override at `path` (e.g. "Sounds", "Combat", "Damaged"), returning nil if blank.
-- If `kit` is given and `wearer` has no override, falls back to the active player using `kit` (e.g., Killer abilities hitting a Survivor).
function Skins.Find(wearer: Instance?, kit: string?, ...: string): any
	if not next(skins) then
		return nil
	end
	local path = { ... }
	local own = find(skinOf(wearer), path)
	if own or not kit or not skins[kit] or (wearer and wearer:GetAttribute(CHARACTER) == kit) then
		return own
	end
	local user: Player? = nil
	for _, player in Players:GetPlayers() do
		if player:GetAttribute(CHARACTER) == kit then
			if user then
				return nil -- ambiguous if multiple players share the same kit
			end
			user = player
		end
	end
	return find(skinOf(user), path)
end

-- Returns a skin color override at `path`, falling back to `default`.
function Skins.ColorOf(wearer: Instance, path: string, default: Color3): Color3
	return Skins.Find(wearer, nil, "Colors", path) or default
end

-- Clones `look` with its `Color` overridden by the skin's color at `{path}.Color`, if defined.
function Skins.LookOf<T>(wearer: Instance, path: string, look: T & { Color: Color3 }): T
	local color = Skins.Find(wearer, nil, "Colors", `{path}.Color`)
	if not color then
		return look
	end
	local copy = table.clone(look :: any)
	copy.Color = color
	return copy
end

-- Collects all skin animation IDs registered for a given group and moment.
function Skins.AnimationsIn(group: string, moment: string): { string }
	local ids = {}
	for _, all in skins do
		for _, skin in all do
			table.insert(ids, find(skin, { "Animations", group, moment })) -- no-op when nil
		end
	end
	return ids
end

-- Collects all skin emote animation IDs, keyed by emote name.
function Skins.EmoteAnimations(): { [string]: { string } }
	local ids = {}
	for _, all in skins do
		for _, skin in all do
			for name, emote in skin.Emotes or {} :: any do
				ids[name] = ids[name] or {}
				table.insert(ids[name], emote.AnimationId) -- no-op when nil
			end
		end
	end
	return ids
end

-- Server-side validation: warn about skin override keys that don't match any base slot or Color3.
if RunService:IsServer() then
	local function check(where: string, slots: any, base: any)
		for name, value in slots or {} do
			if base[name] == nil then
				warn(`[Skins] {where}.{name} is not a slot, so it is never used`)
			elseif type(value) == "table" and value.Id == nil and value.Effect == nil then
				check(`{where}.{name}`, value, base[name])
			end
		end
	end
	for character, all in skins do
		local module = Configs.Characters:FindFirstChild(character)
		if not module then
			warn(`[Skins] there is no character named "{character}"`)
			continue
		end
		for name, skin in all do
			local where = `{character}.{name}`
			check(`{where}.Animations`, skin.Animations, AnimationConfig)
			check(`{where}.Sounds`, skin.Sounds, SoundConfig)
			check(`{where}.Effects`, skin.Effects, EffectConfig)
			check(`{where}.Terror`, skin.Terror, SoundConfig.Terror)
			check(`{where}.Emotes`, skin.Emotes, EmoteRoster.Of(character))
			for path in skin.Colors or {} :: { [string]: Color3 } do
				local found: any = (require :: any)(module)
				for _, key in string.split(path, ".") do
					found = if type(found) == "table" then found[key] else nil
				end
				if typeof(found) ~= "Color3" then
					warn(`[Skins] {where}.Colors: {path} is not a color in the character's config`)
				end
			end
		end
	end
end

return Skins
