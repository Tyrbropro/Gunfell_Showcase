--!strict
--[[
	Client → server movement snapshot (wish / stance intent).
	Combat inaccuracy uses server GetCombatMoveState (physics), not payload speed alone.
]]

export type MoveState = {
	speed: number,
	grounded: boolean,
	crouching: boolean,
	wishSpeed: number,
	wishX: number,
	wishZ: number,
	--- Shift held. Speed uses WalkSpeed only when not crouching (Ctrl overrides).
	walking: boolean,
}

local MoveTypes = {}

function MoveTypes.createEmpty(): MoveState
	return {
		speed = 0,
		grounded = true,
		crouching = false,
		wishSpeed = 0,
		wishX = 0,
		wishZ = 0,
		walking = false,
	}
end

return MoveTypes
