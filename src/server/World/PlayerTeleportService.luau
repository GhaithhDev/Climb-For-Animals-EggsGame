--[[
	PlayerTeleportService

	The server half of HUD.Teleport (TeleportController): validates a
	Teleport.Request and moves the character itself. Shops lands at the
	matching marker part under Functional.PlayerTeleport; Pen lands at the
	player's own base - the plot's PlotSpawnLocations part, which is exactly
	what PlotBaseSpawner pivots the base model to.

	Server-side rather than a client PivotTo (the way the tutorial does it)
	for two reasons: every destination is on the ground, and
	ZoneTrackerService claims a carried egg the moment its carrier lands there,
	so the "no teleporting while carrying an egg" rule has to live where the
	client can't skip it. The cost of moving from here is that other things are
	already driving the character - a treadmill lock re-pins it every Heartbeat,
	a climb holds it with a client-side AlignPosition - and each of them beats a
	PivotTo. TeleportPrep detaches both; see its header.

	Landing: the marker's facing is flattened to yaw (the Shops part is
	pitched a few degrees to sit on sloped ground, and a pitched character
	CFrame tips the humanoid), and the character is stood on whatever
	collidable floor a raycast finds under the marker - skipping rigs already
	standing there - so a marker embedded in the ground or a base pivot a few
	studs above it both land cleanly.
]]

--//Services
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local Workspace = game:GetService("Workspace")

--//Configs
local RemoteConfig = require(ReplicatedStorage.Shared.Configs.RemoteConfig)
local TeleportConfig = require(ReplicatedStorage.Shared.Configs.TeleportConfig)

--//Modules
local Notify = require(ReplicatedStorage.Shared.Modules.Notify)

--//Packages
local Net = require(ReplicatedStorage.Shared.Packages.Net)

--//Services
local AreaEggsService = require(ServerScriptService.Server.Eggs.AreaEggsService)
local PlotAssignment = require(ServerScriptService.Server.Plot.PlotAssignment)
local PlotBaseSpawner = require(ServerScriptService.Server.Plot.PlotBaseSpawner)
local TeleportPrep = require(ServerScriptService.Server.World.TeleportPrep)

local PlayerTeleportService = {}

local lastTeleportAt: { [Player]: number } = {}

local markerFolder: Instance? = nil

local function GetMarkerFolder(): Instance?
	if markerFolder then
		return markerFolder
	end
	local current: Instance = Workspace
	for _, name in TeleportConfig.MARKER_FOLDER_PATH do
		local child = current:FindFirstChild(name)
		if not child then
			return nil
		end
		current = child
	end
	markerFolder = current
	return current
end

local function GetRig(player: Player): (Model?, Humanoid?, BasePart?)
	local rig = player.Character
	if not rig or not rig.Parent then
		return nil
	end
	local humanoid = rig:FindFirstChildWhichIsA("Humanoid")
	local rootPart = rig:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not humanoid or humanoid.Health <= 0 or not rootPart then
		return nil
	end
	return rig, humanoid, rootPart
end

-- The player's own base: the plot's PlotSpawnLocations part. nil until they
-- have a plot and it's built.
local function GetBaseCFrame(player: Player): CFrame?
	local plotFolder = PlotAssignment.GetOwnedPlotFolder(player)
	local plotNumber = plotFolder and PlotBaseSpawner.GetPlotNumber(plotFolder)
	local spawnLocation = plotNumber and PlotBaseSpawner.GetSpawnLocation(plotNumber)
	return spawnLocation and spawnLocation.CFrame
end

local function ResolveMarkerCFrame(player: Player, destination: string): CFrame?
	if destination == TeleportConfig.Destinations.Pen then
		local baseCFrame = GetBaseCFrame(player)
		if not baseCFrame then
			Notify.Send(player, "error", "Your base isn't ready yet!")
			return nil
		end
		return baseCFrame
	end

	local folder = GetMarkerFolder()
	local marker = folder and folder:FindFirstChild(destination)
	if not (marker and marker:IsA("BasePart")) then
		warn(`PlayerTeleportService: no marker part '{destination}' under Workspace.{table.concat(TeleportConfig.MARKER_FOLDER_PATH, ".")}`)
		return nil
	end
	return marker.CFrame
end

