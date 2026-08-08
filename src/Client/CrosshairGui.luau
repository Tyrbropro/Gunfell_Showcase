--!strict
--[[
	Center crosshair — bloom only. Always screen center (no positional follow).
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Maid = require(ReplicatedStorage.Shared.Maid)
local GunConfig = require(ReplicatedStorage.Shared.GunConfig)

export type CrosshairGui = {
	_maid: Maid.Maid,
	_gui: ScreenGui?,
	_root: Frame?,
	_arms: { Frame },
	_bloom: number,
	_firing: boolean,
	_lastShotClock: number,
	OnShot: (self: CrosshairGui, sprayIndex: number) -> (),
	SetFiring: (self: CrosshairGui, firing: boolean) -> (),
	Start: (self: CrosshairGui) -> (),
	Destroy: (self: CrosshairGui) -> (),
}

local CrosshairGui = {}
CrosshairGui.__index = CrosshairGui

local CROSS_SIZE = 10
local THICKNESS = 2
local COLOR = Color3.new(1, 1, 1)

local function makeArm(parent: Frame, name: string): Frame
	local arm = Instance.new("Frame")
	arm.Name = name
	arm.BackgroundColor3 = COLOR
	arm.BorderSizePixel = 0
	arm.AnchorPoint = Vector2.new(0.5, 0.5)
	arm.Parent = parent
	return arm
end

function CrosshairGui.new(): CrosshairGui
	local self = setmetatable({
		_maid = Maid.new(),
		_gui = nil :: ScreenGui?,
		_root = nil :: Frame?,
		_arms = {} :: { Frame },
		_bloom = 0,
		_firing = false,
		_lastShotClock = 0,
	}, CrosshairGui)
	return (self :: any) :: CrosshairGui
end

function CrosshairGui:_layout()
	local root = self._root
	if not root or #self._arms < 4 then
		return
	end
	local cfg = GunConfig.Spray
	local gap = cfg.BloomBaseGap + math.clamp(self._bloom, 0, cfg.BloomMaxExtra)
	local half = CROSS_SIZE + gap
	local size = CROSS_SIZE * 2 + gap * 2
	root.Size = UDim2.fromOffset(size, size)
	root.Position = UDim2.fromScale(0.5, 0.5)

	local top, bottom, left, right = self._arms[1], self._arms[2], self._arms[3], self._arms[4]
	top.Size = UDim2.fromOffset(THICKNESS, CROSS_SIZE)
	top.Position = UDim2.fromOffset(half, half - gap - CROSS_SIZE / 2)
	bottom.Size = UDim2.fromOffset(THICKNESS, CROSS_SIZE)
	bottom.Position = UDim2.fromOffset(half, half + gap + CROSS_SIZE / 2)
	left.Size = UDim2.fromOffset(CROSS_SIZE, THICKNESS)
	left.Position = UDim2.fromOffset(half - gap - CROSS_SIZE / 2, half)
	right.Size = UDim2.fromOffset(CROSS_SIZE, THICKNESS)
	right.Position = UDim2.fromOffset(half + gap + CROSS_SIZE / 2, half)
end

function CrosshairGui:OnShot(sprayIndex: number)
	self._lastShotClock = os.clock()
	local cfg = GunConfig.Spray
	local target = (sprayIndex + 1) * cfg.BloomPerShot
	self._bloom = math.clamp(math.max(self._bloom, target), 0, cfg.BloomMaxExtra)
	self:_layout()
end

function CrosshairGui:SetFiring(firing: boolean)
	self._firing = firing
end

function CrosshairGui:Start()
	local player = Players.LocalPlayer
	local playerGui = player:WaitForChild("PlayerGui") :: PlayerGui

	local gui = Instance.new("ScreenGui")
	gui.Name = "CrosshairGui"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.Parent = playerGui
	self._gui = gui
	self._maid:Give(gui)

	local root = Instance.new("Frame")
	root.Name = "Crosshair"
	root.BackgroundTransparency = 1
	root.Position = UDim2.fromScale(0.5, 0.5)
	root.AnchorPoint = Vector2.new(0.5, 0.5)
	root.Parent = gui
	self._root = root

	self._arms = {
		makeArm(root, "Top"),
		makeArm(root, "Bottom"),
		makeArm(root, "Left"),
		makeArm(root, "Right"),
	}

	local dot = Instance.new("Frame")
	dot.Name = "Dot"
	dot.BackgroundColor3 = COLOR
	dot.BorderSizePixel = 0
	dot.Size = UDim2.fromOffset(2, 2)
	dot.Position = UDim2.fromScale(0.5, 0.5)
	dot.AnchorPoint = Vector2.new(0.5, 0.5)
	dot.Parent = root

	self:_layout()

	self._maid:GiveConnection(RunService.RenderStepped:Connect(function(dt: number)
		local cfg = GunConfig.Spray
		if not self._firing then
			local elapsed = os.clock() - self._lastShotClock
			if elapsed >= cfg.RecoveryDelay then
				self._bloom = math.max(0, self._bloom - cfg.BloomRecoverPerSecond * dt)
			end
		end
		self:_layout()
	end))
end

function CrosshairGui:Destroy()
	self._maid:Destroy()
	self._gui = nil
	self._root = nil
	table.clear(self._arms)
end

return CrosshairGui
