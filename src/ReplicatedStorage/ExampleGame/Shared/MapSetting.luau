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
function MapSetting.Read<T>(prop: Instance, defaults: T, name: keyof<T>): (any, any)
	local defaultValue = (defaults :: { [string]: any })[name :: string]
	local value = prop:GetAttribute(name :: string)
	if value == nil then
		return defaultValue, nil
	elseif not isUsable(value, defaultValue) then
		return defaultValue, value
	end
	return value, nil
end

return MapSetting
