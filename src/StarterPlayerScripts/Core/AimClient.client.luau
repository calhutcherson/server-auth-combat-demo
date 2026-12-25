--!strict
-- Sends the player's aim direction (camera through cursor, or screen center on gamepad/touch) to the server
-- via MoveSim's Aim input so server projectiles align with the step the player threw them; see KitTools.CursorPoint.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local MovementConfig =
	require(ReplicatedStorage:WaitForChild("Core"):WaitForChild("Configs"):WaitForChild("MovementConfig"))
local Predicted = MovementConfig.Predicted

if workspace.AuthorityMode ~= Enum.AuthorityMode.Server then
	return -- MoveSim and its inputs only run under Server authority
end

local player = Players.LocalPlayer
local context = player:WaitForChild(Predicted.InputContext)
local aim = context:WaitForChild(Predicted.AimInput) :: InputAction
local binding = aim:WaitForChild(Predicted.AimBinding) :: InputBinding
local sent = Vector3.zero

local function direction(): Vector3
	local camera = workspace.CurrentCamera
	if UserInputService.PreferredInput ~= Enum.PreferredInput.KeyboardAndMouse then
		return camera.CFrame.LookVector
	end
	local mouse = UserInputService:GetMouseLocation()
	return camera:ViewportPointToRay(mouse.X, mouse.Y).Direction.Unit
end

RunService.RenderStepped:Connect(function()
	local now = direction()
	if (now - sent).Magnitude > Predicted.AimTolerance then
		sent = now
		binding:Fire(now)
	end
end)
