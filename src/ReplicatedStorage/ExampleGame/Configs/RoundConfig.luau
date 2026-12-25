--!strict
-- Round loop config. Units: seconds.

local RoundConfig = {
	MinSurvivors = 1, -- allows two Studio clients to start a round
	MaxSurvivors = 9,
	Killers = 1,

	RoundDuration = { -- keyed by Survivor count
		[1] = 120,
		[2] = 180,
		[3] = 240,
		[4] = 300,
		[5] = 360,
		[6] = 420,
		[7] = 480,
		[8] = 540,
		[9] = 600,
	},
	TestRoundDuration = 3600, -- duration for rounds started from the admin panel
	PortalOpensAt = 80, -- remaining round time when the Escape Portal opens
	TimeAddedPerKill = 30, -- default seconds added on Survivor elimination (overridden by Survivor.TimeAddedOnKill)
	LMSDuration = 75, -- default Last Man Standing timer (seconds)
	LMSPairings = {}, -- [KillerName][SurvivorName] custom LMS timer (number or { Duration, Sound })

	IntermissionDuration = 10,
	RoundEndDuration = 5,

	InitialPhase = "Waiting",
	EndWhenAllDowned = true, -- Killer wins immediately when all Survivors are Downed/eliminated

	LobbyCharacter = "DefaultSurvivor", -- character used before a round character is assigned
	DefaultCharacters = { -- fallback character names in Configs/Characters and Kits
		Survivor = "DefaultSurvivor",
		Killer = "DefaultExecutioner",
	},

	CharacterTimeout = 10, -- players whose character fails to load in time sit out the round
	SpawnHeight = 4, -- vertical spawn offset above a spawn pad
	SpawnRingRadius = 5, -- radius around SurvivorSpawn where Survivors spawn

	PortalClosedTransparency = 0.9,
	PortalOpenTransparency = 0.3,

	Tags = {
		ActiveMap = "ActiveMap", -- root model of the active map; optional FinaleId attribute
		SurvivorSpawn = "SurvivorSpawn", -- spawn pad parts in the map
		KillerSpawn = "KillerSpawn",
		EscapePortal = "EscapePortal",
	},

	Attributes = {
		-- On ReplicatedStorage; see Shared/RoundState
		Phase = "RoundPhase",
		PhaseEndsAt = "RoundPhaseEndsAt",
		Result = "RoundResult",
		PortalOpen = "PortalOpen",
		LMS = "LMS", -- Last Man Standing: one Survivor remaining (when round started with multiple)
		-- On each Player; see RoundServer
		Role = "RoundRole",
		Outcome = "RoundOutcome",
		Score = "Score",
		Selected = { -- keyed by role; see Shared/Roster
			Survivor = "SelectedSurvivor",
			Killer = "SelectedKiller",
		},
		SelectedSkin = "SelectedSkin_", -- prefix + character name: player's selected skin
		-- On each Player and their character; see CharacterModels
		Character = "CharacterName", -- active character name
		Class = "CharacterClass", -- Sentinel | Support | Survivalist (for survivor portrait ordering)
		EquippedSkin = "EquippedSkin", -- unset when using default skin
		-- On ReplicatedStorage
		ObjectivesCompleted = "ObjectivesCompleted",
		ObjectivesTotal = "ObjectivesTotal",
		-- On the map
		FinaleId = "FinaleId",
	},
	CalloutCooldown = 4,
	Desperation = {
		EnterLayer = 4, -- Terror layer index to start a chase (Layer 4 = 0.25 * TerrorRadius)
		ExitLayer = 1, -- Terror layer index to stay in chase (Layer 1 = 1.0 * TerrorRadius)
		DefaultTerrorRadius = 60, -- fallback if TerrorRadius attribute is unset
		GraceTime = 3, -- seconds out of exit range before chase resets (timer pauses during grace)
		ResetOnAbilityHit = true, -- reset Desperation when hitting a Survivor with an ability
		ResetOnBasicAttack = false, -- set true to also reset on basic M1 hits
		ResetOnStun = true, -- reset Desperation when the killer is stunned
		Tiers = {
			{ After = 15, SpeedScale = 1.04, StaminaDrainScale = 1.0 },
			{ After = 23, SpeedScale = 1.08, StaminaDrainScale = 0.85 },
			{ After = 30, SpeedScale = 1.12, StaminaDrainScale = 0.70 },
		},
	},
}

return RoundConfig
