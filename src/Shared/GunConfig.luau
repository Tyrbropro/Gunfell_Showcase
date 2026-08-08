--!strict
--[[
	Shared showcase tuning for Gunfell AK demo.
	Showcase-tuned; ask before changing combat/movement numbers (Pattern, PatternScale, RPM,
	BaseDamage, hitgroups, movement speeds).
]]

export type Hitgroup = "Head" | "ChestStomach" | "Arms" | "Legs"

export type HitgroupMultipliers = {
	Head: number,
	ChestStomach: number,
	Arms: number,
	Legs: number,
}

export type PartToHitgroupMap = { [string]: Hitgroup }

export type MovementConfig = {
	RunSpeed: number,
	WalkSpeed: number,
	--- Unused (Ctrl overrides Shift; no middle crouch-walk speed).
	CrouchWalkSpeed: number,
	CrouchSpeed: number,
	Accelerate: number,
	AirAccelerate: number,
	Friction: number,
	StopSpeed: number,
	MaxAirWishSpeed: number,
	GroundSnapEpsilon: number,
	SpeedSlack: number,
	MoveStateSendRateHz: number,
	CrouchLerpTime: number,
	CrouchHipDrop: number,
	CrouchCameraY: number,
	FootstepStartSpeedRun: number,
	FootstepStopSpeedRun: number,
	FootstepStartSpeedCrouch: number,
	FootstepStopSpeedCrouch: number,
	FootstepFirstStepDistance: number,
	FootstepAlignDot: number,
	FootstepCounterStrafeDot: number,
	WalkSilentSlack: number,
	StanceMuteHoldTime: number,
	WalkSfxVolumeRun: number,
	WalkSfxVolumeWalkMult: number,
	WalkSfxVolumeCrouchMult: number,
	WalkSfxRollOffRun: number,
	WalkSfxRollOffWalk: number,
	WalkSfxVolumeSilent: number,
}

export type ViewmodelConfig = {
	--- Legacy camera-viewmodel offset (unused; gun is character.Model).
	Offset: CFrame,
	ModelFix: CFrame,
	Scale: number,
	MuzzleLocalOffset: CFrame,
}

export type AnimIds = {
	Idle: string,
	Equip: string,
	Reload: string,
	Fire: string,
}

export type SprayPoint = {
	pitch: number,
	yaw: number,
}

export type SprayConfig = {
	Pattern: { SprayPoint },
	PatternScale: number,
	CrouchRecoilMult: number,
	RecoveryDelay: number,
	RecoveryPerSecond: number,
	PunchScale: number,
	PunchDecayPerSecond: number,
	SnapFollowRate: number,
	ImpulsePitchDeg: number,
	ImpulseYawDeg: number,
	ShakeDecayPerSecond: number,
	RollAmpDeg: number,
	BloomBaseGap: number,
	BloomPerShot: number,
	BloomMaxExtra: number,
	BloomRecoverPerSecond: number,
	CrosshairFollowScale: number,
	CrosshairFollowSmooth: number,
	CrosshairPxPerDegree: number,
}

export type InaccuracyConfig = {
	BaseStand: number,
	MoveScale: number,
	CrouchMult: number,
	AirMult: number,
	WalkMult: number,
	MaxConeDegrees: number,
}

export type GunConfigType = {
	MagazineSize: number,
	ReserveAmmo: number,
	RPM: number,
	BaseDamage: number,
	MaxRange: number,
	ReloadDuration: number,
	Anims: AnimIds,
	HitgroupMultipliers: HitgroupMultipliers,
	PartToHitgroup: PartToHitgroupMap,
	DefaultHitgroup: Hitgroup,
	Movement: MovementConfig,
	Viewmodel: ViewmodelConfig,
	Spray: SprayConfig,
	Inaccuracy: InaccuracyConfig,
	ArmorFuture: {
		Enabled: boolean,
		HelmetHeadMultiplier: number,
		KevlarChestStomachMultiplier: number,
		Notes: string,
	},
}

