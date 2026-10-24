--[[
	FallController

	Turns a long fall (off the ladder, off the edge of an area) into a dive,
	purely client-side presentation for the local player:

	  Start   once the character has dropped FallConfig.START_DISTANCE below the
	          peak of its airtime and is moving down at MIN_FALL_SPEED. The
	          Humanoid is PlatformStood (it stops righting itself, and the
	          Animate script stops posing it) and an AlignOrientation tilts the
	          body head-down over FLIP_DURATION.
	  Loop    holds head-down with a small wobble; trails stream off both
	          hands, the camera eases out and widens its FOV, anime speed
	          lines converge on the screen centre, stronger the faster it falls,
	          and SFX.wind_loop plays looped until the fall ends. Movement
	          input steers the dive at a fixed MOVE_SPEED; without it, the
	          drift the fall started with is capped at MAX_HORIZONTAL_SPEED
	          so a long fall can't carry the player off the map.
	  Land    every PreSimulation step looks ahead along the fall: when the next
	          step would reach the ground, the character is stood upright on it
	          with its velocity zeroed before physics ever resolves the contact -
	          so there is no bounce, and no tunnelling at a 1000+ studs/s drop.
	          Then the ground smash: shockwave, dust, debris, camera shake and
	          SFX.GroundSmash.

	A fall that turns into something else - grabbing the ladder on the way
	down, mounting, a teleport, dying - just ends quietly.
]]

--//Services
local Debris = game:GetService("Debris")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

--//Configs
local FallConfig = require(ReplicatedStorage.Shared.Configs.FallConfig)

--//Controllers
local CameraShakeController = require(script.Parent.Parent.Camera.CameraShakeController)
local ClimbMovement = require(script.Parent.Parent.Climb.ClimbMovement)
local MountController = require(script.Parent.Parent.Mount.MountController)
local SoundController = require(script.Parent.Parent.Sound.SoundController)
local UIRef = require(script.Parent.Parent.UI.UIRef)

local LocalPlayer = Players.LocalPlayer

local MAX_TORQUE = 1e7
local DUST_TEXTURE = "rbxasset://textures/particles/smoke_main.dds"
-- A per-frame jump bigger than the fall itself could explain is a teleport.
local TELEPORT_SLACK = 25

--//Cache
local character: Model? = nil
local humanoid: Humanoid? = nil
local rootPart: BasePart? = nil

local peakY: number? = nil -- highest point of the current airtime, before a fall starts
local falling = false
local fallStartedAt = 0
local fallStartY = 0
local fallYaw = CFrame.identity -- upright facing, yaw only: where the fall started facing, then the steering direction
local lastPosition: Vector3? = nil
local steered = false -- the player has given movement input during this fall

local attachment: Attachment? = nil
local align: AlignOrientation? = nil
local trailInstances: { Instance } = {}
local windSound: Sound? = nil

-- Camera: blend eases 0 -> 1 while falling and back to 0 after; cameraOriginal
-- holds what the player had, captured when the blend leaves 0.
local cameraBlend = 0
local cameraOriginal: { min: number, max: number, fov: number, zoom: number, target: number }? = nil

local speedLinesGui: ScreenGui? = nil
local speedLines: { Frame } = {}
local lastScatter = 0

local effectsFolder: Folder? = nil

local FallController = {}

function FallController.IsFalling(): boolean
	return falling
end

local function EffectsFolder(): Folder
	if not (effectsFolder and effectsFolder.Parent) then
		local folder = Instance.new("Folder")
		folder.Name = "ClientFallEffects"
		folder.Parent = Workspace
		effectsFolder = folder
	end
	return effectsFolder :: Folder
end

-- Root centre height above the floor when standing.
local function StandHeight(): number
	local hum, root = humanoid :: Humanoid, rootPart :: BasePart
	if hum.RigType == Enum.HumanoidRigType.R6 then
		return root.Size.Y / 2 + 2
	end
	return hum.HipHeight + root.Size.Y / 2
end

