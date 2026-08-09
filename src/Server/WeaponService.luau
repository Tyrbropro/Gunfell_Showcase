-- Discord: tyrbropro | Roblox: Maximcka09
--!strict
--[[
	WeaponService is the server-side AK hitscan authority for this showcase.

	Clients only get to say they started/stopped firing, reloaded, or send a look
	Vector3. Mag, reserve, spray index, ray origin, hit part, hitgroup, and damage
	are decided here. If the client claims "I hit their head for 144" we ignore it;
	we only care about what our own ray and Part map say.

	This is a simple metatable class (WeaponService.__index). Each Player gets a
	WeaponState with ammo, reload lock, firing flag, lastAim, and sprayIndex so
	that clock lives on the server and remotes cannot forge it past intent checks.

	Look vectors go through sanitizeLook, FireAim is capped around 60 Hz, and shot
	spacing is gated by lastFireClock against RPM so spamming remotes cannot break
	cadence. Rays start from server Head/HRP (getEyeOrigin), not a client camera.
	Inaccuracy uses MovementAuthority's combat snapshot (physics stance/speed), not
	whatever speed the client felt like reporting. Hits come from Workspace:Raycast,
	then Part name to hitgroup to TakeDamage.

	Every remote and the Heartbeat sit on a Maid. On leave we cancel pending reload
	threads and clear maps; Destroy cancels reloads, wipes state, then Maid:Destroy
	so connections do not linger after the service is gone.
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
	-- 0-based spray row; can be fractional while recovering (floor picks the entry).
	sprayIndex: number,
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

-- FireAim only. Actual shot spacing is lastFireClock vs 60/RPM.
local AIM_RATE_MIN = 1 / 60
local LOOK_EPS = 1e-4

local function isFiniteNumber(n: unknown): boolean
	-- NaN is the only value that fails n == n; also strip ±inf before Unit.
	return typeof(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end

--[[
	Remote look comes in as "any". We only accept a real Vector3 with finite axes;
	NaN/inf will wreck Unit and ray math so those packets die here. Zero-length is
	useless too. Everything that passes gets forced to .Unit because the cast is
	direction * MaxRange. Without that, someone could ship a huge magnitude and
	effectively stretch the ray past GunConfig.MaxRange. After Unit, range is only
	whatever the server config says.
]]
local function sanitizeLook(payload: any): Vector3?
	if typeof(payload) ~= "Vector3" then
		return nil
	end
	local v = payload :: Vector3
	if not isFiniteNumber(v.X) or not isFiniteNumber(v.Y) or not isFiniteNumber(v.Z) then
		return nil
	end
	if v.Magnitude < LOOK_EPS then
		return nil
	end
	return v.Unit
end

local function findHumanoid(inst: Instance): Humanoid?
	-- Walk up from the hit Part until we find a character Humanoid (if any).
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

--[[
	Ray origin is taken from the server copy of the character (Head, or HRP with a
	fixed eye offset). We do not take a camera CFrame or an origin from the remote.
	If you trust the client's eye position they can plant it inside geometry or past
	cover and shoot through walls while still sending a normal look vector. Aim
	direction is still client-informed after sanitizeLook; the start point is not.
	Slight FP mismatch is fine compared to wallbang origins.
]]
local function getEyeOrigin(character: Model): Vector3?
	local head = character:FindFirstChild("Head")
	if head and head:IsA("BasePart") then
		return head.Position
	end
	local root = character:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") then
		return root.Position + Vector3.new(0, 1.5, 0)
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
		-- Ended can miss if the Part dies mid-play; delay is the cleanup backstop.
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

local IMPACT_MARK_LIFETIME = 18 -- long enough to read a full-mag spray on a wall

local function scheduleDestroy(instance: Instance, lifetime: number)
	task.delay(lifetime, function()
		if instance.Parent then
			instance:Destroy()
		end
	end)
end

--[[
	Thin mark seated with CFrame.lookAt along the hit normal, nudged out a hair so
	it does not z-fight. Lives in Workspace, never parented to a character or Dummy
	(those would leave stuck decals). CanQuery off so our own marks do not eat rays.
]]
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
	-- Particles alone vanish; the durable mark is what makes the spray readable.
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
		-- Combat move from server physics feeds cone size and crouch spray scale.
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
	-- HUD mirrors server mag; client never writes ammo back.
	local state = self:_getState(player)
	self._remotes.AmmoUpdated:FireClient(player, state.mag, state.reserve, state.reloading)
end

function WeaponService:_cancelReload(state: WeaponState)
	-- Kill the delayed reload before we drop Player state, or it can write after leave.
	if state.reloadThread then
		task.cancel(state.reloadThread)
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

	state.firing = false
	state.reloading = true
	self:_pushAmmo(player)

	state.reloadThread = task.delay(GunConfig.ReloadDuration, function()
		state.reloadThread = nil
		if not self._states[player] then
			return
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
	-- Hold fire = no recovery. After RecoveryDelay we roll sprayIndex down with dt.
	if state.firing then
		return
	end
	if state.sprayIndex <= 0 then
		state.sprayIndex = 0
		return
	end
	local elapsed = os.clock() - state.lastFireClock
	if elapsed < GunConfig.Spray.RecoveryDelay then
		return
	end
	state.sprayIndex = math.max(0, state.sprayIndex - GunConfig.Spray.RecoveryPerSecond * dt)
end

--[[
	One server bullet. The client does not get to dictate hits.

	We validate the shooter (alive, not reloading, mag left, usable origin/aim), then
	build aim: floor(sprayIndex) into the deterministic spray table (crouch scales it
	via GetCombatMoveState), then layer server-only Gaussian cone inaccuracy so the
	client cannot shrink spread by lying. Mag and sprayIndex update before the ray so
	empty probes still cost ammo. Raycast from eye along sprayedLook * MaxRange with
	self excluded. If we hit another Humanoid's Part we map Part.Name to hitgroup and
	TakeDamage here; no limb argument from the client. World hits get impact FX;
	characters/Dummy do not get lasting marks stuck on them. WeaponFired / TracerFx
	are just cosmetics mirroring this result for punch, bloom, and tracers.
]]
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
		state.firing = false
		return
	end

	local origin = getEyeOrigin(character)
	if not origin then
		return
	end

	local look = state.lastAim
	if look.Magnitude < LOOK_EPS then
		return
	end
	look = look.Unit

	local shotIndex = math.floor(state.sprayIndex + 1e-4)
	shotIndex = math.clamp(shotIndex, 0, SprayPattern.getMaxIndex())
	local move = self._movement:GetCombatMoveState(player)
	local crouching = move.crouching
	local patternScale = SprayPattern.getPatternScale(crouching)
	local idealLook = SprayPattern.applyToLook(look, shotIndex, patternScale)
	local coneDeg = Inaccuracy.computeConeDegrees(move)
	local sprayedLook = Inaccuracy.applyCone(idealLook, coneDeg)

	state.mag -= 1
	state.lastFireClock = os.clock()
	state.sprayIndex = math.min(SprayPattern.getMaxIndex(), state.sprayIndex + 1)
	self:_pushAmmo(player)

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { character }
	params.IgnoreWater = true

	local result = Workspace:Raycast(origin, sprayedLook * GunConfig.MaxRange, params)
	local hitPos = if result then result.Position else origin + sprayedLook * GunConfig.MaxRange
	local hitNormal = if result then result.Normal else -sprayedLook

	local hitHumanoid: Humanoid? = nil
	local hitgroup = GunConfig.DefaultHitgroup
	if result and result.Instance:IsA("BasePart") then
		local part = result.Instance
		hitHumanoid = findHumanoid(part)
		if hitHumanoid and hitHumanoid ~= humanoid then
			hitgroup = Hitgroups.resolveFromPart(part)
			local damage = Hitgroups.computeDamage(hitgroup)
			hitHumanoid:TakeDamage(damage)
		elseif not hitHumanoid then
			spawnWorldImpact(hitPos, hitNormal)
		end
	end

	local root = character:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") then
		playOneShotOnPart(root, "Fire", "SFX")
		if hitHumanoid then
			if hitgroup == "Head" then
				-- Play on shooter and victim so both hear it even at long range.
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

	-- Punch/bloom must use the same shotIndex/crouch the ray already used.
	self._remotes.WeaponFired:FireClient(player, hitPos, hitHumanoid ~= nil, hitgroup, shotIndex, crouching)
	self._remotes.TracerFx:FireAllClients(player, hitPos)

	if state.mag <= 0 then
		state.firing = false
		if state.reserve > 0 then
			self:_beginReload(player)
		end
	end
end

function WeaponService:Start()
	local remotes = self._remotes
	local fireInterval = 60 / GunConfig.RPM
	local lastAimClock: { [Player]: number } = {}

	self._maid:GiveConnection(remotes.FireStart.OnServerEvent:Connect(function(player: Player, lookPayload: any)
		if typeof(player) ~= "Instance" or not player:IsA("Player") then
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
		state.firing = true
		-- First shot on press when RPM allows; hold is handled on Heartbeat.
		local now = os.clock()
		if now - state.lastFireClock >= fireInterval then
			self:_fireShot(player, state)
		end
	end))

	self._maid:GiveConnection(remotes.FireStop.OnServerEvent:Connect(function(player: Player)
		if typeof(player) ~= "Instance" or not player:IsA("Player") then
			return
		end
		-- Idempotent on purpose: stuck firing=true permanently blocks spray recovery.
		local state = self:_getState(player)
		state.firing = false
	end))

	self._maid:GiveConnection(remotes.FireAim.OnServerEvent:Connect(function(player: Player, lookPayload: any)
		if typeof(player) ~= "Instance" or not player:IsA("Player") then
			return
		end
		local now = os.clock()
		local last = lastAimClock[player]
		if last and (now - last) < AIM_RATE_MIN then
			return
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

	--[[
		One Heartbeat drives full-auto and spray recovery for everyone.

		Per-player while/task.wait loops mean N extra resume points, more jitter, and
		a thread table to babysit on Destroy. Here we pay one scheduler callback per
		frame, walk _states, and share the same now/dt so RPM gates and recovery steps
		do not drift apart between shooters. Maid owns the single connection so teardown
		is one Disconnect. lastFireClock still enforces RPM; this loop only polls who
		is holding fire.
	]]
	self._maid:GiveConnection(RunService.Heartbeat:Connect(function(dt: number)
		local now = os.clock()
		for player, state in self._states do
			self:_recoverSpray(state, dt)
			if state.firing and not state.reloading then
				if now - state.lastFireClock >= fireInterval then
					self:_fireShot(player, state)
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
		-- Do not let Player-keyed tables grow forever across join/leave.
		self._states[player] = nil
		lastAimClock[player] = nil
	end))

	for _, player in Players:GetPlayers() do
		self:_getState(player)
		self:_pushAmmo(player)
	end
end

function WeaponService:Destroy()
	for _, state in self._states do
		self:_cancelReload(state)
	end
	table.clear(self._states)
	-- Remotes + Heartbeat come down with the Maid.
	self._maid:Destroy()
end

return WeaponService