local GunConfig: GunConfigType = {
	MagazineSize = 30,
	ReserveAmmo = 90,
	RPM = 600,
	BaseDamage = 36,
	MaxRange = 500,
	ReloadDuration = 2.5,

	Anims = {
		Idle = "rbxassetid://100057100436789",
		Equip = "rbxassetid://109670316566085",
		Reload = "rbxassetid://86705999350421",
		Fire = "rbxassetid://88017433107823",
	},

	HitgroupMultipliers = {
		Head = 4.0,
		ChestStomach = 1.0,
		Arms = 0.85,
		Legs = 0.75,
	},

	-- Server resolves ray Part → hitgroup (never trust client limb).
	PartToHitgroup = {
		Head = "Head",
		HeadScale = "Head",

		UpperTorso = "ChestStomach",
		LowerTorso = "ChestStomach",
		Torso = "ChestStomach",
		HumanoidRootPart = "ChestStomach",

		LeftUpperArm = "Arms",
		LeftLowerArm = "Arms",
		LeftHand = "Arms",
		RightUpperArm = "Arms",
		RightLowerArm = "Arms",
		RightHand = "Arms",
		["Left Arm"] = "Arms",
		["Right Arm"] = "Arms",

		LeftUpperLeg = "Legs",
		LeftLowerLeg = "Legs",
		LeftFoot = "Legs",
		RightUpperLeg = "Legs",
		RightLowerLeg = "Legs",
		RightFoot = "Legs",
		["Left Leg"] = "Legs",
		["Right Leg"] = "Legs",
	},

	DefaultHitgroup = "ChestStomach",

	Movement = {
		-- Walk (Shift) > Crouch (Ctrl); Ctrl overrides Shift.
		RunSpeed = 23,
		WalkSpeed = 16,
		CrouchWalkSpeed = 0,
		CrouchSpeed = 13,
		Accelerate = 45,
		AirAccelerate = 1.2,
		Friction = 8,
		StopSpeed = 2.5,
		MaxAirWishSpeed = 2.5,
		GroundSnapEpsilon = 2.5,
		SpeedSlack = 1.15,
		MoveStateSendRateHz = 20,
		CrouchLerpTime = 0.15,
		CrouchHipDrop = 1.25,
		CrouchCameraY = -1,
		FootstepStartSpeedRun = 9.5,
		FootstepStopSpeedRun = 3.5,
		FootstepStartSpeedCrouch = 3.5,
		FootstepStopSpeedCrouch = 1.25,
		FootstepFirstStepDistance = 2.5,
		FootstepAlignDot = 0.5,
		FootstepCounterStrafeDot = 0.2,
		WalkSilentSlack = 1.08,
		StanceMuteHoldTime = 0.32,
		WalkSfxVolumeRun = 0.55,
		WalkSfxVolumeWalkMult = 0.37,
		WalkSfxVolumeCrouchMult = 0.5,
		WalkSfxRollOffRun = 80,
		WalkSfxRollOffWalk = 40,
		WalkSfxVolumeSilent = 0,
	},

	Viewmodel = {
		-- Legacy camera viewmodel (unused; gun is character.Model + anim Motor6Ds).
		Offset = CFrame.new(0.95, -0.9, -1.25)
			* CFrame.Angles(math.rad(3), math.rad(-28), math.rad(11)),
		ModelFix = CFrame.Angles(0, math.rad(-90), 0),
		Scale = 1.12,
		MuzzleLocalOffset = CFrame.new(0, 0.05, -1.35),
	},

	-- Spray shape from user CS2-reference coords (degrees, max pitch ≈ 4.5). Scale separately.
	Spray = {
		PatternScale = 1.33,
		CrouchRecoilMult = 0.769, -- ≈ 1/1.3
		RecoveryDelay = 0.1,
		RecoveryPerSecond = 60,
		PunchScale = 0.665, -- = PatternScale/2
		PunchDecayPerSecond = 8,
		SnapFollowRate = 95,
		ImpulsePitchDeg = 0.50,
		ImpulseYawDeg = 0.28,
		ShakeDecayPerSecond = 28,
		RollAmpDeg = 0.40,
		BloomBaseGap = 4,
		BloomPerShot = 1.0,
		BloomMaxExtra = 26,
		BloomRecoverPerSecond = 22,
		CrosshairFollowScale = 0,
		CrosshairFollowSmooth = 16,
		CrosshairPxPerDegree = 0,
		-- pitch UP, yaw RIGHT. Shot 1..30.
		Pattern = {
			{ pitch = 0.000, yaw = 0.000 }, -- 1 start
			{ pitch = 0.208, yaw = 0.108 }, -- 2
			{ pitch = 0.413, yaw = 0.033 }, -- 3
			{ pitch = 0.875, yaw = 0.023 }, -- 4
			{ pitch = 1.514, yaw = 0.071 }, -- 5
			{ pitch = 2.170, yaw = 0.001 }, -- 6
			{ pitch = 2.769, yaw = -0.251 }, -- 7
			{ pitch = 3.287, yaw = -0.451 }, -- 8
			{ pitch = 3.671, yaw = -0.566 }, -- 9
			{ pitch = 3.883, yaw = -0.040 }, -- 10
			{ pitch = 3.817, yaw = 0.783 }, -- 11
			{ pitch = 3.942, yaw = 1.033 }, -- 12
			{ pitch = 4.105, yaw = 0.899 }, -- 13
			{ pitch = 4.081, yaw = 1.301 }, -- 14
			{ pitch = 3.992, yaw = 1.726 }, -- 15
			{ pitch = 4.092, yaw = 1.551 }, -- 16
			{ pitch = 4.191, yaw = 0.806 }, -- 17
			{ pitch = 4.322, yaw = 0.396 }, -- 18
			{ pitch = 4.416, yaw = 0.018 }, -- 19
			{ pitch = 4.368, yaw = -0.596 }, -- 20
			{ pitch = 4.227, yaw = -1.026 }, -- 21
			{ pitch = 4.254, yaw = -0.708 }, -- 22
			{ pitch = 4.318, yaw = -0.754 }, -- 23
			{ pitch = 4.431, yaw = -0.581 }, -- 24
			{ pitch = 4.491, yaw = -0.563 }, -- 25
			{ pitch = 4.442, yaw = -0.911 }, -- 26
			{ pitch = 4.479, yaw = -0.880 }, -- 27
			{ pitch = 4.500, yaw = -0.353 }, -- 28
			{ pitch = 4.361, yaw = 0.443 }, -- 29
			{ pitch = 4.090, yaw = 1.232 }, -- 30
		},
	},

	Inaccuracy = {
		BaseStand = 0.12,
		MoveScale = 2.8,
		CrouchMult = 0.7,
		AirMult = 40.0,
		WalkMult = 0.5,
		MaxConeDegrees = 15.0,
	},

	-- FUTURE: optional helmet/armor absorption (disabled).
	ArmorFuture = {
		Enabled = false,
		HelmetHeadMultiplier = 0.5,
		KevlarChestStomachMultiplier = 0.65,
		Notes = "Optional post-hitgroup armor; not wired.",
	},
}

return GunConfig
