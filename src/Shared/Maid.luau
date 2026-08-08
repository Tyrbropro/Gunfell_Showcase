--!strict
--[[
	Maid / Janitor — tracks connections, Instances, threads, and cleanup callbacks.
	OOP via metatable __index.
]]

export type MaidTask = RBXScriptConnection | Instance | thread | () -> ()

export type Maid = {
	_tasks: { MaidTask },
	Give: (self: Maid, taskItem: MaidTask) -> MaidTask,
	GiveConnection: (self: Maid, connection: RBXScriptConnection) -> RBXScriptConnection,
	Add: (self: Maid, taskItem: MaidTask) -> MaidTask,
	DoCleaning: (self: Maid) -> (),
	Destroy: (self: Maid) -> (),
}

local Maid = {}
Maid.__index = Maid

local function cleanupOne(taskItem: MaidTask)
	local t = typeof(taskItem)
	if t == "RBXScriptConnection" then
		(taskItem :: RBXScriptConnection):Disconnect()
	elseif t == "Instance" then
		(taskItem :: Instance):Destroy()
	elseif t == "thread" then
		local th = taskItem :: thread
		if coroutine.status(th) ~= "dead" then
			task.cancel(th)
		end
	elseif t == "function" then
		(taskItem :: () -> ())()
	end
end

function Maid.new(): Maid
	local self = setmetatable({
		_tasks = {},
	}, Maid)
	return (self :: any) :: Maid
end

function Maid:Give(taskItem: MaidTask): MaidTask
	table.insert(self._tasks, taskItem)
	return taskItem
end

function Maid:Add(taskItem: MaidTask): MaidTask
	return self:Give(taskItem)
end

function Maid:GiveConnection(connection: RBXScriptConnection): RBXScriptConnection
	self:Give(connection)
	return connection
end

function Maid:DoCleaning()
	local tasks = self._tasks
	self._tasks = {}
	for i = #tasks, 1, -1 do
		cleanupOne(tasks[i])
	end
end

function Maid:Destroy()
	self:DoCleaning()
end

return Maid
