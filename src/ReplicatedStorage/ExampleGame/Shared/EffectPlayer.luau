--!strict
-- Local-only VFX player using Attachment templates in ReplicatedStorage.Effects (no simulation side effects).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Configs = ReplicatedStorage:WaitForChild("ExampleGame"):WaitForChild("Configs")
local EffectConfig = require(Configs:WaitForChild("EffectConfig"))
local KitToolConfig = require(Configs:WaitForChild("KitToolConfig"))
local Config =
	require(ReplicatedStorage:WaitForChild("Core"):WaitForChild("Configs"):WaitForChild("PresentationConfig")).Effects
local Skins = require(ReplicatedStorage:WaitForChild("ExampleGame"):WaitForChild("Shared"):WaitForChild("Skins"))

local FOLDER = "Effects"
local INVISIBLE = KitToolConfig.CharacterAttributes.Invisible

type MomentListener = (character: Model?, group: string, moment: string, at: Instance?) -> ()
type StateListener = (character: Model, group: string, moment: string, isOn: boolean) -> ()

local momentListeners: { MomentListener } = {}
local stateListeners: { StateListener } = {}
local warned: { [string]: true } = {}
local widening, held = 0, 0 -- current and target FOV offset (degrees) added to the base camera FOV
local ownFieldOfView = 70 -- base FOV before widening

local EffectPlayer = {}

-- Subscribes to one-shot effect moments (`at` is the gimmick instance, if triggered by one).
function EffectPlayer.OnMoment(listener: MomentListener)
	table.insert(momentListeners, listener)
end

function EffectPlayer.OnState(listener: StateListener)
	table.insert(stateListeners, listener)
end

-- Returns the effect template name (or "" if empty) and camera FOV offset for a slot.
function EffectPlayer.SlotOf(character: Instance?, group: string, moment: string): (string, number)
	local slots = EffectConfig[group]
	local base = slots and slots[moment]
	if not base then
		return "", 0
	end
	local own = Skins.Find(character, group, "Effects", group, moment)
	if not own then
		return base.Effect, base.FieldOfView
	end
	return own.Effect, own.FieldOfView or base.FieldOfView
end

local function templateOf(name: string): Attachment?
	local folder = ReplicatedStorage:FindFirstChild(FOLDER)
	local template = if folder and name ~= "" then folder:FindFirstChild(name) else nil
	if template and template:IsA("Attachment") then
		return template
	elseif name ~= "" and not warned[name] then
		warned[name] = true
		warn(`[EffectPlayer] there is no Attachment named "{name}" in ReplicatedStorage.{FOLDER}`)
	end
	return nil
end

-- Clones the effect Attachment onto the target part or gimmick, or returns nil if missing or hidden.
local function place(name: string, character: Model?, at: Instance?): Attachment?
	local template = templateOf(name)
	if not template then
		return nil
	end
	local part: Instance? = at
	if at and at:IsA("Model") then
		part = at.PrimaryPart or at:FindFirstChildWhichIsA("BasePart", true)
	elseif not at and character then
		if character ~= Players.LocalPlayer.Character and character:GetAttribute(INVISIBLE) then
			return nil -- don't reveal invisible characters to other players
		end
		local named = template:GetAttribute("Part")
		part = (if type(named) == "string" then character:FindFirstChild(named) else nil)
			or character:FindFirstChild("HumanoidRootPart")
	end
	if not part or not part:IsA("BasePart") then
		return nil
	end
	local effect = template:Clone()
	effect.Parent = part
	return effect
end

local function longestOf(effect: Attachment): number
	local longest = 0
	for _, item in effect:GetDescendants() do
		if item:IsA("ParticleEmitter") then
			longest = math.max(longest, item.Lifetime.Max)
		end
	end
	return longest + Config.ExtraTime
end

local function isOwn(character: Instance?): boolean
	return character ~= nil and character == Players.LocalPlayer.Character
end

-- Plays a one-shot effect.
function EffectPlayer.Play(character: Model?, group: string, moment: string, at: Instance?)
	local name, fieldOfView = EffectPlayer.SlotOf(character, group, moment)
	if fieldOfView ~= 0 and isOwn(character) then
		widening += fieldOfView
	end
	local effect = place(name, character, at)
	if effect then
		for _, item in effect:GetDescendants() do
			if item:IsA("ParticleEmitter") then
				item.Enabled = false
				item:Emit((item:GetAttribute("EmitCount") or 1) :: number)
			end
		end
		task.delay((effect:GetAttribute("Duration") or longestOf(effect)) :: number, effect.Destroy, effect)
	end
	for _, listener in momentListeners do
		task.spawn(listener, character, group, moment, at)
	end
end

-- Starts a continuous effect and returns a cleanup function to stop and fade it out.
function EffectPlayer.Start(character: Model, group: string, moment: string): () -> ()
	local name, fieldOfView = EffectPlayer.SlotOf(character, group, moment)
	local widens = if isOwn(character) then fieldOfView else 0
	held += widens
	local effect = place(name, character)
	for _, listener in stateListeners do
		task.spawn(listener, character, group, moment, true)
	end
	return function()
		held -= widens
		if effect then
			for _, item in effect:GetDescendants() do
				if item:IsA("ParticleEmitter") or item:IsA("Light") or item:IsA("Beam") or item:IsA("Trail") then
					item.Enabled = false
				end
			end
			task.delay(longestOf(effect), effect.Destroy, effect)
		end
		for _, listener in stateListeners do
			task.spawn(listener, character, group, moment, false)
		end
	end
end

local isWidened = false
RunService.PreRender:Connect(function(deltaTime)
	local camera = workspace.CurrentCamera
	if widening == 0 and held == 0 and not isWidened then
		return -- leave the camera untouched while no FOV widening is active
	elseif not isWidened then
		isWidened = true
		ownFieldOfView = camera.FieldOfView
	end
	widening = held + (widening - held) * math.exp(-Config.CameraEasing * deltaTime)
	if held == 0 and math.abs(widening) < 0.05 then
		widening, isWidened = 0, false
	end
	camera.FieldOfView = ownFieldOfView + widening
end)

return EffectPlayer
