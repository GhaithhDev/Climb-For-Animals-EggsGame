--//Services
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")
local ClimbConfig = require(ReplicatedStorage.Shared.Configs.ClimbConfig)
local StaminaConfig = require(ReplicatedStorage.Shared.Configs.StaminaConfig)
local WalkSpeedConfig = require(ReplicatedStorage.Shared.Configs.WalkSpeedConfig)
local WorldConfig = require(ReplicatedStorage.Shared.Configs.WorldConfig)
local ModelUtils = require(ReplicatedStorage.Shared.Packages.ModelUtils)
local StaminaAreas = require(ReplicatedStorage.Shared.Modules.StaminaAreas)
local AnimationController = require(script.Parent.Parent.Animation.AnimationController)
local PlayerDataClient = require(script.Parent.Parent.Data.PlayerDataClient)
local SoundController = require(script.Parent.Parent.Sound.SoundController)
local StaminaController = require(script.Parent.StaminaController)

local ClimbMovement = {}

-- Fires (isClimbing) whenever a climb starts or ends. Created at load so
-- subscribers can connect whatever order the bootstrap's Starts run in.
local climbingChanged = Instance.new("BindableEvent")
ClimbMovement.ClimbingChanged = climbingChanged.Event

local CLIMB_ANIMATION = "Climb"

--//Cache
local localPlayer: Player
local character: Model?
local humanoid: Humanoid?
local rootPart: BasePart?

local isClimbing = false
local climbConnection: RBXScriptConnection?
local attachment: Attachment?
local alignPosition: AlignPosition?
local alignOrientation: AlignOrientation?
local climbTrack: AnimationTrack?
local wallFrame: CFrame = CFrame.identity
local targetCFrame: CFrame = CFrame.identity
local startedClimbAt = 0
local suppressedUntil = 0
local climbContainerBottom = nil
-- The climb speed from the Speed stat, set at StartClimb and again whenever
-- Speed changes mid-climb (RefreshClimbSpeed), and written onto
-- Humanoid.WalkSpeed for the climb's duration. ClimbLoop reads this copy, not
-- the Humanoid, so a server write to WalkSpeed mid-climb (a stun restore)
-- can't change how fast they climb.
local climbWalkSpeed = WalkSpeedConfig.WALK_SPEED
-- Set while the initial push is carrying the climber up: the height it stops at.
local boostTargetY: number? = nil
local boostHighlight: Highlight? = nil
-- os.clock() until which the drift guard still allows for the push's tracking lag.
local boostGraceUntil = 0
-- The body's box in the wall's frame, around the root (MeasureBody); the climb
-- sweeps it along each step so solid geometry stops the climber.
local bodyBoxMin: Vector3? = nil
local bodyBoxMax: Vector3? = nil
local bodyBoxSize = Vector3.one
local bodyBoxOffset = CFrame.identity
local sweepParams = RaycastParams.new()
sweepParams.FilterType = Enum.RaycastFilterType.Exclude
sweepParams.RespectCanCollide = true

local MAX_FORCE = 1e7
local RESPONSIVENESS = 20
local POSITION_RESPONSIVENESS = 200
local BOOST_END_TOLERANCE = 0.05 -- studs short of its target the push counts as arrived
local BOOST_DRIFT_GRACE = 0.25 -- seconds after the push the root may still be catching up
local BOTTOM_TOLERANCE = 0.1 -- studs above the ladder's bottom that already count as there
local SWEEP_SKIN = 0.05 -- studs a blocked step stops short of the surface it hit
-- Added to the measured body box, half on each side, for limbs that swing a little
-- further than any frame measured so far. No depth padding: the box would only
-- reach back into the wall behind the ladder.
local BODY_BOX_PADDING = Vector3.new(0.4, 0.4, 0)

local DISABLED_STATES = {
	Enum.HumanoidStateType.Running,
	Enum.HumanoidStateType.RunningNoPhysics,
	Enum.HumanoidStateType.Climbing,
	Enum.HumanoidStateType.Jumping,
	Enum.HumanoidStateType.Freefall,
	Enum.HumanoidStateType.FallingDown,
	Enum.HumanoidStateType.GettingUp,
	Enum.HumanoidStateType.Ragdoll,
	Enum.HumanoidStateType.Seated,
	Enum.HumanoidStateType.Landed,
	Enum.HumanoidStateType.Swimming,
}

