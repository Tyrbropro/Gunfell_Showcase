--!strict
--[[
	Server movement authority: sanitize + rate-limit UpdateMoveState,
	clamp horizontal speed per stance (walk / run / crouch).
]]

local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Maid = require(ReplicatedStorage.Shared.Maid)
local GunConfig = require(ReplicatedStorage.Shared.GunConfig)
local MoveTypes = require(ReplicatedStorage.Shared.MoveTypes)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local CharacterSoundMute = require(ReplicatedStorage.Shared.CharacterSoundMute)
local WalkSfxAuthority = require(script.Parent.WalkSfxAuthority)

export type MovementAuthority = {
	_maid: Maid.Maid,
	_walkSfx: WalkSfxAuthority.WalkSfxAuthority,
	_characterMaids: { [Player]: Maid.Maid },
	_lastFireClock: { [Player]: number },
	_lastState: { [Player]: MoveTypes.MoveState },
	IsCrouching: (self: MovementAuthority, player: Player) -> boolean,
	GetMoveState: (self: MovementAuthority, player: Player) -> MoveTypes.MoveState,
	--- Server physics snapshot for spray crouch scale + inaccuracy (not client payload).
	GetCombatMoveState: (self: MovementAuthority, player: Player) -> MoveTypes.MoveState,
	Start: (self: MovementAuthority) -> (),
	Destroy: (self: MovementAuthority) -> (),
}

local MovementAuthority = {}
MovementAuthority.__index = MovementAuthority

local MAX_WISH_COMPONENT = 1.05

