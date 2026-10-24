--[[
	AltitudeBarController

	HUD.AltitudeBar: a vertical bar on the right showing every player's height
	against the stacked areas, visible from the start of a climb until the
	local player lands back on the ground.

	Showing/hiding: when a climb starts the bar slides in from the right while
	HUD.X2Speed and everything in HUD.Monetization slide out the same way to
	make room. Letting go of the ladder doesn't swap them back - standing on an
	area's floor or falling keeps the bar up - only landing on the ground under
	the areas does (the same moment ZoneTrackerService banks a carried egg).
	The moves go through
	HUDSlideController.TweenRestingPosition so they don't fight the HUD sliding
	away under a popup.

	The bar is authored in Studio as equal-height segments, bottom to top:
	Track.Segments.Ground (ground -> first floor), then one per area named after
	it (that floor -> the next), the top area being a cap. A height maps to a
	point inside its segment, so every area stays readable even though the gaps
	grow towards the top. Floor heights come from StaminaAreas.

	Markers are clones of Markers.MarkerTemplate (Avatar headshot, Arrow, and a
	"You" label shown only on the local player's). The local player's height is
	read from their own character every frame; everyone else's from the
	AltitudeConfig.ATTRIBUTE Player attribute AltitudeService publishes, since
	their characters may be streamed out here.
]]

--//Services
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

--//Configs
local AltitudeConfig = require(ReplicatedStorage.Shared.Configs.AltitudeConfig)
local WorldConfig = require(ReplicatedStorage.Shared.Configs.WorldConfig)

--//Modules
local StaminaAreas = require(ReplicatedStorage.Shared.Modules.StaminaAreas)

--//Controllers
local ClimbMovement = require(script.Parent.Parent.Climb.ClimbMovement)
local HUDSlideController = require(script.Parent.HUDSlideController)
local UIRef = require(script.Parent.UIRef)

local LocalPlayer = Players.LocalPlayer

local TWEEN_INFO = TweenInfo.new(AltitudeConfig.TWEEN_TIME, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

type Marker = { frame: Frame, current: number? }
type Mover = { element: GuiObject, restPosition: UDim2 }

--//Cache
local bar: Frame? = nil
local markersFrame: Frame? = nil
local template: Frame? = nil
local barRestPosition: UDim2 = UDim2.new()
local movers: { Mover } = {}
local markers: { [Player]: Marker } = {}
local shown = false
-- Segment boundaries bottom to top; rebuilt when the area heights change.
local bounds: { number } = {}

local AltitudeBarController = {}

local function RebuildBounds()
	local list = { WorldConfig.GroundHeight }
	local areas = StaminaAreas.GetAreas()
	for _, area in areas do
		table.insert(list, area.Height)
	end
	if #areas > 0 then
		table.insert(list, areas[#areas].Height + AltitudeConfig.TOP_CAP_HEIGHT)
	end
	bounds = list
end

-- 0 at the bottom of the bar, 1 at the top.
local function Fraction(y: number): number
	local segments = #bounds - 1
	if segments < 1 or y <= bounds[1] then
		return 0
	end
	for i = 1, segments do
		if y < bounds[i + 1] then
			return ((i - 1) + (y - bounds[i]) / (bounds[i + 1] - bounds[i])) / segments
		end
	end
	return 1
end

------------------------------------------------------------------------
-- Show / hide
------------------------------------------------------------------------

local function SetShown(nextShown: boolean)
	if shown == nextShown or not bar then
		return
	end
	shown = nextShown
	HUDSlideController.TweenRestingPosition(
		bar :: Frame,
		if nextShown then barRestPosition else barRestPosition + AltitudeConfig.HIDDEN_OFFSET,
		TWEEN_INFO
	)
	for _, mover in movers do
		HUDSlideController.TweenRestingPosition(
			mover.element,
			if nextShown then mover.restPosition + AltitudeConfig.HIDDEN_OFFSET else mover.restPosition,
			TWEEN_INFO
		)
	end
end

-- Hiding waits for UpdateShown to see the player land.
local function OnClimbingChanged(climbing: boolean)
	if climbing then
		SetShown(true)
	end
end

-- Off the ladder and standing on the ground under the areas - not on one of
-- their floors, and not mid-fall.
local function IsLandedOnGround(): boolean
	if ClimbMovement.IsClimbing() then
		return false
	end
	local character = LocalPlayer.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local rootPart = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not (humanoid and rootPart) or humanoid.FloorMaterial == Enum.Material.Air then
		return false
	end
	return StaminaAreas.AreaAtHeight(rootPart.Position.Y) == nil
end

local function UpdateShown()
	if shown and IsLandedOnGround() then
		SetShown(false)
	end
end

------------------------------------------------------------------------
-- Markers
------------------------------------------------------------------------

local function GetMarker(player: Player): Marker?
	local existing = markers[player]
	if existing then
		return existing
	end
	if not (template and markersFrame) then
		return nil
	end
	local frame = template:Clone()
	frame.Name = `Marker_{player.UserId}`
	frame.Visible = true
	local avatar = frame:FindFirstChild("Avatar")
	if avatar and avatar:IsA("ImageLabel") then
		avatar.Image = `rbxthumb://type=AvatarHeadShot&id={player.UserId}&w=150&h=150`
	end
	local you = frame:FindFirstChild("You")
	if you and you:IsA("GuiObject") then
		you.Visible = player == LocalPlayer
	end
	-- Ours draws over everyone else's when they overlap.
	frame.ZIndex = if player == LocalPlayer then 10 else 1
	frame.Parent = markersFrame
	local marker = { frame = frame, current = nil }
	markers[player] = marker
	return marker
end

local function RemoveMarker(player: Player)
	local marker = markers[player]
	if marker then
		marker.frame:Destroy()
		markers[player] = nil
	end
end

local function HeightOf(player: Player): number?
	if player == LocalPlayer then
		local character = player.Character
		local rootPart = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
		if rootPart then
			return rootPart.Position.Y
		end
	end
	local altitude = player:GetAttribute(AltitudeConfig.ATTRIBUTE)
	return if typeof(altitude) == "number" then altitude else nil
end

local function UpdateMarkers(dt: number)
	-- Nothing to draw while the bar is parked off screen.
	if not (shown and bar) then
		return
	end
	local alpha = 1 - math.exp(-AltitudeConfig.MARKER_SMOOTHING * dt)
	for _, player in Players:GetPlayers() do
		local height = HeightOf(player)
		local marker = GetMarker(player)
		if not marker then
			continue
		end
		if not height then
			marker.frame.Visible = false
			continue
		end
		local target = 1 - Fraction(height)
		marker.current = if marker.current then marker.current + (target - marker.current) * alpha else target
		marker.frame.Visible = true
		marker.frame.Position = UDim2.fromScale(0, marker.current :: number)
	end
end

------------------------------------------------------------------------

-- Rests at its authored Position, read from the StarterGui copy: the live one
-- may be mid-bob (Floaty), and capturing that would park it a few pixels off.
local function AddMover(element: Instance, authoredPath: { string })
	if not element:IsA("GuiObject") then
		return
	end
	local authored: Instance? = game:GetService("StarterGui"):FindFirstChild("HUD")
	for _, name in authoredPath do
		authored = authored and authored:FindFirstChild(name)
	end
	local restPosition = if authored and authored:IsA("GuiObject") then authored.Position else element.Position
	table.insert(movers, { element = element, restPosition = restPosition })
end

function AltitudeBarController.Start()
	UIRef.OnReady({ "HUD", "AltitudeBar" }, function(resolved)
		local frame = resolved :: Frame
		markersFrame = frame:WaitForChild("Markers") :: Frame
		template = (markersFrame :: Frame):WaitForChild("MarkerTemplate") :: Frame
		;(template :: Frame).Visible = false

		barRestPosition = frame.Position
		frame.Position = barRestPosition + AltitudeConfig.HIDDEN_OFFSET
		frame.Visible = true
		bar = frame

		-- What slides out to make room: the 2x speed button and every
		-- monetization button, each from where it was authored.
		local hud = UIRef.HUD()
		local x2 = hud:FindFirstChild("X2Speed")
		if x2 then
			AddMover(x2, { "X2Speed" })
		end
		local monetization = hud:FindFirstChild("Monetization")
		if monetization then
			for _, child in monetization:GetChildren() do
				AddMover(child, { "Monetization", child.Name })
			end
		end

		if ClimbMovement.IsClimbing() then
			OnClimbingChanged(true)
		end
	end)

	task.spawn(StaminaAreas.OnChanged, RebuildBounds)
	ClimbMovement.ClimbingChanged:Connect(OnClimbingChanged)
	Players.PlayerRemoving:Connect(RemoveMarker)
	RunService.RenderStepped:Connect(function(dt)
		UpdateShown()
		UpdateMarkers(dt)
	end)
end

return AltitudeBarController