------------------------------------------------------------------------
-- Trails
------------------------------------------------------------------------

local function CreateTrails()
	if not character then
		return
	end
	for _, handName in { "LeftHand", "RightHand", "Left Arm", "Right Arm" } do
		local hand = character:FindFirstChild(handName)
		if not (hand and hand:IsA("BasePart")) then
			continue
		end
		-- Spread across the hand rather than along the arm: head-down, the arm
		-- points along the fall, and a trail between two points on that line
		-- would have no width.
		local a0 = Instance.new("Attachment")
		a0.Name = "FallTrail0"
		a0.Position = Vector3.new(-FallConfig.TRAIL_WIDTH / 2, -hand.Size.Y / 2, 0)
		a0.Parent = hand
		local a1 = Instance.new("Attachment")
		a1.Name = "FallTrail1"
		a1.Position = Vector3.new(FallConfig.TRAIL_WIDTH / 2, -hand.Size.Y / 2, 0)
		a1.Parent = hand

		local trail = Instance.new("Trail")
		trail.Name = "FallTrail"
		trail.Attachment0 = a0
		trail.Attachment1 = a1
		trail.Lifetime = FallConfig.TRAIL_LIFETIME
		trail.Color = ColorSequence.new(FallConfig.TRAIL_COLOR)
		trail.Transparency = NumberSequence.new(0.2, 1)
		trail.WidthScale = NumberSequence.new(1, 0)
		trail.LightEmission = 1
		trail.FaceCamera = true
		trail.MinLength = 0.05
		trail.Parent = hand

		table.insert(trailInstances, trail)
		table.insert(trailInstances, a0)
		table.insert(trailInstances, a1)
	end
end

local function DestroyTrails()
	for _, instance in trailInstances do
		instance:Destroy()
	end
	table.clear(trailInstances)
end

------------------------------------------------------------------------
-- Wind
------------------------------------------------------------------------

local function StartWind()
	local sfx = SoundService:FindFirstChild("SFX")
	local source = sfx and sfx:FindFirstChild(FallConfig.WIND_SOUND)
	if not (source and source:IsA("Sound")) then
		return
	end
	local sound = SoundController.PlayLocalSound(source)
	if sound then
		sound.Looped = true
		windSound = sound
	end
end

local function StopWind()
	local sound = windSound
	windSound = nil
	if not sound then
		return
	end
	local fade = TweenService:Create(sound, TweenInfo.new(FallConfig.WIND_FADE_OUT), { Volume = 0 })
	fade.Completed:Once(function()
		sound:Destroy()
	end)
	fade:Play()
end

------------------------------------------------------------------------
-- Speed lines
------------------------------------------------------------------------

local function EnsureSpeedLines(): ScreenGui
	if speedLinesGui and speedLinesGui.Parent then
		return speedLinesGui
	end
	local gui = Instance.new("ScreenGui")
	gui.Name = "FallSpeedLines"
	gui.IgnoreGuiInset = true
	gui.ResetOnSpawn = false
	gui.DisplayOrder = -1 -- under the HUD
	gui.Enabled = false

	table.clear(speedLines)
	for _ = 1, FallConfig.SPEED_LINES_COUNT do
		local line = Instance.new("Frame")
		line.AnchorPoint = Vector2.new(0.5, 0.5)
		line.BorderSizePixel = 0
		line.BackgroundColor3 = FallConfig.SPEED_LINES_COLOR
		-- Local +X points outward once rotated, so the inner end fades away.
		local gradient = Instance.new("UIGradient")
		gradient.Transparency = NumberSequence.new(1, 0)
		gradient.Parent = line
		line.Parent = gui
		table.insert(speedLines, line)
	end

	gui.Parent = UIRef.PlayerGui()
	speedLinesGui = gui
	return gui
end