local function isFiniteNumber(n: unknown): boolean
	return typeof(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end

local function sanitizeMoveState(payload: any): MoveTypes.MoveState?
	if typeof(payload) ~= "table" then
		return nil
	end

	local speed = payload.speed
	local grounded = payload.grounded
	local crouching = payload.crouching
	local wishSpeed = payload.wishSpeed
	local wishX = payload.wishX
	local wishZ = payload.wishZ
	local walking = payload.walking

	if not isFiniteNumber(speed) or not isFiniteNumber(wishSpeed) then
		return nil
	end
	if not isFiniteNumber(wishX) or not isFiniteNumber(wishZ) then
		return nil
	end
	if typeof(grounded) ~= "boolean" or typeof(crouching) ~= "boolean" or typeof(walking) ~= "boolean" then
		return nil
	end

	speed = math.clamp(speed :: number, 0, 200)
	wishSpeed = math.clamp(wishSpeed :: number, 0, 200)
	wishX = math.clamp(wishX :: number, -MAX_WISH_COMPONENT, MAX_WISH_COMPONENT)
	wishZ = math.clamp(wishZ :: number, -MAX_WISH_COMPONENT, MAX_WISH_COMPONENT)

	return {
		speed = speed,
		grounded = grounded,
		crouching = crouching,
		wishSpeed = wishSpeed,
		wishX = wishX,
		wishZ = wishZ,
		walking = walking,
	}
end

local function stanceMaxSpeed(state: MoveTypes.MoveState): number
	local cfg = GunConfig.Movement
	-- Match client: crouch overrides walk; WalkSpeed > CrouchSpeed > (implied run max).
	if state.crouching then
		return cfg.CrouchSpeed
	end
	if state.walking then
		return cfg.WalkSpeed
	end
	return cfg.RunSpeed
end

local function clampCharacterHorizontal(character: Model, maxSpeed: number)
	local root = character:FindFirstChild("HumanoidRootPart")
	if not root or not root:IsA("BasePart") then
		return
	end
	local vel = root.AssemblyLinearVelocity
	local horizontal = Vector3.new(vel.X, 0, vel.Z)
	local speed = horizontal.Magnitude
	if speed > maxSpeed and speed > 1e-4 then
		local scaled = horizontal.Unit * maxSpeed
		root.AssemblyLinearVelocity = Vector3.new(scaled.X, vel.Y, scaled.Z)
	end
end

local GROUND_RAY = 3.2

local function serverHorizontalSpeed(character: Model): number
	local root = character:FindFirstChild("HumanoidRootPart")
	if not root or not root:IsA("BasePart") then
		return 0
	end
	local vel = root.AssemblyLinearVelocity
	return Vector3.new(vel.X, 0, vel.Z).Magnitude
end

local function serverGrounded(character: Model, humanoid: Humanoid): boolean
	if humanoid.FloorMaterial ~= Enum.Material.Air then
		return true
	end
	local root = character:FindFirstChild("HumanoidRootPart")
	if not root or not root:IsA("BasePart") then
		return false
	end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { character }
	local hit = Workspace:Raycast(root.Position, Vector3.new(0, -GROUND_RAY, 0), params)
	return hit ~= nil
end

--- Crouch for combat: intent + CameraOffset evidence (not payload alone / not speed-alone).
local function serverCrouching(humanoid: Humanoid, intentCrouch: boolean): boolean
	if not intentCrouch then
		return false
	end
	local cfg = GunConfig.Movement
	-- Client MovementController sets CameraOffset while crouched; reject crouch claim without it.
	return humanoid.CameraOffset.Y <= cfg.CrouchCameraY * 0.45
end

function MovementAuthority.new(): MovementAuthority
	local self = setmetatable({
		_maid = Maid.new(),
		_walkSfx = WalkSfxAuthority.new(),
		_characterMaids = {} :: { [Player]: Maid.Maid },
		_lastFireClock = {} :: { [Player]: number },
		_lastState = {} :: { [Player]: MoveTypes.MoveState },
	}, MovementAuthority)
	return (self :: any) :: MovementAuthority
end

function MovementAuthority:IsCrouching(player: Player): boolean
	return self:GetCombatMoveState(player).crouching
end

function MovementAuthority:GetMoveState(player: Player): MoveTypes.MoveState
	local state = self._lastState[player]
	if state then
		return state
	end
	return MoveTypes.createEmpty()
end

function MovementAuthority:GetCombatMoveState(player: Player): MoveTypes.MoveState
	local intent = self._lastState[player]
	local empty = MoveTypes.createEmpty()
	local character = player.Character
	if not character then
		return empty
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not humanoid then
		return empty
	end

	local cfg = GunConfig.Movement
	local speed = serverHorizontalSpeed(character)
	local grounded = serverGrounded(character, humanoid)
	local intentCrouch = intent ~= nil and intent.crouching == true
	local intentWalk = intent ~= nil and intent.walking == true
	local crouching = serverCrouching(humanoid, intentCrouch) and grounded
	-- Walk mult only if Shift intent AND not running at full sprint (speed band).
	local walking = intentWalk
		and not crouching
		and grounded
		and speed <= cfg.WalkSpeed * cfg.SpeedSlack

	return {
		speed = speed,
		grounded = grounded,
		crouching = crouching,
		wishSpeed = if intent then intent.wishSpeed else 0,
		wishX = if intent then intent.wishX else 0,
		wishZ = if intent then intent.wishZ else 0,
		walking = walking,
	}
end

function MovementAuthority:Start()
	self._walkSfx:Start()

	local remotes = Remotes.WaitFor()
	local minInterval = (1 / GunConfig.Movement.MoveStateSendRateHz) * 0.5

	self._maid:GiveConnection(remotes.UpdateMoveState.OnServerEvent:Connect(function(player: Player, payload: any)
		if typeof(player) ~= "Instance" or not player:IsA("Player") then
			return
		end

		local now = os.clock()
		local last = self._lastFireClock[player]
		if last and (now - last) < minInterval then
			return
		end
		self._lastFireClock[player] = now

		local state = sanitizeMoveState(payload)
		if not state then
			return
		end

		self._lastState[player] = state

		local character = player.Character
		if not character then
			return
		end

		-- Clamp using intent stance (lower caps when they claim crouch/walk); combat cone uses GetCombatMoveState.
		local maxSpeed = stanceMaxSpeed(state) * GunConfig.Movement.SpeedSlack
		clampCharacterHorizontal(character, maxSpeed)
		self._walkSfx:SetMoveState(player, state)
	end))

	self._maid:GiveConnection(Players.PlayerRemoving:Connect(function(player: Player)
		self._lastFireClock[player] = nil
		self._lastState[player] = nil
		self._walkSfx:ClearPlayer(player)
		local charMaid = self._characterMaids[player]
		if charMaid then
			charMaid:Destroy()
			self._characterMaids[player] = nil
		end
	end))

	local function onCharacterAdded(player: Player, character: Model)
		self._walkSfx:ClearPlayer(player)

		local charMaid = self._characterMaids[player]
		if charMaid then
			charMaid:DoCleaning()
		else
			charMaid = Maid.new()
			self._characterMaids[player] = charMaid
		end
		CharacterSoundMute.bindCharacter(character, charMaid)

		local humanoid = character:WaitForChild("Humanoid", 10)
		if humanoid and humanoid:IsA("Humanoid") then
			humanoid.WalkSpeed = 0 -- client owns custom move; server clamps velocity
		end
	end

	-- Hard clamp on spawn / heartbeat-lite via CharacterAdded WalkSpeed lock.
	self._maid:GiveConnection(Players.PlayerAdded:Connect(function(player: Player)
		self._maid:GiveConnection(player.CharacterAdded:Connect(function(character: Model)
			onCharacterAdded(player, character)
		end))
	end))

	for _, player in Players:GetPlayers() do
		if player.Character then
			onCharacterAdded(player, player.Character)
		end
		self._maid:GiveConnection(player.CharacterAdded:Connect(function(character: Model)
			onCharacterAdded(player, character)
		end))
	end

	self._maid:Give(function()
		self._walkSfx:Destroy()
		for _, charMaid in self._characterMaids do
			charMaid:Destroy()
		end
		table.clear(self._characterMaids)
	end)
end

function MovementAuthority:Destroy()
	self._maid:Destroy() -- includes WalkSfxAuthority + character mute cleanup
	table.clear(self._lastFireClock)
	table.clear(self._lastState)
end

return MovementAuthority
