--!strict
-- Renders server-reported HitboxDebug volumes (sent to admins only):
--   Red: attack query volume.
--   Green: server HumanoidRootPart bounds; abilities must reach its center (pole base).
--   White: full body hurtbox; basic attacks must intersect any part of it.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local AdminConfig =
	require(ReplicatedStorage:WaitForChild("ExampleGame"):WaitForChild("Configs"):WaitForChild("AdminConfig"))
local player = Players.LocalPlayer

local RED = Color3.fromRGB(255, 40, 40)
local GREEN = Color3.fromRGB(60, 255, 90)
local WHITE = Color3.new(1, 1, 1)
local FADE_TIME = 0.25
local HIT_TRANSPARENCY = 0.6
local POLE_HEIGHT = 5 -- vertical marker above the root center so it remains visible inside the character

local hitboxes = ReplicatedStorage:WaitForChild("DebugHitboxes") :: RemoteEvent
local hurtboxes = ReplicatedStorage:WaitForChild("DebugHurtboxes") :: UnreliableRemoteEvent

local folder = Instance.new("Folder")
folder.Name = "HitboxDebug"
folder.Parent = workspace

local function adorn(class: string, color: Color3): any
	local adornment = Instance.new(class) :: any
	adornment.Color3 = color
	adornment.Adornee = workspace.Terrain -- Terrain sits at world origin, so adornment CFrames are in world space
	adornment.Parent = folder
	return adornment
end

-- Attacks ------------------------------------------------------------------------------------------

type Hit = { shape: any, shownAt: number }
-- Keyed by attacker and shape because sustained abilities query every frame.
local hits: { [string]: { [any]: Hit } } = { Box = {}, Sphere = {} }

hitboxes.OnClientEvent:Connect(function(attacker: Model?, shape: string, at: CFrame, size: Vector3)
	local key: any = attacker or shape -- attacker may be nil if streamed out
	local hit = hits[shape][key]
	if not hit then
		hit = {
			shape = adorn(if shape == "Box" then "BoxHandleAdornment" else "SphereHandleAdornment", RED),
			shownAt = 0,
		}
		hits[shape][key] = hit
	end
	if shape == "Box" then
		hit.shape.Size = size
	else
		hit.shape.Radius = size.X
	end
	hit.shape.CFrame = at
	hit.shownAt = os.clock()
end)

RunService.RenderStepped:Connect(function()
	for _, ofShape in hits do
		for key, hit in ofShape do
			local age = (os.clock() - hit.shownAt) / FADE_TIME
			if age >= 1 then
				hit.shape:Destroy()
				ofShape[key] = nil
			else
				hit.shape.Transparency = HIT_TRANSPARENCY + (1 - HIT_TRANSPARENCY) * age
			end
		end
	end
end)

-- Bodies -------------------------------------------------------------------------------------------

type Wire = { lines: any, size: Vector3 }
type Hurtbox = { root: Wire, body: Wire }
local shown: { Hurtbox } = {}

local function newWire(color: Color3): Wire
	return { lines = adorn("WireframeHandleAdornment", color), size = Vector3.zero }
end

local function drawWire(wire: Wire, at: CFrame, size: Vector3, pole: number?)
	wire.lines.CFrame = at
	if wire.size:FuzzyEq(size, 0.001) then
		return
	end
	wire.size = size
	wire.lines:Clear()
	if pole then
		wire.lines:AddLine(Vector3.zero, Vector3.yAxis * pole)
	end
	local half = size / 2
	for _, a in { -1, 1 } do
		for _, b in { -1, 1 } do
			wire.lines:AddLine(Vector3.new(-1, a, b) * half, Vector3.new(1, a, b) * half)
			wire.lines:AddLine(Vector3.new(a, -1, b) * half, Vector3.new(a, 1, b) * half)
			wire.lines:AddLine(Vector3.new(a, b, -1) * half, Vector3.new(a, b, 1) * half)
		end
	end
end

local function drawBodies(list: { { any } })
	for index, box in list do
		local hurtbox = shown[index]
		if not hurtbox then
			hurtbox = { root = newWire(GREEN), body = newWire(WHITE) }
			shown[index] = hurtbox
		end
		local at: CFrame = box[1]
		drawWire(hurtbox.root, at, box[2], POLE_HEIGHT)
		drawWire(hurtbox.body, at * CFrame.new(box[3]), box[4])
	end
	for index = #shown, #list + 1, -1 do
		shown[index].root.lines:Destroy()
		shown[index].body.lines:Destroy()
		shown[index] = nil
	end
end

local function isOn(): boolean
	return player:GetAttribute(AdminConfig.HitboxesAttribute) == true
end
hurtboxes.OnClientEvent:Connect(function(list: { { any } })
	drawBodies(if isOn() then list else {}) -- ignore packets that arrive after the toggle is turned off
end)
player:GetAttributeChangedSignal(AdminConfig.HitboxesAttribute):Connect(function()
	if not isOn() then
		drawBodies({})
	end
end)
