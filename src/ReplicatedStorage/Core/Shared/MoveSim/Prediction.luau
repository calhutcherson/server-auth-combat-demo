--!strict
-- Client-only Server Authority prediction setup and carry-weld ownership reset helpers for MoveSim.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local Prediction = {}

-- Client: enables PredictionMode.On for the named child containers under HumanoidRootPart
-- (Roblox doesn't auto-predict Configuration/welded parts, so plain replication would overwrite local state).
-- Containers not listed here (e.g. MoveGates) stay unpredicted to avoid mispredicts.
function Prediction.predictOwnState(rulesName: string, effectsName: string, stateName: string)
	local function watchRoot(root: Instance)
		local function predict(child: Instance)
			if child.Name == rulesName or child.Name == effectsName or child.Name == stateName then
				RunService:SetPredictionMode(child, Enum.PredictionMode.On)
			end
		end
		root.ChildAdded:Connect(predict)
		for _, child in root:GetChildren() do
			predict(child)
		end
	end
	local function watchCharacter(character: Model)
		local root = character:FindFirstChild("HumanoidRootPart")
		if root then
			watchRoot(root)
			return
		end
		local connection: RBXScriptConnection?
		connection = character.ChildAdded:Connect(function(child)
			if child.Name == "HumanoidRootPart" then
				if connection then
					connection:Disconnect()
				end
				watchRoot(child)
			end
		end)
	end
	local player = Players.LocalPlayer
	player.CharacterAdded:Connect(watchCharacter)
	if player.Character then
		watchCharacter(player.Character)
	end
end

-- Client: clears residual prediction ownership when a `carryTag` weld is removed.
-- Roblox keeps predicting the previously carried character even after un-welding;
-- cycling PredictionMode Off -> Automatic on the model, Humanoid, and BaseParts resets it.
function Prediction.stopPredictingCarried(carryTag: string)
	local others: { [Instance]: Model } = {}
	local function watch(weld: Instance)
		local character = Players.LocalPlayer.Character
		local part0, part1 = (weld :: Weld).Part0, (weld :: Weld).Part1
		if not character or not part0 or not part1 then
			return
		end
		local other = if part1.Parent == character
			then part0.Parent
			elseif part0.Parent == character then part1.Parent
			else nil
		if other and other:IsA("Model") then
			others[weld] = other
		end
	end
	local function forget(other: Model)
		local predicted: { Instance } = { other }
		for _, descendant in other:GetDescendants() do
			if descendant:IsA("BasePart") or descendant:IsA("Humanoid") then
				table.insert(predicted, descendant)
			end
		end
		for _, mode in { Enum.PredictionMode.Off, Enum.PredictionMode.Automatic } do
			for _, instance in predicted do
				RunService:SetPredictionMode(instance, mode)
			end
		end
	end
	CollectionService:GetInstanceAddedSignal(carryTag):Connect(watch)
	CollectionService:GetInstanceRemovedSignal(carryTag):Connect(function(weld)
		local other = others[weld]
		others[weld] = nil
		if not other then
			return
		end
		RunService.PostSimulation:Wait() -- wait a step so physics unlinks the characters
		for _, still in others do
			if still == other then
				return -- picked up again
			end
		end
		forget(other)
	end)
	for _, weld in CollectionService:GetTagged(carryTag) do
		watch(weld)
	end
end

return Prediction
