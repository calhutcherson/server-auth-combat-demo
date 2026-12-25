--!strict
-- Decouples Core round-reset hooks from the game's round state.
-- Register a Source once via Lifecycle.Use (done by RoundState); if unset, rounds never end and abilities stay unlocked.

export type Source = {
	IsOver: () -> boolean, -- true once round ends; blocks new actions, damage, healing, and stuns
	AllowsAbilities: () -> boolean,
	OnOver: (callback: () -> ()) -> RBXScriptConnection, -- fires when IsOver becomes true
}

local source: Source? = nil
local listeners: { () -> () } = {}

local Lifecycle = {}

-- Registers the active lifecycle Source once before play starts.
function Lifecycle.Use(new: Source)
	assert(not source, "Something else runs the game already")
	source = new
	new.OnOver(Lifecycle.Reset)
end

function Lifecycle.IsOver(): boolean
	return source ~= nil and source.IsOver()
end

function Lifecycle.AllowsAbilities(): boolean
	return source == nil or source.AllowsAbilities()
end

-- Registers a round-reset callback (runs LIFO so dependent systems clean up in reverse order).
function Lifecycle.OnReset(callback: () -> ())
	table.insert(listeners, callback)
end

-- Invokes all OnReset callbacks (called automatically on round end).
function Lifecycle.Reset()
	for index = #listeners, 1, -1 do
		task.spawn(listeners[index]) -- isolate each callback so errors don't block others
	end
end

return Lifecycle
