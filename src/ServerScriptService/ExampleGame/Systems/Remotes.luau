--!strict
-- Creates and exposes all framework RemoteEvents under ReplicatedStorage.Remotes.
-- Server scripts should require this module instead of indexing ReplicatedStorage directly so events exist immediately.
--
-- To add one, add a line to the list below.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local FOLDER = "Remotes"

local folder = ReplicatedStorage:FindFirstChild(FOLDER) or Instance.new("Folder")
folder.Name = FOLDER

local function event(name: string): RemoteEvent
	local existing = folder:FindFirstChild(name)
	if existing then
		assert(existing:IsA("RemoteEvent"), `{existing:GetFullName()} has to be a RemoteEvent`)
		return existing
	end
	local new = Instance.new("RemoteEvent")
	new.Name = name
	new.Parent = folder
	return new
end

local Remotes = {
	-- From clients
	AbilityInput = event("AbilityInput"),
	AdminCommand = event("AdminCommand"), -- bidirectional
	BuildermanRedesign = event("BuildermanRedesign"), -- bidirectional
	CharacterSelect = event("CharacterSelect"),
	CombatInput = event("CombatInput"),
	DaniCureCheck = event("DaniCureCheck"), -- bidirectional
	DaniVileDraw = event("DaniVileDraw"), -- bidirectional
	Dyna06Godspeed = event("Dyna06Godspeed"),
	EmoteRequest = event("EmoteRequest"),
	ManusSwap = event("ManusSwap"),
	MinigameInput = event("MinigameInput"),
	MovementInput = event("MovementInput"),
	SCP106Teleport = event("SCP106Teleport"),
	SkinSelect = event("SkinSelect"),
	-- To clients
	AuraReveal = event("AuraReveal"),
	CombatEvent = event("CombatEvent"),
	GimmickEvent = event("GimmickEvent"),
	KitEvent = event("KitEvent"),
	MovementEvent = event("MovementEvent"),
}
folder.Parent = ReplicatedStorage

return Remotes
