--!strict
-- Request queue allowing AdminServer to trigger/control rounds without coupling directly to RoundServer.
-- A test round requires only 1 player and runs until its timer expires or it is stopped manually.

local Players = game:GetService("Players")

export type Request =
	"StartTest"
	| "End"
	| "LMS" -- trigger Last Man Standing
	| "Escape" -- skip to Escape Portal opening

local requests: { [Request]: boolean } = {}
local forcedRoles: { [Player]: string } = {}

local RoundControl = {}

function RoundControl.Request(request: Request)
	requests[request] = true
end

function RoundControl.IsRequested(request: Request): boolean
	return requests[request] == true
end

-- Returns true and clears the flag if `request` was queued since the last check.
function RoundControl.Take(request: Request): boolean
	local wasRequested = requests[request] == true
	requests[request] = nil
	return wasRequested
end

function RoundControl.ClearRequests()
	table.clear(requests)
end

-- Pins `player` to a specific role for future rounds (pass nil to restore random selection).
function RoundControl.ForceRole(player: Player, role: string?)
	forcedRoles[player] = role
end

function RoundControl.ForcedRole(player: Player): string?
	return forcedRoles[player]
end

-- Hook set by RoundServer, invoked when a player's role or character is manually changed mid-round.
RoundControl.Reassigned = nil :: ((player: Player, character: Model, role: string) -> ())?

Players.PlayerRemoving:Connect(function(player)
	forcedRoles[player] = nil
end)

return RoundControl
