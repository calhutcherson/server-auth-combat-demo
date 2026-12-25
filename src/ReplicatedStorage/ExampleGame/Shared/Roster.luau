--!strict
-- Exposes available characters by role and manages player character/skin selections.
-- Characters are discovered dynamically from Configs/Characters.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Configs = ReplicatedStorage:WaitForChild("ExampleGame"):WaitForChild("Configs")
local Characters = Configs:WaitForChild("Characters")
local RoundConfig = require(Configs:WaitForChild("RoundConfig"))
local Skins = require(ReplicatedStorage:WaitForChild("ExampleGame"):WaitForChild("Shared"):WaitForChild("Skins"))

local Selected = RoundConfig.Attributes.Selected :: { [string]: string }
local SELECTED_SKIN = RoundConfig.Attributes.SelectedSkin
local Defaults = RoundConfig.DefaultCharacters :: { [string]: string }

local Roster = {}

Roster.Roles = { "Survivor", "Killer" }

-- Returns the character config table for `name` (validates untrusted client input; returns nil if invalid).
function Roster.ConfigOf(name: unknown): any
	local module = if type(name) == "string" then Characters:FindFirstChild(name) else nil
	return if module and module:IsA("ModuleScript") then (require :: any)(module) else nil
end

-- Returns sorted character names for a role.
function Roster.NamesOf(role: string): { string }
	local names, seen = {}, {}
	for _, module in Characters:GetChildren() do
		if seen[module.Name] then
			continue
		end
		local config = Roster.ConfigOf(module.Name)
		if config and config.Role == role then
			seen[module.Name] = true
			table.insert(names, module.Name)
		end
	end
	table.sort(names)
	return names
end

-- Returns the player's selected character for a role, falling back to the role default.
function Roster.SelectedBy(player: Player, role: string): string
	local name = player:GetAttribute(Selected[role])
	local config = Roster.ConfigOf(name)
	return if config and config.Role == role then name :: string else Defaults[role]
end

-- Returns the player's selected skin for a character, or nil if none.
function Roster.SkinFor(player: Player, name: string): string?
	local skin = player:GetAttribute(SELECTED_SKIN .. name)
	return if Skins.Exists(name, skin) then skin :: string else nil
end

-- Server-only: sets a player's skin for a character (nil clears selection); returns false if invalid.
function Roster.SelectSkin(player: Player, name: unknown, skin: unknown): boolean
	if not Roster.ConfigOf(name) or (skin ~= nil and not Skins.Exists(name, skin)) then
		return false
	end
	player:SetAttribute(SELECTED_SKIN .. name :: string, skin :: string?)
	return true
end

-- Server-only: sets a player's selected character for its role; returns false if invalid.
function Roster.Select(player: Player, name: unknown): boolean
	local config = Roster.ConfigOf(name)
	if not config or not Selected[config.Role] then
		return false
	end
	player:SetAttribute(Selected[config.Role], name :: string)
	return true
end

return Roster
