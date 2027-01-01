--!strict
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

function Harness.makeVector3Stub()
	local Vector3Stub = {}
	local mt = {}

	local function new(x: number, y: number, z: number)
		return setmetatable({ X = x, Y = y, Z = z }, mt)
	end

	function mt.__add(a: any, b: any)
		return new(a.X + b.X, a.Y + b.Y, a.Z + b.Z)
	end
	function mt.__sub(a: any, b: any)
		return new(a.X - b.X, a.Y - b.Y, a.Z - b.Z)
	end
	function mt.__mul(a: any, b: any)
		if type(a) == "number" then
			return new(a * b.X, a * b.Y, a * b.Z)
		end
		return new(a.X * b, a.Y * b, a.Z * b)
	end
	function mt.__div(a: any, b: number)
		return new(a.X / b, a.Y / b, a.Z / b)
	end
	function mt.__eq(a: any, b: any)
		return a.X == b.X and a.Y == b.Y and a.Z == b.Z
	end

	local methods = {}
	function methods.Dot(self: any, other: any): number
		return self.X * other.X + self.Y * other.Y + self.Z * other.Z
	end
	function methods.Cross(self: any, other: any)
		return new(
			self.Y * other.Z - self.Z * other.Y,
			self.Z * other.X - self.X * other.Z,
			self.X * other.Y - self.Y * other.X
		)
	end
	function methods.Angle(self: any, other: any): number
		local denom = self.Magnitude * other.Magnitude
		if denom == 0 then
			return 0
		end
		return math.acos(math.clamp(self:Dot(other) / denom, -1, 1))
	end

	function mt.__index(tbl: any, key: string): any
		if key == "Magnitude" then
			return math.sqrt(tbl.X * tbl.X + tbl.Y * tbl.Y + tbl.Z * tbl.Z)
		elseif key == "Unit" then
			local mag = tbl.Magnitude
			return new(tbl.X / mag, tbl.Y / mag, tbl.Z / mag)
		end
		return methods[key]
	end

	Vector3Stub.new = new
	Vector3Stub.zero = new(0, 0, 0)
	Vector3Stub.one = new(1, 1, 1)
	Vector3Stub.yAxis = new(0, 1, 0)
	return Vector3Stub
end

function Harness.makeNode(children: { [string]: any }?)
	local node = { _children = children or {} }
	function node:WaitForChild(name: string)
		return self._children[name]
	end
	return node
end

function Harness.makeSignal()
	local listeners: { { fn: (...any) -> (), connected: boolean } } = {}
	local signal = {}
	function signal:Connect(fn: (...any) -> ())
		local entry = { fn = fn, connected = true }
		table.insert(listeners, entry)
		return {
			Connected = true,
			Disconnect = function(conn: { Connected: boolean })
				conn.Connected = false
				entry.connected = false
			end,
		}
	end
	function signal:Once(fn: (...any) -> ())
		local conn: any
		conn = self:Connect(function(...: any)
			conn:Disconnect()
			fn(...)
		end)
		return conn
	end
	function signal:Fire(...: any)
		for _, entry in table.clone(listeners) do
			if entry.connected then
				entry.fn(...)
			end
		end
	end
	return signal
end

return Harness
