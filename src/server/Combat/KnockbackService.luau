--[[
	KnockbackService

	The one "ragdoll this rig and throw it" effect, shared by every source of
	it, in two flavours over one stun:
	  RagdollAndKnockback  away from a point with a velocity impulse - a
	                       player connecting with a bat (BatsService).
	  RagdollAndPush       a fixed distance in a fixed direction, as one timed
	                       arc - an EggGuard catching its target
	                       (EggGuardsService.catchTarget), always thrown the same
	                       way toward the bases.
	Each caller passes its own numbers, so guards and bats stay independently
	tunable.
]]

local KnockbackService = {}

-- Snapshot of the movement values a rig had *before* anything stunned it, plus
-- when the current stun ends. Keeping this keyed by rig is what makes
-- overlapping stuns safe: capturing WalkSpeed/JumpPower/JumpHeight on every
-- call means a second hit landing inside the first hit's window snapshots the
-- already-zeroed values, and the delayed restore then freezes the player at
-- WalkSpeed 0 forever. Now the originals are captured only on the first hit
-- and a re-hit just pushes expiresAt out.
local stunnedRigs: {
	[Model]: {
		walkSpeed: number,
		jumpPower: number,
		jumpHeight: number,
		expiresAt: number,
	},
} = {}

local function restore(rig: Model, humanoid: Humanoid)
	local stun = stunnedRigs[rig]
	-- A later hit extended the stun past this task's deadline - that hit's own
	-- task owns the restore now.
	if not stun or os.clock() < stun.expiresAt then
		return
	end

	stunnedRigs[rig] = nil
	if not humanoid.Parent then
		return
	end

	humanoid.PlatformStand = false
	humanoid.WalkSpeed = stun.walkSpeed
	humanoid.JumpPower = stun.jumpPower
	humanoid.JumpHeight = stun.jumpHeight
end

-- The live push constraint per rig (RagdollAndPush), so a re-hit mid-push
-- replaces it instead of stacking a second one; `token` tells the delayed
-- cleanup whether it still owns the constraint.
local activePushes: { [Model]: { attachment: Attachment, token: number } } = {}
local pushToken = 0

local PUSH_MAX_FORCE = 1e6

local function getRig(rig: Model): (Humanoid?, BasePart?)
	local humanoid = rig:FindFirstChildOfClass("Humanoid") :: Humanoid?
	local rootPart = rig:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not humanoid or not rootPart or humanoid.Health <= 0 then
		return nil, nil
	end
	return humanoid, rootPart
end

-- Ragdolls the rig (PlatformStand - physics take over instead of the humanoid
-- holding them upright) facing along `away` for stunDuration, then restores
-- its original movement. Shared by both knockback flavours below.
local function beginStun(rig: Model, humanoid: Humanoid, rootPart: BasePart, away: Vector3, stunDuration: number)
	local stun = stunnedRigs[rig]
	if not stun then
		stun = {
			walkSpeed = humanoid.WalkSpeed,
			jumpPower = humanoid.JumpPower,
			jumpHeight = humanoid.JumpHeight,
			expiresAt = 0,
		}
		stunnedRigs[rig] = stun
	end
	stun.expiresAt = os.clock() + stunDuration

	humanoid.WalkSpeed = 0
	humanoid.JumpPower = 0
	humanoid.JumpHeight = 0
	humanoid.PlatformStand = true

	-- Lands them flat on their back: feet-to-head points along "away" (head
	-- ends up further from the source than their feet), chest facing straight
	-- up. Built directly from basis vectors rather than composing rotations,
	-- so it doesn't depend on whichever way they happened to be facing.
	local chestUp = Vector3.new(0, 1, 0)
	local rightVector = chestUp:Cross(away)
	rootPart.CFrame = CFrame.fromMatrix(rootPart.Position, rightVector, away)

	task.delay(stunDuration, function()
		restore(rig, humanoid)
	end)
end

-- Ragdolls the rig and knocks it away from sourcePosition with a velocity
-- impulse, for stunDuration.
function KnockbackService.RagdollAndKnockback(
	rig: Model,
	sourcePosition: Vector3,
	force: number,
	upwardForce: number,
	stunDuration: number
)
	local humanoid, rootPart = getRig(rig)
	if not humanoid or not rootPart then
		return
	end

	local away = rootPart.Position - sourcePosition
	away = Vector3.new(away.X, 0, away.Z)
	away = if away.Magnitude > 0 then away.Unit else rootPart.CFrame.LookVector

	beginStun(rig, humanoid, rootPart, away, stunDuration)
	rootPart.AssemblyLinearVelocity = away * force + Vector3.new(0, upwardForce, 0)
end

