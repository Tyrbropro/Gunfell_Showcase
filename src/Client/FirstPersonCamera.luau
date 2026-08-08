--!strict
--[[
	First-person: LockCenter + hide body locally, KEEP R6 arms + character "Model" (gun) visible.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Maid = require(ReplicatedStorage.Shared.Maid)

export type FirstPersonCamera = {
	_maid: Maid.Maid,
	_characterMaid: Maid.Maid,
	_player: Player,
	_camera: Camera,
	_prevMouseIconEnabled: boolean,
	_prevMouseBehavior: Enum.MouseBehavior,
	Start: (self: FirstPersonCamera) -> (),
	Destroy: (self: FirstPersonCamera) -> (),
}

local FirstPersonCamera = {}
FirstPersonCamera.__index = FirstPersonCamera

local VISIBLE_ARM_NAMES: { [string]: boolean } = {
	["Left Arm"] = true,
	["Right Arm"] = true,
}

local function getGunModel(character: Model): Instance?
	return character:FindFirstChild("Model")
end

local function isUnderGunModel(inst: Instance, character: Model): boolean
	local gun = getGunModel(character)
	if not gun then
		return false
	end
	return inst == gun or inst:IsDescendantOf(gun)
end

local function shouldKeepVisible(inst: Instance, character: Model): boolean
	if isUnderGunModel(inst, character) then
		return true
	end
	if inst:IsA("BasePart") and VISIBLE_ARM_NAMES[inst.Name] == true then
		return true
	end
	if inst:IsA("Decal") then
		local parent = inst.Parent
		if parent and parent:IsA("BasePart") and VISIBLE_ARM_NAMES[parent.Name] == true then
			return true
		end
	end
	return false
end

local function applyPartVisibility(inst: Instance, character: Model)
	if inst:IsA("BasePart") or inst:IsA("Decal") then
		local keep = shouldKeepVisible(inst, character)
		;(inst :: BasePart | Decal).LocalTransparencyModifier = if keep then 0 else 1
	end
end

local function applyFpVisibility(character: Model)
	for _, inst in character:GetDescendants() do
		applyPartVisibility(inst, character)
	end
end

function FirstPersonCamera.new(player: Player?): FirstPersonCamera
	local plr = player or Players.LocalPlayer
	local camera = Workspace.CurrentCamera :: Camera
	local self = setmetatable({
		_maid = Maid.new(),
		_characterMaid = Maid.new(),
		_player = plr,
		_camera = camera,
		_prevMouseIconEnabled = UserInputService.MouseIconEnabled,
		_prevMouseBehavior = UserInputService.MouseBehavior,
	}, FirstPersonCamera)
	return (self :: any) :: FirstPersonCamera
end

function FirstPersonCamera:_applyMouseLock()
	UserInputService.MouseIconEnabled = false
	UserInputService.MouseBehavior = Enum.MouseBehavior.LockCenter
end

function FirstPersonCamera:_restoreMouse()
	UserInputService.MouseIconEnabled = self._prevMouseIconEnabled
	UserInputService.MouseBehavior = self._prevMouseBehavior
end

function FirstPersonCamera:_bindCharacter(character: Model)
	self._characterMaid:DoCleaning()

	local humanoid = character:WaitForChild("Humanoid", 10)
	if not humanoid or not humanoid:IsA("Humanoid") then
		return
	end

	humanoid.CameraOffset = Vector3.zero
	self._camera.CameraSubject = humanoid
	self._camera.CameraType = Enum.CameraType.Custom

	self._player.CameraMode = Enum.CameraMode.LockFirstPerson
	self._player.CameraMinZoomDistance = 0.5
	self._player.CameraMaxZoomDistance = 0.5

	applyFpVisibility(character)
	self._characterMaid:GiveConnection(character.DescendantAdded:Connect(function(inst: Instance)
		applyPartVisibility(inst, character)
	end))

	-- Re-assert allowlist (clothing / packages must not re-hide arms or Model).
	self._characterMaid:GiveConnection(RunService.RenderStepped:Connect(function()
		applyFpVisibility(character)
	end))
end

function FirstPersonCamera:Start()
	self._player.CameraMode = Enum.CameraMode.LockFirstPerson
	self:_applyMouseLock()

	self._maid:GiveConnection(RunService.RenderStepped:Connect(function()
		self:_applyMouseLock()
	end))

	if self._player.Character then
		self:_bindCharacter(self._player.Character)
	end

	self._maid:GiveConnection(self._player.CharacterAdded:Connect(function(character: Model)
		self:_bindCharacter(character)
	end))

	self._maid:Give(function()
		self._characterMaid:Destroy()
		self:_restoreMouse()
	end)
end

function FirstPersonCamera:Destroy()
	self._maid:Destroy()
end

return FirstPersonCamera
