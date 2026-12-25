--!strict
-- Server-owned clamped numeric resource replicated to clients via Configuration attributes.
-- Parent meter.Instance under the character for public visibility or PlayerGui for owner-only visibility.
-- Destroying meter.Instance cleans up the meter (e.g. via session:TrackInstance(meter.Instance)).

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local MeterConfig = require(ReplicatedStorage.ExampleGame.Configs.MeterConfig)
local Attributes = MeterConfig.Attributes

export type Options = {
	Name: string,
	Parent: Instance,
	Min: number?, -- defaults to 0
	Max: number,
	Start: number?, -- defaults to Max
	Color: Color3?, -- HUD bar color
}
type Threshold = {
	value: number,
	callback: (meter: Meter, rising: boolean) -> (),
}
type Fields = {
	Instance: Configuration,
	Min: number,
	Max: number,
	Value: number, -- read-only; mutate via methods
	Start: number,
	_regen: number, -- per second
	_drain: number,
	_thresholds: { Threshold },
	_publishedAt: number, -- os.clock()
	_destroyed: boolean,
}

local Meter = {}
Meter.__index = Meter
export type Meter = typeof(setmetatable({} :: Fields, Meter))

local meters: { [Meter]: true } = {}

local function checkAmount(amount: number)
	assert(amount >= 0 and amount < math.huge, "Amounts must be zero or more") -- also rejects NaN
end

function Meter._publish(self: Meter)
	self._publishedAt = os.clock()
	self.Instance:SetAttribute(Attributes.Value, self.Value)
end

function Meter._change(self: Meter, value: number)
	local before = self.Value
	self.Value = math.clamp(value, self.Min, self.Max)
	if self.Value == before or self._destroyed then
		return
	end
	local after = self.Value
	for _, threshold in table.clone(self._thresholds) do
		local wasReached, isReached = before >= threshold.value, after >= threshold.value
		if wasReached ~= isReached then
			task.spawn(threshold.callback, self, isReached)
		end
	end
end

function Meter.Set(self: Meter, value: number)
	assert(math.abs(value) < math.huge, "Bad meter value")
	self:_change(value)
	self:_publish()
end

function Meter.Add(self: Meter, amount: number)
	checkAmount(amount)
	self:Set(self.Value + amount)
end

-- Drains up to `amount` down to Min and returns the actual amount drained.
function Meter.Drain(self: Meter, amount: number): number
	checkAmount(amount)
	local taken = math.min(amount, self.Value - self.Min)
	self:Set(self.Value - amount)
	return taken
end

-- Spends `amount` if available above Min; returns false without changing Value otherwise.
function Meter.Spend(self: Meter, amount: number): boolean
	checkAmount(amount)
	if self.Value - self.Min < amount then
		return false
	end
	self:Set(self.Value - amount)
	return true
end

-- Regen rate per second (0 disables); can run concurrently with drain.
function Meter.SetRegen(self: Meter, perSecond: number)
	checkAmount(perSecond)
	self._regen = perSecond
end

function Meter.SetDrain(self: Meter, perSecond: number)
	checkAmount(perSecond)
	self._drain = perSecond
end

-- Fires callback whenever Value crosses `value` (rising=true when reaching/exceeding).
function Meter.OnThreshold(self: Meter, value: number, callback: (meter: Meter, rising: boolean) -> ())
	table.insert(self._thresholds, { value = value, callback = callback })
end

function Meter.Destroy(self: Meter)
	if not self._destroyed then
		self._destroyed = true
		meters[self] = nil
		self.Instance:Destroy()
	end
end

-- Resets all meters descended from `container` back to their Start values.
function Meter.ResetIn(container: Instance)
	for meter in table.clone(meters) do
		if meter.Instance:IsDescendantOf(container) then
			meter:Set(meter.Start)
		end
	end
end

function Meter.new(options: Options): Meter
	local min = options.Min or 0
	assert(min < options.Max, "A meter's Min must be below its Max")
	local instance = Instance.new("Configuration")
	instance.Name = options.Name

	local fields: Fields = {
		Instance = instance,
		Min = min,
		Max = options.Max,
		Value = math.clamp(options.Start or options.Max, min, options.Max),
		Start = math.clamp(options.Start or options.Max, min, options.Max),
		_regen = 0,
		_drain = 0,
		_thresholds = {},
		_publishedAt = 0,
		_destroyed = false,
	}
	local self = setmetatable(fields, Meter)
	meters[self] = true
	instance:SetAttribute(Attributes.Min, min)
	instance:SetAttribute(Attributes.Max, options.Max)
	instance:SetAttribute(Attributes.Color, options.Color)
	self:_publish()
	instance:AddTag(MeterConfig.Tag)
	instance.Destroying:Connect(function()
		self:Destroy()
	end)
	instance.Parent = options.Parent
	return self
end

RunService.PostSimulation:Connect(function(deltaTime)
	for meter in table.clone(meters) do
		local rate = meter._regen - meter._drain
		if rate ~= 0 then
			meter:_change(meter.Value + rate * deltaTime)
		end
		local isStale = meter.Instance:GetAttribute(Attributes.Value) ~= meter.Value
		if isStale and not meter._destroyed and os.clock() - meter._publishedAt >= MeterConfig.PublishInterval then
			meter:_publish()
		end
	end
end)

return Meter