local function ScatterSpeedLines(intensity: number)
	local camera = Workspace.CurrentCamera
	if not camera then
		return
	end
	local viewport = camera.ViewportSize
	local centre = viewport / 2
	local halfDiagonal = viewport.Magnitude / 2
	for _, line in speedLines do
		local angle = math.random() * math.pi * 2
		local direction = Vector2.new(math.cos(angle), math.sin(angle))
		local inner = halfDiagonal * (0.45 + math.random() * 0.35)
		local length = halfDiagonal * (0.2 + math.random() * 0.35)
		local middle = centre + direction * (inner + length / 2)
		line.Position = UDim2.fromOffset(middle.X, middle.Y)
		line.Size = UDim2.fromOffset(length, 1 + math.random() * 3)
		line.Rotation = math.deg(angle)
		line.BackgroundTransparency = 1 - intensity * (0.35 + math.random() * 0.5)
	end
end

local function UpdateSpeedLines()
	local intensity = 0
	if falling and rootPart then
		local speed = -rootPart.AssemblyLinearVelocity.Y
		local range = FallConfig.SPEED_LINES_FULL_SPEED - FallConfig.MIN_FALL_SPEED
		intensity = math.clamp((speed - FallConfig.MIN_FALL_SPEED) / math.max(range, 1), 0, 1)
	end
	if intensity <= 0 then
		if speedLinesGui then
			speedLinesGui.Enabled = false
		end
		return
	end
	local gui = EnsureSpeedLines()
	gui.Enabled = true
	local now = os.clock()
	if now - lastScatter >= FallConfig.SPEED_LINES_REFRESH then
		lastScatter = now
		ScatterSpeedLines(intensity)
	end
end

------------------------------------------------------------------------
-- Camera
------------------------------------------------------------------------

local function UpdateCamera(dt: number)
	local target = if falling then 1 else 0
	if cameraBlend == 0 and target == 0 then
		return
	end
	local camera = Workspace.CurrentCamera
	if not camera then
		return
	end

	if not cameraOriginal then
		local zoom = (camera.CFrame.Position - camera.Focus.Position).Magnitude
		cameraOriginal = {
			min = LocalPlayer.CameraMinZoomDistance,
			max = LocalPlayer.CameraMaxZoomDistance,
			fov = camera.FieldOfView,
			zoom = zoom,
			target = math.max(math.min(zoom + FallConfig.CAMERA_ZOOM_OUT, FallConfig.CAMERA_MAX_DISTANCE), zoom),
		}
	end
	local original = cameraOriginal :: any

	cameraBlend += (target - cameraBlend) * (1 - math.exp(-FallConfig.CAMERA_BLEND_SPEED * dt))
	if target == 0 and cameraBlend < 0.01 then
		cameraBlend = 0
		LocalPlayer.CameraMinZoomDistance = original.min
		LocalPlayer.CameraMaxZoomDistance = original.max
		camera.FieldOfView = original.fov
		cameraOriginal = nil
		return
	end

	-- Easing out pushes the minimum distance up; easing back pulls the maximum
	-- down, so the player ends at the zoom they had rather than wherever the
	-- fall left it.
	local zoom = original.zoom + (original.target - original.zoom) * cameraBlend
	if falling then
		LocalPlayer.CameraMaxZoomDistance = math.max(original.max, zoom)
		LocalPlayer.CameraMinZoomDistance = zoom
	else
		LocalPlayer.CameraMinZoomDistance = math.min(original.min, zoom)
		LocalPlayer.CameraMaxZoomDistance = math.max(zoom, original.min)
	end
	camera.FieldOfView = original.fov + FallConfig.FOV_BOOST * cameraBlend
end

------------------------------------------------------------------------
-- Ground smash
------------------------------------------------------------------------

