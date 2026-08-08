--!strict
--[[
	Deterministic spray helpers. Server hitscan; client punch.
]]

local GunConfig = require(script.Parent.GunConfig)

export type SprayPoint = {
	pitch: number, -- degrees, positive = up
	yaw: number, -- degrees, positive = right
}

local SprayPattern = {}

function SprayPattern.getPoint(shotIndex: number): SprayPoint
	local pattern = GunConfig.Spray.Pattern
	if #pattern == 0 then
		return { pitch = 0, yaw = 0 }
	end
	-- shotIndex is 0-based for the shot about to fire / just fired.
	local i = math.clamp(math.floor(shotIndex) + 1, 1, #pattern)
	local p = pattern[i]
	return { pitch = p.pitch, yaw = p.yaw }
end

--- Step from previous pattern point → current (for camera punch; avoids absolute stacking).
function SprayPattern.getDelta(shotIndex: number): SprayPoint
	local cur = SprayPattern.getPoint(shotIndex)
	if shotIndex <= 0 then
		return cur
	end
	local prev = SprayPattern.getPoint(shotIndex - 1)
	return {
		pitch = cur.pitch - prev.pitch,
		yaw = cur.yaw - prev.yaw,
	}
end

function SprayPattern.getMaxIndex(): number
	return math.max(0, #GunConfig.Spray.Pattern - 1)
end

--- Hitscan / punch scale: standing = PatternScale; crouch = PatternScale * CrouchRecoilMult.
function SprayPattern.getPatternScale(crouching: boolean): number
	local scale = GunConfig.Spray.PatternScale
	if crouching then
		scale *= GunConfig.Spray.CrouchRecoilMult
	end
	return scale
end

--- Apply spray yaw/pitch (degrees) onto a unit look vector.
--- Positive pitch = aim UP on a vertical wall; positive yaw = RIGHT.
--- Optional patternScale overrides GunConfig.Spray.PatternScale (use getPatternScale for crouch).
function SprayPattern.applyToLook(look: Vector3, shotIndex: number, patternScale: number?): Vector3
	if look.Magnitude < 1e-4 then
		return Vector3.new(0, 0, -1)
	end
	local point = SprayPattern.getPoint(shotIndex)
	local scale = if patternScale ~= nil then patternScale else GunConfig.Spray.PatternScale
	local cf = CFrame.lookAt(Vector3.zero, look.Unit)
	-- +pitch raises LookVector (hits climb the wall).
	local sprayed = (cf * CFrame.Angles(math.rad(point.pitch * scale), math.rad(point.yaw * scale), 0)).LookVector
	if sprayed.Magnitude < 1e-4 then
		return look.Unit
	end
	return sprayed.Unit
end

return SprayPattern
