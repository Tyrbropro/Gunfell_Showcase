--!strict
--[[
	Client entry — FP camera, character AK anims, movement, fire, tracers.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local _GunConfig = require(Shared:WaitForChild("GunConfig"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local FirstPersonCamera = require(script:WaitForChild("FirstPersonCamera"))
local ViewmodelController = require(script:WaitForChild("ViewmodelController"))
local CrosshairGui = require(script:WaitForChild("CrosshairGui"))
local MovementController = require(script:WaitForChild("MovementController"))
local CharacterSoundMuteController = require(script:WaitForChild("CharacterSoundMuteController"))
local AmmoHud = require(script:WaitForChild("AmmoHud"))
local WeaponController = require(script:WaitForChild("WeaponController"))
local CameraPunch = require(script:WaitForChild("CameraPunch"))
local TracerFx = require(script:WaitForChild("TracerFx"))

Remotes.WaitFor()

local stockMute = CharacterSoundMuteController.new()
stockMute:Start()

local fp = FirstPersonCamera.new()
fp:Start()

local crosshair = CrosshairGui.new()
crosshair:Start()

local punch = CameraPunch.new()
punch:Start()

local viewmodel = ViewmodelController.new()
viewmodel:Start()

local movement = MovementController.new()
movement:Start()

local ammoHud = AmmoHud.new()
ammoHud:Start()

local weapon = WeaponController.new(viewmodel, ammoHud, crosshair, punch)
weapon:Start()

local tracers = TracerFx.new()
tracers:Start(function()
	return viewmodel:GetMuzzleWorldCFrame()
end)

print("[Gunfell] Client ready.")