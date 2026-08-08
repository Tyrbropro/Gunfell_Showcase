--!strict
--[[
	Camera spray punch + short micro impulse. Delta CFrame only (no FOV / viewmodel kick).
]]

local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Maid = require(ReplicatedStorage.Shared.Maid)
local GunConfig = require(ReplicatedStorage.Shared.GunConfig)
local SprayPattern = require(ReplicatedStorage.Shared.SprayPattern)

export type CameraPunch = {
	_maid: Maid.Maid,
	_pitch: number,
	_yaw: number,
	_targetPitch: number,
	_targetYaw: number,
	_impulsePitch: number,
	_impulseYaw: number,
	_impulseRoll: number,
	_appliedPitch: number,
	_appliedYaw: number,
	_appliedRoll: number,
	_lastShotClock: number,
	OnShot: (self: CameraPunch, sprayIndex: number, crouching: boolean?) -> (),
	Start: (self: CameraPunch) -> (),
	Destroy: (self: CameraPunch) -> (),
}

local CameraPunch = {}
CameraPunch.__index = CameraPunch

local BIND_NAME = "GunfellCameraPunch"

local function approach(current: number, target: number, rate: number, dt: number): number
	local alpha = 1 - math.exp(-rate * dt)
	return current + (target - current) * alpha
end

local function signNonZero(x: number): number
	if x > 1e-8 then
		return 1
	elseif x < -1e-8 then
		return -1
	end
	return 0
end

function CameraPunch.new(): CameraPunch
	local self = setmetatable({
		_maid = Maid.new(),
		_pitch = 0,
		_yaw = 0,
		_targetPitch = 0,
		_targetYaw = 0,
		_impulsePitch = 0,
		_impulseYaw = 0,
		_impulseRoll = 0,
		_appliedPitch = 0,
		_appliedYaw = 0,
		_appliedRoll = 0,
		_lastShotClock = 0,
	}, CameraPunch)
	return (self :: any) :: CameraPunch
end

function CameraPunch:OnShot(sprayIndex: number, crouching: boolean?)
	local cfg = GunConfig.Spray
	local crouchMult = if crouching == true then cfg.CrouchRecoilMult else 1
	local point = SprayPattern.getPoint(sprayIndex)
	local step = SprayPattern.getDelta(sprayIndex)

	-- Directional spray punch (absolute pattern × half effective scale). Crouch scales like hitscan.
	local sprayScale = SprayPattern.getPatternScale(crouching == true)
	local half = sprayScale / 2
	self._targetPitch = math.rad(point.pitch * half)
	self._targetYaw = math.rad(point.yaw * half * 0.85)

	-- Hard first response: jump current toward new target (snap), then SnapFollowRate finishes.
	local snapBlend = 0.85
	self._pitch += (self._targetPitch - self._pitch) * snapBlend
	self._yaw += (self._targetYaw - self._yaw) * snapBlend

	-- Micro impulse from pattern step direction (tiny; decays separately in ~0.05–0.12s).
	local pitchSign = signNonZero(step.pitch)
	if pitchSign == 0 then
		pitchSign = 1 -- default upward micro kick
	end
	local yawSign = signNonZero(step.yaw)
	self._impulsePitch += math.rad(cfg.ImpulsePitchDeg * crouchMult) * pitchSign
	if yawSign ~= 0 then
		self._impulseYaw += math.rad(cfg.ImpulseYawDeg * crouchMult) * yawSign
	end
	local rollSign = if yawSign ~= 0 then yawSign else pitchSign
	self._impulseRoll += math.rad(cfg.RollAmpDeg * crouchMult) * rollSign

	self._lastShotClock = os.clock()
end

function CameraPunch:Start()
	RunService:BindToRenderStep(BIND_NAME, Enum.RenderPriority.Camera.Value + 1, function(dt: number)
		local cfg = GunConfig.Spray
		local elapsed = os.clock() - self._lastShotClock
		if elapsed >= cfg.RecoveryDelay then
			local settle = math.clamp(cfg.PunchDecayPerSecond * dt, 0, 1)
			self._targetPitch *= (1 - settle)
			self._targetYaw *= (1 - settle)
			if math.abs(self._targetPitch) < 1e-6 then
				self._targetPitch = 0
			end
			if math.abs(self._targetYaw) < 1e-6 then
				self._targetYaw = 0
			end
		end

		local snapRate = cfg.SnapFollowRate
		self._pitch = approach(self._pitch, self._targetPitch, snapRate, dt)
		self._yaw = approach(self._yaw, self._targetYaw, snapRate, dt)

		local shakeSettle = math.clamp(cfg.ShakeDecayPerSecond * dt, 0, 1)
		self._impulsePitch *= (1 - shakeSettle)
		self._impulseYaw *= (1 - shakeSettle)
		self._impulseRoll *= (1 - shakeSettle)
		if math.abs(self._impulsePitch) < 1e-7 then
			self._impulsePitch = 0
		end
		if math.abs(self._impulseYaw) < 1e-7 then
			self._impulseYaw = 0
		end
		if math.abs(self._impulseRoll) < 1e-7 then
			self._impulseRoll = 0
		end

		local totalPitch = self._pitch + self._impulsePitch
		local totalYaw = self._yaw + self._impulseYaw
		local totalRoll = self._impulseRoll

		local cam = Workspace.CurrentCamera
		if not cam then
			return
		end

		-- Delta vs last applied (spray + impulse). Never re-bake absolute into LockFirstPerson.
		local dPitch = totalPitch - self._appliedPitch
		local dYaw = totalYaw - self._appliedYaw
		local dRoll = totalRoll - self._appliedRoll
		self._appliedPitch = totalPitch
		self._appliedYaw = totalYaw
		self._appliedRoll = totalRoll

		if math.abs(dPitch) < 1e-8 and math.abs(dYaw) < 1e-8 and math.abs(dRoll) < 1e-8 then
			return
		end
		-- Positive pitch → look UP (same as holes).
		cam.CFrame = cam.CFrame * CFrame.Angles(dPitch, dYaw, dRoll)
	end)

	self._maid:Give(function()
		pcall(function()
			RunService:UnbindFromRenderStep(BIND_NAME)
		end)
	end)
end

function CameraPunch:Destroy()
	self._maid:Destroy()
end

return CameraPunch