local function DestroyConstraints()
	if alignPosition then
		alignPosition:Destroy()
		alignPosition = nil
	end
	if alignOrientation then
		alignOrientation:Destroy()
		alignOrientation = nil
	end
	if attachment then
		attachment:Destroy()
		attachment = nil
	end
end

local function SetStatesEnabled(enabled: boolean)
	if not humanoid then
		return
	end
	for _, state in DISABLED_STATES do
		humanoid:SetStateEnabled(state, enabled)
	end
end

local function ToggleCharaterCollisions(state)
	if not character then return end
	for _, descendant in character:GetDescendants() do
		if not descendant:IsA("BasePart") then continue end
		if not descendant:GetAttribute("OriginalCollide") then
			descendant:SetAttribute("OriginalCollide",descendant.CanCollide)
		end
		descendant.CanCollide = state and descendant:GetAttribute("OriginalCollide") or false
	end
end

-- The box around the body's own parts (accessories left out - they don't collide
-- normally either), in the wall's frame centred on the root. Measured every frame
-- and only ever grown within a climb: the climb animation spreads the arms and the
-- sideways lean tips the whole body, so the standing pose the climb starts in is
-- far narrower than the body gets. reset starts a new climb's box.
local function MeasureBody(reset: boolean)
	if not (character and rootPart) then
		return
	end
	local frame = CFrame.new(rootPart.Position) * targetCFrame.Rotation
	local min = Vector3.one * math.huge
	local max = -Vector3.one * math.huge
	for _, part in character:GetDescendants() do
		if not part:IsA("BasePart") or part:FindFirstAncestorWhichIsA("Accessory") then
			continue
		end
		local relative = frame:ToObjectSpace(part.CFrame)
		local half = part.Size / 2
		local extents = Vector3.new(
			math.abs(relative.XVector.X) * half.X + math.abs(relative.YVector.X) * half.Y + math.abs(relative.ZVector.X) * half.Z,
			math.abs(relative.XVector.Y) * half.X + math.abs(relative.YVector.Y) * half.Y + math.abs(relative.ZVector.Y) * half.Z,
			math.abs(relative.XVector.Z) * half.X + math.abs(relative.YVector.Z) * half.Y + math.abs(relative.ZVector.Z) * half.Z
		)
		min = min:Min(relative.Position - extents)
		max = max:Max(relative.Position + extents)
	end
	if min.X > max.X then
		return
	end
	if not reset and bodyBoxMin and bodyBoxMax then
		min = min:Min(bodyBoxMin)
		max = max:Max(bodyBoxMax)
	end
	bodyBoxMin, bodyBoxMax = min, max
	bodyBoxSize = max - min + BODY_BOX_PADDING
	bodyBoxOffset = CFrame.new((min + max) / 2)
end

-- Collisions are off while climbing (the character would snag on the ladder), so
-- solid geometry beside it - the areas' ledges - has to stop the climber by hand:
-- sweep the body's box from `from` along `step` and cut the step short of the
-- first thing it hits. Other players are left out so climbers pass each other. A
-- shape cast ignores parts it starts inside, so a climber already overlapping
-- something can always move back out of it.
local function SweepStep(from: CFrame, step: Vector3): Vector3
	local distance = step.Magnitude
	if distance < 1e-4 then
		return step
	end
	local ignore = {}
	for _, player in Players:GetPlayers() do
		if player.Character then
			table.insert(ignore, player.Character)
		end
	end
	sweepParams.FilterDescendantsInstances = ignore
	local result = workspace:Blockcast(from * bodyBoxOffset, bodyBoxSize, step, sweepParams)
	if not result then
		return step
	end
	return step.Unit * math.max(result.Distance - SWEEP_SKIN, 0)
end

-- WalkSpeed is the climb speed for as long as a climb lasts; EndClimb puts the
-- constant walk speed back. The Speed stat (trained on the treadmill) only
-- ever reaches movement through here.
local function RefreshClimbSpeed()
	local speedStat = PlayerDataClient.Get("Speed")
	climbWalkSpeed = WalkSpeedConfig.ComputeClimbSpeed(if typeof(speedStat) == "number" then speedStat else 0)
		* ClimbConfig.ClimbSpeedModifier
	if humanoid then
		humanoid.WalkSpeed = climbWalkSpeed
	end
