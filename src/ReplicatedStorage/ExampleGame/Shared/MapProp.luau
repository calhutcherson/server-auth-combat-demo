--!strict
-- Represents a tagged map gimmick (a BasePart or Model). Tags and override attributes belong on the Model,
-- and its PrimaryPart acts as the touch collider (auto-generated bounding box if missing; see MapState.TouchPart).

export type Prop = BasePart | Model

local MapProp = {}

function MapProp.Is(instance: Instance): boolean
	return instance:IsA("BasePart") or instance:IsA("Model")
end

-- Nil for a Model that has no PrimaryPart, or whose PrimaryPart is not streamed in.
function MapProp.TouchPart(prop: Instance): BasePart?
	if prop:IsA("BasePart") then
		return prop
	end
	return if prop:IsA("Model") then prop.PrimaryPart else nil
end

-- Returns `part` or its nearest ancestor Model carrying `tag` (used for floor/stand-on gimmicks).
function MapProp.FindTagged(part: Instance, tag: string): Prop?
	local at: Instance? = part
	while at and at ~= workspace do
		if at:HasTag(tag) and (at:IsA("BasePart") or at:IsA("Model")) then
			return at
		end
		at = at.Parent
	end
	return nil
end

return MapProp
