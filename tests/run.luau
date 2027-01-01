--!strict
local process = require("@lune/process")

local suites = {
	require("./tracker.spec"),
	require("./lifecycle.spec"),
	require("./state.spec"),
	require("./surroundings.spec"),
	require("./rewind.spec"),
	require("./math.spec"),
	require("./combat_buffs.spec"),
	require("./health.spec"),
	require("./hit_resolver.spec"),
	require("./kit_sessions.spec"),
}

local passed = 0
local failed = 0

for _, cases in suites do
	for _, case in cases do
		local ok, err = pcall(case.fn)
		if ok then
			passed += 1
			print(`PASS  {case.suite} :: {case.name}`)
		else
			failed += 1
			print(`FAIL  {case.suite} :: {case.name}\n      {tostring(err)}`)
		end
	end
end

print(`\n{passed} passed, {failed} failed`)
if failed > 0 then
	process.exit(1)
end
