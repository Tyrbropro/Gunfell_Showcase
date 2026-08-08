--!strict
--[[
	Server: clone ReplicatedStorage.AK → character "Model" for all clients.
	Preserves Mag/Bolt/Handle Motor6D hierarchy; Motor6D Handle → Right Arm only.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Maid = require(ReplicatedStorage.Shared.Maid)

export type CharacterGunService = {
	_maid: Maid.Maid,
	Start: (self: CharacterGunService) -> (),
	Destroy: (self: CharacterGunService) -> (),
}

local CharacterGunService = {}
CharacterGunService.__index = CharacterGunService

local GUN_CHILD_NAME = "Model"
local RIGHT_ARM_NAME = "Right Arm"
local ARM_MOTOR_NAME = "GunfellRightArm"

local ANIM_PARTS: { [string]: boolean } = {
	Mag = true,
	Bolt = true,
	Magazine = true,
}

local function stripScripts(root: Instance)
	for _, inst in root:GetDescendants() do
		if inst:IsA("BaseScript") then
			inst:Destroy()
		end
	end
end

local function findHandle(gun: Model): BasePart?
	local handle = gun:FindFirstChild("Handle", true)
	if handle and handle:IsA("BasePart") then
		return handle
	end
	if gun.PrimaryPart and gun.PrimaryPart:IsA("BasePart") then
		return gun.PrimaryPart
	end
	local any = gun:FindFirstChildWhichIsA("BasePart", true)
	if any and any:IsA("BasePart") then
		return any
	end
	return nil
end

local function preparePartsKeepMotors(gun: Model)
	for _, inst in gun:GetDescendants() do
		if inst:IsA("BasePart") then
			inst.Anchored = false
			inst.CanCollide = false
			inst.CanQuery = false
			inst.CanTouch = false
			inst.Massless = true
		end
	end
	-- Do NOT WeldConstraint Mag/Bolt to Handle — Motor6Ds drive reload.
end

local function destroyRigidAnimWelds(gun: Model, handle: BasePart)
	for _, inst in gun:GetDescendants() do
		if inst:IsA("WeldConstraint") then
			local w = inst :: WeldConstraint
			local p0 = w.Part0
			local p1 = w.Part1
			if p0 and p1 then
				local touchesAnim = ANIM_PARTS[p0.Name] == true or ANIM_PARTS[p1.Name] == true
				local touchesHandle = p0 == handle or p1 == handle
				if touchesAnim and touchesHandle then
					w:Destroy()
				elseif touchesAnim then
					w:Destroy()
				end
			end
		end
	end
end

local function isInternalGunMotor(motor: Motor6D, gun: Model): boolean
	local p0 = motor.Part0
	local p1 = motor.Part1
	if not p0 or not p1 then
		return false
	end
	-- Mag/Bolt/etc: both ends live under the gun model.
	return p0:IsDescendantOf(gun) and p1:IsDescendantOf(gun)
end

local function findReferenceArmHandleCFrames(): (CFrame?, CFrame?)
	-- Optional Studio reference rig: Workspace["AK ANIMATION"] with Right Arm ↔ Handle Motor6D.
	local ref = Workspace:FindFirstChild("AK ANIMATION")
	if not ref then
		return nil, nil
	end
	for _, inst in ref:GetDescendants() do
		if inst:IsA("Motor6D") then
			local m = inst :: Motor6D
			local p0 = m.Part0
			local p1 = m.Part1
			if p0 and p1 then
				local armIs0 = p0.Name == RIGHT_ARM_NAME
				local armIs1 = p1.Name == RIGHT_ARM_NAME
				local handleIs0 = p0.Name == "Handle"
				local handleIs1 = p1.Name == "Handle"
				if armIs0 and handleIs1 then
					return m.C0, m.C1
				elseif handleIs0 and armIs1 then
					-- Part0/Part1 swapped vs our convention — swap C0/C1.
					return m.C1, m.C0
				end
			end
		end
	end
	return nil, nil
end

local function attachHandleToRightArm(gun: Model, character: Model, handle: BasePart)
	local rightArm = character:FindFirstChild(RIGHT_ARM_NAME)
	if not rightArm or not rightArm:IsA("BasePart") then
		warn("[CharacterGunService] R6 Right Arm missing — cannot attach gun.")
		return
	end

	-- Prefer Motor6D from the cloned AK / character.Model — KEEP its C0/C1 (anim pose).
	local gripMotor: Motor6D? = nil
	for _, inst in gun:GetDescendants() do
		if inst:IsA("Motor6D") then
			local m = inst :: Motor6D
			if isInternalGunMotor(m, gun) then
				-- Mag/Bolt motors — leave alone
			elseif m.Part1 == handle or m.Part0 == handle or m.Part1 == nil or m.Part0 == nil then
				gripMotor = m
				break
			end
		end
	end

	if not gripMotor then
		for _, name in { "Handle", "RightGrip", "grip", "Gun", ARM_MOTOR_NAME } do
			local found = gun:FindFirstChild(name, true)
			if found and found:IsA("Motor6D") and not isInternalGunMotor(found, gun) then
				gripMotor = found
				break
			end
		end
	end

	if gripMotor then
		-- Retarget only; do NOT overwrite C0/C1 (matches Animation Editor).
		gripMotor.Name = ARM_MOTOR_NAME
		gripMotor.Part0 = rightArm
		gripMotor.Part1 = handle
		return
	end

	-- No authored grip motor — create with identity, or copy from Workspace "AK ANIMATION".
	local motor = Instance.new("Motor6D")
	motor.Name = ARM_MOTOR_NAME
	motor.Part0 = rightArm
	motor.Part1 = handle
	local refC0, refC1 = findReferenceArmHandleCFrames()
	if refC0 and refC1 then
		motor.C0 = refC0
		motor.C1 = refC1
	else
		motor.C0 = CFrame.new()
		motor.C1 = CFrame.new()
	end
	motor.Parent = handle
end

local function attachGunToCharacter(character: Model)
	local existing = character:FindFirstChild(GUN_CHILD_NAME)
	if existing and existing:IsA("Model") then
		local handle = findHandle(existing)
		if handle then
			preparePartsKeepMotors(existing)
			destroyRigidAnimWelds(existing, handle)
			existing.PrimaryPart = handle
			attachHandleToRightArm(existing, character, handle)
		end
		return
	end

	local template = ReplicatedStorage:FindFirstChild("AK")
	if not template or not template:IsA("Model") then
		warn("[CharacterGunService] ReplicatedStorage.AK missing.")
		return
	end

	local gun = template:Clone()
	gun.Name = GUN_CHILD_NAME
	stripScripts(gun)
	preparePartsKeepMotors(gun)

	local handle = findHandle(gun)
	if not handle then
		warn("[CharacterGunService] AK clone has no Handle/BasePart.")
		gun:Destroy()
		return
	end
	gun.PrimaryPart = handle
	destroyRigidAnimWelds(gun, handle)
	gun.Parent = character
	attachHandleToRightArm(gun, character, handle)
end

function CharacterGunService.new(): CharacterGunService
	local self = setmetatable({
		_maid = Maid.new(),
	}, CharacterGunService)
	return (self :: any) :: CharacterGunService
end

function CharacterGunService:Start()
	local function onCharacter(character: Model)
		task.spawn(function()
			character:WaitForChild("Humanoid", 10)
			character:WaitForChild(RIGHT_ARM_NAME, 10)
			attachGunToCharacter(character)
		end)
	end

	self._maid:GiveConnection(Players.PlayerAdded:Connect(function(player: Player)
		self._maid:GiveConnection(player.CharacterAdded:Connect(onCharacter))
		if player.Character then
			onCharacter(player.Character)
		end
	end))

	for _, player in Players:GetPlayers() do
		self._maid:GiveConnection(player.CharacterAdded:Connect(onCharacter))
		if player.Character then
			onCharacter(player.Character)
		end
	end
end

function CharacterGunService:Destroy()
	self._maid:Destroy()
end

return CharacterGunService
