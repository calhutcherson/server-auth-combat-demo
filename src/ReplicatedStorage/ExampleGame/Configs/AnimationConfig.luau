--!strict
-- Animation IDs by kit/slot (blank skipped). Use unique IDs per slot; avoid Roblox default Animate IDs in loops.

local AnimationConfig = {
	Movement = { -- overrides Roblox default animations (blank slots keep defaults)
		Idle = "",
		Walk = "", -- Walk, Sprint, Crouch, and Downed scale playback speed relative to the character's base speed
		Sprint = "",
		Crouch = "",
		CrouchIdle = "", -- idle crouch; falls back to paused Crouch if blank
		Downed = "", -- crawling
		DownedIdle = "", -- idle downed; falls back to paused Downed if blank
		Jump = "", -- plays while ascending (including Spring launches)
		Fall = "",
		LandingRoll = "",
	},
	MovementOf = { -- per-character Movement overrides keyed by character name (blank/omitted slots fall back to Movement)
		HunterKit = {
			Idle = "",
			Walk = "",
			Sprint = "",
		},
		SupportKit = {},
	},
	Combat = {
		BasicAttack = "",
		BasicAttackWindup = "", -- while the key is held
		Damaged = "",
		Downed = "",
		Revived = "",
		Stunned = "",
	},
	HunterKit = {
		BasicAttack = "",
		FoundYou = "",
		FoundYouGrab = "",
		FoundYouThrow = "",
		FoundYouSlam = "",
		BloomingVine = "",
		CrushingSlam = "",
		NoEscape = "",
	},
	SupportKit = {
		SupportStrike = "",
		SupportStrikeHit = "",
		SupportStrikeMiss = "",
		RejuvenareWindup = "",
		RejuvenareCast = "",
		RejuvenareHit = "",
		RejuvenarePool = "",
		OasisPlace = "",
		OasisBroken = "",
	},
}

return AnimationConfig
