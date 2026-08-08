--!strict
--[[
	CS-inspired character movement (wishdir accel/friction, stances, air control).
	Reports MoveState intent; server validates and builds combat snapshot separately.
	Stance keys via IsKeyDown (Shift is often gameProcessed on InputBegan).
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Maid = require(ReplicatedStorage.Shared.Maid)
local GunConfig = require(ReplicatedStorage.Shared.GunConfig)
local MoveTypes = require(ReplicatedStorage.Shared.MoveTypes)
local Remotes = require(ReplicatedStorage.Shared.Remotes)

export type MovementController = {
	_maid: Maid.Maid,
	_characterMaid: Maid.Maid,
	_player: Player,
	_state: MoveTypes.MoveState,
	_walking: boolean,
	_crouchHeld: boolean,
	_crouchAlpha: number,
	_root: BasePart?,
	_humanoid: Humanoid?,
	_defaultHipHeight: number,
	GetMoveState: (self: MovementController) -> MoveTypes.MoveState,
	Start: (self: MovementController) -> (),
	Destroy: (self: MovementController) -> (),
}

local MovementController = {}
MovementController.__index = MovementController

local function horizontal(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

local function applyFriction(vel: Vector3, dt: number, friction: number, stopSpeed: number): Vector3
	local h = horizontal(vel)
	local speed = h.Magnitude
	if speed <= 1e-4 then
		return Vector3.new(0, vel.Y, 0)
	end
	local control = if speed < stopSpeed then stopSpeed else speed
	local drop = control * friction * dt
	local newSpeed = math.max(speed - drop, 0)
	local scale = newSpeed / speed
	return Vector3.new(h.X * scale, vel.Y, h.Z * scale)
end

local function accelerate(vel: Vector3, wishDir: Vector3, wishSpeed: number, accel: number, dt: number): Vector3
	if wishDir.Magnitude < 1e-4 then
		return vel
	end
	local currentSpeed = vel:Dot(wishDir)
	local addSpeed = wishSpeed - currentSpeed
	if addSpeed <= 0 then
		return vel
	end
	local accelSpeed = math.min(accel * dt * wishSpeed, addSpeed)
	return vel + wishDir * accelSpeed
end

local function approach(current: number, target: number, maxDelta: number): number
	if current < target then
		return math.min(current + maxDelta, target)
	elseif current > target then
		return math.max(current - maxDelta, target)
	end
	return target
end

function MovementController.new(player: Player?): MovementController
	local self = setmetatable({
		_maid = Maid.new(),
		_characterMaid = Maid.new(),
		_player = player or Players.LocalPlayer,
		_state = MoveTypes.createEmpty(),
		_walking = false,
		_crouchHeld = false,
		_crouchAlpha = 0,
		_root = nil :: BasePart?,
		_humanoid = nil :: Humanoid?,
		_defaultHipHeight = 2,
	}, MovementController)
	return (self :: any) :: MovementController
end

function MovementController:GetMoveState(): MoveTypes.MoveState
	return self._state
end

function MovementController:_pollStance()
	-- Poll every frame — LeftShift is often gameProcessed=true on InputBegan.
	self._walking = UserInputService:IsKeyDown(Enum.KeyCode.LeftShift)
	self._crouchHeld = UserInputService:IsKeyDown(Enum.KeyCode.LeftControl)
		or UserInputService:IsKeyDown(Enum.KeyCode.C)
end

function MovementController:_isGrounded(root: BasePart, humanoid: Humanoid): boolean
	if humanoid.FloorMaterial ~= Enum.Material.Air then
		return true
	end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { root.Parent :: Instance }
	local result = Workspace:Raycast(
		root.Position,
		Vector3.new(0, -GunConfig.Movement.GroundSnapEpsilon, 0),
		params
	)
	return result ~= nil
end

function MovementController:_wishSpeed(): number
	local cfg = GunConfig.Movement
	-- CS2-like: Ctrl crouch overrides Shift; Shift walk > crouch speed; else run.
	if self._crouchHeld then
		return cfg.CrouchSpeed
	end
	if self._walking then
		return cfg.WalkSpeed
	end
	return cfg.RunSpeed
end

function MovementController:_applyCrouchVisual(humanoid: Humanoid, dt: number)
	local cfg = GunConfig.Movement
	local lerpTime = math.max(cfg.CrouchLerpTime, 1e-3)
	local target = if self._crouchHeld then 1 else 0
	self._crouchAlpha = approach(self._crouchAlpha, target, dt / lerpTime)

	local crouchedHip = math.max(self._defaultHipHeight - cfg.CrouchHipDrop, 0)
	humanoid.HipHeight = self._defaultHipHeight
		+ (crouchedHip - self._defaultHipHeight) * self._crouchAlpha
	humanoid.CameraOffset = Vector3.new(0, cfg.CrouchCameraY * self._crouchAlpha, 0)
end

function MovementController:_bindCharacter(character: Model)
	self._characterMaid:DoCleaning()
	self._crouchAlpha = 0

	local humanoid = character:WaitForChild("Humanoid", 10)
	local root = character:WaitForChild("HumanoidRootPart", 10)
	if not humanoid or not humanoid:IsA("Humanoid") or not root or not root:IsA("BasePart") then
		return
	end

	self._humanoid = humanoid
	self._root = root
	self._defaultHipHeight = humanoid.HipHeight

	-- Disable default Humanoid locomotion; we set horizontal velocity.
	humanoid.WalkSpeed = 0
	humanoid.AutoRotate = true

	local remotes = Remotes.WaitFor()
	local sendInterval = 1 / GunConfig.Movement.MoveStateSendRateHz
	local accum = 0.0

	self._characterMaid:GiveConnection(RunService.RenderStepped:Connect(function(dt: number)
		local hum = self._humanoid
		local hrp = self._root
		if not hum or not hrp or hum.Health <= 0 then
			return
		end

		self:_pollStance()

		local grounded = self:_isGrounded(hrp, hum)
		local wishSpeed = self:_wishSpeed()

		-- Camera yaw wishdir (CS-style).
		local camera = Workspace.CurrentCamera
		local yawCF = if camera
			then CFrame.Angles(0, select(2, camera.CFrame:ToEulerAnglesYXZ()), 0)
			else hrp.CFrame

		local move = Vector3.zero
		if UserInputService:IsKeyDown(Enum.KeyCode.W) then
			move += Vector3.new(0, 0, -1)
		end
		if UserInputService:IsKeyDown(Enum.KeyCode.S) then
			move += Vector3.new(0, 0, 1)
		end
		if UserInputService:IsKeyDown(Enum.KeyCode.A) then
			move += Vector3.new(-1, 0, 0)
		end
		if UserInputService:IsKeyDown(Enum.KeyCode.D) then
			move += Vector3.new(1, 0, 0)
		end

		local wishDir = Vector3.zero
		if move.Magnitude > 1e-4 then
			wishDir = yawCF:VectorToWorldSpace(move).Unit
			wishDir = horizontal(wishDir)
			if wishDir.Magnitude > 1e-4 then
				wishDir = wishDir.Unit
			else
				wishDir = Vector3.zero
			end
		end

		local vel = hrp.AssemblyLinearVelocity
		local cfg = GunConfig.Movement

		if grounded then
			vel = applyFriction(vel, dt, cfg.Friction, cfg.StopSpeed)
			vel = accelerate(vel, wishDir, wishSpeed, cfg.Accelerate, dt)
		else
			-- Limited air control; cap wish speed contribution (strafe accel feel).
			local airWish = math.min(wishSpeed, cfg.MaxAirWishSpeed)
			if wishDir.Magnitude > 1e-4 then
				local hVel = horizontal(vel)
				local forwardDot = 0.0
				if hVel.Magnitude > 1e-3 then
					forwardDot = hVel.Unit:Dot(wishDir)
				end
				local targetWish = if forwardDot > 0.5 then wishSpeed else airWish
				vel = accelerate(vel, wishDir, targetWish, cfg.AirAccelerate, dt)
			end
		end

		self:_applyCrouchVisual(hum, dt)

		hrp.AssemblyLinearVelocity = Vector3.new(vel.X, hrp.AssemblyLinearVelocity.Y, vel.Z)

		local speed = horizontal(hrp.AssemblyLinearVelocity).Magnitude
		self._state = {
			speed = speed,
			grounded = grounded,
			crouching = self._crouchHeld,
			wishSpeed = if wishDir.Magnitude > 1e-4 then wishSpeed else 0,
			wishX = wishDir.X,
			wishZ = wishDir.Z,
			walking = self._walking,
		}

		accum += dt
		if accum >= sendInterval then
			accum = 0
			remotes.UpdateMoveState:FireServer(self._state)
		end
	end))
end

function MovementController:Start()
	if self._player.Character then
		self:_bindCharacter(self._player.Character)
	end
	self._maid:GiveConnection(self._player.CharacterAdded:Connect(function(character: Model)
		self:_bindCharacter(character)
	end))

	self._maid:Give(function()
		self._characterMaid:Destroy()
	end)
end

function MovementController:Destroy()
	self._maid:Destroy()
end

return MovementController
