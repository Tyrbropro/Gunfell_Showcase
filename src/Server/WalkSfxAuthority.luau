--!strict
--[[
	Footstep state machine — looped ReplicatedStorage.SFX.Walk on HRP.
	Stance mute uses MoveState intent; speed gating uses MoveState.speed (HRP fallback).
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Maid = require(ReplicatedStorage.Shared.Maid)
local GunConfig = require(ReplicatedStorage.Shared.GunConfig)
local MoveTypes = require(ReplicatedStorage.Shared.MoveTypes)

export type FootstepMode = "Silent" | "Audible"

export type PlayerFootState = {
	moveState: MoveTypes.MoveState?,
	sound: Sound?,
	mode: FootstepMode,
	firstStepDistAccum: number,
	airTimer: number,
	lastVelUnit: Vector3?,
	--- Continuous Shift-alone hold time (anti timing-abuse mute).
	shiftHeldTime: number,
	--- Continuous crouch hold time (anti timing-abuse mute).
	crouchHeldTime: number,
}

export type WalkSfxAuthority = {
	_maid: Maid.Maid,
	_started: boolean,
	_players: { [Player]: PlayerFootState },
	_playerMaids: { [Player]: Maid.Maid },
	Start: (self: WalkSfxAuthority) -> (),
	SetMoveState: (self: WalkSfxAuthority, player: Player, state: MoveTypes.MoveState) -> (),
	ClearPlayer: (self: WalkSfxAuthority, player: Player) -> (),
	Destroy: (self: WalkSfxAuthority) -> (),
}

local WalkSfxAuthority = {}
WalkSfxAuthority.__index = WalkSfxAuthority

local SOUND_NAME = "GunfellWalkSfx"
local LEGACY_STEP_NAME = "GunfellWalkStep"
local AIR_GRACE_SEC = 0.12 -- PLACEHOLDER: HipHeight crouch flicker
local WISH_EPS = 0.05
local SERVER_VEL_EPS = 1.0

local function findWalkTemplate(): Sound?
	local sfxFolder = ReplicatedStorage:FindFirstChild("SFX")
	if not sfxFolder then
		return nil
	end
	local walk = sfxFolder:FindFirstChild("Walk")
	if not walk then
		return nil
	end
	if walk:IsA("Sound") then
		return walk
	end
	if walk:IsA("Folder") then
		local nested = walk:FindFirstChildWhichIsA("Sound", true)
		if nested and nested:IsA("Sound") then
			return nested
		end
	end
	return nil
end

local function horizontal(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

local function horizontalSpeed(root: BasePart): number
	return horizontal(root.AssemblyLinearVelocity).Magnitude
end

local function destroyLegacySteps(root: BasePart)
	for _, child in root:GetChildren() do
		if child:IsA("Sound") and child.Name == LEGACY_STEP_NAME then
			child:Destroy()
		end
	end
end

local function rayGrounded(root: BasePart, character: Model): boolean
	local cfg = GunConfig.Movement
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { character }
	local dist = cfg.GroundSnapEpsilon + cfg.CrouchHipDrop + 1.5
	local result = Workspace:Raycast(root.Position, Vector3.new(0, -dist, 0), params)
	return result ~= nil
end

local function stanceSpeeds(crouching: boolean): (number, number)
	local cfg = GunConfig.Movement
	if crouching then
		return cfg.FootstepStartSpeedCrouch, cfg.FootstepStopSpeedCrouch
	end
	return cfg.FootstepStartSpeedRun, cfg.FootstepStopSpeedRun
end

function WalkSfxAuthority.new(): WalkSfxAuthority
	local self = setmetatable({
		_maid = Maid.new(),
		_started = false,
		_players = {} :: { [Player]: PlayerFootState },
		_playerMaids = {} :: { [Player]: Maid.Maid },
	}, WalkSfxAuthority)
	return (self :: any) :: WalkSfxAuthority
end

function WalkSfxAuthority:_getPlayer(player: Player): PlayerFootState
	local entry = self._players[player]
	if not entry then
		entry = {
			moveState = nil,
			sound = nil,
			mode = "Silent" :: FootstepMode,
			firstStepDistAccum = 0,
			airTimer = 0,
			lastVelUnit = nil,
			shiftHeldTime = 0,
			crouchHeldTime = 0,
		}
		self._players[player] = entry
	end
	return entry
end

function WalkSfxAuthority:_playerMaid(player: Player): Maid.Maid
	local playerMaid = self._playerMaids[player]
	if not playerMaid then
		playerMaid = Maid.new()
		self._playerMaids[player] = playerMaid
	end
	return playerMaid
end

function WalkSfxAuthority:_ensureSound(player: Player, root: BasePart): Sound?
	local entry = self:_getPlayer(player)
	destroyLegacySteps(root)

	local existing = entry.sound
	if existing and existing.Parent == root then
		return existing
	end

	local stale = root:FindFirstChild(SOUND_NAME)
	if stale then
		stale:Destroy()
	end

	local template = findWalkTemplate()
	if not template then
		warn("[WalkSfxAuthority] ReplicatedStorage.SFX.Walk missing (Studio Sound).")
		return nil
	end

	local playerMaid = self:_playerMaid(player)
	if entry.sound then
		entry.sound = nil
		playerMaid:DoCleaning()
	end

	local sound = template:Clone()
	sound.Name = SOUND_NAME
	sound.Looped = true
	sound.Volume = 0
	sound.RollOffMaxDistance = GunConfig.Movement.WalkSfxRollOffRun
	sound.Parent = root
	entry.sound = sound
	entry.mode = "Silent"
	entry.firstStepDistAccum = 0
	playerMaid:Give(sound)
	return sound
end

function WalkSfxAuthority:_groundedConfirmed(
	entry: PlayerFootState,
	root: BasePart,
	character: Model,
	dt: number
): boolean
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local floorOk = humanoid ~= nil and humanoid.FloorMaterial ~= Enum.Material.Air
	local rayOk = rayGrounded(root, character)

	if rayOk or floorOk then
		entry.airTimer = 0
		return true
	end

	entry.airTimer += dt
	return entry.airTimer < AIR_GRACE_SEC
end

function WalkSfxAuthority:_applySilent(entry: PlayerFootState, sound: Sound)
	entry.mode = "Silent"
	entry.firstStepDistAccum = 0
	sound.Volume = GunConfig.Movement.WalkSfxVolumeSilent
	if sound.IsPlaying then
		sound:Stop()
	end
end

function WalkSfxAuthority:_applyAudible(entry: PlayerFootState, sound: Sound)
	local cfg = GunConfig.Movement
	entry.mode = "Audible"
	-- Quiet stances mute fully when gated; otherwise always full run volume.
	sound.Volume = cfg.WalkSfxVolumeRun
	sound.RollOffMaxDistance = cfg.WalkSfxRollOffRun
	if not sound.IsPlaying then
		sound:Play()
	end
end

function WalkSfxAuthority:_updatePlayer(player: Player, dt: number)
	local character = player.Character
	if not character then
		return
	end
	local root = character:FindFirstChild("HumanoidRootPart")
	if not root or not root:IsA("BasePart") then
		return
	end

	local sound = self:_ensureSound(player, root)
	if not sound then
		return
	end

	local entry = self:_getPlayer(player)
	local move = entry.moveState
	local cfg = GunConfig.Movement

	local speed = if move then move.speed else horizontalSpeed(root)
	local walking = if move then move.walking else false
	local crouching = if move then move.crouching else false
	local startSpeed, stopSpeed = stanceSpeeds(crouching)

	local groundedConfirmed = self:_groundedConfirmed(entry, root, character, dt)

	local wish = Vector3.zero
	local wishMag = 0.0
	if move then
		wish = Vector3.new(move.wishX, 0, move.wishZ)
		wishMag = wish.Magnitude
	end

	local serverH = horizontal(root.AssemblyLinearVelocity)
	local velUnit: Vector3? = nil
	if serverH.Magnitude > SERVER_VEL_EPS then
		velUnit = serverH.Unit
	elseif entry.lastVelUnit then
		velUnit = entry.lastVelUnit
	elseif wishMag > WISH_EPS then
		-- Bootstrap before lastVelUnit exists.
		velUnit = wish.Unit
	end

	local wishVelDot: number? = nil
	if wishMag > WISH_EPS and velUnit then
		wishVelDot = wish.Unit:Dot(velUnit)
	end

	-- (1) Counter-strafe → SILENT same frame (even if speed still high).
	local counterStrafe = wishVelDot ~= nil and wishVelDot < cfg.FootstepCounterStrafeDot

	-- Quiet-stance hold tracking (anti Rust-style tap abuse).
	if walking and not crouching then
		entry.shiftHeldTime += dt
	else
		entry.shiftHeldTime = 0
	end
	if crouching then
		entry.crouchHeldTime += dt
	else
		entry.crouchHeldTime = 0
	end

	local holdTime = cfg.StanceMuteHoldTime
	local slack = cfg.WalkSilentSlack

	-- A) Shift-walk: hold + walk band. B) Crouch: hold + crouch band. Taps while fast stay audible.
	local quietStanceSilent = (
		walking
		and not crouching
		and speed <= cfg.WalkSpeed * slack
		and entry.shiftHeldTime >= holdTime
	) or (
		crouching
		and speed <= cfg.CrouchSpeed * slack
		and entry.crouchHeldTime >= holdTime
	)

	-- Hard SILENT exits
	if not groundedConfirmed or speed < stopSpeed or counterStrafe or quietStanceSilent then
		if not groundedConfirmed or speed < stopSpeed then
			entry.lastVelUnit = nil
		end
		self:_applySilent(entry, sound)
		return
	end

	-- Update momentum dir while not counter-strafing.
	if wishMag > WISH_EPS then
		if serverH.Magnitude > SERVER_VEL_EPS then
			entry.lastVelUnit = serverH.Unit
		else
			entry.lastVelUnit = wish.Unit
		end
	elseif serverH.Magnitude > SERVER_VEL_EPS then
		entry.lastVelUnit = serverH.Unit
	end

	if entry.mode == "Audible" then
		-- (3) Coasting: wish≈0 keeps AUDIBLE until StopSpeed (already checked).
		-- With wish: stay audible (counter-strafe already forced silent above).
		self:_applyAudible(entry, sound)
		return
	end

	-- SILENT → AUDIBLE: aligned + StartSpeed + FirstStepDistance travel
	local aligned = wishVelDot ~= nil and wishVelDot >= cfg.FootstepAlignDot
	local eligible = wishMag > WISH_EPS and aligned and speed >= startSpeed

	if eligible then
		entry.firstStepDistAccum += speed * dt
		if entry.firstStepDistAccum >= cfg.FootstepFirstStepDistance then
			self:_applyAudible(entry, sound)
		else
			-- Still winding up first step — stay silent (no blip).
			sound.Volume = cfg.WalkSfxVolumeSilent
			if sound.IsPlaying then
				sound:Stop()
			end
		end
	else
		-- Lost eligibility (not true stop / counter — those already returned): reset accum.
		entry.firstStepDistAccum = 0
		sound.Volume = cfg.WalkSfxVolumeSilent
		if sound.IsPlaying then
			sound:Stop()
		end
	end
end

function WalkSfxAuthority:SetMoveState(player: Player, state: MoveTypes.MoveState)
	local entry = self:_getPlayer(player)
	entry.moveState = state
end

function WalkSfxAuthority:Start()
	if self._started then
		return
	end
	self._started = true

	self._maid:GiveConnection(RunService.Heartbeat:Connect(function(dt: number)
		for _, player in Players:GetPlayers() do
			self:_updatePlayer(player, dt)
		end
	end))
end

function WalkSfxAuthority:ClearPlayer(player: Player)
	local entry = self._players[player]
	if entry and entry.sound then
		entry.sound.Volume = 0
		if entry.sound.IsPlaying then
			entry.sound:Stop()
		end
	end

	local character = player.Character
	if character then
		local root = character:FindFirstChild("HumanoidRootPart")
		if root and root:IsA("BasePart") then
			destroyLegacySteps(root)
			local looped = root:FindFirstChild(SOUND_NAME)
			if looped then
				looped:Destroy()
			end
		end
	end

	local playerMaid = self._playerMaids[player]
	if playerMaid then
		playerMaid:Destroy()
		self._playerMaids[player] = nil
	end
	self._players[player] = nil
end

function WalkSfxAuthority:Destroy()
	for player in self._players do
		self:ClearPlayer(player)
	end
	self._maid:Destroy()
	self._started = false
end

return WalkSfxAuthority
