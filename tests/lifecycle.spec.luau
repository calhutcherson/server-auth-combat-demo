--!strict
local Harness = require("./harness")

local LIFECYCLE_PATH = "src/ReplicatedStorage/Core/Shared/Lifecycle.luau"

local function loadLifecycle()
	local spawnErrors: { any } = {}
	local taskStub = {
		spawn = function(fn: () -> ())
			local ok, err = pcall(fn)
			if not ok then
				table.insert(spawnErrors, err)
			end
		end,
	}
	local Lifecycle = Harness.loadModule(LIFECYCLE_PATH, { task = taskStub })
	return Lifecycle, spawnErrors
end

local cases, test = Harness.suite("Lifecycle")

test("defaults before Use keep round open and abilities allowed", function()
	local Lifecycle = loadLifecycle()
	Harness.eq(Lifecycle.IsOver(), false)
	Harness.eq(Lifecycle.AllowsAbilities(), true)
end)

test("Use delegates state queries, rejects duplicate registration, and hooks OnOver", function()
	local Lifecycle = loadLifecycle()
	local isOver = false
	local allowsAbilities = true
	local onOverCallback: (() -> ())? = nil
	local resetCount = 0

	Lifecycle.OnReset(function()
		resetCount += 1
	end)

	Lifecycle.Use({
		IsOver = function()
			return isOver
		end,
		AllowsAbilities = function()
			return allowsAbilities
		end,
		OnOver = function(callback: () -> ())
			onOverCallback = callback
			return { Disconnect = function() end }
		end,
	})

	Harness.eq(Lifecycle.IsOver(), false)
	Harness.eq(Lifecycle.AllowsAbilities(), true)

	isOver = true
	allowsAbilities = false
	Harness.eq(Lifecycle.IsOver(), true)
	Harness.eq(Lifecycle.AllowsAbilities(), false)

	Harness.fails(function()
		Lifecycle.Use({
			IsOver = function()
				return false
			end,
			AllowsAbilities = function()
				return true
			end,
			OnOver = function()
				return { Disconnect = function() end }
			end,
		})
	end, "Something else runs the game already")

	Harness.ok(onOverCallback ~= nil)
	if onOverCallback then
		onOverCallback()
	end
	Harness.eq(resetCount, 1)
end)

test("Reset invokes callbacks in LIFO order and isolates errors", function()
	local Lifecycle, spawnErrors = loadLifecycle()
	local order: { number } = {}

	Lifecycle.OnReset(function()
		table.insert(order, 1)
	end)
	Lifecycle.OnReset(function()
		table.insert(order, 2)
		error("reset failure")
	end)
	Lifecycle.OnReset(function()
		table.insert(order, 3)
	end)

	Lifecycle.Reset()
	Harness.eq(#order, 3)
	Harness.eq(order[1], 3)
	Harness.eq(order[2], 2)
	Harness.eq(order[3], 1)
	Harness.eq(#spawnErrors, 1)
	Harness.ok(string.find(tostring(spawnErrors[1]), "reset failure", 1, true) ~= nil)
end)

return cases
