--!strict
-- Layout config for the debug HUD and test UI.

local HudConfig = {
	Position = UDim2.fromOffset(12, 60),
	Size = UDim2.fromOffset(620, 420),
	TextSize = 18,
	BarLength = 20, -- characters
	UpdateInterval = 0.1,
	Select = { -- character select panel (top-right)
		Position = UDim2.new(1, -12, 0, 100),
		ButtonSize = UDim2.fromOffset(270, 28),
	},
	Emotes = { -- emote menu (bottom-center)
		Position = UDim2.new(0.5, 0, 1, -12),
		ButtonSize = UDim2.fromOffset(200, 28),
	},
	Admin = {
		TogglePosition = UDim2.new(1, -12, 0, 60),
		ToggleSize = UDim2.fromOffset(120, 28),
		Position = UDim2.new(1, -294, 0, 60),
		Size = UDim2.fromOffset(460, 400),
		TextSize = 16,
		RowHeight = 28,
		Padding = 6,
	},
	Radar = { -- radar UI for characters that enable it; see RadarClient
		Position = UDim2.new(1, -152, 1, -152),
		Size = UDim2.fromOffset(140, 140),
		BlipSize = UDim2.fromOffset(10, 10),
		PingInterval = 1, -- seconds between radar pings (blips fade between pings)
	},
	KeyNames = { -- short display names for keys (unlisted keys use Enum.KeyCode.Name)
		LeftShift = "Shift",
		RightShift = "Shift",
		LeftControl = "Ctrl",
		RightControl = "Ctrl",
		CapsLock = "CapsLock",
		Space = "Space",
		MouseLeftButton = "LMB",
		MouseRightButton = "RMB",
	},
}

return HudConfig
