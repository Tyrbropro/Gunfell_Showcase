--!strict
--[[
	CS2-like flying tracer streak — short Neon rod that travels muzzle → hitPos.
	Code-only (no ReplicatedStorage.VFX.Tracer). Workspace only; never on players/Dummy.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Maid = require(ReplicatedStorage.Shared.Maid)
local Remotes = require(ReplicatedStorage.Shared.Remotes)

export type TracerFx = {
	_maid: Maid.Maid,
	_getLocalMuzzle: (() -> CFrame?)?,
	_shotCountByPlayer: { [Player]: number },
	_liveCleanups: { [() -> ()]: boolean },
	Start: (self: TracerFx, getLocalMuzzle: (() -> CFrame?)?) -> (),
	Destroy: (self: TracerFx) -> (),
}

local TracerFx = {}
TracerFx.__index = TracerFx

local GUN_CHILD_NAME = "Model"
local TRACER_SPEED = 600 -- PLACEHOLDER: slower = longer on screen (~0.15–0.25s to typical wall)
local THICKNESS = 0.09 -- PLACEHOLDER: thin readable streak
local MIN_DURATION = 0.12 -- PLACEHOLDER: close shots still visible
local SHOTS_PER_TRACER = 1 -- Showcase: every shot. CS rifles often ~3 — raise for that clutter.
local warnedNoMuzzle = false

local function resolveCharacterMuzzle(character: Model?): Vector3?
	if not character then
		return nil
	end
	local gun = character:FindFirstChild(GUN_CHILD_NAME)
	if gun and gun:IsA("Model") then
		local frontSight = gun:FindFirstChild("Front Sight", true)
		if frontSight and frontSight:IsA("BasePart") then
			local att = frontSight:FindFirstChildWhichIsA("Attachment")
			if att then
				return att.WorldPosition
			end
			return frontSight.Position
		end
		local muzzleAtt = gun:FindFirstChild("Muzzle", true)
		if muzzleAtt and muzzleAtt:IsA("Attachment") then
			return muzzleAtt.WorldPosition
		end
	end
	local head = character:FindFirstChild("Head")
	if head and head:IsA("BasePart") then
		return head.Position
	end
	return nil
end

local function streakLengthForDist(dist: number): number
	return math.clamp(dist * 0.28, 5, 12)
end

function TracerFx.new(): TracerFx
	local self = setmetatable({
		_maid = Maid.new(),
		_getLocalMuzzle = nil :: (() -> CFrame?)?,
		_shotCountByPlayer = {} :: { [Player]: number },
		_liveCleanups = {} :: { [() -> ()]: boolean },
	}, TracerFx)
	return (self :: any) :: TracerFx
end

--- Short Neon streak flying along from→to at constant speed (not a full-distance laser).
function TracerFx:PlayStreak(from: Vector3, to: Vector3)
	local delta = to - from
	local dist = delta.Magnitude
	if dist < 0.5 then
		return
	end

	local dir = delta.Unit
	local length = streakLengthForDist(dist)
	local duration = math.max(dist / TRACER_SPEED, MIN_DURATION)

	local streak = Instance.new("Part")
	streak.Name = "GunfellTracer"
	streak.Anchored = true
	streak.CanCollide = false
	streak.CanQuery = false
	streak.CanTouch = false
	streak.CastShadow = false
	streak.Material = Enum.Material.Neon
	streak.Color = Color3.fromRGB(255, 210, 120)
	streak.Transparency = 0.2
	streak.Size = Vector3.new(THICKNESS, THICKNESS, length)
	streak.CFrame = CFrame.lookAt(from - dir * (length * 0.5), from + dir)
	streak.Parent = Workspace

	local elapsed = 0
	local conn: RBXScriptConnection? = nil
	local cleaned = false

	local cleanup: () -> ()
	cleanup = function()
		if cleaned then
			return
		end
		cleaned = true
		self._liveCleanups[cleanup] = nil
		if conn then
			conn:Disconnect()
			conn = nil
		end
		if streak.Parent then
			streak:Destroy()
		end
	end
	self._liveCleanups[cleanup] = true

	conn = RunService.Heartbeat:Connect(function(dt: number)
		elapsed += dt
		local alpha = math.clamp(elapsed / duration, 0, 1)
		local tip = from:Lerp(to, alpha)
		streak.CFrame = CFrame.lookAt(tip - dir * (length * 0.5), tip + dir)
		if alpha >= 1 then
			cleanup()
		end
	end)
end

function TracerFx:Start(getLocalMuzzle: (() -> CFrame?)?)
	self._getLocalMuzzle = getLocalMuzzle
	local remotes = Remotes.WaitFor()

	self._maid:GiveConnection(Players.PlayerRemoving:Connect(function(player: Player)
		self._shotCountByPlayer[player] = nil
	end))

	self._maid:GiveConnection(remotes.TracerFx.OnClientEvent:Connect(function(shooter: any, hitPos: any)
		if typeof(hitPos) ~= "Vector3" then
			return
		end
		if typeof(shooter) ~= "Instance" or not shooter:IsA("Player") then
			return
		end

		local count = (self._shotCountByPlayer[shooter] or 0) + 1
		self._shotCountByPlayer[shooter] = count
		if count % SHOTS_PER_TRACER ~= 0 then
			return
		end

		local from: Vector3? = nil
		if shooter == Players.LocalPlayer and self._getLocalMuzzle then
			local cf = self._getLocalMuzzle()
			if cf then
				from = cf.Position
			end
		end
		if not from then
			from = resolveCharacterMuzzle(shooter.Character)
		end
		if not from then
			if not warnedNoMuzzle then
				warnedNoMuzzle = true
				warn("[Tracer] muzzle nil — Front Sight / GetMuzzleWorldCFrame missing; no tracer.")
			end
			return
		end

		self:PlayStreak(from, hitPos :: Vector3)
	end))
end

function TracerFx:Destroy()
	for cleanup in self._liveCleanups do
		cleanup()
	end
	table.clear(self._liveCleanups)
	table.clear(self._shotCountByPlayer)
	self._maid:Destroy()
end

return TracerFx
