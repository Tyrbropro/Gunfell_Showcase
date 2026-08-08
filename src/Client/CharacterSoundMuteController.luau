--!strict
--[[
	Client: kill RbxCharacterSounds + stock Running/Jumping/etc.
	Local player must not hear default footsteps on Shift walk.
]]

local Players = game:GetService("Players")

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Maid = require(ReplicatedStorage.Shared.Maid)
local CharacterSoundMute = require(ReplicatedStorage.Shared.CharacterSoundMute)

export type CharacterSoundMuteController = {
	_maid: Maid.Maid,
	_characterMaid: Maid.Maid,
	_player: Player,
	Start: (self: CharacterSoundMuteController) -> (),
	Destroy: (self: CharacterSoundMuteController) -> (),
}

local CharacterSoundMuteController = {}
CharacterSoundMuteController.__index = CharacterSoundMuteController

function CharacterSoundMuteController.new(player: Player?): CharacterSoundMuteController
	local self = setmetatable({
		_maid = Maid.new(),
		_characterMaid = Maid.new(),
		_player = player or Players.LocalPlayer,
	}, CharacterSoundMuteController)
	return (self :: any) :: CharacterSoundMuteController
end

function CharacterSoundMuteController:_bindCharacter(character: Model)
	self._characterMaid:DoCleaning()
	CharacterSoundMute.bindCharacter(character, self._characterMaid)
end

function CharacterSoundMuteController:Start()
	CharacterSoundMute.disablePlayerScripts(self._player, self._maid)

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

function CharacterSoundMuteController:Destroy()
	self._maid:Destroy()
end

return CharacterSoundMuteController
