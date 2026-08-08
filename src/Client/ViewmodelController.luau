--!strict
--[[
	Character AK anims on Humanoid Animator (Idle/Equip/Fire/Reload). Mag/Bolt Motor6Ds.
	Waits for server-spawned character.Model — not a camera viewmodel.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Maid = require(ReplicatedStorage.Shared.Maid)
local GunConfig = require(ReplicatedStorage.Shared.GunConfig)

export type ViewmodelController = {
	_maid: Maid.Maid,
	_characterMaid: Maid.Maid,
	_gunModel: Model?,
	_animator: Animator?,
	_equipTrack: AnimationTrack?,
	_idleTrack: AnimationTrack?,
	_fireTrack: AnimationTrack?,
	_reloadTrack: AnimationTrack?,
	_reloading: boolean,
	PlayFire: (self: ViewmodelController) -> (),
	PlayReload: (self: ViewmodelController) -> (),
	IsReloading: (self: ViewmodelController) -> boolean,
	GetMuzzleWorldCFrame: (self: ViewmodelController) -> CFrame?,
	Start: (self: ViewmodelController) -> (),
	Destroy: (self: ViewmodelController) -> (),
}

local ViewmodelController = {}
ViewmodelController.__index = ViewmodelController

local GUN_CHILD_NAME = "Model"

local function destroyCameraViewmodels()
	local camera = Workspace.CurrentCamera
	if not camera then
		return
	end
	for _, child in camera:GetChildren() do
		if child.Name == "AK_Viewmodel" then
			child:Destroy()
		end
	end
end

local function ensureHumanoidAnimator(character: Model): Animator?
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not humanoid then
		return nil
	end
	local animator = humanoid:FindFirstChildOfClass("Animator")
	if not animator then
		animator = Instance.new("Animator")
		animator.Parent = humanoid
	end
	return animator
end

local function loadTrack(animator: Animator, assetId: string): AnimationTrack
	local animation = Instance.new("Animation")
	animation.AnimationId = assetId
	local track = animator:LoadAnimation(animation)
	animation:Destroy()
	return track
end

function ViewmodelController.new(): ViewmodelController
	local self = setmetatable({
		_maid = Maid.new(),
		_characterMaid = Maid.new(),
		_gunModel = nil :: Model?,
		_animator = nil :: Animator?,
		_equipTrack = nil :: AnimationTrack?,
		_idleTrack = nil :: AnimationTrack?,
		_fireTrack = nil :: AnimationTrack?,
		_reloadTrack = nil :: AnimationTrack?,
		_reloading = false,
	}, ViewmodelController)
	return (self :: any) :: ViewmodelController
end

function ViewmodelController:IsReloading(): boolean
	return self._reloading
end

function ViewmodelController:GetMuzzleWorldCFrame(): CFrame?
	local gun = self._gunModel
	if not gun then
		local character = Players.LocalPlayer.Character
		local found = character and character:FindFirstChild(GUN_CHILD_NAME)
		if found and found:IsA("Model") then
			gun = found
		end
	end
	if not gun then
		return nil
	end

	-- 1) Prefer Front Sight → first Attachment WorldCFrame.
	local frontSight = gun:FindFirstChild("Front Sight", true)
	if frontSight and frontSight:IsA("BasePart") then
		local anyAtt = frontSight:FindFirstChildWhichIsA("Attachment")
		if anyAtt then
			return anyAtt.WorldCFrame
		end
		return frontSight.CFrame
	end

	-- 2) Any Attachment named Muzzle under gun.
	local muzzleAtt = gun:FindFirstChild("Muzzle", true)
	if muzzleAtt and muzzleAtt:IsA("Attachment") then
		return muzzleAtt.WorldCFrame
	end

	-- 3) Named muzzle/barrel parts (Attachment child if present).
	for _, partName in { "Front Sight", "Muzzle", "MuzzleFlash", "Barrel" } do
		local part = gun:FindFirstChild(partName, true)
		if part and part:IsA("BasePart") then
			local att = part:FindFirstChild("Muzzle")
			if att and att:IsA("Attachment") then
				return att.WorldCFrame
			end
			local anyAtt = part:FindFirstChildWhichIsA("Attachment")
			if anyAtt then
				return anyAtt.WorldCFrame
			end
			return part.CFrame
		end
	end

	-- 4) Handle / PrimaryPart fallback.
	local handle = gun:FindFirstChild("Handle", true)
	if handle and handle:IsA("BasePart") then
		return handle.CFrame * GunConfig.Viewmodel.MuzzleLocalOffset
	end
	if gun.PrimaryPart then
		return gun.PrimaryPart.CFrame * GunConfig.Viewmodel.MuzzleLocalOffset
	end
	return nil
