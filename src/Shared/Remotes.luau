--!strict
--[[
	Typed accessors for ReplicatedStorage.Remotes (defined in default.project.json).
	Creates missing remotes at runtime as a safety net (Studio without Rojo sync).
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

export type RemotesApi = {
	UpdateMoveState: RemoteEvent,
	FireStart: RemoteEvent,
	FireStop: RemoteEvent,
	FireAim: RemoteEvent,
	Reload: RemoteEvent,
	WeaponFired: RemoteEvent,
	AmmoUpdated: RemoteEvent,
	TracerFx: RemoteEvent,
	GetFolder: (self: RemotesApi) -> Folder,
}

local Remotes = {}
Remotes.__index = Remotes

local function ensureFolder(): Folder
	local folder = ReplicatedStorage:FindFirstChild("Remotes")
	if folder and folder:IsA("Folder") then
		return folder
	end
	local created = Instance.new("Folder")
	created.Name = "Remotes"
	created.Parent = ReplicatedStorage
	return created
end

local function ensureRemoteEvent(folder: Folder, name: string): RemoteEvent
	local existing = folder:FindFirstChild(name)
	if existing and existing:IsA("RemoteEvent") then
		return existing
	end
	if existing then
		existing:Destroy()
	end
	local remote = Instance.new("RemoteEvent")
	remote.Name = name
	remote.Parent = folder
	return remote
end

function Remotes.WaitFor(): RemotesApi
	local folder = ensureFolder()
	local api = setmetatable({
		UpdateMoveState = ensureRemoteEvent(folder, "UpdateMoveState"),
		FireStart = ensureRemoteEvent(folder, "FireStart"),
		FireStop = ensureRemoteEvent(folder, "FireStop"),
		FireAim = ensureRemoteEvent(folder, "FireAim"),
		Reload = ensureRemoteEvent(folder, "Reload"),
		WeaponFired = ensureRemoteEvent(folder, "WeaponFired"),
		AmmoUpdated = ensureRemoteEvent(folder, "AmmoUpdated"),
		TracerFx = ensureRemoteEvent(folder, "TracerFx"),
		_folder = folder,
	}, Remotes)
	return (api :: any) :: RemotesApi
end

function Remotes:GetFolder(): Folder
	return (self :: any)._folder :: Folder
end

return Remotes
