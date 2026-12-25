--!strict
-- Shared kit building blocks, HUD attributes, tags, and constants. Ability rules are in
-- KitConfig; character-specific settings are in each character's config. Units: studs, seconds.
--
-- The HUD is character-agnostic; kits expose custom UI elements via attributes using the prefixes below.

local KitToolConfig = {
	MaxSweep = 20, -- per-frame displacement above this is treated as a teleport (skips sweep collision)

	-- Player attributes:
	CountPrefix = "Count_", -- prefix + name: count of placed kit objects
	ModePrefix = "Mode_", -- prefix + ability name: currently selected mode
	PromptPrefix = "Prompt_", -- prefix + InputConfig key: current prompt label for that key
	AbilitiesHidden = "AbilitiesHidden", -- reason the HUD hides abilities (set by local client)
	AbilitiesBlocked = "AbilitiesBlocked", -- true on the Player while stunned or carrying an ObjectiveItem
	-- Character attributes:
	StatusPrefix = "Status_", -- prefix + name: active state flag or numeric value
	EffectPrefix = "Effect_", -- prefix + effect name: end timestamp (0 if cleared only by stun); see TimedEffects
	RevealedTo = "RevealedTo", -- role that can see this character through walls
	CharacterAttributes = { -- read-only on clients; HUD displays active entries
		Invisible = "Invisible", -- see Cloak
		DangerSense = "DangerSense",
		InChase = "InChase", -- true on a Survivor while chased by a Killer
	},
	CalloutRemote = "Callout", -- RemoteEvent in ReplicatedStorage for [T] survivor callouts

	Minigame = { -- Player attributes during an active minigame; see InputMinigame
		Input = "MinigameInput", -- next key to press (server-authoritative)
		Keys = "MinigameKeys", -- comma-separated key names when multiple keys are shown
		Row = "MinigameRow", -- digit sequence indexing into Keys (e.g., "31" means 3rd key then 1st)
		Progress = "MinigameProgress", -- 0 to 1
		MissesLeft = "MinigameMissesLeft", -- remaining misses allowed if penalized
		EndsAt = "MinigameEndsAt",
	},
	Blindness = { -- character attributes; see BlindnessClient
		Until = "BlindUntil", -- full blind until this timestamp
		ClearsAt = "BlindClearsAt", -- fade-out end timestamp (vision fully restored)
		Color = Color3.new(0, 0, 0),
	},

	-- Layered chase music emitted by tagged sources. Layer 1 plays at the outer radius; Layer 4 (Chase) plays up close;
	-- see TerrorClient.
	Terror = {
		Layers = { 1, 0.75, 0.5, 0.25 }, -- Layer1, Layer2, Layer3, Layer4 (Chase)
		LayerAttribute = "TerrorLayer", -- Player attribute (set by local client)
		Tag = "TerrorSource",
		Radius = "TerrorRadius", -- attribute, in studs
	},
	ShownTransparency = "ShownTransparency", -- attribute on each hidden part of an invisible character
	ShownNameTag = "ShownNameTag",
	ShownEffect = "ShownEffect", -- attribute on each disabled effect of an invisible character
	Smoke = {
		Tag = "SmokeCloud",
		CoverTransparency = 0.1, -- screen overlay transparency while inside a smoke cloud
	},
	OwnTransparency = 0.5, -- local player transparency when invisible

	RadarRange = "RadarRange", -- Player attribute: radar detection range (studs) for nearby Killers; see RadarClient
}

return KitToolConfig
