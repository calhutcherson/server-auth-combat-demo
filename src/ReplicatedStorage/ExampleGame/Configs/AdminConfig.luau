--!strict
-- Admin/test panel config. Enabled for everyone in Studio; restricted to AdminUserIds in live servers.
-- AdminServer validates commands against AdminUserIds; AdminPanel only displays for authorized users.

local AdminConfig = {
	AdminUserIds = {} :: { number }, -- add Roblox UserIds for live-server admin access

	ToggleKey = Enum.KeyCode.P, -- toggles the admin panel
	IsAdminAttribute = "IsAdmin", -- Player attribute (server-set)
	HitboxesAttribute = "SeesHitboxes", -- Player attribute (server-set): true while hitbox debug visuals are enabled
	HitboxesAtFirst = true, -- default hitbox visibility for admins on join (toggleable in the panel)

	Dummy = {
		Size = Vector3.new(2, 5, 1), -- single part, roughly character-sized
		Colors = {
			Survivor = Color3.fromRGB(70, 130, 255),
			Killer = Color3.fromRGB(220, 50, 50),
		},
		SpawnDistance = 10, -- studs in front of the spawner
		Max = 20, -- max active dummies
		PatrolDistance = 30, -- patrol path length in studs, perpendicular to the spawner's view
		PatrolTurnRange = 2, -- distance threshold to count as reaching a patrol endpoint
		PatrolTimeout = 6, -- seconds before forcing a turnaround (e.g., if blocked)
		PatrolSprints = true,
		ResetTime = 3, -- seconds after elimination before resetting to full health
	},
}

return AdminConfig