end

-- The initial push (ClimbConfig.Boost*): a climb that starts low enough on the
-- ladder auto-climbs to BoostDistanceFraction of the first area's height.
local function StartBoost()
	local targetY = StaminaAreas.BoostTopY()
	if not (targetY and rootPart and character) then
		return
	end
	if rootPart.Position.Y >= targetY then
		return
	end
	boostTargetY = targetY

	local highlight = Instance.new("Highlight")
	highlight.Name = "ClimbBoostHighlight"
	highlight.FillColor = Color3.new(1, 1, 1)
	highlight.OutlineColor = Color3.new(1, 1, 1)
	highlight.FillTransparency = ClimbConfig.BoostHighlightFillTransparency
	highlight.OutlineTransparency = ClimbConfig.BoostHighlightOutlineTransparency
	highlight.Parent = character
	boostHighlight = highlight

	SoundController.PlayLocalSound(SoundService.SFX:FindFirstChild(ClimbConfig.BoostSound) :: Sound?)
end

local function EndBoost()
	boostTargetY = nil
	if boostHighlight then
		boostHighlight:Destroy()
		boostHighlight = nil
	end
end

-- Undoes the camera-relative step Humanoid:Move(input, true) applies: rotates
-- MoveDirection back by the camera's yaw, giving the input in camera space
-- (X = right, Z = -forward). Reads MoveDirection rather than PlayerModule
-- internals, so it holds for keyboard, gamepad, touch and any custom controls.
local function InputFromMoveDirection(move: Vector3): Vector3
	local camera = workspace.CurrentCamera
	if not camera or move.Magnitude < 1e-3 then
		return Vector3.zero
	end
	local look = camera.CFrame.LookVector
	local flat = Vector3.new(look.X, 0, look.Z)
	if flat.Magnitude < 1e-3 then
		-- Looking straight up/down: the camera's up vector carries the yaw.
		local up = camera.CFrame.UpVector
		flat = Vector3.new(up.X, 0, up.Z) * (if look.Y < 0 then 1 else -1)
	end
	return CFrame.lookAt(Vector3.zero, flat.Unit):VectorToObjectSpace(move)
end

