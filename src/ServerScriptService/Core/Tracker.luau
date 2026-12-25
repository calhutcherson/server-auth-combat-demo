--!strict
-- Tracks instances, connections, and threads for bulk cleanup. Items added after Clean() are disposed of immediately
-- to prevent leaks, and finished connections/threads are pruned automatically so long-lived trackers don't grow.
-- Use Own() to tie a child tracker's lifetime to a parent tracker.

type Fields = {
	_instances: { [Instance]: RBXScriptConnection }, -- maps instance to its Destroying cleanup connection
	_connections: { [RBXScriptConnection]: true },
	_threads: { [thread]: true },
	_callbacks: { { run: () -> () } }, -- ordered list of cleanup callbacks
	_cleaned: boolean,
}

local Tracker = {}
Tracker.__index = Tracker
export type Tracker = typeof(setmetatable({} :: Fields, Tracker))

local function cancel(thread: thread)
	if coroutine.status(thread) == "suspended" then
		task.cancel(thread)
	elseif coroutine.status(thread) ~= "dead" then
		-- Current thread triggered cleanup; defer cancellation so it finishes this step and cancels at its next yield.
		task.defer(function()
			if coroutine.status(thread) == "suspended" then
				task.cancel(thread)
			end
		end)
	end
end

function Tracker.new(): Tracker
	local fields: Fields = {
		_instances = {},
		_connections = {},
		_threads = {},
		_callbacks = {},
		_cleaned = false,
	}
	return setmetatable(fields, Tracker)
end

function Tracker.TrackInstance<T>(self: Tracker, instance: T & Instance): T
	if self._cleaned then
		instance:Destroy()
	elseif not self._instances[instance] then
		self._instances[instance] = instance.Destroying:Once(function()
			self._instances[instance] = nil
		end)
	end
	return instance
end

function Tracker.TrackConnection(self: Tracker, connection: RBXScriptConnection): RBXScriptConnection
	if self._cleaned then
		connection:Disconnect()
	else
		for other in self._connections do -- prune finished ones
			if not other.Connected then
				self._connections[other] = nil
			end
		end
		self._connections[connection] = true
	end
	return connection
end

function Tracker.TrackTask(self: Tracker, thread: thread): thread
	if self._cleaned then
		cancel(thread)
	else
		for other in self._threads do -- prune finished ones
			if coroutine.status(other) == "dead" then
				self._threads[other] = nil
			end
		end
		self._threads[thread] = true
	end
	return thread
end

function Tracker.Delay(self: Tracker, seconds: number, callback: () -> ()): thread
	return self:TrackTask(task.delay(seconds, callback))
end

-- Registers a non-yielding cleanup callback for custom state. Returns an unregister function to cancel the callback if no longer needed.
function Tracker.OnClean(self: Tracker, callback: () -> ()): () -> ()
	if self._cleaned then
		callback()
		return function() end
	end
	local entry = { run = callback }
	table.insert(self._callbacks, entry)
	return function()
		local index = if self._cleaned then nil else table.find(self._callbacks, entry)
		if index then
			table.remove(self._callbacks, index)
		end
	end
end

-- Links `other` to be cleaned when this tracker cleans (unlinks automatically if `other` cleans first).
function Tracker.Own(self: Tracker, other: Tracker)
	local forget = self:OnClean(function()
		other:Clean()
	end)
	other:OnClean(forget)
end

-- Returns the number of active tracked instances, connections, and threads.
function Tracker.Count(self: Tracker): number
	local count = 0
	for _ in self._instances do
		count += 1
	end
	for connection in self._connections do
		if connection.Connected then
			count += 1
		end
	end
	for thread in self._threads do
		if coroutine.status(thread) ~= "dead" then
			count += 1
		end
	end
	return count
end

function Tracker.Clean(self: Tracker)
	if self._cleaned then
		return
	end
	self._cleaned = true
	for connection in self._connections do
		connection:Disconnect()
	end
	for _, callback in self._callbacks do
		task.spawn(callback.run) -- isolate errors so one failing callback doesn't skip the rest
	end
	for thread in self._threads do
		cancel(thread)
	end
	for instance, listener in self._instances do
		listener:Disconnect()
		instance:Destroy()
	end
	table.clear(self._connections)
	table.clear(self._threads)
	table.clear(self._callbacks)
	table.clear(self._instances)
end

return Tracker
