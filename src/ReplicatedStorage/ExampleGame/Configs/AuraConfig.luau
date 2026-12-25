--!strict
-- Highlight/aura settings for characters and objects revealed through walls.

local AuraConfig = {
	HighlightName = "Reveal",
	RetryInterval = 0.25, -- seconds between client retries when requesting a target not yet replicated
	Styles = {
		Default = {
			FillColor = Color3.fromRGB(255, 255, 255),
			FillTransparency = 0.6,
			OutlineColor = Color3.fromRGB(255, 255, 255),
			OutlineTransparency = 0,
		},
		Danger = {
			FillColor = Color3.fromRGB(200, 30, 30),
			FillTransparency = 0.6,
			OutlineColor = Color3.fromRGB(255, 60, 60),
			OutlineTransparency = 0,
		},
	},
}

return AuraConfig
