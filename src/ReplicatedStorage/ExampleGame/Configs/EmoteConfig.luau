--!strict
-- Per-character emote configs (Default applies everywhere; blank IDs skipped). Units: seconds, studs.

export type Emote = {
	AnimationId: string, -- custom upload required; Roblox's Animate script auto-stops built-in emotes
	SoundId: string, -- loops until the emote ends
	Global: boolean, -- if true, audible to all players rather than just the emoting player
	Movement: "WalkOnly" | "Stationary",
	CancelOnDamage: boolean,
}

local Emotes: { [string]: { [string]: Emote } } = {
	Default = { -- shared by all characters and available in the lobby
		Wave = {
			AnimationId = "",
			SoundId = "",
			Global = false,
			Movement = "WalkOnly",
			CancelOnDamage = true,
		},
		Sit = {
			AnimationId = "",
			SoundId = "",
			Global = false,
			Movement = "Stationary",
			CancelOnDamage = true,
		},
	},
}

return {
	Emotes = Emotes,
	Keys = { Enum.KeyCode.B, Enum.KeyCode.DPadLeft }, -- toggles the emote menu
	Group = "Emote", -- group name used when reporting emote events
	Attribute = "Emote", -- character attribute storing the active emote name
	RequestInterval = 0.25, -- minimum cooldown (seconds) between emote requests
	MaxStartSpeed = 4, -- studs/s; Stationary emotes cannot start above this speed
	CancelDistance = 3, -- cancels the emote if displaced this far externally
}
