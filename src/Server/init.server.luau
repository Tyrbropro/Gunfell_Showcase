--!strict
--[[
	Server entry — movement authority, character AK attach, weapon hitscan.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local _GunConfig = require(Shared:WaitForChild("GunConfig"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local MovementAuthority = require(script:WaitForChild("MovementAuthority"))
local WeaponService = require(script:WaitForChild("WeaponService"))
local CharacterGunService = require(script:WaitForChild("CharacterGunService"))

Remotes.WaitFor()

local authority = MovementAuthority.new()
authority:Start()

local characterGuns = CharacterGunService.new()
characterGuns:Start()

local weapons = WeaponService.new(authority)
weapons:Start()

print("[Gunfell] Server ready.")
