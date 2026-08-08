--!strict
--[[
	Hitgroup helpers — server resolves ray Part → Hitgroup → damage.
	Never trust client-reported limb.
]]

local GunConfig = require(script.Parent.GunConfig)

export type Hitgroup = GunConfig.Hitgroup

local Hitgroups = {}

function Hitgroups.resolveFromPart(part: BasePart): Hitgroup
	local mapped = GunConfig.PartToHitgroup[part.Name]
	if mapped then
		return mapped
	end
	return GunConfig.DefaultHitgroup
end

function Hitgroups.getMultiplier(hitgroup: Hitgroup): number
	return GunConfig.HitgroupMultipliers[hitgroup]
end

function Hitgroups.computeDamage(hitgroup: Hitgroup): number
	-- ArmorFuture not applied this phase.
	return GunConfig.BaseDamage * Hitgroups.getMultiplier(hitgroup)
end

--[[
	FUTURE (ArmorFuture in GunConfig):
	- Helmet may scale Head damage
	- Kevlar may scale ChestStomach
]]

return Hitgroups
