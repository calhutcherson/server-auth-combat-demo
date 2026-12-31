--!strict
-- Rebinds Roblox's MouseLockSwitchAction from Shift (used for sprinting) to MovementConfig.ShiftLockKeys,
-- re-applying if reset by PlayerModule. MoveSim handles camera-aligned rotation on client and server.
-- Requires StarterPlayer.EnableMouseLockOption and the player's Shift Lock Switch setting to be enabled.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local MovementConfig =
	require(ReplicatedStorage:WaitForChild("Core"):WaitForChild("Configs"):WaitForChild("MovementConfig"))

local ACTION = "MouseLockSwitchAction"
local keys: { Enum.KeyCode } = MovementConfig.ShiftLockKeys
local player = Players.LocalPlayer

local function rebind(action: Instance)
	local bindings = {}
	for _, child in action:GetChildren() do
		if child:IsA("InputBinding") then
			table.insert(bindings, child)
		end
	end
	for index, binding in bindings do
		local key = keys[index]
		if key then
			if binding.KeyCode ~= key then
				binding.KeyCode = key
			end
		else
			binding:Destroy() -- remove extra default bindings
		end
	end
	for index = #bindings + 1, #keys do
		local binding = Instance.new("InputBinding")
		binding.KeyCode = keys[index]
		binding.Parent = action
	end
end

local watchedActions: { [Instance]: true } = {}
local watchedBindings: { [Instance]: true } = {}
local isRebinding = false

local function watchBinding(action: Instance, binding: InputBinding)
	if watchedBindings[binding] then
		return
	end
	watchedBindings[binding] = true
	binding.Destroying:Once(function()
		watchedBindings[binding] = nil
	end)
	binding:GetPropertyChangedSignal("KeyCode"):Connect(function()
		if not isRebinding then
			isRebinding = true
			rebind(action)
			isRebinding = false
		end
	end)
end

local function watch(action: Instance)
	if watchedActions[action] then
		return
	end
	watchedActions[action] = true
	action.Destroying:Once(function()
		watchedActions[action] = nil
	end)
	isRebinding = true
	rebind(action)
	isRebinding = false
	action.DescendantAdded:Connect(function(descendant)
		if descendant:IsA("InputBinding") then
			watchBinding(action, descendant)
		end
		if not isRebinding then
			isRebinding = true
			rebind(action)
			isRebinding = false
		end
	end)
	for _, child in action:GetChildren() do
		if child:IsA("InputBinding") then
			watchBinding(action, child)
		end
	end
end

-- PlayerModule runs from StarterPlayer while the Player.InputContexts copy is disabled; watch both.
local function watchAll(root: Instance)
	root.DescendantAdded:Connect(function(descendant)
		if descendant.Name == ACTION and descendant:IsA("InputAction") then
			watch(descendant)
		end
	end)
	for _, descendant in root:GetDescendants() do
		if descendant.Name == ACTION and descendant:IsA("InputAction") then
			watch(descendant)
		end
	end
end
watchAll(game:GetService("StarterPlayer"))
watchAll(player:WaitForChild("InputContexts"))
