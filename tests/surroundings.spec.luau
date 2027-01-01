--!strict
local Harness = require("./harness")

local SURROUNDINGS_PATH = "src/ReplicatedStorage/Core/Shared/MoveSim/Surroundings.luau"

local function loadSurroundings()
	local zero = { X = 0, Y = 0, Z = 0 }
	local Surroundings = Harness.loadModule(SURROUNDINGS_PATH, {
		Vector3 = { zero = zero },
	})
	return Surroundings, zero
end

local cases, test = Harness.suite("MoveSim/Surroundings")

test("Read returns defaults with no providers", function()
	local Surroundings, zero = loadSurroundings()
	local found = Surroundings.Read({}, {}, {}, true)
	Harness.eq(found.Traction, 1)
	Harness.eq(found.SpeedScale, 1)
	Harness.eq(found.GravityScale, 1)
	Harness.eq(found.Push, zero)
	Harness.eq(found.Spring, nil)
	Harness.eq(found.SpringSpeed, 0)
end)

test("Add registers Sources, Start runs hooks in order, and Add fails after Start", function()
	local Surroundings = loadSurroundings()
	local started: { string } = {}

	Surroundings.Add({
		Sources = { "Ice", "Wind" },
		Start = function()
			table.insert(started, "first")
		end,
		Read = function() end,
	})
	Surroundings.Add({
		Sources = { "Spring" },
		Start = function()
			table.insert(started, "second")
		end,
		Read = function() end,
	})

	Harness.eq(Surroundings.Sources.Ice, true)
	Harness.eq(Surroundings.Sources.Wind, true)
	Harness.eq(Surroundings.Sources.Spring, true)

	Surroundings.Start()
	Harness.eq(#started, 2)
	Harness.eq(started[1], "first")
	Harness.eq(started[2], "second")

	Harness.fails(function()
		Surroundings.Add({ Read = function() end })
	end, "Add surroundings before MoveSim starts")
end)

test("Read runs providers in order, resets reused output, and honors usesGimmicks", function()
	local Surroundings, zero = loadSurroundings()
	local order: { string } = {}
	local spring = { name = "Pad" }

	Surroundings.Add({
		Read = function(found: any)
			table.insert(order, "a")
			found.SpeedScale = 0.5
			found.Spring = spring
			found.SpringSpeed = 40
		end,
	})
	Surroundings.Add({
		Read = function(found: any)
			table.insert(order, "b")
			found.Traction = 0.25
			found.GravityScale = 0.8
			found.Push = { X = 1, Y = 2, Z = 3 }
		end,
	})

	local active = Surroundings.Read({}, {}, {}, true)
	Harness.eq(#order, 2)
	Harness.eq(order[1], "a")
	Harness.eq(order[2], "b")
	Harness.eq(active.SpeedScale, 0.5)
	Harness.eq(active.Traction, 0.25)
	Harness.eq(active.GravityScale, 0.8)
	Harness.eq(active.Push.X, 1)
	Harness.eq(active.Spring, spring)
	Harness.eq(active.SpringSpeed, 40)

	local skipped = Surroundings.Read({}, {}, {}, false)
	Harness.eq(#order, 2, "providers should not run when usesGimmicks is false")
	Harness.eq(skipped.Traction, 1)
	Harness.eq(skipped.SpeedScale, 1)
	Harness.eq(skipped.GravityScale, 1)
	Harness.eq(skipped.Push, zero)
	Harness.eq(skipped.Spring, nil)
	Harness.eq(skipped.SpringSpeed, 0)
end)

return cases
