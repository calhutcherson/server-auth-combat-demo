local fs = require("@lune/fs")
local luau = require("@lune/luau")

export type TestCase = {
	suite: string,
	name: string,
	fn: () -> (),
}

local Harness = {}

function Harness.loadModule(path: string, env: { [string]: any }?): any
	local source = fs.readFile(path)
	local options = {
		debugName = path,
		environment = env or {},
		injectGlobals = true,
	}
	return luau.load(source, options)()
end

function Harness.eq(actual: any, expected: any, label: string?)
	if actual ~= expected then
		local prefix = if label then label .. ": " else ""
		error(`{prefix}expected {tostring(expected)}, got {tostring(actual)}`, 2)
	end
end

function Harness.near(actual: number, expected: number, eps: number?, label: string?)
	local tolerance = eps or 1e-6
	if math.abs(actual - expected) > tolerance then
		local prefix = if label then label .. ": " else ""
		error(`{prefix}expected {expected} ± {tolerance}, got {actual}`, 2)
	end
end

function Harness.ok(value: any, label: string?)
	if not value then
		error(label or "expected truthy value", 2)
	end
end

function Harness.fails(fn: () -> (), expectedSubstring: string?)
	local success, err = pcall(fn)
	if success then
		error("expected function to error, but it succeeded", 2)
	end
	if expectedSubstring and not string.find(tostring(err), expectedSubstring, 1, true) then
		error(`expected error containing {string.format("%q", expectedSubstring)}, got {tostring(err)}`, 2)
	end
end

function Harness.suite(suiteName: string): ({ TestCase }, (string, () -> ()) -> ())
	local cases: { TestCase } = {}
	local function test(name: string, fn: () -> ())
		table.insert(cases, {
			suite = suiteName,
			name = name,
			fn = fn,
		})
	end
	return cases, test
end

return Harness
