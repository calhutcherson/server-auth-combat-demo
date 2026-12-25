--!strict
-- Spawns NPC test dummies with CharacterBody and SurvivorHealth (if configured) for solo testing.
-- Dummies use character stats without player kits and auto-clean on RoundEnd or owner leave.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerScriptService = game:GetService("ServerScriptService")

local Config = require(ReplicatedStorage.ExampleGame.Configs.AdminConfig).Dummy
local RoundState = require(ReplicatedStorage.ExampleGame.Shared.RoundState)
local Skins = require(ReplicatedStorage.ExampleGame.Shared.Skins)
local CharacterBody = require(ServerScriptService.Core.CharacterBody)
local CharacterExpressions = require(ServerScriptService.ExampleGame.Presentation.CharacterExpressions)
local CharacterModels = require(ServerScriptService.ExampleGame.Presentation.CharacterModels)
local SurvivorHealth = require(ServerScriptService.ExampleGame.Combat.SurvivorHealth)
local Tracker = require(ServerScriptService.Core.Tracker)

local FLAT = Vector3.new(1, 0, 1)

type Dummy = { owner: Player, tracker: Tracker.Tracker, config: any }
local dummies: { [Model]: Dummy } = {}

local TestDummies = {}

function TestDummies.Count(): number
	local count = 0
	for _ in dummies do
		count += 1
	end
	return count
end

local function remove(model: Model)
	local dummy = dummies[model]
	if dummy then
		dummies[model] = nil
		SurvivorHealth.Stop(model)
		local body = CharacterBody.Get(model)
		if body then
			body:Destroy()
		end
		dummy.tracker:Clean()
	end
end

-- Destroys all dummies owned by `owner` (or all dummies if omitted). Returns the count removed.
function TestDummies.Clear(owner: Player?): number
	local count = 0
	for model, dummy in table.clone(dummies) do
		if not owner or dummy.owner == owner then
			remove(model)
			count += 1
		end
	end
	return count
end

local function build(name: string, role: string, at: CFrame): Model
	local custom = CharacterModels.BuildDummy(name)
	if custom then
		custom:PivotTo(at)
		return custom
	end
	local model = Instance.new("Model")
	model.Name = `Dummy_{name}`
	local root = Instance.new("Part")
	root.Name = "HumanoidRootPart"
	root.Size = Config.Size
	root.Color = (Config.Colors :: any)[role]
	root.CFrame = at
	root.Parent = model
	model.PrimaryPart = root
	local humanoid = Instance.new("Humanoid")
	humanoid.RequiresNeck = false -- dummy box has no Head part
	humanoid.RigType = Enum.HumanoidRigType.R15
	humanoid.HipHeight = 0
	humanoid.Parent = model
	return model
end

-- Walks back and forth between two points.
local function patrol(body: CharacterBody.CharacterBody, from: Vector3, to: Vector3, tracker: Tracker.Tracker)
	local goal, other = to, from
	local turnAt = os.clock() + Config.PatrolTimeout
	body:SetIntent("Sprint", Config.PatrolSprints)
	tracker:TrackConnection(RunService.PreSimulation:Connect(function()
		local away = (goal - body.Root.Position) * FLAT
		if away.Magnitude <= Config.PatrolTurnRange or os.clock() >= turnAt then
			goal, other = other, goal
			turnAt = os.clock() + Config.PatrolTimeout
			away = (goal - body.Root.Position) * FLAT
		end
		body.Humanoid:Move(if away.Magnitude > 0 then away.Unit else Vector3.zero)
	end))
end

-- Spawns a dummy in front of `ownerRoot`. Returns false if the dummy cap is reached.
function TestDummies.Spawn(owner: Player, ownerRoot: BasePart, name: string, config: any, patrols: boolean): boolean
	if TestDummies.Count() >= Config.Max then
		return false
	end
	local forward = (ownerRoot.CFrame.LookVector * FLAT).Unit
	local spot = ownerRoot.Position + forward * Config.SpawnDistance
	local model = build(name, config.Role, CFrame.lookAt(spot, spot - forward))
	Skins.Mark(model, name)
	local tracker = Tracker.new()
	dummies[model] = { owner = owner, tracker = tracker, config = config }
	tracker:TrackInstance(model)
	model.Parent = workspace

	local body = CharacterBody.new(model, config)
	if body.Root:CanSetNetworkOwnership() then
		body.Root:SetNetworkOwner(nil)
	end
	SurvivorHealth.Start(model, config)
	CharacterExpressions.Attach(model)
	tracker:TrackConnection(model.AncestryChanged:Connect(function()
		if not model:IsDescendantOf(workspace) then -- fell out of map
			remove(model)
		end
	end))
	tracker:TrackConnection(body.Humanoid.Died:Connect(function()
		remove(model)
	end))
	if patrols then
		local side = forward:Cross(Vector3.yAxis) * Config.PatrolDistance / 2
		patrol(body, spot - side, spot + side, tracker)
	end
	return true
end

SurvivorHealth.OnStateChanged(function(character, state)
	local dummy = dummies[character]
	if dummy and state == "Eliminated" then
		dummy.tracker:Delay(Config.ResetTime, function()
			if dummies[character] == dummy and not RoundState.IsRoundOver() then
				SurvivorHealth.Start(character, dummy.config)
			end
		end)
	end
end)

Players.PlayerRemoving:Connect(function(player)
	TestDummies.Clear(player)
end)
RoundState.OnRoundEnd(function()
	TestDummies.Clear()
end)

return TestDummies
