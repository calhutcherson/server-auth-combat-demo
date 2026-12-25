--!strict
-- Replicates server hitboxes and hurtboxes to admins only (rendered by HitboxDebugClient).
-- Safe to delete alongside HitboxDebugClient; visibility is toggled via admin attribute in AdminServer.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerScriptService = game:GetService("ServerScriptService")
local Players = game:GetService("Players")

local AdminConfig = require(ReplicatedStorage.ExampleGame.Configs.AdminConfig)
local KitToolConfig = require(ReplicatedStorage.ExampleGame.Configs.KitToolConfig)
local MoveSim = require(ReplicatedStorage.Core.Shared.MoveSim)
local BasicAttack = require(ServerScriptService.ExampleGame.Combat.BasicAttack)
local CharacterBody = require(ServerScriptService.Core.CharacterBody)
local KitTools = require(ServerScriptService.ExampleGame.Combat.KitTools)

local hitboxes = Instance.new("RemoteEvent") -- (key, shape, CFrame, Vector3)
hitboxes.Name = "DebugHitboxes"
hitboxes.Parent = ReplicatedStorage
local hurtboxes = Instance.new("UnreliableRemoteEvent") -- a list of { root, rootSize, bodyOffset, bodySize }
hurtboxes.Name = "DebugHurtboxes"
hurtboxes.Parent = ReplicatedStorage

local function sees(player: Player): boolean
	return player:GetAttribute(AdminConfig.HitboxesAttribute) == true
end

local function showHit(attacker: Model, shape: "Box" | "Sphere", at: CFrame, size: Vector3)
	for _, player in Players:GetPlayers() do
		if sees(player) then
			hitboxes:FireClient(player, attacker, shape, at, size)
		end
	end
end

-- Basic attack hitbox (box overlap).
BasicAttack.OnSwing(function(_, character, hitbox, size)
	showHit(character, "Box", hitbox, size)
end)

-- Contact ability hitbox (sphere around root).
local touching = KitTools.Touching
KitTools.Touching = function(contact, accepts)
	local root = contact.body.Root
	showHit(contact.body.Character, "Sphere", CFrame.new(root.Position), Vector3.one * (contact.range :: number))
	return touching(contact, accepts)
end

-- Computes the bounding box of all queryable parts relative to root.
local function bodyBox(character: Model, root: BasePart): (Vector3, Vector3)
	local low, high = Vector3.one * math.huge, Vector3.one * -math.huge
	for _, part in character:GetDescendants() do
		if part:IsA("BasePart") and part.CanQuery then
			local from = root.CFrame:ToObjectSpace(part.CFrame)
			local x, y, z = from.XVector:Abs(), from.YVector:Abs(), from.ZVector:Abs()
			local half = (x * part.Size.X + y * part.Size.Y + z * part.Size.Z) / 2
			low = low:Min(from.Position - half)
			high = high:Max(from.Position + half)
		end
	end
	return (low + high) / 2, high - low
end

RunService.Heartbeat:Connect(function()
	local watching = {}
	for _, player in Players:GetPlayers() do
		if sees(player) then
			table.insert(watching, player)
		end
	end
	if #watching == 0 then
		return
	end
	local boxes: { [Model]: { any } } = {}
	for _, body in CharacterBody.GetAll() do
		local move = (body.Config.Moves or {})[MoveSim.CurrentMove(body.Root) or ""]
		local touch = move and (move.Bounces or move.Strikes or move.Grabs)
		if touch then -- MoveSim uses the same sphere contact check
			local size = Vector3.one * touch.ContactRange
			showHit(body.Character, "Sphere", CFrame.new(body.Root.Position), size)
		end
		local offset, size = bodyBox(body.Character, body.Root)
		boxes[body.Character] = { body.Root.CFrame, body.Root.Size, offset, size }
	end
	for _, player in watching do
		local list = {}
		for character, box in boxes do
			-- Omit invisible characters except for their own player
			if
				character == player.Character or not character:GetAttribute(KitToolConfig.CharacterAttributes.Invisible)
			then
				table.insert(list, box)
			end
		end
		hurtboxes:FireClient(player, list)
	end
end)
