--!strict
-- Reads a gimmick setting attribute from a map prop, falling back to `default` if missing or invalid.

local MapSetting = {}

local function isUsable(value: any, default: any): boolean
	if typeof(value) ~= typeof(default) then
		return false
	elseif type(value) == "number" then
		return value >= 0 and value < math.huge -- false for NaN too
	elseif typeof(value) == "Vector3" then
		return value.Magnitude < math.huge
	end
	return true
end

-- Returns (resolvedValue, invalidRawValueOrNil).
function MapSetting.Read(prop: Instance, defaults: { [string]: any }, name: string): (any, any)
	local value = prop:GetAttribute(name)
	if value == nil then
		return defaults[name], nil
	elseif not isUsable(value, defaults[name]) then
		return defaults[name], value
	end
	return value, nil
end

return MapSetting
