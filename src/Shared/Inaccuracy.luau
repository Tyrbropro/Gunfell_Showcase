--!strict
--[[
	Inaccuracy cone around spray ideal direction (server samples only).
]]

local GunConfig = require(script.Parent.GunConfig)
local MoveTypes = require(script.Parent.MoveTypes)

local Inaccuracy = {}

--- Box-Muller: two independent standard normals (center-biased radius when used as offsets).
local function gaussian2(): (number, number)
	local u1 = math.random()
	local u2 = math.random()
	if u1 < 1e-12 then
		u1 = 1e-12
	end
	local mag = math.sqrt(-2 * math.log(u1))
	local theta = 2 * math.pi * u2
	return mag * math.cos(theta), mag * math.sin(theta)
end

--- Cone radius in degrees from MoveState (speed / stance / air).
function Inaccuracy.computeConeDegrees(move: MoveTypes.MoveState): number
	local cfg = GunConfig.Inaccuracy
	local runSpeed = math.max(GunConfig.Movement.RunSpeed, 1e-3)
	local speedFrac = math.clamp(move.speed / runSpeed, 0, 1.25)
	local degrees: number

	if not move.grounded then
		degrees = cfg.BaseStand * cfg.AirMult + cfg.MoveScale * speedFrac
	else
		degrees = cfg.BaseStand
		if move.crouching then
			degrees *= cfg.CrouchMult
		elseif move.walking then
			degrees *= cfg.WalkMult
		end
		degrees += cfg.MoveScale * speedFrac
	end

	return math.clamp(degrees, 0, cfg.MaxConeDegrees)
end

--- Offset ideal look by a Gaussian sample inside the cone (degrees). Same +pitch=UP convention as spray.
function Inaccuracy.applyCone(idealLook: Vector3, coneDegrees: number): Vector3
	if idealLook.Magnitude < 1e-4 then
		return Vector3.new(0, 0, -1)
	end
	if coneDegrees <= 1e-6 then
		return idealLook.Unit
	end

	local gx, gy = gaussian2()
	-- sigma = cone/2 → most shots well inside cone; hard-clamp radius to coneDegrees.
	local sigma = coneDegrees * 0.5
	local pitchOff = gx * sigma
	local yawOff = gy * sigma
	local mag = math.sqrt(pitchOff * pitchOff + yawOff * yawOff)
	if mag > coneDegrees and mag > 1e-8 then
		local t = coneDegrees / mag
		pitchOff *= t
		yawOff *= t
	end

	local cf = CFrame.lookAt(Vector3.zero, idealLook.Unit)
	local sprayed = (cf * CFrame.Angles(math.rad(pitchOff), math.rad(yawOff), 0)).LookVector
	if sprayed.Magnitude < 1e-4 then
		return idealLook.Unit
	end
	return sprayed.Unit
end

return Inaccuracy
