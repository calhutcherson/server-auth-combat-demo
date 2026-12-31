--!strict
-- Admin/test command UI. Client only sends requests; AdminServer validates and executes everything.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

if not game:IsLoaded() then
	game.Loaded:Wait() -- wait for character configs to load
end

local AdminConfig = require(ReplicatedStorage.ExampleGame.Configs.AdminConfig)
local HudConfig = require(ReplicatedStorage.ExampleGame.Configs.HudConfig)
local SurvivorConfig = require(ReplicatedStorage.ExampleGame.Configs.SurvivorConfig)
local Roster = require(ReplicatedStorage.ExampleGame.Shared.Roster)
local Skins = require(ReplicatedStorage.ExampleGame.Shared.Skins)

local Layout = HudConfig.Admin
local remote = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("AdminCommand") :: RemoteEvent
local player = Players.LocalPlayer
local target = player -- selected target for admin actions

-- Client-side convenience gate; AdminServer enforces permissions authoritatively.
if not RunService:IsStudio() and not table.find(AdminConfig.AdminUserIds, player.UserId) then
	return
end
while not player:GetAttribute(AdminConfig.IsAdminAttribute) do
	player:GetAttributeChangedSignal(AdminConfig.IsAdminAttribute):Wait()
end

-- Building blocks ----------------------------------------------------------------------------------

local screenGui = Instance.new("ScreenGui")
screenGui.Name = "AdminPanel"
screenGui.ResetOnSpawn = false
screenGui.DisplayOrder = 1

local function toggleButton(): TextButton
	local button = Instance.new("TextButton")
	button.Name = "Toggle"
	button.Text = `Admin [{AdminConfig.ToggleKey.Name}]`
	button.AnchorPoint = Vector2.new(1, 0)
	button.Position = Layout.TogglePosition
	button.Size = Layout.ToggleSize
	button.TextSize = Layout.TextSize
	button.Parent = screenGui
	return button
end

local panel = Instance.new("ScrollingFrame")
panel.Name = "Panel"
panel.AnchorPoint = Vector2.new(1, 0)
panel.Position = Layout.Position
panel.Size = Layout.Size
panel.CanvasSize = UDim2.new()
panel.AutomaticCanvasSize = Enum.AutomaticSize.Y
panel.Visible = false
panel.Parent = screenGui
local rows = Instance.new("UIListLayout")
rows.SortOrder = Enum.SortOrder.LayoutOrder
rows.Parent = panel

local rowCount = 0
local function addRow(): Frame
	rowCount += 1
	local row = Instance.new("Frame")
	row.Name = `Row{rowCount}`
	row.LayoutOrder = rowCount
	row.Size = UDim2.new(1, -panel.ScrollBarThickness, 0, 0)
	row.AutomaticSize = Enum.AutomaticSize.Y
	row.BackgroundTransparency = 1
	row.Parent = panel
	local flow = Instance.new("UIListLayout")
	flow.FillDirection = Enum.FillDirection.Horizontal
	flow.Wraps = true
	flow.SortOrder = Enum.SortOrder.LayoutOrder
	flow.Parent = row
	return row
end

local function addItem(class: string, row: Frame, text: string): any
	local item = Instance.new(class) :: any
	item.Name = text
	item.Text = text
	item.TextSize = Layout.TextSize
	item.Size = UDim2.fromOffset(0, Layout.RowHeight)
	item.AutomaticSize = Enum.AutomaticSize.X
	item.LayoutOrder = #row:GetChildren()
	item.Parent = row
	local padding = Instance.new("UIPadding")
	padding.PaddingLeft = UDim.new(0, Layout.Padding)
	padding.PaddingRight = UDim.new(0, Layout.Padding)
	padding.Parent = item
	return item
end

local function addButton(row: Frame, text: string, onPressed: () -> ()): TextButton
	local button = addItem("TextButton", row, text) :: TextButton
	button.Activated:Connect(function()
		onPressed()
	end)
	return button
end

