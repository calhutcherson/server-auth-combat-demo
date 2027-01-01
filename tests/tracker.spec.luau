--!strict
local Harness = require("./harness")

local TRACKER_PATH = "src/ServerScriptService/Core/Tracker.luau"

local function makeTaskStub()
	local canceled: { thread } = {}
	local deferred: { () -> () } = {}
	local delays: { { seconds: number, callback: () -> (), thread: thread } } = {}
	local spawnErrors: { any } = {}

	local taskStub = {
		cancel = function(thread: thread)
			table.insert(canceled, thread)
		end,
		defer = function(fn: () -> ())
			table.insert(deferred, fn)
		end,
		delay = function(seconds: number, callback: () -> ()): thread
			local thread = coroutine.create(function()
				coroutine.yield()
				callback()
			end)
			table.insert(delays, {
				seconds = seconds,
				callback = callback,
				thread = thread,
			})
			return thread
		end,
		spawn = function(fn: () -> ())
			local ok, err = pcall(fn)
			if not ok then
				table.insert(spawnErrors, err)
			end
		end,
	}

	return taskStub, canceled, deferred, delays, spawnErrors
end

local function makeConnection()
	local conn = {
		Connected = true,
		disconnectCount = 0,
	}
	function conn.Disconnect(self: any)
		self.Connected = false
		self.disconnectCount += 1
	end
	return conn
end

local function makeInstance()
	local listener: (() -> ())? = nil
	local listenerConn: any = nil
	local inst = {
		destroyCount = 0,
		onceCount = 0,
		Destroying = {},
	}
	function inst.Destroying:Once(fn: () -> ())
		inst.onceCount += 1
		listener = fn
		local conn = makeConnection()
		listenerConn = conn
		return conn
	end
	function inst:fireDestroying()
		local fn = listener
		listener = nil
		if fn then
			if listenerConn then
				listenerConn.Connected = false
			end
			fn()
		end
	end
	function inst.Destroy(self: any)
		self.destroyCount += 1
	end
	return inst, function()
		return listenerConn
	end
end

local function makeSuspendedThread(): thread
	return coroutine.create(function()
		coroutine.yield()
	end)
end

local function makeDeadThread(): thread
	local thread = coroutine.create(function() end)
	coroutine.resume(thread)
	return thread
end

local function loadTracker()
	local taskStub, canceled, deferred, delays, spawnErrors = makeTaskStub()
	local Tracker = Harness.loadModule(TRACKER_PATH, { task = taskStub })
	return Tracker, canceled, deferred, delays, spawnErrors
end

local cases, test = Harness.suite("Tracker")

test("TrackInstance destroys instance and disconnects Destroying on Clean", function()
	local Tracker = loadTracker()
	local tracker = Tracker.new()
	local inst, getListenerConn = makeInstance()

	local returned = tracker:TrackInstance(inst)
	Harness.eq(returned, inst)
	Harness.eq(tracker:Count(), 1)

	tracker:TrackInstance(inst)
	Harness.eq(inst.onceCount, 1, "duplicate TrackInstance should not bind Destroying twice")
	Harness.eq(tracker:Count(), 1)

	tracker:Clean()
	Harness.eq(getListenerConn().disconnectCount, 1)
	Harness.eq(inst.destroyCount, 1)
	Harness.eq(tracker:Count(), 0)
end)

test("TrackInstance removes entry on Destroying and disposes immediately after Clean", function()
	local Tracker = loadTracker()
	local tracker = Tracker.new()
	local inst = makeInstance()

	tracker:TrackInstance(inst)
	inst:fireDestroying()
	Harness.eq(tracker:Count(), 0)

	tracker:Clean()
	Harness.eq(inst.destroyCount, 0)

	local late = makeInstance()
	tracker:TrackInstance(late)
	Harness.eq(late.destroyCount, 1)
	Harness.eq(late.onceCount, 0)
end)

test("TrackConnection prunes disconnected connections and disconnects on Clean", function()
	local Tracker = loadTracker()
	local tracker = Tracker.new()
	local done = makeConnection()
	local live = makeConnection()

	tracker:TrackConnection(done)
	done:Disconnect()
	Harness.eq(tracker:Count(), 0)

	local returned = tracker:TrackConnection(live)
	Harness.eq(returned, live)
	Harness.eq(tracker:Count(), 1)

	tracker:Clean()
	Harness.eq(live.Connected, false)
	Harness.eq(live.disconnectCount, 1)
	Harness.eq(done.disconnectCount, 1, "pruned connection should not be disconnected again")
	Harness.eq(tracker:Count(), 0)

	local late = makeConnection()
	tracker:TrackConnection(late)
	Harness.eq(late.disconnectCount, 1)
end)

