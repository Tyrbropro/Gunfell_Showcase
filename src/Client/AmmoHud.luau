--!strict
--[[
	Minimal mag / reserve HUD. Values come from server AmmoUpdated only.
]]

local Players = game:GetService("Players")

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Maid = require(ReplicatedStorage.Shared.Maid)
local GunConfig = require(ReplicatedStorage.Shared.GunConfig)

export type AmmoHud = {
	_maid: Maid.Maid,
	_label: TextLabel?,
	SetAmmo: (self: AmmoHud, mag: number, reserve: number, reloading: boolean) -> (),
	Start: (self: AmmoHud) -> (),
	Destroy: (self: AmmoHud) -> (),
}

local AmmoHud = {}
AmmoHud.__index = AmmoHud

function AmmoHud.new(): AmmoHud
	local self = setmetatable({
		_maid = Maid.new(),
		_label = nil :: TextLabel?,
	}, AmmoHud)
	return (self :: any) :: AmmoHud
end

function AmmoHud:SetAmmo(mag: number, reserve: number, reloading: boolean)
	local label = self._label
	if not label then
		return
	end
	if reloading then
		label.Text = string.format("RELOAD  %d / %d", mag, reserve)
	else
		label.Text = string.format("%d / %d", mag, reserve)
	end
end

function AmmoHud:Start()
	local player = Players.LocalPlayer
	local playerGui = player:WaitForChild("PlayerGui") :: PlayerGui

	local gui = Instance.new("ScreenGui")
	gui.Name = "AmmoHud"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.Parent = playerGui
	self._maid:Give(gui)

	local label = Instance.new("TextLabel")
	label.Name = "Ammo"
	label.BackgroundTransparency = 1
	label.AnchorPoint = Vector2.new(1, 1)
	label.Position = UDim2.new(1, -24, 1, -24)
	label.Size = UDim2.fromOffset(220, 36)
	label.Font = Enum.Font.GothamBold
	label.TextSize = 22
	label.TextColor3 = Color3.new(1, 1, 1)
	label.TextStrokeTransparency = 0.5
	label.TextXAlignment = Enum.TextXAlignment.Right
	label.Text = string.format("%d / %d", GunConfig.MagazineSize, GunConfig.ReserveAmmo)
	label.Parent = gui
	self._label = label
end

function AmmoHud:Destroy()
	self._maid:Destroy()
	self._label = nil
end

return AmmoHud
