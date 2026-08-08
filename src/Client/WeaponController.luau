--!strict
--[[
	Client weapon input — fire intent only. Server owns ammo/RPM/hits/damage.
	LMB hold = full-auto; R = reload. Character Humanoid Fire/Reload + muzzle on Model.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Maid = require(ReplicatedStorage.Shared.Maid)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local GunConfig = require(ReplicatedStorage.Shared.GunConfig)
local ViewmodelController = require(script.Parent.ViewmodelController)
local AmmoHud = require(script.Parent.AmmoHud)
local CrosshairGui = require(script.Parent.CrosshairGui)
local CameraPunch = require(script.Parent.CameraPunch)

export type WeaponController = {
	_maid: Maid.Maid,
	_viewmodel: ViewmodelController.ViewmodelController,
	_hud: AmmoHud.AmmoHud,
	_crosshair: CrosshairGui.CrosshairGui,
	_punch: CameraPunch.CameraPunch,
	_remotes: Remotes.RemotesApi,
	_firing: boolean,
	_mag: number,
	_reserve: number,
	_reloading: boolean,
	Start: (self: WeaponController) -> (),
	Destroy: (self: WeaponController) -> (),
}

local WeaponController = {}
WeaponController.__index = WeaponController

local AIM_SEND_HZ = 30

local function getLookVector(): Vector3
	local camera = Workspace.CurrentCamera
	if camera then
		return camera.CFrame.LookVector
	end
	return Vector3.new(0, 0, -1)
end

local DEFAULT_EMIT = 12
local MUZZLE_CLEANUP_SEC = 0.5
local warnedNilMuzzle = false
local warnedNoEmitters = false

local function getEmitCount(emitter: ParticleEmitter): number
	local countVal = emitter:FindFirstChild("EmitCount")
	if countVal and countVal:IsA("NumberValue") then
		return math.max(1, math.floor(countVal.Value))
	end
	return DEFAULT_EMIT
end

local function resolveMuzzleCFrame(viewmodel: ViewmodelController.ViewmodelController): CFrame?
	local character = Players.LocalPlayer.Character
	local gun = character and character:FindFirstChild("Model")
	if gun and gun:IsA("Model") then
		local frontSight = gun:FindFirstChild("Front Sight", true)
		if frontSight and frontSight:IsA("BasePart") then
			local att = frontSight:FindFirstChildWhichIsA("Attachment")
			if att then
				return att.WorldCFrame
			end
		end
	end
	return viewmodel:GetMuzzleWorldCFrame()
end

local function playLocalMuzzle(viewmodel: ViewmodelController.ViewmodelController)
	local vfxFolder = ReplicatedStorage:FindFirstChild("VFX")
	if not vfxFolder then
		return
	end
	local template = vfxFolder:FindFirstChild("MuzzleFlash")
	if not template then
		return
	end

	local cf = resolveMuzzleCFrame(viewmodel)
	if not cf then
		if not warnedNilMuzzle then
			warnedNilMuzzle = true
			warn("[Muzzle] GetMuzzleWorldCFrame / Front Sight Attachment is nil — no flash.")
		end
		return
	end

	local camera = Workspace.CurrentCamera
	if not camera then
		return
	end

	-- Parent to camera to avoid FP character clip / LocalTransparency side effects.
	local holder = Instance.new("Part")
	holder.Name = "GunfellMuzzleFlash"
	holder.Anchored = true
	holder.CanCollide = false
	holder.CanQuery = false
	holder.CanTouch = false
	holder.CastShadow = false
	holder.Transparency = 1
	holder.Size = Vector3.new(0.2, 0.2, 0.2)
	holder.CFrame = cf
	holder.Parent = camera

	local attachment = Instance.new("Attachment")
	attachment.Name = "MuzzleFlashAttachment"
	attachment.Parent = holder

	local clone = template:Clone()
	local emitters: { ParticleEmitter } = {}
	if clone:IsA("ParticleEmitter") then
		table.insert(emitters, clone)
	else
		for _, inst in clone:GetDescendants() do
			if inst:IsA("ParticleEmitter") then
				table.insert(emitters, inst)
			end
		end
	end

	if #emitters == 0 then
		if not warnedNoEmitters then
			warnedNoEmitters = true
			warn("[Muzzle] VFX.MuzzleFlash has 0 ParticleEmitters.")
		end
		clone:Destroy()
		holder:Destroy()
		return
	end

	for _, emitter in emitters do
		emitter.Enabled = false
		emitter.Parent = attachment
		emitter:Emit(getEmitCount(emitter))
		emitter.Enabled = false
	end
	if not clone:IsA("ParticleEmitter") then
		clone:Destroy()
	end

	task.delay(MUZZLE_CLEANUP_SEC, function()
		if holder.Parent then
			holder:Destroy()
		end
	end)
end

local function playLocalReloadSfx()
	local sfxFolder = ReplicatedStorage:FindFirstChild("SFX")
	if not sfxFolder then
		return
	end
	local template = sfxFolder:FindFirstChild("Reload")
	if not template or not template:IsA("Sound") then
		return
	end
	local character = Players.LocalPlayer.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if not root or not root:IsA("BasePart") then
		return
	end
	local sound = template:Clone()
	sound.Looped = false
	sound.Parent = root
	sound:Play()
	sound.Ended:Once(function()
		sound:Destroy()
	end)
	task.delay(4, function()
		if sound.Parent then
			sound:Destroy()
		end
	end)
end

function WeaponController.new(
	viewmodel: ViewmodelController.ViewmodelController,
	hud: AmmoHud.AmmoHud,
	crosshair: CrosshairGui.CrosshairGui,
	punch: CameraPunch.CameraPunch
): WeaponController
	local self = setmetatable({
		_maid = Maid.new(),
		_viewmodel = viewmodel,
		_hud = hud,
		_crosshair = crosshair,
		_punch = punch,
		_remotes = Remotes.WaitFor(),
		_firing = false,
		_mag = GunConfig.MagazineSize,
		_reserve = GunConfig.ReserveAmmo,
		_reloading = false,
	}, WeaponController)
	return (self :: any) :: WeaponController
end

function WeaponController:_startFire()
	if self._firing or self._reloading or self._mag <= 0 then
		return
	end
	self._firing = true
	self._crosshair:SetFiring(true)
	self._remotes.FireStart:FireServer(getLookVector())
end

function WeaponController:_stopFire()
	self._firing = false
	self._crosshair:SetFiring(false)
	-- Always tell server (idempotent) so spray recovery is never stuck with firing=true.
	self._remotes.FireStop:FireServer()
end

function WeaponController:_requestReload()
	if self._reloading then
		return
	end
	if self._mag >= GunConfig.MagazineSize or self._reserve <= 0 then
		return
	end
	self:_stopFire()
	self._remotes.Reload:FireServer()
	-- Anim/SFX play when AmmoUpdated confirms reloading=true (avoids double play).
end

function WeaponController:Start()
	local remotes = self._remotes

	self._maid:GiveConnection(UserInputService.InputBegan:Connect(function(input: InputObject, processed: boolean)
		if processed then
			return
		end
		if input.UserInputType == Enum.UserInputType.MouseButton1 then
			self:_startFire()
		elseif input.KeyCode == Enum.KeyCode.R then
			self:_requestReload()
		end
	end))

	self._maid:GiveConnection(UserInputService.InputEnded:Connect(function(input: InputObject, _processed: boolean)
		if input.UserInputType == Enum.UserInputType.MouseButton1 then
			self:_stopFire()
		end
	end))

	-- Keep aim fresh while holding fire (server RPM / ray use lastAim).
	local aimAccum = 0.0
	self._maid:GiveConnection(RunService.RenderStepped:Connect(function(dt: number)
		if not self._firing then
			return
		end
		aimAccum += dt
		if aimAccum >= 1 / AIM_SEND_HZ then
			aimAccum = 0
			remotes.FireAim:FireServer(getLookVector())
		end
	end))

	self._maid:GiveConnection(remotes.AmmoUpdated.OnClientEvent:Connect(function(mag: any, reserve: any, reloading: any)
		if typeof(mag) ~= "number" or typeof(reserve) ~= "number" or typeof(reloading) ~= "boolean" then
			return
		end
		local wasReloading = self._reloading
		self._mag = mag
		self._reserve = reserve
		self._reloading = reloading
		self._hud:SetAmmo(mag, reserve, reloading)
		if reloading then
			self:_stopFire()
			if not wasReloading then
				self._viewmodel:PlayReload()
				playLocalReloadSfx()
			end
		end
		if mag <= 0 then
			self:_stopFire()
		end
	end))

	self._maid:GiveConnection(remotes.WeaponFired.OnClientEvent:Connect(function(
		_hitPos: any,
		_didHit: any,
		_hitgroup: any,
		sprayIndex: any,
		crouching: any
	)
		self._viewmodel:PlayFire()
		playLocalMuzzle(self._viewmodel)
		local idx = if typeof(sprayIndex) == "number" then math.floor(sprayIndex) else 0
		local isCrouch = crouching == true
		self._punch:OnShot(idx, isCrouch)
		self._crosshair:OnShot(idx)
	end))

	self._maid:GiveConnection(Players.LocalPlayer.CharacterAdded:Connect(function()
		self:_stopFire()
	end))
end

function WeaponController:Destroy()
	self:_stopFire()
	self._maid:Destroy()
end

return WeaponController