local function ClimbLoop(dt: number)
	if not (humanoid and rootPart and rootPart.Parent and humanoid.Health > 0) then
		ClimbMovement.EndClimb()
		return
	end

	-- The push stops when it gets there (it's free, so stamina can't cut it short);
	-- normal input-driven climbing carries on from there. "There" has slack: CFrames
	-- are float32, so the last clamped step can round to just under the (float64)
	-- target and a strict >= would never pass.
	if boostTargetY and targetCFrame.Position.Y >= boostTargetY - BOOST_END_TOLERANCE then
		EndBoost()
		boostGraceUntil = os.clock() + BOOST_DRIFT_GRACE
	end
	local pushSpeed = climbWalkSpeed * ClimbConfig.BoostSpeedMultiplier
	local boostSpeed = if boostTargetY then pushSpeed else 0
	-- The root's tracking lag outlives the push by a moment: the target stops dead,
	-- the root is still up to pushSpeed / POSITION_RESPONSIVENESS behind it.
	local trailSpeed = if boostTargetY or os.clock() < boostGraceUntil then pushSpeed else 0

	-- Anything outside this module that moves the character (the night pull-back,
	-- PlayerTeleportService, the tutorial) lands as a jump the constraints know
	-- nothing about, and AlignPosition would haul it straight back to the ladder.
	-- A drift this big can't come from our own input, so treat it as "someone else
	-- moved me" and let go. The ForceStop remote is the primary path and normally
	-- gets here first; this is the safety net for a slow round trip. At push speed
	-- the root trails the target by more than normal climbing ever does: one
	-- frame's step plus AlignPosition's tracking lag (which lingers just past the push).
	local externalMoveThreshold = ClimbConfig.ExternalMoveThreshold
		+ boostSpeed * dt
		+ trailSpeed / POSITION_RESPONSIVENESS
	if (rootPart.Position - targetCFrame.Position).Magnitude > externalMoveThreshold then
		ClimbMovement.ForceStop()
		return
	end

	ToggleCharaterCollisions(false)

	-- Forward is always up and right is always the climber's right, whichever
	-- way the camera has swung. MoveDirection is the raw input rotated by the
	-- camera's yaw, so rotating it back recovers the stick/WASD input (X =
	-- right, Z = -forward) for any control scheme. wallFrame faces out of the
	-- wall, so the climber's right is -RightVector.
	local input = InputFromMoveDirection(humanoid.MoveDirection)
	local horizontal = -input.X
	local vertical = -input.Z
	-- The push ignores input and goes straight up.
	if boostTargetY then
		horizontal = 0
		vertical = 1
	end

	local moveDirection = wallFrame.RightVector * horizontal + wallFrame.UpVector * vertical
	-- Out of stamina (StaminaService drains it server-side) drops the climber to a
	-- flat crawl rather than letting a high Speed stat power through. The push's
	-- last step is cut short so it lands exactly on its target.
	local climbSpeed = if boostTargetY
		then math.min(boostSpeed, (boostTargetY - targetCFrame.Position.Y) / dt)
		elseif StaminaController.IsTired() then StaminaConfig.TIRED_CLIMB_SPEED
		else climbWalkSpeed
	-- Sideways is its own, slower speed with a hard cap, so a high Speed stat
	-- can't fling the climber off the edge of the ladder with a tap.
	local sidewaysSpeed = math.min(
		climbSpeed * ClimbConfig.SidewaysSpeedModifier,
		ClimbConfig.MaxSidewaysSpeed
	)
	local delta = (wallFrame.RightVector * horizontal * sidewaysSpeed + wallFrame.UpVector * vertical * climbSpeed) * dt
	-- Never aim below the ladder's bottom: collisions are off while climbing, and at
	-- top speed one frame's step (~10 studs, more on a slow frame) is deeper than the
	-- ground is thick. The lowest target is where the character's bottom sits on
	-- climbContainerBottom, measured off this frame's root-to-bottom offset.
	local bottomY = ModelUtils.GetModelBottom(character)
	local minTargetY = climbContainerBottom + (rootPart.Position.Y - bottomY)
	if delta.Y < 0 and targetCFrame.Position.Y + delta.Y < minTargetY then
		delta = Vector3.new(delta.X, math.min(minTargetY - targetCFrame.Position.Y, 0), delta.Z)
	end
	-- Sideways and vertical are swept separately, so a ledge beside the ladder stops
	-- one without killing the other and the climber slides along it.
	MeasureBody(false)
	local sideways = SweepStep(targetCFrame, wallFrame.RightVector * delta:Dot(wallFrame.RightVector))
	local verticalStep = wallFrame.UpVector * delta:Dot(wallFrame.UpVector)
	local vertical = SweepStep(targetCFrame + sideways, verticalStep)
	-- A push that runs into something would never reach its target; it ends there.
	if boostTargetY and vertical.Magnitude < verticalStep.Magnitude - 1e-3 then
		EndBoost()
		boostGraceUntil = os.clock() + BOOST_DRIFT_GRACE
	end
	delta = sideways + vertical
	targetCFrame += delta
	alignPosition.Position = targetCFrame.Position

	local rightAngle = moveDirection:Dot(wallFrame.RightVector)
	local upAngle = moveDirection:Dot(wallFrame.UpVector)
	local isMovingRight
	local isMovingUp = upAngle > 0.1
	local isMovingDown = upAngle < -.05
	-- At the bottom: let go. Slack because the clamp above lands exactly on the line,
	-- and no leftover velocity, so it's a short drop under gravity at any climb speed.
	if isMovingDown and bottomY <= climbContainerBottom + BOTTOM_TOLERANCE then
		ClimbMovement.EndClimb(false,true)
		rootPart.AssemblyLinearVelocity = Vector3.zero
		return
	end
	local leanDegrees
	if rightAngle > 0.2 and rightAngle <= 1 then
		isMovingRight = false
	elseif rightAngle < -0.2 and rightAngle >= -1 then
		isMovingRight = true
	end

	if isMovingRight then
		leanDegrees = 45
		--print("is moving right")
	elseif isMovingRight == false then
		leanDegrees = -45
		--print("is moving left")
	elseif isMovingRight == nil then
		leanDegrees = 0
		--print("is moving straight")
	end

	-- Lean only on a diagonal: straight sideways stays upright.
	if not (isMovingUp or isMovingDown) then
		leanDegrees = 0
	end

	if isMovingUp then
		leanDegrees *= -1
	end

	alignOrientation.CFrame = targetCFrame * CFrame.Angles(0, 0, math.rad(leanDegrees))

	-- Only animate while actually moving along the wall; hold the pose when idle.
	-- Judged by this frame's step, not the input: pushing into a ledge or the
	-- ladder's bottom is input with no movement, and shouldn't climb in place.
	if climbTrack then
		local isMoving = delta.Magnitude > 1e-3
		local animationSpeed = if boostTargetY then ClimbConfig.BoostAnimationSpeed else ClimbConfig.ClimbAnimationSpeed
		climbTrack:AdjustSpeed(isMoving and animationSpeed or 0)
	end
