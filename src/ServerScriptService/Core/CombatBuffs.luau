--!strict
-- Tracks per-source combat multipliers on characters (non-stacking; only the best multiplier per key applies).
-- HitResolver reads these values, and active totals are replicated as character attributes (see CombatConfig.Multipliers).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Lifecycle = require(ReplicatedStorage.Core.Shared.Lifecycle)
local CombatConfig = require(ReplicatedStorage.Core.Configs.CombatConfig)

local Multipliers = CombatConfig.Multipliers :: { [string]: string }
local LowestCounts = CombatConfig.LowestCounts :: { [string]: boolean }
local MultiplierBounds = CombatConfig.MultiplierBounds :: { [string]: { Min: number?, Max: number? } }

type Sources = { [string]: { [string]: number } } -- [source][multiplierKey]
local buffs: { [Model]: Sources } = setmetatable({}, { __mode = "k" }) :: any

local CombatBuffs = {}

-- Returns 1 if no modifiers are active for `key`.
function CombatBuffs.Get(character: Model, key: string): number
	assert(Multipliers[key], `Unknown multiplier "{key}"`)
	local pick = if LowestCounts[key] then math.min else math.max
	local best: number? = nil
	for _, multipliers in buffs[character] or {} :: Sources do
		if multipliers[key] then
			best = if best then pick(best, multipliers[key]) else multipliers[key]
		end
	end
	return best or 1
end

local function publish(character: Model)
	for key, attribute in Multipliers do
		local multiplier = CombatBuffs.Get(character, key)
		character:SetAttribute(attribute, if multiplier ~= 1 then multiplier else nil)
	end
end

-- Applies multipliers under `source` until Remove() is called (overwrites existing entry for `source`).
function CombatBuffs.Set(character: Model, source: string, multipliers: { [string]: number })
	for key, multiplier in multipliers do
		assert(Multipliers[key], `Unknown multiplier "{key}"`)
		assert(multiplier >= 0 and multiplier < math.huge, `Bad multiplier from "{source}"`)
		local bounds = MultiplierBounds[key]
		if bounds then
			assert(
				bounds.Min == nil or multiplier >= bounds.Min,
				`Multiplier "{key}" from "{source}" must be >= {bounds.Min}`
			)
			assert(
				bounds.Max == nil or multiplier <= bounds.Max,
				`Multiplier "{key}" from "{source}" must be <= {bounds.Max}`
			)
		end
	end
	buffs[character] = buffs[character] or {}
	buffs[character][source] = table.clone(multipliers)
	publish(character)
end

function CombatBuffs.Remove(character: Model, source: string)
	if buffs[character] and buffs[character][source] then
		buffs[character][source] = nil
		publish(character)
	end
end

Lifecycle.OnReset(function()
	for character in table.clone(buffs) do
		buffs[character] = nil
		publish(character)
	end
end)

return CombatBuffs
