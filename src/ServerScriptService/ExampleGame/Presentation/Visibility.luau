--!strict
-- Temporarily hides a BasePart or Model (including decals, textures, lights, particles, beams, trails, and world GUIs)
-- while preserving original values. Ref-counted so nested hides only restore visibility once all hides are released.

type Saved = { value: any, count: number }

local saved: { [Instance]: { [string]: Saved } } = setmetatable({}, { __mode = "k" }) :: any
local SWITCHED = { "Light", "ParticleEmitter", "Beam", "Trail", "SurfaceGui", "BillboardGui" } -- toggled via Enabled property

local Visibility = {}

local function change(instance: Instance, property: string, value: any)
	local ofInstance = saved[instance] or {}
	saved[instance] = ofInstance
	local entry = ofInstance[property]
	if entry then
		entry.count += 1
	else
		ofInstance[property] = { value = (instance :: any)[property], count = 1 }
		(instance :: any)[property] = value
	end
end

local function undo(instance: Instance, property: string)
	local ofInstance = saved[instance]
	local entry = ofInstance and ofInstance[property]
	if not entry then
		return
	end
	entry.count -= 1
	if entry.count == 0 then
		ofInstance[property] = nil
		(instance :: any)[property] = entry.value
	end
end

-- Hides `root` and returns a restore callback. If `noCollision` is true, also disables CanCollide.
function Visibility.Hide(root: Instance, noCollision: boolean?): () -> ()
	local changed: { { instance: Instance, property: string } } = {}
	local function set(instance: Instance, property: string, value: any)
		change(instance, property, value)
		table.insert(changed, { instance = instance, property = property })
	end
	local all = root:GetDescendants()
	table.insert(all, root)
	for _, instance in all do
		if instance:IsA("BasePart") then
			set(instance, "Transparency", 1)
			if noCollision then
				set(instance, "CanCollide", false)
			end
		elseif instance:IsA("Decal") then -- covers Texture subclasses too
			set(instance, "Transparency", 1)
		else
			for _, class in SWITCHED do
				if instance:IsA(class) then
					set(instance, "Enabled", false)
					break
				end
			end
		end
	end
	return function()
		local list = changed
		changed = {}
		for _, entry in list do
			undo(entry.instance, entry.property)
		end
	end
end

return Visibility