end

function ViewmodelController:_clearTracks()
	self._characterMaid:DoCleaning()
	self._equipTrack = nil
	self._idleTrack = nil
	self._fireTrack = nil
	self._reloadTrack = nil
	self._animator = nil
	self._gunModel = nil
	self._reloading = false
end

function ViewmodelController:PlayFire()
	if self._reloading then
		return
	end
	local fireTrack = self._fireTrack
	if fireTrack then
		fireTrack:Play(0.02, 1, 1)
	end
end

function ViewmodelController:PlayReload()
	if self._reloading then
		return
	end
	local reloadTrack = self._reloadTrack
	if not reloadTrack then
		return
	end

	self._reloading = true
	if self._fireTrack and self._fireTrack.IsPlaying then
		self._fireTrack:Stop(0.05)
	end
	reloadTrack:Play(0.05)

	local duration = math.max(reloadTrack.Length, GunConfig.ReloadDuration)
	self._characterMaid:Give(task.delay(duration, function()
		self._reloading = false
		if self._idleTrack and not self._idleTrack.IsPlaying then
			self._idleTrack:Play(0.1)
		end
	end))
end

function ViewmodelController:_bindCharacter(character: Model)
	self:_clearTracks()
	destroyCameraViewmodels()

	local gunInst = character:WaitForChild(GUN_CHILD_NAME, 15)
	if not gunInst or not gunInst:IsA("Model") then
		warn("[ViewmodelController] character.Model missing (server CharacterGunService).")
		return
	end
	self._gunModel = gunInst

	local animator = ensureHumanoidAnimator(character)
	if not animator then
		return
	end
	self._animator = animator

	local equipTrack = loadTrack(animator, GunConfig.Anims.Equip)
	equipTrack.Looped = false
	equipTrack.Priority = Enum.AnimationPriority.Action
	self._equipTrack = equipTrack
	self._characterMaid:Give(function()
		equipTrack:Stop(0)
		equipTrack:Destroy()
	end)

	local idleTrack = loadTrack(animator, GunConfig.Anims.Idle)
	idleTrack.Looped = true
	idleTrack.Priority = Enum.AnimationPriority.Idle
	self._idleTrack = idleTrack
	self._characterMaid:Give(function()
		idleTrack:Stop(0)
		idleTrack:Destroy()
	end)

	local fireTrack = loadTrack(animator, GunConfig.Anims.Fire)
	fireTrack.Looped = false
	fireTrack.Priority = Enum.AnimationPriority.Action2
	self._fireTrack = fireTrack
	self._characterMaid:Give(function()
		fireTrack:Stop(0)
		fireTrack:Destroy()
	end)

	local reloadTrack = loadTrack(animator, GunConfig.Anims.Reload)
	reloadTrack.Looped = false
	reloadTrack.Priority = Enum.AnimationPriority.Action3
	self._reloadTrack = reloadTrack
	self._characterMaid:Give(function()
		reloadTrack:Stop(0)
		reloadTrack:Destroy()
	end)

	equipTrack:Play(0.05)
	self._characterMaid:GiveConnection(equipTrack.Stopped:Connect(function()
		if self._idleTrack then
			self._idleTrack:Play(0.1)
		end
	end))

	self._characterMaid:Give(task.delay(1.2, function()
		if self._idleTrack and not self._idleTrack.IsPlaying then
			self._idleTrack:Play(0.1)
		end
	end))
end

function ViewmodelController:Start()
	local player = Players.LocalPlayer
	destroyCameraViewmodels()

	local function onCharacter(character: Model)
		task.defer(function()
			self:_bindCharacter(character)
		end)
	end

	if player.Character then
		onCharacter(player.Character)
	end
	self._maid:GiveConnection(player.CharacterAdded:Connect(onCharacter))

	local camera = Workspace.CurrentCamera
	if camera then
		self._maid:GiveConnection(camera.ChildAdded:Connect(function(child: Instance)
			if child.Name == "AK_Viewmodel" then
				task.defer(function()
					if child.Parent then
						child:Destroy()
					end
				end)
			end
		end))
	end

	self._maid:Give(function()
		self:_clearTracks()
		destroyCameraViewmodels()
	end)
end

function ViewmodelController:Destroy()
	self._maid:Destroy()
end

return ViewmodelController