-- The Y of the first collidable, non-rig surface under the marker, or nil.
local function FindFloorY(markerPosition: Vector3, rig: Model): number?
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.RespectCanCollide = true
	local excluded: { Instance } = { rig }

	local origin = markerPosition + Vector3.new(0, TeleportConfig.FLOOR_RAY_UP, 0)
	local direction = Vector3.new(0, -TeleportConfig.FLOOR_RAY_DOWN, 0)

	for _ = 1, TeleportConfig.FLOOR_RAY_MAX_RIG_SKIPS + 1 do
		params.FilterDescendantsInstances = excluded
		local result = Workspace:Raycast(origin, direction, params)
		if not result then
			return nil
		end

		-- Whoever is standing on the spot isn't the floor: step past their
		-- whole model and cast again.
		local hitModel = result.Instance:FindFirstAncestorWhichIsA("Model")
		if hitModel and hitModel:FindFirstChildWhichIsA("Humanoid") then
			table.insert(excluded, hitModel)
			continue
		end

		return result.Position.Y
	end
	return nil
end

local function LandingCFrame(marker: CFrame, rig: Model, humanoid: Humanoid, rootPart: BasePart): CFrame
	local look = marker.LookVector * Vector3.new(1, 0, 1)
	if look.Magnitude < 1e-3 then
		look = rig:GetPivot().LookVector * Vector3.new(1, 0, 1)
	end
	if look.Magnitude < 1e-3 then
		look = Vector3.zAxis
	end

	local floorY = FindFloorY(marker.Position, rig) or marker.Position.Y
	local standHeight = humanoid.HipHeight + rootPart.Size.Y / 2
	local position = Vector3.new(marker.Position.X, floorY + standHeight, marker.Position.Z)
	return CFrame.lookAt(position, position + look.Unit)
end

local function OnRequestTeleport(player: Player, destination: unknown)
	if typeof(destination) ~= "string" or not TeleportConfig.Destinations[destination] then
		return
	end

	local rig, humanoid, rootPart = GetRig(player)
	if not (rig and humanoid and rootPart) then
		return
	end

	local now = os.clock()
	if now - (lastTeleportAt[player] or 0) < TeleportConfig.COOLDOWN then
		return
	end

	if AreaEggsService.GetCarriedCount(rig) > 0 then
		Notify.Send(player, "error", "You can't teleport while carrying an egg!")
		return
	end

	local markerCFrame = ResolveMarkerCFrame(player, destination)
	if not markerCFrame then
		return
	end

	lastTeleportAt[player] = now
	PlayerTeleportService.TeleportToCFrame(player, markerCFrame)
end

-- Moves the player's character onto the floor under `markerCFrame`, facing its
-- yaw. Also used by the tutorial, which skips the HUD button's cooldown and egg
-- checks. Returns false if there's no live character to move.
function PlayerTeleportService.TeleportToCFrame(player: Player, markerCFrame: CFrame): boolean
	local rig, humanoid, rootPart = GetRig(player)
	if not (rig and humanoid and rootPart) then
		return false
	end

	-- Releases a treadmill lock and tells the client to let go of any ladder.
	-- The returned grace is deliberately not waited on: 150ms added to every
	-- button press is a worse trade than a one-frame tug in the rare case where
	-- the player was climbing, and ClimbLoop's displacement guard catches that.
	TeleportPrep.Prepare(player)

	rootPart.AssemblyLinearVelocity = Vector3.zero
	rootPart.AssemblyAngularVelocity = Vector3.zero
	rig:PivotTo(LandingCFrame(markerCFrame, rig, humanoid, rootPart))
	return true
end

-- Sends the player home to their own base, or to the world SpawnLocation if
-- the base isn't ready. No cooldown or carrying check - ZoneTrackerService
-- uses it to rescue someone who fell off the map, after banking their eggs.
function PlayerTeleportService.TeleportToBase(player: Player): boolean
	local spawnLocation = Workspace:FindFirstChildWhichIsA("SpawnLocation")
	local destination = GetBaseCFrame(player) or (spawnLocation and spawnLocation.CFrame)
	if not destination then
		return false
	end
	return PlayerTeleportService.TeleportToCFrame(player, destination)
end

function PlayerTeleportService.Start()
	Net:Connect(RemoteConfig.Teleport.Request.Name, OnRequestTeleport)

	Players.PlayerRemoving:Connect(function(player)
		lastTeleportAt[player] = nil
	end)
end

return PlayerTeleportService
