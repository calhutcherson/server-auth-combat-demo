--!strict
-- Sound slots ("rbxassetid://..." IDs; blank slots play nothing).
-- Global sounds are audible to all players; non-global sounds play only for the affected player.
-- Each character kit registers its own group by character name.

local SoundConfig = {
	LoadTimeout = 10, -- seconds before timing out a sound load

	Movement = {
		-- Loops while the character remains in that movement state; see PresentationClient.
		Walk = { Id = "", Global = false },
		Sprint = { Id = "", Global = false },
		Crouch = { Id = "", Global = false },
		Downed = { Id = "", Global = false },
		Fall = { Id = "", Global = false },
		-- Moments
		Jump = { Id = "", Global = false },
		Land = { Id = "", Global = false },
		LandingRoll = { Id = "", Global = false },
	},
	Combat = {
		BasicAttack = { Id = "", Global = false },
		Damaged = { Id = "", Global = false },
		Downed = { Id = "", Global = false },
		Revived = { Id = "", Global = false },
		Stunned = { Id = "", Global = false },
	},
	Gimmicks = { -- triggered by MapGimmickService
		Spring = { Id = "", Global = false },
		Pickup = { Id = "", Global = false },
		BigPickup = { Id = "", Global = false },
		BoostGate = { Id = "", Global = false },
		DrownWarning = { Id = "", Global = false },
		Drowned = { Id = "", Global = false },
		ItemBoxBroken = { Id = "", Global = false },
		ExtraLife = { Id = "", Global = true },
		ShieldBroken = { Id = "", Global = false },
	},
	Terror = { -- each loops while that terror layer is active; see TerrorClient
		Layer1 = { Id = "", Global = false },
		Layer2 = { Id = "", Global = false },
		Layer3 = { Id = "", Global = false },
		Layer4 = { Id = "", Global = false }, -- Chase layer
	},
	LMS = { -- global fallback; Killer skins can override Sounds.LMS.Default, and RoundConfig.LMSPairings overrides both
		Default = { Id = "", Global = true },
	},
	HunterKit = {
		TollOfTheBells = { Id = "", Global = true },
		FoundYou = { Id = "", Global = true },
		FoundYouGrab = { Id = "", Global = true },
		FoundYouThrow = { Id = "", Global = true },
		FoundYouSlam = { Id = "", Global = true },
		BloomingVine = { Id = "", Global = true },
		CrushingSlam = { Id = "", Global = true },
		NoEscape = { Id = "", Global = true },
	},
	SupportKit = {
		SupportStrike = { Id = "", Global = true },
		SupportStrikeHit = { Id = "", Global = true },
		SupportStrikeMiss = { Id = "", Global = true },
		RejuvenareWindup = { Id = "", Global = true },
		RejuvenareCast = { Id = "", Global = true },
		RejuvenareHit = { Id = "", Global = true },
		RejuvenarePool = { Id = "", Global = true },
		OasisPlace = { Id = "", Global = true },
		OasisBroken = { Id = "", Global = true },
	},
}

return SoundConfig