local function send(command: string, a: any?, b: any?)
	remote:FireServer(command, target.UserId, a, b)
end

-- The panel ----------------------------------------------------------------------------------------

local status = addItem("TextLabel", addRow(), "Ready") :: TextLabel
status.Name = "Status"
remote.OnClientEvent:Connect(function(message: string)
	status.Text = message
end)

local targetRow = addRow()
local targetButton: TextButton
local function setTarget(new: Player)
	target = new
	targetButton.Text = `Player: {new.Name} (next)`
end
targetButton = addButton(targetRow, "Target", function()
	local all = Players:GetPlayers()
	setTarget(all[(table.find(all, target) or 0) % #all + 1])
end)
setTarget(player)
Players.PlayerRemoving:Connect(function(leaving)
	if leaving == target then
		setTarget(player)
	end
end)

for _, role in Roster.Roles do
	local row = addRow()
	addItem("TextLabel", row, `Swap to {role}:`)
	for _, name in Roster.NamesOf(role) do
		addButton(row, name, function()
			send("Swap", name)
		end)
	end
end

for _, role in Roster.Roles do
	for _, name in Roster.NamesOf(role) do
		local skins = Skins.NamesOf(name)
		if #skins == 0 then
			continue
		end
		local row = addRow()
		addItem("TextLabel", row, `Swap to {name}, skin:`)
		addButton(row, "none", function()
			send("Skin", name)
		end)
		for _, skin in skins do
			addButton(row, skin, function()
				send("Skin", name, skin)
			end)
		end
	end
end

local roleRow = addRow()
addItem("TextLabel", roleRow, "Force role:")
for _, role in { "Survivor", "Killer", "Auto" } do
	addButton(roleRow, role, function()
		send("ForceRole", role)
	end)
end

for _, role in Roster.Roles do
	local row = addRow()
	addItem("TextLabel", row, `{role} dummy:`)
	for _, name in Roster.NamesOf(role) do
		addButton(row, `{name} still`, function()
			send("SpawnDummy", name, false)
		end)
		addButton(row, `{name} patrol`, function()
			send("SpawnDummy", name, true)
		end)
	end
end
addButton(addRow(), "Clear dummies", function()
	send("ClearDummies")
end)

addButton(addRow(), "Reset cooldowns and meters", function()
	send("ResetCooldowns")
end)

addButton(addRow(), "Show or hide hitboxes", function()
	send("Hitboxes")
end)

local healthRow = addRow()
addItem("TextLabel", healthRow, "HP:")
local health = addItem("TextBox", healthRow, tostring(SurvivorConfig.HealthByLife[1])) :: TextBox
health.Name = "Health"
addItem("TextLabel", healthRow, "Lives:")
local lives = addItem("TextBox", healthRow, tostring(SurvivorConfig.Lives)) :: TextBox
lives.Name = "Lives"
addButton(healthRow, "Set", function()
	send("SetHealth", tonumber(health.Text), tonumber(lives.Text))
end)

local roundRow = addRow()
addItem("TextLabel", roundRow, "Round:")
addButton(roundRow, "Start test", function()
	send("StartTest")
end)
addButton(roundRow, "LMS", function()
	send("LMS")
end)
addButton(roundRow, "Escape (80s)", function()
	send("Escape")
end)
addButton(roundRow, "End", function()
	send("EndRound")
end)

-- Opening it ---------------------------------------------------------------------------------------

local function toggle()
	panel.Visible = not panel.Visible
end
toggleButton().Activated:Connect(toggle)
local context = Instance.new("InputContext")
context.Name = "Admin"
local action = Instance.new("InputAction")
action.Name = "ToggleAdminPanel"
action.Type = Enum.InputActionType.Bool
local binding = Instance.new("InputBinding")
binding.KeyCode = AdminConfig.ToggleKey
binding.Parent = action
action.Pressed:Connect(toggle)
action.Parent = context
context.Parent = ReplicatedStorage
screenGui.Parent = player:WaitForChild("PlayerGui")