test("TrackTask cancels suspended threads, prunes dead threads, and handles Delay", function()
	local Tracker, canceled, _, delays = loadTracker()
	local tracker = Tracker.new()
	local dead = makeDeadThread()
	local live = makeSuspendedThread()

	tracker:TrackTask(dead)
	Harness.eq(tracker:Count(), 0)

	local returned = tracker:TrackTask(live)
	Harness.eq(returned, live)
	Harness.eq(tracker:Count(), 1)

	local delayedFnCalled = 0
	local delayedThread = tracker:Delay(2.5, function()
		delayedFnCalled += 1
	end)
	Harness.eq(#delays, 1)
	Harness.eq(delays[1].seconds, 2.5)
	Harness.eq(delayedThread, delays[1].thread)
	Harness.eq(tracker:Count(), 2)
	Harness.eq(delayedFnCalled, 0)

	tracker:Clean()
	Harness.eq(#canceled, 2)
	Harness.eq(tracker:Count(), 0)

	local late = makeSuspendedThread()
	tracker:TrackTask(late)
	Harness.eq(#canceled, 3)
	Harness.eq(canceled[3], late)
end)

test("TrackTask defers cancellation when Clean runs inside the tracked thread", function()
	local Tracker, canceled, deferred = loadTracker()
	local tracker = Tracker.new()

	local selfThread: thread? = nil
	local runner = coroutine.create(function()
		selfThread = coroutine.running()
		tracker:TrackTask(selfThread :: thread)
		tracker:Clean()
		Harness.eq(#canceled, 0, "running thread must not be canceled synchronously")
		coroutine.yield()
	end)

	local ok, err = coroutine.resume(runner)
	Harness.ok(ok, tostring(err))
	Harness.eq(#deferred, 1)

	for _, fn in deferred do
		fn()
	end
	Harness.eq(#canceled, 1)
	Harness.eq(canceled[1], selfThread)
end)

test("OnClean supports unregister, immediate execution after Clean, and error isolation", function()
	local Tracker, _, _, _, spawnErrors = loadTracker()
	local tracker = Tracker.new()
	local ran: { string } = {}

	local unregister = tracker:OnClean(function()
		table.insert(ran, "canceled")
	end)
	tracker:OnClean(function()
		error("boom")
	end)
	tracker:OnClean(function()
		table.insert(ran, "after-error")
	end)
	unregister()

	tracker:Clean()
	Harness.eq(#ran, 1)
	Harness.eq(ran[1], "after-error")
	Harness.eq(#spawnErrors, 1)
	Harness.ok(string.find(tostring(spawnErrors[1]), "boom", 1, true) ~= nil)

	unregister()

	local lateRan = false
	local lateUnreg = tracker:OnClean(function()
		lateRan = true
	end)
	Harness.ok(lateRan)
	lateUnreg()
end)

test("Own links parent and child lifetimes in both cleanup orders", function()
	local Tracker = loadTracker()

	local parent1, child1 = Tracker.new(), Tracker.new()
	local child1Cleaned = 0
	child1:OnClean(function()
		child1Cleaned += 1
	end)
	parent1:Own(child1)
	parent1:Clean()
	Harness.eq(child1Cleaned, 1)

	local parent2, child2 = Tracker.new(), Tracker.new()
	local child2Cleaned = 0
	child2:OnClean(function()
		child2Cleaned += 1
	end)
	parent2:Own(child2)
	child2:Clean()
	parent2:Clean()
	Harness.eq(child2Cleaned, 1)
end)

test("Clean is idempotent", function()
	local Tracker = loadTracker()
	local tracker = Tracker.new()
	local inst = makeInstance()
	local conn = makeConnection()
	local calls = 0

	tracker:TrackInstance(inst)
	tracker:TrackConnection(conn)
	tracker:OnClean(function()
		calls += 1
	end)

	tracker:Clean()
	tracker:Clean()
	Harness.eq(inst.destroyCount, 1)
	Harness.eq(conn.disconnectCount, 1)
	Harness.eq(calls, 1)
end)

return cases
