--!strict
-- Binds InputConfig actions and forwards press/release events to the server.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local InputConfig = require(ReplicatedStorage:WaitForChild("Core"):WaitForChild("Configs"):WaitForChild("InputConfig"))
local MoveSim = require(ReplicatedStorage:WaitForChild("Core"):WaitForChild("Shared"):WaitForChild("MoveSim"))
local remotes = ReplicatedStorage:WaitForChild("Remotes")

for groupName, group in InputConfig :: any do
	local remote = remotes:WaitForChild(group.Remote) :: RemoteEvent
	local context = Instance.new("InputContext")
	context.Name = groupName
	for input, keyCodes in group.Inputs do
		if MoveSim.IsEnabled() and MoveSim.Reads(input) then
			continue
		end
		local action = Instance.new("InputAction")
		action.Name = input
		action.Type = Enum.InputActionType.Bool
		for _, keyCode in keyCodes do
			local binding = Instance.new("InputBinding")
			binding.Name = keyCode.Name
			binding.KeyCode = keyCode
			binding.Parent = action
		end
		action.StateChanged:Connect(function(pressed: boolean)
			remote:FireServer(input, pressed)
		end)
		action.Parent = context
	end
	context.Parent = ReplicatedStorage
end
