--!strict
--[[
	Mute / strip default Roblox character locomotion sounds.
	Keep Gunfell Walk one-shots (from ReplicatedStorage.SFX.Walk) only.
]]

local Maid = require(script.Parent.Maid)

local STOCK_SOUND_NAMES: { [string]: boolean } = {
	Running = true,
	Jumping = true,
	GettingUp = true,
	FreeFalling = true,
	Landing = true,
	Swimming = true,
	Climbing = true,
}

local CharacterSoundMute = {}

function CharacterSoundMute.isStockLocomotionSound(sound: Sound): boolean
	-- Preserve Gunfell footstep clones (GunfellWalkStep, legacy GunfellWalkSfx, etc.).
	if string.sub(sound.Name, 1, 11) == "GunfellWalk" then
		return false
	end
	return STOCK_SOUND_NAMES[sound.Name] == true
end

function CharacterSoundMute.muteSound(sound: Sound)
	if not CharacterSoundMute.isStockLocomotionSound(sound) then
		return
	end
	sound.Volume = 0
	sound.Playing = false
	pcall(function()
		sound:Stop()
	end)
	sound:Destroy()
end

function CharacterSoundMute.muteCharacter(character: Model)
	local stockScript = character:FindFirstChild("RbxCharacterSounds")
	if stockScript then
		stockScript:Destroy()
	end

	for _, inst in character:GetDescendants() do
		if inst:IsA("Sound") then
			CharacterSoundMute.muteSound(inst)
		elseif inst.Name == "RbxCharacterSounds" and (inst:IsA("LocalScript") or inst:IsA("Script") or inst:IsA("ModuleScript")) then
			inst:Destroy()
		end
	end
end

--- Watch a character and strip stock sounds as they appear. Returns cleanup via Maid.
function CharacterSoundMute.bindCharacter(character: Model, maid: Maid.Maid)
	CharacterSoundMute.muteCharacter(character)
	maid:GiveConnection(character.DescendantAdded:Connect(function(inst: Instance)
		if inst:IsA("Sound") then
			CharacterSoundMute.muteSound(inst)
		elseif inst.Name == "RbxCharacterSounds" then
			task.defer(function()
				if inst.Parent then
					inst:Destroy()
				end
			end)
		end
	end))
end

--- Client: disable PlayerScripts.RbxCharacterSounds so stock loop never starts.
function CharacterSoundMute.disablePlayerScripts(player: Player, maid: Maid.Maid)
	local playerScripts = player:FindFirstChild("PlayerScripts")
	if not playerScripts then
		maid:GiveConnection(player.ChildAdded:Connect(function(child: Instance)
			if child.Name == "PlayerScripts" then
				CharacterSoundMute.disablePlayerScripts(player, maid)
			end
		end))
		return
	end

	local function strip(inst: Instance)
		if inst.Name == "RbxCharacterSounds" then
			inst:Destroy()
		end
	end

	for _, child in playerScripts:GetChildren() do
		strip(child)
	end
	maid:GiveConnection(playerScripts.ChildAdded:Connect(strip))
end

return CharacterSoundMute