local function PlaySmash(position: Vector3, ground: Instance, material: Enum.Material, fallHeight: number)
	local folder = EffectsFolder()
	local groundColor = if ground:IsA("BasePart") then ground.Color else Color3.fromRGB(120, 110, 100)

	-- Shockwave: a flat cylinder growing and fading along the ground.
	local ring = Instance.new("Part")
	ring.Name = "Shockwave"
	ring.Shape = Enum.PartType.Cylinder
	ring.Anchored = true
	ring.CanCollide = false
	ring.CanQuery = false
	ring.CanTouch = false
	ring.CastShadow = false
	ring.Material = Enum.Material.Neon
	ring.Color = groundColor:Lerp(Color3.new(1, 1, 1), 0.6)
	ring.Transparency = 0.2
	ring.Size = Vector3.new(0.3, 2, 2)
	ring.CFrame = CFrame.new(position + Vector3.new(0, 0.2, 0)) * CFrame.Angles(0, 0, math.rad(90))
	ring.Parent = folder
	TweenService:Create(
		ring,
		TweenInfo.new(FallConfig.SMASH_DURATION, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{
			Size = Vector3.new(0.3, FallConfig.SMASH_RING_SIZE, FallConfig.SMASH_RING_SIZE),
			Transparency = 1,
		}
	):Play()
	Debris:AddItem(ring, FallConfig.SMASH_DURATION + 0.1)

	-- Dust burst.
	local dustAnchor = Instance.new("Part")
	dustAnchor.Name = "SmashDust"
	dustAnchor.Anchored = true
	dustAnchor.CanCollide = false
	dustAnchor.CanQuery = false
	dustAnchor.CanTouch = false
	dustAnchor.Transparency = 1
	dustAnchor.Size = Vector3.new(1, 1, 1)
	dustAnchor.CFrame = CFrame.new(position)
	dustAnchor.Parent = folder
	local dust = Instance.new("ParticleEmitter")
	dust.Texture = DUST_TEXTURE
	dust.Color = ColorSequence.new(groundColor:Lerp(Color3.new(1, 1, 1), 0.3))
	dust.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 2), NumberSequenceKeypoint.new(1, 7) })
	dust.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.3), NumberSequenceKeypoint.new(1, 1) })
	dust.Lifetime = NumberRange.new(0.6, 1)
	dust.Speed = NumberRange.new(25, 45)
	dust.SpreadAngle = Vector2.new(85, 85)
	dust.Drag = 4
	dust.RotSpeed = NumberRange.new(-90, 90)
	dust.Rotation = NumberRange.new(0, 360)
	dust.Enabled = false
	dust.Parent = dustAnchor
	dust:Emit(FallConfig.SMASH_DUST_COUNT)
	Debris:AddItem(dustAnchor, 1.5)

	-- Debris chunks. Non-colliding so none can knock the player who just landed.
	for _ = 1, FallConfig.SMASH_DEBRIS_COUNT do
		local chunk = Instance.new("Part")
		chunk.Name = "SmashDebris"
		chunk.Size = Vector3.one * (0.6 + math.random() * 0.8)
		chunk.Color = groundColor
		chunk.Material = material
		chunk.CanCollide = false
		chunk.CanQuery = false
		chunk.CanTouch = false
		chunk.CFrame = CFrame.new(position + Vector3.new(0, 1, 0))
			* CFrame.Angles(math.random() * 6, math.random() * 6, math.random() * 6)
		local angle = math.random() * math.pi * 2
		chunk.AssemblyLinearVelocity = Vector3.new(math.cos(angle) * 30, 35 + math.random() * 25, math.sin(angle) * 30)
		chunk.AssemblyAngularVelocity = Vector3.new(math.random() * 20, math.random() * 20, math.random() * 20)
		chunk.Parent = folder
		TweenService:Create(
			chunk,
			TweenInfo.new(FallConfig.SMASH_DEBRIS_LIFETIME, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
			{ Transparency = 1 }
		):Play()
		Debris:AddItem(chunk, FallConfig.SMASH_DEBRIS_LIFETIME)
	end

	CameraShakeController.Shake(
		if fallHeight >= FallConfig.BIG_FALL_HEIGHT then FallConfig.SHAKE_BIG else FallConfig.SHAKE_SMALL
	)

	local sfx = SoundService:FindFirstChild("SFX")
	local sound = sfx and sfx:FindFirstChild(FallConfig.SMASH_SOUND)
	if sound and sound:IsA("Sound") then
		SoundController.PlayLocalSound(sound)
	end
end

------------------------------------------------------------------------
-- Fall lifecycle
------------------------------------------------------------------------

local function StartFall(fromY: number)
	local hum, root = humanoid :: Humanoid, rootPart :: BasePart
	falling = true
	fallStartedAt = os.clock()
	fallStartY = fromY
	lastPosition = root.Position
	steered = false

	local look = root.CFrame.LookVector
	local flat = Vector3.new(look.X, 0, look.Z)
	fallYaw = if flat.Magnitude > 1e-3 then CFrame.lookAt(Vector3.zero, flat.Unit) else CFrame.identity

	-- PlatformStand stops the Humanoid from righting itself (and the Animate
	-- script from posing the body), leaving the AlignOrientation in charge.
	hum.PlatformStand = true
	hum.AutoRotate = false

	local newAttachment = Instance.new("Attachment")
	newAttachment.Name = "FallAttachment"
	newAttachment.Parent = root
	attachment = newAttachment

	local newAlign = Instance.new("AlignOrientation")
	newAlign.Name = "FallAlign"
	newAlign.Mode = Enum.OrientationAlignmentMode.OneAttachment
	newAlign.Attachment0 = newAttachment
	newAlign.MaxTorque = MAX_TORQUE
	newAlign.Responsiveness = FallConfig.ALIGN_RESPONSIVENESS
	newAlign.CFrame = root.CFrame.Rotation
	newAlign.Parent = root
	align = newAlign

	CreateTrails()
	StartWind()
end

-- landed: the character has already been stood on the ground by Land. Otherwise
-- the fall was cut short, and anything other than a climb (which places the
-- character itself) gets stood back upright where it is.
local function EndFall(landed: boolean)
	if not falling then
		return
	end
	falling = false
	peakY = nil
	lastPosition = nil

	if align then
		align:Destroy()
		align = nil
	end
	if attachment then
		attachment:Destroy()
		attachment = nil
	end
	DestroyTrails()
	StopWind()

	if humanoid then
		humanoid.PlatformStand = false
		humanoid.AutoRotate = true
	end
	if not landed and rootPart and rootPart.Parent and not ClimbMovement.IsClimbing() then
		rootPart.CFrame = CFrame.new(rootPart.Position) * fallYaw
	end
end

local function UpdatePose()
	if not align then
		return
	end
	local elapsed = os.clock() - fallStartedAt
	local progress = math.clamp(elapsed / FallConfig.FLIP_DURATION, 0, 1)
	local eased = 1 - (1 - progress) ^ 3
	local wobble = if progress >= 1
		then math.rad(FallConfig.WOBBLE_ANGLE) * math.sin(elapsed * FallConfig.WOBBLE_SPEED * math.pi * 2)
		else 0
	-- Head-down, the forward tip leaves the chest facing back along fallYaw, so
	-- once steering the pose is turned round to face the way it's moving. The
	-- AlignOrientation smooths the turn.
	
	-- Negative about the facing's right axis tips the head forward into a dive.
	align.CFrame = fallYaw * CFrame.Angles( (-math.pi + math.pi /4) * eased + wobble, 0, 0)
end

-- Looks ahead along this step's fall; if the ground is within reach, stands
-- the character on it and returns true.
local function TryLand(dt: number): boolean
	local hum, root = humanoid :: Humanoid, rootPart :: BasePart
	local standHeight = StandHeight()
	local downSpeed = math.max(-root.AssemblyLinearVelocity.Y, 0)
	local reach = downSpeed * dt * 1.5 + standHeight + 0.5

	local exclude: { Instance } = { character :: Model, EffectsFolder() }
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	-- Skip anything non-solid in the way (the ladder's hitbox, trigger zones).
	for _ = 1, 6 do
		params.FilterDescendantsInstances = exclude
		local result = Workspace:Raycast(root.Position, Vector3.new(0, -reach, 0), params)
		if not result then
			return false
		end
		local hit = result.Instance
		if hit:IsA("BasePart") and not hit.CanCollide then
			table.insert(exclude, hit)
			continue
		end

		local fallHeight = fallStartY - result.Position.Y
		EndFall(true)
		;(character :: Model):PivotTo(CFrame.new(result.Position + Vector3.new(0, standHeight, 0)) * fallYaw)
		root.AssemblyLinearVelocity = Vector3.zero
		root.AssemblyAngularVelocity = Vector3.zero
		hum:ChangeState(Enum.HumanoidStateType.Landed)
		PlaySmash(result.Position, hit, result.Material, fallHeight)
		return true
	end
	return false
end

local function Step(dt: number)
	local hum, root = humanoid, rootPart
	if not (hum and root and root.Parent and hum.Health > 0) then
		EndFall(false)
		peakY = nil
		return
	end

	if falling then
		if ClimbMovement.IsClimbing() or MountController.IsMounted() then
			EndFall(false)
			return
		end
		local expected = root.AssemblyLinearVelocity.Magnitude * dt + TELEPORT_SLACK
		if lastPosition and (root.Position - lastPosition).Magnitude > expected then
			EndFall(false) -- something moved the character (a teleport)
			return
		end
		lastPosition = root.Position

		-- PlatformStand turns off the Humanoid's air control, so steer here.
		-- MoveDirection still follows the input (camera-relative, world space).
		-- Until the player first steers, the drift the fall started with is
		-- kept (clamped below); after that, no input means no sideways speed.
		local velocity = root.AssemblyLinearVelocity
		local move = Vector3.new(hum.MoveDirection.X, 0, hum.MoveDirection.Z)
		if move.Magnitude > 1e-3 then
			steered = true
			fallYaw = CFrame.lookAt(Vector3.zero, move.Unit)
			root.AssemblyLinearVelocity = move.Unit * FallConfig.MOVE_SPEED + Vector3.new(0, velocity.Y, 0)
		elseif steered then
			root.AssemblyLinearVelocity = Vector3.new(0, velocity.Y, 0)
		end

		velocity = root.AssemblyLinearVelocity
		local horizontal = Vector3.new(velocity.X, 0, velocity.Z)
		if not steered and horizontal.Magnitude > FallConfig.MAX_HORIZONTAL_SPEED then
			root.AssemblyLinearVelocity = horizontal.Unit * FallConfig.MAX_HORIZONTAL_SPEED
				+ Vector3.new(0, velocity.Y, 0)
		end

		if TryLand(dt) then
			return
		end
		UpdatePose()
		return
	end

	local state = hum:GetState()
	local airborne = (state == Enum.HumanoidStateType.Freefall or state == Enum.HumanoidStateType.Jumping)
		and not ClimbMovement.IsClimbing()
		and not MountController.IsMounted()
	if not airborne then
		peakY = nil
		return
	end

	local y = root.Position.Y
	peakY = math.max(peakY or y, y)
	if (peakY :: number) - y >= FallConfig.START_DISTANCE and -root.AssemblyLinearVelocity.Y >= FallConfig.MIN_FALL_SPEED then
		StartFall(peakY :: number)
	end
end

local function OnCharacterAdded(newCharacter: Model)
	EndFall(false)
	DestroyTrails()
	peakY = nil
	character = newCharacter
	humanoid = newCharacter:WaitForChild("Humanoid") :: Humanoid
	rootPart = newCharacter:WaitForChild("HumanoidRootPart") :: BasePart
end

function FallController.Start()
	if LocalPlayer.Character then
		task.spawn(OnCharacterAdded, LocalPlayer.Character)
	end
	LocalPlayer.CharacterAdded:Connect(OnCharacterAdded)

	-- PreSimulation: the landing look-ahead has to run before physics resolves
	-- the contact, or the impact has already bounced.
	RunService.PreSimulation:Connect(Step)
	RunService.RenderStepped:Connect(function(dt)
		UpdateCamera(dt)
		UpdateSpeedLines()
	end)
end

return FallController
