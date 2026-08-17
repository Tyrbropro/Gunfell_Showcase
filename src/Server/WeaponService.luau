-- Discord: tyrbropro | Roblox: Maximcka09
--!strict
--[[
	Server AK authority: ammo, spray index, hitscan, hitgroup damage.
	Clients send fire/reload intent and sanitized look vectors only.
	Metatable class with per-player WeaponState; Maid owns remotes and Heartbeat.
	Rays and damage come from server rays, not remote hit claims.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Maid = require(ReplicatedStorage.Shared.Maid)
local GunConfig = require(ReplicatedStorage.Shared.GunConfig)
local Hitgroups = require(ReplicatedStorage.Shared.Hitgroups)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local SprayPattern = require(ReplicatedStorage.Shared.SprayPattern)
local Inaccuracy = require(ReplicatedStorage.Shared.Inaccuracy)
local MovementAuthority = require(script.Parent.MovementAuthority)

export type WeaponState = {
	mag: number,
	reserve: number,
	reloading: boolean,
	firing: boolean,
	lastFireClock: number,
	lastAim: Vector3,
	sprayIndex: number, -- fractional during recovery; floor picks the pattern row
	reloadThread: thread?,
}

export type WeaponService = {
	_maid: Maid.Maid,
	_states: { [Player]: WeaponState },
	_remotes: Remotes.RemotesApi,
	_movement: MovementAuthority.MovementAuthority,
	Start: (self: WeaponService) -> (),
	Destroy: (self: WeaponService) -> (),
}

local WeaponService = {}
WeaponService.__index = WeaponService

local AIM_RATE_MIN = 1 / 60 -- FireAim cap; shot spacing uses lastFireClock vs RPM
local LOOK_EPS = 1e-4

local function isFiniteNumber(n: unknown): boolean
	return typeof(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end

local function sanitizeLook(payload: any): Vector3?
	if typeof(payload) ~= "Vector3" then
		return nil
	end
	local v = payload :: Vector3
	if not isFiniteNumber(v.X) or not isFiniteNumber(v.Y) or not isFiniteNumber(v.Z) then
		return nil -- NaN or inf breaks Unit and ray math downstream
	end
	if v.Magnitude < LOOK_EPS then
		return nil
	end
	return v.Unit -- Unit here; Raycast below multiplies by GunConfig.MaxRange for length
end

local function findHumanoid(inst: Instance): Humanoid?
	-- ray hits a limb Part; walk parents until we find the character Model
	local current: Instance? = inst
	while current do
		if current:IsA("Model") then
			local humanoid = current:FindFirstChildOfClass("Humanoid")
			if humanoid then
				return humanoid
			end
		end
		current = current.Parent
	end
	return nil
end

local function getEyeOrigin(character: Model): Vector3?
	local head = character:FindFirstChild("Head")
	if head and head:IsA("BasePart") then
		return head.Position -- server Head, not client camera CFrame
	end
	local root = character:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") then
		return root.Position + Vector3.new(0, 1.5, 0) -- R15 edge case: Head missing, eye height off HRP
	end
	return nil
end

local function playOneShotOnPart(part: BasePart, templateName: string, folderName: string)
	local folder = ReplicatedStorage:FindFirstChild(folderName)
	if not folder then
		return
	end
	local template = folder:FindFirstChild(templateName)
	if not template then
		return
	end

	if template:IsA("Sound") then
		local sound = template:Clone()
		sound.Looped = false
		sound.Parent = part
		sound:Play()
		sound.Ended:Once(function()
			sound:Destroy()
		end)
		task.delay(3, function()
			if sound.Parent then
				sound:Destroy()
			end
		end)
		return
	end

	if template:IsA("BasePart") or template:IsA("Model") or template:IsA("Folder") then
		local fx = template:Clone()
		if fx:IsA("BasePart") then
			fx.Anchored = true
			fx.CanCollide = false
			fx.CFrame = part.CFrame
			fx.Parent = Workspace
		elseif fx:IsA("Model") then
			fx:PivotTo(part.CFrame)
			fx.Parent = Workspace
		else
			fx.Parent = part
		end
		task.delay(0.35, function()
			if fx.Parent then
				fx:Destroy()
			end
		end)
	end
end

local IMPACT_MARK_LIFETIME = 18

local function scheduleDestroy(instance: Instance, lifetime: number)
	task.delay(lifetime, function()
		if instance.Parent then
			instance:Destroy()
		end
	end)
end

local function spawnDurableBulletMark(position: Vector3, normal: Vector3): BasePart
	local mark = Instance.new("Part")
	mark.Name = "GunfellBulletMark"
	mark.Anchored = true
	mark.CanCollide = false
	mark.CanQuery = false
	mark.CanTouch = false
	mark.CastShadow = false
	mark.Material = Enum.Material.SmoothPlastic
	mark.Color = Color3.fromRGB(18, 18, 18)
	mark.Size = Vector3.new(0.14, 0.14, 0.05)
	local n = if normal.Magnitude > 1e-4 then normal.Unit else Vector3.yAxis
	mark.CFrame = CFrame.lookAt(position + n * 0.03, position + n)
	mark.Parent = Workspace
	scheduleDestroy(mark, IMPACT_MARK_LIFETIME)
	return mark
end

local function emitCountOf(emitter: ParticleEmitter): number
	local attr = emitter:GetAttribute("EmitCount")
	if typeof(attr) == "number" then
		return attr
	end
	return 8
end

local function tryEmitImpactParticles(parent: Instance, template: Instance)
	if template:IsA("ParticleEmitter") then
		local emitter = template:Clone()
		emitter.Parent = parent
		emitter:Emit(emitCountOf(emitter))
		return
	end
	if template:IsA("Attachment") then
		local att = template:Clone()
		att.Parent = parent
		for _, child in att:GetDescendants() do
			if child:IsA("ParticleEmitter") then
				child:Emit(emitCountOf(child))
			end
		end
		return
	end
	for _, child in template:GetDescendants() do
		if child:IsA("ParticleEmitter") then
			local emitter = child:Clone()
			emitter.Parent = parent
			emitter:Emit(emitCountOf(emitter))
		end
	end
end

local function spawnWorldImpact(position: Vector3, normal: Vector3)
	local mark = spawnDurableBulletMark(position, normal)

	local folder = ReplicatedStorage:FindFirstChild("VFX")
	if not folder then
		return
	end
	local template = folder:FindFirstChild("BulletImpact")
	if not template then
		return
	end

	local cf = mark.CFrame
	if template:IsA("BasePart") then
		local fx = template:Clone()
		fx.Anchored = true
		fx.CanCollide = false
		fx.CanQuery = false
		fx.CanTouch = false
		fx.CFrame = cf
		fx.Parent = Workspace
		scheduleDestroy(fx, IMPACT_MARK_LIFETIME)
		tryEmitImpactParticles(mark, template)
	elseif template:IsA("Model") then
		local fx = template:Clone()
		fx:PivotTo(cf)
		fx.Parent = Workspace
		scheduleDestroy(fx, IMPACT_MARK_LIFETIME)
		tryEmitImpactParticles(mark, template)
	else
		tryEmitImpactParticles(mark, template)
	end
end

function WeaponService.new(movement: MovementAuthority.MovementAuthority): WeaponService
	local self = setmetatable({
		_maid = Maid.new(),
		_states = {} :: { [Player]: WeaponState },
		_remotes = Remotes.WaitFor(),
		_movement = movement,
	}, WeaponService)
	return (self :: any) :: WeaponService
end

function WeaponService:_getState(player: Player): WeaponState
	local state = self._states[player]
	if not state then
		state = {
			mag = GunConfig.MagazineSize,
			reserve = GunConfig.ReserveAmmo,
			reloading = false,
			firing = false,
			lastFireClock = 0,
			lastAim = Vector3.new(0, 0, -1),
			sprayIndex = 0,
			reloadThread = nil,
		}
		self._states[player] = state
	end
	return state
end

function WeaponService:_pushAmmo(player: Player)
	local state = self:_getState(player)
	self._remotes.AmmoUpdated:FireClient(player, state.mag, state.reserve, state.reloading)
end

function WeaponService:_cancelReload(state: WeaponState)
	if state.reloadThread then
		task.cancel(state.reloadThread) -- delayed reload must not run after PlayerRemoving
		state.reloadThread = nil
	end
	state.reloading = false
end

function WeaponService:_beginReload(player: Player)
	local state = self:_getState(player)
	if state.reloading then
		return
	end
	if state.mag >= GunConfig.MagazineSize then
		return
	end
	if state.reserve <= 0 then
		return
	end

	state.firing = false -- reload lock stops Heartbeat from firing mid-swap
	state.reloading = true
	self:_pushAmmo(player)

	state.reloadThread = task.delay(GunConfig.ReloadDuration, function()
		state.reloadThread = nil
		if not self._states[player] then
			return -- player left before the timer finished
		end
		local need = GunConfig.MagazineSize - state.mag
		local take = math.min(need, state.reserve)
		state.mag += take
		state.reserve -= take
		state.reloading = false
		self:_pushAmmo(player)
	end)
end

function WeaponService:_recoverSpray(state: WeaponState, dt: number)
	if state.firing then
		return -- spray index only rolls back while not holding fire
	end
	if state.sprayIndex <= 0 then
		state.sprayIndex = 0
		return
	end
	local elapsed = os.clock() - state.lastFireClock
	if elapsed < GunConfig.Spray.RecoveryDelay then
		return -- brief pause after last shot before index starts falling
	end
	state.sprayIndex = math.max(0, state.sprayIndex - GunConfig.Spray.RecoveryPerSecond * dt) -- keep fractional between rows while easing down
end

function WeaponService:_fireShot(player: Player, state: WeaponState)
	local character = player.Character
	if not character then
		return
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not humanoid or humanoid.Health <= 0 then
		return
	end
	if state.reloading or state.mag <= 0 then
		state.firing = false -- empty mag or reload should not leave firing stuck true
		return
	end

	local origin = getEyeOrigin(character)
	if not origin then
		return
	end

	local look = state.lastAim -- latest sanitized FireStart/FireAim direction, not live camera each frame
	if look.Magnitude < LOOK_EPS then
		return
	end
	look = look.Unit

	local shotIndex = math.floor(state.sprayIndex + 1e-4) -- epsilon avoids float drift picking the wrong row
	shotIndex = math.clamp(shotIndex, 0, SprayPattern.getMaxIndex())
	local move = self._movement:GetCombatMoveState(player) -- move snapshot from MovementAuthority, not the FireAim packet
	local crouching = move.crouching
	local patternScale = SprayPattern.getPatternScale(crouching)
	local idealLook = SprayPattern.applyToLook(look, shotIndex, patternScale) -- deterministic spray from table + crouch scale
	local coneDeg = Inaccuracy.computeConeDegrees(move)
	local sprayedLook = Inaccuracy.applyCone(idealLook, coneDeg) -- Gaussian jitter layered on spray; cone size came from move state above

	state.mag -= 1
	state.lastFireClock = os.clock() -- RPM gate lives here; Heartbeat compares now against this next frame
	state.sprayIndex = math.min(SprayPattern.getMaxIndex(), state.sprayIndex + 1) -- bump before ray so shotIndex in WeaponFired matches the row we just fired
	self:_pushAmmo(player) -- push before Raycast so spamming empty still burns ammo

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { character } -- own character filtered out so muzzle rays don't self-hit
	params.IgnoreWater = true

	local result = Workspace:Raycast(origin, sprayedLook * GunConfig.MaxRange, params) -- MaxRange is the cast length because lastAim was Unit'd upstream
	local hitPos = if result then result.Position else origin + sprayedLook * GunConfig.MaxRange
	local hitNormal = if result then result.Normal else -sprayedLook

	local hitHumanoid: Humanoid? = nil
	local hitgroup = GunConfig.DefaultHitgroup
	if result and result.Instance:IsA("BasePart") then
		local part = result.Instance
		hitHumanoid = findHumanoid(part)
		if hitHumanoid and hitHumanoid ~= humanoid then -- same character Humanoid would be self-damage
			hitgroup = Hitgroups.resolveFromPart(part) -- limb name from whatever Part the ray actually touched
			local damage = Hitgroups.computeDamage(hitgroup)
			hitHumanoid:TakeDamage(damage)
		elseif not hitHumanoid then
			spawnWorldImpact(hitPos, hitNormal) -- world geometry only; no decals parented to characters
		end
	end

	local root = character:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") then
		playOneShotOnPart(root, "Fire", "SFX")
		if hitHumanoid then
			if hitgroup == "Head" then
				playOneShotOnPart(root, "head shot", "SFX")
				local victimModel = hitHumanoid.Parent
				if victimModel and victimModel:IsA("Model") then
					local victimHead = victimModel:FindFirstChild("Head")
					local victimRoot = victimModel:FindFirstChild("HumanoidRootPart")
					if victimHead and victimHead:IsA("BasePart") then
						playOneShotOnPart(victimHead, "head shot", "SFX")
					elseif victimRoot and victimRoot:IsA("BasePart") then
						playOneShotOnPart(victimRoot, "head shot", "SFX")
					end
				end
			else
				playOneShotOnPart(root, "Hit", "SFX")
			end
		end
	end

	self._remotes.WeaponFired:FireClient(player, hitPos, hitHumanoid ~= nil, hitgroup, shotIndex, crouching) -- shotIndex/crouch match what the ray used
	self._remotes.TracerFx:FireAllClients(player, hitPos)

	if state.mag <= 0 then
		state.firing = false
		if state.reserve > 0 then
			self:_beginReload(player) -- auto reload when the last round leaves the mag
		end
	end
end

function WeaponService:Start()
	local remotes = self._remotes
	local fireInterval = 60 / GunConfig.RPM
	local lastAimClock: { [Player]: number } = {}

	-- GiveConnection registers remotes + Heartbeat; Maid:Destroy() drops them all on teardown
	self._maid:GiveConnection(remotes.FireStart.OnServerEvent:Connect(function(player: Player, lookPayload: any)
		if typeof(player) ~= "Instance" or not player:IsA("Player") then -- first arg can be spoofed; bail on garbage
			return
		end
		local look = sanitizeLook(lookPayload)
		if not look then
			return
		end
		local state = self:_getState(player)
		if state.reloading then
			return
		end
		state.lastAim = look
		state.firing = true -- set even when RPM blocks the instant shot; Heartbeat still polls hold-fire
		local now = os.clock()
		if now - state.lastFireClock >= fireInterval then
			self:_fireShot(player, state) -- instant first shot on press; Heartbeat handles hold-fire
		end
	end))

	self._maid:GiveConnection(remotes.FireStop.OnServerEvent:Connect(function(player: Player)
		if typeof(player) ~= "Instance" or not player:IsA("Player") then
			return
		end
		local state = self:_getState(player)
		state.firing = false -- always clear; stuck true blocks _recoverSpray forever
	end))

	self._maid:GiveConnection(remotes.FireAim.OnServerEvent:Connect(function(player: Player, lookPayload: any)
		if typeof(player) ~= "Instance" or not player:IsA("Player") then
			return
		end
		local now = os.clock()
		local last = lastAimClock[player]
		if last and (now - last) < AIM_RATE_MIN then
			return -- aim updates capped separately from RPM
		end
		lastAimClock[player] = now

		local look = sanitizeLook(lookPayload)
		if not look then
			return
		end
		local state = self:_getState(player)
		state.lastAim = look
	end))

	self._maid:GiveConnection(remotes.Reload.OnServerEvent:Connect(function(player: Player)
		if typeof(player) ~= "Instance" or not player:IsA("Player") then
			return
		end
		self:_beginReload(player)
	end))

	self._maid:GiveConnection(RunService.Heartbeat:Connect(function(dt: number)
		-- one callback for all players; per-player task.wait loops drift RPM and spray recovery apart
		local now = os.clock() -- one clock read shared by every player this frame
		for player, state in self._states do
			self:_recoverSpray(state, dt)
			if state.firing and not state.reloading then -- _beginReload clears firing and sets reloading; both must pass here
				if now - state.lastFireClock >= fireInterval then
					self:_fireShot(player, state) -- hold-fire polling; lastFireClock enforces RPM
				end
			end
		end
	end))

	self._maid:GiveConnection(Players.PlayerAdded:Connect(function(player: Player)
		self:_getState(player)
		self:_pushAmmo(player)
	end))

	self._maid:GiveConnection(Players.PlayerRemoving:Connect(function(player: Player)
		local state = self._states[player]
		if state then
			self:_cancelReload(state)
		end
		self._states[player] = nil
		lastAimClock[player] = nil -- per-player maps must not grow across join/leave cycles
	end))

	for _, player in Players:GetPlayers() do
		self:_getState(player)
		self:_pushAmmo(player)
	end
end

function WeaponService:Destroy()
	for _, state in self._states do
		self:_cancelReload(state) -- pending reload threads must die before we wipe state tables
	end
	table.clear(self._states)
	self._maid:Destroy() -- tears down Heartbeat and every remote wired through GiveConnection
end

return WeaponService