-- Ragdolls the rig and throws it exactly `distance` studs along `direction`
-- (flattened to XZ) in one pushTime-second arc: off the ground, arcHeight
-- studs up exactly halfway, and back down to the height it started at as the
-- push ends. An impulse travels a different distance every time - floor
-- friction, tumbling and air control all eat into it - so the horizontal
-- speed is pinned by a Plane-mode LinearVelocity instead. Vertically, a peak
-- of h at T/2 that lands again at T is a launch of 4h/T under a gravity of
-- 8h/T²; workspace gravity is almost never that, so a VectorForce supplies
-- the difference for the length of the push. Created here on a client-owned
-- root: it replicates and the owning client simulates it.
function KnockbackService.RagdollAndPush(
	rig: Model,
	direction: Vector3,
	distance: number,
	pushTime: number,
	arcHeight: number,
	stunDuration: number
)
	local humanoid, rootPart = getRig(rig)
	if not humanoid or not rootPart then
		return
	end

	local away = Vector3.new(direction.X, 0, direction.Z)
	away = if away.Magnitude > 0 then away.Unit else rootPart.CFrame.LookVector

	beginStun(rig, humanoid, rootPart, away, stunDuration)
	local launchSpeed = if arcHeight > 0 then 4 * arcHeight / pushTime else 0
	rootPart.AssemblyLinearVelocity = Vector3.new(0, launchSpeed, 0)

	local previous = activePushes[rig]
	if previous then
		previous.attachment:Destroy()
	end

	local attachment = Instance.new("Attachment")
	attachment.Name = "KnockbackPushAttachment"
	attachment.Parent = rootPart

	local planeVelocity = away * (distance / pushTime)
	local linearVelocity = Instance.new("LinearVelocity")
	linearVelocity.Attachment0 = attachment
	linearVelocity.RelativeTo = Enum.ActuatorRelativeTo.World
	linearVelocity.VelocityConstraintMode = Enum.VelocityConstraintMode.Plane
	linearVelocity.PrimaryTangentAxis = Vector3.xAxis
	linearVelocity.SecondaryTangentAxis = Vector3.zAxis
	linearVelocity.PlaneVelocity = Vector2.new(planeVelocity.X, planeVelocity.Z)
	linearVelocity.MaxForce = PUSH_MAX_FORCE
	linearVelocity.Parent = attachment

	-- No arc means no extra pull: a flat push just rides normal gravity.
	if arcHeight > 0 then
		local arcGravity = 8 * arcHeight / (pushTime * pushTime)
		local vectorForce = Instance.new("VectorForce")
		vectorForce.Attachment0 = attachment
		vectorForce.RelativeTo = Enum.ActuatorRelativeTo.World
		vectorForce.ApplyAtCenterOfMass = true
		-- Negative = extra pull down, on top of what workspace gravity already
		-- does; positive (a long, low arc) eases off it instead.
		vectorForce.Force = Vector3.new(0, -rootPart.AssemblyMass * (arcGravity - workspace.Gravity), 0)
		vectorForce.Parent = attachment
	end

	pushToken += 1
	local token = pushToken
	activePushes[rig] = { attachment = attachment, token = token }

	task.delay(pushTime, function()
		local push = activePushes[rig]
		if not push or push.token ~= token then
			return -- a later hit replaced this push; its own task cleans up
		end
		activePushes[rig] = nil
		attachment:Destroy() -- takes the LinearVelocity and VectorForce with it
		-- Stop dead so the arc lands on `distance` instead of sliding on past
		-- it. Vertical too: the arc closes back at the starting height right
		-- now, still falling at its full launch speed, which would otherwise
		-- slam into the floor. A drop-off below the start is left to normal
		-- gravity from here.
		if rootPart.Parent then
			rootPart.AssemblyLinearVelocity = Vector3.zero
		end
	end)
end

-- Rewrites the WalkSpeed a running stun will restore. For whoever owns a rig's
-- WalkSpeed (TreadmillService, for players): while a stun is up, the Humanoid's
-- own WalkSpeed is 0 and about to be overwritten by the snapshot, so a new
-- value has to land here instead of on the Humanoid or the restore throws it
-- away. No-op on a rig that isn't stunned.
function KnockbackService.UpdateStunnedWalkSpeed(rig: Model, walkSpeed: number)
	local stun = stunnedRigs[rig]
	if stun then
		stun.walkSpeed = walkSpeed
	end
end

-- True while the rig is mid-stun - lets callers skip re-hitting someone who's
-- already down.
function KnockbackService.IsStunned(rig: Model): boolean
	local stun = stunnedRigs[rig]
	return stun ~= nil and os.clock() < stun.expiresAt
end

return KnockbackService
