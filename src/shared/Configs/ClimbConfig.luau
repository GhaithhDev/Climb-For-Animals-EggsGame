local ClimbConfig = {}

-- Multiplier on the Speed-stat climb curve (WalkSpeedConfig.ComputeClimbSpeed);
-- the result is what Humanoid.WalkSpeed is set to while climbing.
ClimbConfig.ClimbSpeedModifier = 1.5
-- Sideways movement on the ladder: this fraction of the vertical climb speed,
-- but never faster than MaxSidewaysSpeed (studs/s). The cap is what matters at
-- high Speed stats - the ladder is ~31 studs wide.
ClimbConfig.SidewaysSpeedModifier = 0.5
ClimbConfig.MaxSidewaysSpeed = 60
ClimbConfig.ClimbAnimationSpeed = 1 -- playback speed of the Climb animation while moving on the wall
ClimbConfig.ClimbMaxLeanAngle = 45 -- cap (degrees) on how far the character rolls toward its direction of travel
ClimbConfig.ClimbHitbox = Vector3.new(2,4,4)
ClimbConfig.ToggleClimbCooldown = .2
ClimbConfig.JumpOffVelocity = Vector3.new(0, 35, 25) -- Y = upward boost, Z = push away from the wall when jumping off

-- How long after a forced exit (a teleport, the night pull-back) ClimbController is
-- barred from re-grabbing the ladder it is still standing next to. Has to outlast the
-- server's grace plus the PivotTo actually landing, or CheckHitbox just re-climbs -
-- ToggleClimbCooldown can't cover this, it timestamps on climb start, not on exit.
ClimbConfig.ForceStopSuppression = 1

-- Studs of drift between the root part and the climb's own targetCFrame that can only
-- mean something outside ClimbMovement moved the character. Normal drift is sub-stud
-- (AlignPosition Responsiveness 200); the largest legitimate per-frame step is
-- the climb speed (ComputeClimbSpeed * ClimbSpeedModifier) * dt.
ClimbConfig.ExternalMoveThreshold = 12

-- Number attribute on each ladder hitbox (Tags.ClimbPart): the Y of the whole
-- ladder's bottom. Parts are capped at 2048 studs, so tall ladders are stacked
-- segments, and ClimbMovement lets go on the way down at this height rather
-- than at the bottom of whichever segment the climb started on.
ClimbConfig.LadderBottomAttribute = "LadderBottomY"

-- Initial push: a climb that starts below BoostDistanceFraction of the way from the
-- ground (WorldConfig.GroundHeight) to the first area's floor auto-climbs straight up
-- at BoostSpeedMultiplier x the normal climb speed until it gets there, with a white
-- Highlight on the character. Free: StaminaService doesn't drain below the push's
-- top, and area stamina requirements are measured from it (StaminaAreas).
ClimbConfig.BoostSpeedMultiplier = 10
ClimbConfig.BoostDistanceFraction = 0.8
ClimbConfig.BoostAnimationSpeed = 3
ClimbConfig.BoostHighlightFillTransparency = 0.5
ClimbConfig.BoostHighlightOutlineTransparency = 0
-- SoundService.SFX child played as the push kicks off.
ClimbConfig.BoostSound = "SpeedBoost"

return ClimbConfig