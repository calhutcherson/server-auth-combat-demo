--!strict
-- Environment modifier hook for MoveSim (ice, water, wind, springs, etc.).
-- Game code registers providers identically on client and server via MoveSim.AddSurroundings.
-- Providers run every simulation step (and during server rewind), so Read() must be pure, stateless, and deterministic.

export type Surroundings = { -- accumulated environment modifiers; multiple providers mutate this in order
	Traction: number, -- below 1 the character drifts
	SpeedScale: number,
	GravityScale: number,
	Push: Vector3, -- X and Z in studs/second, Y in studs/second^2; before the character's ForceZoneScale
	Spring: Instance?, -- active spring instance launching the character upward
	SpringSpeed: number, -- vertical launch speed in studs/second
}
export type Provider = {
	-- CharacterBody modifier names replaced by this provider (applied by server for NPCs, skipped for players to avoid doubling).
	read Sources: { string }?,
	read Start: (() -> ())?, -- optional one-time initialization before the first Read
	read Read: (found: Surroundings, character: Model, hitbox: CFrame, size: Vector3) -> (),
}

local providers: { Provider } = {}
local hasStarted = false

local Module = {}

Module.Sources = {} :: { [string]: true }

function Module.Add(provider: Provider)
	assert(not hasStarted, "Add surroundings before MoveSim starts")
	table.insert(providers, provider)
	for _, source in provider.Sources or {} do
		Module.Sources[source] = true
	end
end

function Module.Start()
	hasStarted = true
	for _, provider in providers do
		if provider.Start then
			provider.Start()
		end
	end
end

-- Reused output table (only valid until the next Read call).
local found: Surroundings = {
	Traction = 1,
	SpeedScale = 1,
	GravityScale = 1,
	Push = Vector3.zero,
	Spring = nil,
	SpringSpeed = 0,
}

function Module.Read(character: Model, hitbox: CFrame, size: Vector3, usesGimmicks: boolean): Surroundings
	found.Traction = 1
	found.SpeedScale = 1
	found.GravityScale = 1
	found.Push = Vector3.zero
	found.Spring = nil
	found.SpringSpeed = 0
	if usesGimmicks then
		for _, provider in providers do
			provider.Read(found, character, hitbox, size)
		end
	end
	return found
end

return Module
