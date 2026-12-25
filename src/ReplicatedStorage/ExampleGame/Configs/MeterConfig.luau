--!strict
-- Shared by all Meters. Capacities and rates are defined per character.

local MeterConfig = {
	Tag = "Meter", -- tag on each meter's replicated instance
	PublishInterval = 0.1, -- seconds between updates while a meter drains or regenerates
	Attributes = {
		Value = "Value",
		Min = "Min",
		Max = "Max",
		Color = "Color", -- HUD bar color; defaults to white if unset
	},
}

return MeterConfig