end

-- hitbox: the ladder's Tags.ClimbPart part. Its CFrame is the wall's frame
-- (LookVector out of the wall's back) and its bottom face is where climbing
-- down lets go.
function ClimbMovement.StartClimb(hitbox: BasePart)
	print("starting to climb")
	if isClimbing then
		return
	end
	if not (humanoid and rootPart and humanoid.Health > 0) then
		warn("Can't start climb, no humanoid")
		return
	end
	if workspace:GetServerTimeNow() - startedClimbAt < ClimbConfig.ToggleClimbCooldown then
		return
	end
	-- Something is moving this character right now - CheckHitbox is still standing
	-- next to the ladder and would re-grab it before the teleport even lands.
	if os.clock() < suppressedUntil then
		return
	end
	startedClimbAt = workspace:GetServerTimeNow()
	isClimbing = true

	ToggleCharaterCollisions(false)

	-- A part can't be taller than 2048 studs, so a tall ladder is several stacked
	-- hitbox segments. Each carries the whole ladder's bottom, so climbing down
	-- past a seam doesn't count as reaching the bottom.
	local ladderBottom = hitbox:GetAttribute(ClimbConfig.LadderBottomAttribute)
	climbContainerBottom = (if typeof(ladderBottom) == "number"
		then ladderBottom
		else hitbox.Position.Y - hitbox.Size.Y / 2) + 2
	if climbContainerBottom < WorldConfig.GroundHeight + 1 then
		climbContainerBottom = WorldConfig.GroundHeight + 1 
	end

	local wallBack = hitbox.Position - hitbox.CFrame.LookVector * hitbox.Size.Z / 2
	wallFrame = hitbox.CFrame * CFrame.Angles(0, math.pi, 0)
	targetCFrame = CFrame.new(
		Vector3.new(rootPart.Position.X, rootPart.Position.Y, wallBack.Z)
	) * hitbox.CFrame.Rotation * CFrame.Angles(0, 2 * math.pi, 0)
	RefreshClimbSpeed()

	-- Stop the Humanoid from driving the body
	humanoid.AutoRotate = false
	SetStatesEnabled(false)
	humanoid:ChangeState(Enum.HumanoidStateType.Physics)

	rootPart.CFrame = targetCFrame
	rootPart.AssemblyLinearVelocity = Vector3.zero
	rootPart.AssemblyAngularVelocity = Vector3.zero
	MeasureBody(true)

	-- Constraints hold the character in place (cancel gravity) and move it
	attachment = Instance.new("Attachment")
	attachment.Name = "ClimbAttachment"
	attachment.Parent = rootPart

	alignPosition = Instance.new("AlignPosition")
	alignPosition.Mode = Enum.PositionAlignmentMode.OneAttachment
	alignPosition.Attachment0 = attachment
	alignPosition.MaxForce = MAX_FORCE
	alignPosition.Responsiveness = POSITION_RESPONSIVENESS
	alignPosition.Position = targetCFrame.Position
	alignPosition.Parent = rootPart

	alignOrientation = Instance.new("AlignOrientation")
	alignOrientation.Mode = Enum.OrientationAlignmentMode.OneAttachment
	alignOrientation.Attachment0 = attachment
	alignOrientation.MaxTorque = MAX_FORCE
	alignOrientation.Responsiveness = RESPONSIVENESS
	alignOrientation.CFrame = targetCFrame
	alignOrientation.Parent = rootPart

	-- Action priority so it overrides the default Animate script's idle/fall poses
	climbTrack = AnimationController.Play(
		character,
		CLIMB_ANIMATION,
		true,
		Enum.AnimationPriority.Action,
		0.1,
		1,
		ClimbConfig.ClimbAnimationSpeed
	)

	StartBoost()
	climbConnection = RunService.PreSimulation:Connect(ClimbLoop)
	StaminaController.SetClimbing(true)
	climbingChanged:Fire(true)

end

-- pushOff: when true (jump request), shove the character up and away from the wall so it doesn't stay glued
function ClimbMovement.EndClimb(pushOff: boolean?, skipJump: boolean?)
	if not isClimbing then
		return
	end
	print("ending climb")
	isClimbing = false
	EndBoost()
	boostGraceUntil = 0
	StaminaController.SetClimbing(false)
	climbingChanged:Fire(false)
	ToggleCharaterCollisions(true)
	if climbConnection then
		climbConnection:Disconnect()
		climbConnection = nil
	end
	DestroyConstraints()

	if climbTrack then
		AnimationController.Stop(character, CLIMB_ANIMATION, 0.1)
		climbTrack = nil
	end

	if humanoid then
		humanoid.WalkSpeed = WalkSpeedConfig.WALK_SPEED
		SetStatesEnabled(true)
		humanoid.AutoRotate = true
		if humanoid.Health > 0 then
			
			humanoid:ChangeState(skipJump and Enum.HumanoidStateType.Freefall or Enum.HumanoidStateType.Jumping)
		end
	end

	if pushOff and rootPart and rootPart.Parent then
		-- wallFrame.LookVector points out of the wall toward the player
		local jumpOff = ClimbConfig.JumpOffVelocity
		rootPart.AssemblyLinearVelocity = wallFrame.LookVector * jumpOff.Z + Vector3.new(0, jumpOff.Y, 0)
	end
end

-- "Let go, you are about to be moved." The one entry point for anything outside the
-- climb that needs the constraints gone before it repositions the character - the
-- ForceStop remote, and ClimbLoop's own displacement guard.
--
-- Suppression is set first, and unconditionally: the player may not be climbing yet
-- but standing right next to the ladder, in which case CheckHitbox would grab it
-- during the window we're supposed to be clearing.
function ClimbMovement.ForceStop()
	suppressedUntil = os.clock() + ClimbConfig.ForceStopSuppression

	local wasClimbing = isClimbing
	-- Freefall rather than Jumping, and no push-off: they're being moved, not jumping
	-- off the wall under their own power.
	ClimbMovement.EndClimb(false, true)

	-- AlignPosition may have had a frame to pull toward the ladder before it died
	-- (MaxForce 1e7 over a teleport-sized error is a big impulse) - don't let the
	-- character carry that velocity into wherever it's about to land.
	if wasClimbing and rootPart and rootPart.Parent then
		rootPart.AssemblyLinearVelocity = Vector3.zero
		rootPart.AssemblyAngularVelocity = Vector3.zero
	end
end

local function OnCharacterAdded(char: Model)
	ClimbMovement.EndClimb() -- clean up anything tied to the old character
	character = char
	humanoid = char:WaitForChild("Humanoid") :: Humanoid
	rootPart = char:WaitForChild("HumanoidRootPart") :: BasePart
end

function ClimbMovement.ToggleClimb(hitbox: BasePart)
	if isClimbing then
		ClimbMovement.EndClimb()
	else
		ClimbMovement.StartClimb(hitbox)
	end
end

function ClimbMovement.IsClimbing()
	return isClimbing
end

function ClimbMovement.Start()
	localPlayer = Players.LocalPlayer
	if not localPlayer then
		warn("Player isn't found, can't start climbmovement")
		return
	end

	if localPlayer.Character then
		task.spawn(OnCharacterAdded, localPlayer.Character)
	end
	localPlayer.CharacterAdded:Connect(OnCharacterAdded)

	-- A Speed gain mid-climb (a pack, a reward) speeds the climb up on the spot
	-- rather than waiting for the next one.
	PlayerDataClient.Observe("Speed", function()
		if isClimbing then
			RefreshClimbSpeed()
		end
	end)
end

return ClimbMovement
