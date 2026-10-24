local WalkSpeedConfig = {}

-- Everyone's ground speed (Humanoid.WalkSpeed), constant - the Speed stat no
-- longer touches it. TreadmillService applies it; ClimbMovement swaps it for
-- the climb speed below while on a ladder and puts this back after.
WalkSpeedConfig.WALK_SPEED = 50

-- Speed-stat -> base climb speed breakpoints: WALKSPEED_FROM_SPEED[climbSpeed]
-- is the Speed stat required to reach that climb speed (before
-- ClimbConfig.ClimbSpeedModifier). ComputeClimbSpeed linearly interpolates
-- between consecutive breakpoints (clamped outside the table's range) - each
-- later breakpoint demands a far larger Speed jump than the last, so progress
-- naturally decelerates without a separate asymptotic curve.
WalkSpeedConfig.WALKSPEED_FROM_SPEED = {
	[50] = 0, -- GreenFields, WetLands
	[74] = 40_000, -- SandLands
	[108] = 400_000, -- WildWoods
	[146] = 5_000_000, -- FrozenLands
	[185] = 40_000_000, -- LavaLands
	[218] = 150_000_000, -- OceanDepths
	[252] = 1_000_000_000, -- AncientLands
	[300] = 10_000_000_000,
	[400] = 20_000_000_000, -- top speed
}

local sortedBreakpoints = {}
for walkSpeed, speedRequired in WalkSpeedConfig.WALKSPEED_FROM_SPEED do
	table.insert(sortedBreakpoints, { WalkSpeed = walkSpeed, Speed = speedRequired })
end
table.sort(sortedBreakpoints, function(a, b)
	return a.Speed < b.Speed
end)

function WalkSpeedConfig.ComputeClimbSpeed(speed: number): number
	local first = sortedBreakpoints[1]
	if speed <= first.Speed then
		return first.WalkSpeed
	end

	local last = sortedBreakpoints[#sortedBreakpoints]
	if speed >= last.Speed then
		return last.WalkSpeed
	end

	for i = 1, #sortedBreakpoints - 1 do
		local lower, upper = sortedBreakpoints[i], sortedBreakpoints[i + 1]
		if speed <= upper.Speed then
			local progress = (speed - lower.Speed) / (upper.Speed - lower.Speed)
			return lower.WalkSpeed + (upper.WalkSpeed - lower.WalkSpeed) * progress
		end
	end

	return last.WalkSpeed
end

-- The inverse of ComputeClimbSpeed: the Speed stat needed to reach walkSpeed.
-- Clamped the same way - anything past the last breakpoint returns that
-- breakpoint's Speed, since no stat goes faster.
function WalkSpeedConfig.ComputeSpeedForWalkSpeed(walkSpeed: number): number
	local first = sortedBreakpoints[1]
	if walkSpeed <= first.WalkSpeed then
		return first.Speed
	end

	local last = sortedBreakpoints[#sortedBreakpoints]
	if walkSpeed >= last.WalkSpeed then
		return last.Speed
	end

	for i = 1, #sortedBreakpoints - 1 do
		local lower, upper = sortedBreakpoints[i], sortedBreakpoints[i + 1]
		if walkSpeed <= upper.WalkSpeed then
			local progress = (walkSpeed - lower.WalkSpeed) / (upper.WalkSpeed - lower.WalkSpeed)
			return lower.Speed + (upper.Speed - lower.Speed) * progress
		end
	end

	return last.Speed
end

return WalkSpeedConfig
