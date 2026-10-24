--[[
	FallConfig

	Tuning for FallController: the dive pose, trails, camera, speed lines and
	the ground smash when a long fall (off the ladder, off an area's edge)
	lands. Client-side presentation, apart from MOVE_SPEED (steering mid-dive).
]]

local FallConfig = {}

------------------------------------------------------------------------
-- When a fall counts
------------------------------------------------------------------------

-- Studs dropped below the highest point of the current airtime before the
-- fall starts. Comfortably above a jump (~7), so hopping around never flips.
FallConfig.START_DISTANCE = 30

-- ...and the character has to be moving down at least this fast (studs/s).
FallConfig.MIN_FALL_SPEED = 40

-- Max horizontal speed (studs/s) while diving. Whatever sideways speed the
-- fall started with (e.g. the ladder's jump-off push) is clamped to this,
-- keeping its direction, so long falls can't carry players off the map.
FallConfig.MAX_HORIZONTAL_SPEED = 10

-- Steering while diving (studs/s). PlatformStand switches off the Humanoid's
-- own air control, so FallController moves the character at this fixed speed
-- toward the movement input instead. Once the player has steered, letting go
-- stops sideways movement. Not capped by MAX_HORIZONTAL_SPEED.
FallConfig.MOVE_SPEED = 80

------------------------------------------------------------------------
-- Pose (no animations yet - the body is tilted with an AlignOrientation)
------------------------------------------------------------------------

-- Fall start: seconds to tilt from upright to fully head-down.
FallConfig.FLIP_DURATION = 0.35

-- Fall loop: a gentle wobble around head-down so it doesn't look frozen.
FallConfig.WOBBLE_ANGLE = 6 -- degrees either side
FallConfig.WOBBLE_SPEED = 2 -- cycles per second

FallConfig.ALIGN_RESPONSIVENESS = 30

------------------------------------------------------------------------
-- Arm trails
------------------------------------------------------------------------

FallConfig.TRAIL_LIFETIME = 0.3
FallConfig.TRAIL_COLOR = Color3.fromRGB(255, 255, 255)
FallConfig.TRAIL_WIDTH = 0.6 -- studs, the attachment spread along each hand

------------------------------------------------------------------------
-- Camera
------------------------------------------------------------------------

-- Extra camera distance (studs) on top of the player's own zoom while falling,
-- capped at CAMERA_MAX_DISTANCE.
FallConfig.CAMERA_ZOOM_OUT = 15
FallConfig.CAMERA_MAX_DISTANCE = 60
-- Field of view added on top of the current one, for the speed feel.
FallConfig.FOV_BOOST = 15
-- How quickly the camera eases out and back (higher = snappier).
FallConfig.CAMERA_BLEND_SPEED = 4

------------------------------------------------------------------------
-- Anime speed lines
------------------------------------------------------------------------

FallConfig.SPEED_LINES_COUNT = 36
-- Fall speed (studs/s) at which the lines are fully visible; they fade in
-- from MIN_FALL_SPEED up to this.
FallConfig.SPEED_LINES_FULL_SPEED = 220
FallConfig.SPEED_LINES_REFRESH = 0.04 -- seconds between re-scattering the lines
FallConfig.SPEED_LINES_COLOR = Color3.fromRGB(255, 255, 255)

------------------------------------------------------------------------
-- Ground smash
------------------------------------------------------------------------

FallConfig.SMASH_RING_SIZE = 28 -- final shockwave diameter (studs)
FallConfig.SMASH_DURATION = 0.45 -- seconds the shockwave takes to grow and fade
FallConfig.SMASH_DUST_COUNT = 30
FallConfig.SMASH_DEBRIS_COUNT = 8
FallConfig.SMASH_DEBRIS_LIFETIME = 1.5

-- Falls at least this tall get the big camera shake.
FallConfig.BIG_FALL_HEIGHT = 150
FallConfig.SHAKE_SMALL = "HardHit" -- Shared.Packages.CameraShakePresets names
FallConfig.SHAKE_BIG = "Dynamite"
FallConfig.SMASH_SOUND = "GroundSmash" -- SoundService.SFX child

-- Looped for the whole fall (SoundService.SFX child), faded out over
-- WIND_FADE_OUT seconds when it ends.
FallConfig.WIND_SOUND = "wind_loop"
FallConfig.WIND_FADE_OUT = 0.25

return FallConfig
