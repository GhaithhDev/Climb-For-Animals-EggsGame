--[[
	PlacementPreviewController

	While an egg or animal Tool is equipped and the mouse is over the local
	player's own base, shows a semi-transparent copy of what a click would
	place, standing exactly where it would land - tinted green if the server
	would accept that click, red if it would refuse it. Purely cosmetic: the
	click itself still goes through PlaceEggController/PlaceAnimalController,
	and the server re-checks everything.

	The checks below mirror GrowingEggsService.ValidatePlaceEgg and
	AnimalsService.ValidatePlaceAnimal by hand - those helpers live in
	server-only services, so there's nothing shared to require. Change one side,
	change the other.

	Mouse only: a touch device has no hover, and GetMouseLocation there is just
	the last tap - which is where the previous egg/animal already went.
]]

--//Services
local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

--//Configs
local BaseUpgradesConfig = require(ReplicatedStorage.Shared.Configs.BaseUpgradesConfig)
local GrowingEggsConfig = require(ReplicatedStorage.Shared.Configs.GrowingEggsConfig)
local PlacementPreviewConfig = require(ReplicatedStorage.Shared.Configs.PlacementPreviewConfig)
local PlotConfig = require(ReplicatedStorage.Shared.Configs.PlotConfig)
local WorldConfig = require(ReplicatedStorage.Shared.Configs.WorldConfig)

--//Packages
local Trove = require(ReplicatedStorage.Shared.Packages.Trove)
local PlayerDataClient = require(script.Parent.Parent.Data.PlayerDataClient)

local localPlayer = Players.LocalPlayer

local EggModels = ReplicatedStorage.Shared.Assets.Eggs
local AnimalModels = ReplicatedStorage.Shared.Assets.Animals

type Preview = {
	tool: Tool,
	model: Model,
	-- Each part's own template Color, so the tint can be re-blended from it
	-- whenever validity flips instead of compounding onto the last tint.
	baseColors: { [BasePart]: Color3 },
	canPlace: boolean?,
	-- Pivot relative to the model's bounding-box bottom-centre, so placing it
	-- each frame is one PivotTo instead of re-measuring the bounding box
	-- (ModelUtils.AlignModelBottom's result, precomputed).
	pivotFromBottom: CFrame,
	-- Ground-snaps the hovered point and decides validity, mirroring the
	-- matching server validator. nil position = nowhere to stand it.
	resolve: (hit: Vector3, plotFolder: Instance, base: Model, character: Model) -> (Vector3?, boolean),
}

local PlacementPreviewController = {}

-- reused across spawns: :Clean()'d at the start of every ListenToCharacter
-- call so only the current character's connections are ever live
local characterTrove = Trove.new()
-- Owns the ghost model and the RenderStepped loop - cleaned on every tool swap
local previewTrove = Trove.new()
local preview: Preview? = nil

local raycastParams = RaycastParams.new()
raycastParams.FilterType = Enum.RaycastFilterType.Exclude

local footprintRadiusCache: { [string]: number } = {}

local function IsPlaceableTool(instance: Instance): boolean
	return instance:IsA("Tool") and (instance:GetAttribute("EggId") ~= nil or instance:GetAttribute("AnimalId") ~= nil)
end

local function FindOwnedPlotFolder(): Instance?
	local functional = Workspace:FindFirstChild("Functional")
	local spawns = functional and functional:FindFirstChild("Spawns")
	local plotsFolder = spawns and spawns:FindFirstChild("Plots")
	if not plotsFolder then
		return nil
	end

	for _, plotFolder in plotsFolder:GetChildren() do
		if plotFolder:GetAttribute(PlotConfig.OWNER_ATTRIBUTE) == localPlayer.UserId then
			return plotFolder
		end
	end
	return nil
end

local function GetBase(plotFolder: Instance): Model?
	return plotFolder:FindFirstChildWhichIsA("Model")
end

-- GrowingEggsService.IsWithinBase / AnimalsService.IsWithinBase, with the
-- padding pulled out: 0 answers "is the mouse over the base at all" (show the
-- preview), EDGE_PADDING answers "would the server accept it" (green vs red).
local function IsWithinBase(base: Model, position: Vector3, padding: number): boolean
	local cframe, size = base:GetBoundingBox()
	local relative = cframe:PointToObjectSpace(position)
	return math.abs(relative.X) <= size.X / 2 - padding and math.abs(relative.Z) <= size.Z / 2 - padding
end

-- SpawnsEggsService.GetEggFootprintRadius at full scaleFraction. The template's
-- unscaled size never changes, so it's measured once per egg name.
local function GetEggFootprintRadius(eggName: string, eggScale: number): number?
	local unscaled = footprintRadiusCache[eggName]
	if not unscaled then
		local template = EggModels:FindFirstChild(eggName)
		if not template or not template:IsA("Model") then
			return nil
		end
		local _, size = template:GetBoundingBox()
		unscaled = math.max(size.X, size.Z) / 2
		footprintRadiusCache[eggName] = unscaled
	end
	return unscaled * eggScale
end

-- GrowingEggsService.IsFreeInBase, read off the replicated egg models'
-- EggName/EggScale/RestPosition attributes.
local function IsFreeOfEggs(plotFolder: Instance, position: Vector3, radius: number): boolean
	local growingEggsFolder = plotFolder:FindFirstChild("GrowingEggs")
	if not growingEggsFolder then
		return true
	end

	for _, eggModel in growingEggsFolder:GetChildren() do
		local otherEggName = eggModel:GetAttribute("EggName")
		local otherEggScale = eggModel:GetAttribute("EggScale")
		local otherPosition = eggModel:GetAttribute("RestPosition")
		if not (otherEggName and otherEggScale and otherPosition) then
			continue
		end

		local otherRadius = GetEggFootprintRadius(otherEggName, otherEggScale)
		if not otherRadius then
			continue
		end

		local minDistance = radius + otherRadius + GrowingEggsConfig.MIN_EGG_GAP
		local distance = (Vector2.new(position.X, position.Z) - Vector2.new(otherPosition.X, otherPosition.Z)).Magnitude
		if distance < minDistance then
			return false
		end
	end
	return true
end

-- AnimalsService's capacity check, against the server's own count of
-- PlayerData.BaseAnimals (not the plot's BaseAnimals folder, which is one
-- short while a base pet is being ridden). No count yet means the profile
-- hasn't loaded, and the server refuses every placement until it has.
local function HasBaseRoom(): boolean
	local count = localPlayer:GetAttribute(BaseUpgradesConfig.BASE_ANIMAL_COUNT_ATTRIBUTE)
	if count == nil then
		return false
	end

	local level = PlayerDataClient.Get("BaseLevel") or 1
	local levelConfig = BaseUpgradesConfig.Levels[level]
	local capacity = levelConfig and levelConfig.AnimalCapacity
	return capacity == nil or count < capacity
end

-- AnimalsService.SnapToGround: straight down from just above the hovered spot.
local function SnapAnimalToGround(position: Vector3, character: Model): Vector3?
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { character }

	local origin = Vector3.new(position.X, position.Y + 50, position.Z)
	local result = Workspace:Raycast(origin, Vector3.new(0, -100, 0), params)
	return result and result.Position or nil
end

local function ResolveEgg(eggName: string, eggScale: number)
	return function(hit: Vector3, plotFolder: Instance, base: Model): (Vector3?, boolean)
		-- GrowingEggsService.SnapToGround
		local position = Vector3.new(hit.X, WorldConfig.GroundHeight, hit.Z)
		local radius = GetEggFootprintRadius(eggName, eggScale)
		local canPlace = radius ~= nil
			and IsWithinBase(base, position, GrowingEggsConfig.EDGE_PADDING)
			and IsFreeOfEggs(plotFolder, position, radius)
		return position, canPlace
	end
end

local function ResolveAnimal(hit: Vector3, _plotFolder: Instance, base: Model, character: Model): (Vector3?, boolean)
	local position = SnapAnimalToGround(hit, character)
	if not position then
		return nil, false
	end
	return position, IsWithinBase(base, position, GrowingEggsConfig.EDGE_PADDING) and HasBaseRoom()
end

-- A see-through, inert copy of `template`: nothing on it collides, gets hit by
-- the click raycast, runs, prompts, or carries the template's tags (TagBinder
-- and friends would otherwise bind effects to it the moment it's parented).
local function BuildGhost(template: Model, scale: number): Model
	local model = template:Clone()
	-- Before stripping: animal templates are scaled with their Humanoid still
	-- in, same as AnimalsService.SpawnBaseAnimal, so the ghost matches the
	-- real animal's size.
	model:ScaleTo(scale)

	for _, tag in model:GetTags() do
		model:RemoveTag(tag)
	end

	for _, descendant in model:GetDescendants() do
		for _, tag in descendant:GetTags() do
			descendant:RemoveTag(tag)
		end

		if descendant:IsA("BasePart") then
			descendant.Anchored = true
			descendant.CanCollide = false
			descendant.CanQuery = false
			descendant.CanTouch = false
			descendant.CastShadow = false
			descendant.Transparency = math.max(descendant.Transparency, PlacementPreviewConfig.GHOST_TRANSPARENCY)
		elseif descendant:IsA("Decal") then
			descendant.Transparency = math.max(descendant.Transparency, PlacementPreviewConfig.GHOST_TRANSPARENCY)
		elseif
			descendant:IsA("LuaSourceContainer")
			or descendant:IsA("Humanoid")
			or descendant:IsA("ProximityPrompt")
			or descendant:IsA("BillboardGui")
			or descendant:IsA("Sound")
			or descendant:IsA("ParticleEmitter")
		then
			descendant:Destroy()
		end
	end

	return model
end

local function BuildPreview(tool: Tool): Preview?
	local template: Instance?, scale: number?, resolve
	local eggName = tool:GetAttribute("EggName")
	local animalName = tool:GetAttribute("AnimalName")
	if tool:GetAttribute("EggId") and eggName then
		-- Full-grown size, not the baby size it first appears at: the
		-- too-close-to-another-egg check is against the full-grown footprint,
		-- so this is the size that makes a red ghost read as "overlapping".
		scale = tool:GetAttribute("EggScale")
		template = EggModels:FindFirstChild(eggName)
		resolve = scale and ResolveEgg(eggName, scale)
	elseif tool:GetAttribute("AnimalId") and animalName then
		scale = tool:GetAttribute("Scale")
		template = AnimalModels:FindFirstChild(animalName)
		resolve = ResolveAnimal
	end
	if not (template and template:IsA("Model") and scale and resolve) then
		return nil
	end

	local model = BuildGhost(template, scale)
	model.Name = "PlacementPreview"

	local baseColors = {}
	for _, descendant in model:GetDescendants() do
		if descendant:IsA("BasePart") then
			baseColors[descendant] = descendant.Color
		end
	end

	local boundingCFrame, size = model:GetBoundingBox()
	local bottomCenter = boundingCFrame.Position - Vector3.new(0, size.Y / 2, 0)

	return {
		tool = tool,
		model = model,
		baseColors = baseColors,
		canPlace = nil,
		pivotFromBottom = model:GetPivot() - bottomCenter,
		resolve = resolve,
	}
end

local function Hide()
	if preview and preview.model.Parent then
		preview.model.Parent = nil
	end
end

local function Update()
	local current = preview
	local camera = Workspace.CurrentCamera
	local character = localPlayer.Character
	if not (current and camera and character and UserInputService.MouseEnabled) then
		Hide()
		return
	end

	local plotFolder = FindOwnedPlotFolder()
	local base = plotFolder and GetBase(plotFolder)
	if not (plotFolder and base) then
		Hide()
		return
	end

	-- GetMouseLocation includes the topbar inset, so it pairs with
	-- ViewportPointToRay (the click's InputObject.Position doesn't, which is
	-- why the click side uses ScreenPointToRay - both cast the same ray).
	local mouse = UserInputService:GetMouseLocation()
	local ray = camera:ViewportPointToRay(mouse.X, mouse.Y)
	raycastParams.FilterDescendantsInstances = { character }
	local result = Workspace:Raycast(ray.Origin, ray.Direction * PlacementPreviewConfig.RAYCAST_DISTANCE, raycastParams)
	if not result or not IsWithinBase(base, result.Position, 0) then
		Hide()
		return
	end

	local position, canPlace = current.resolve(result.Position, plotFolder, base, character)
	if not position then
		Hide()
		return
	end

	if canPlace ~= current.canPlace then
		current.canPlace = canPlace
		local tint = if canPlace then PlacementPreviewConfig.VALID_COLOR else PlacementPreviewConfig.INVALID_COLOR
		for part, baseColor in current.baseColors do
			part.Color = baseColor:Lerp(tint, PlacementPreviewConfig.TINT_AMOUNT)
		end
	end
	current.model:PivotTo(current.pivotFromBottom + position)
	if not current.model.Parent then
		current.model.Parent = Workspace
	end
end

local function StopPreview()
	previewTrove:Clean()
	preview = nil
end

local function StartPreview(tool: Tool)
	StopPreview()

	local newPreview = BuildPreview(tool)
	if not newPreview then
		return
	end

	preview = newPreview
	previewTrove:Add(newPreview.model)
	previewTrove:Connect(RunService.RenderStepped, Update)
end

local function ListenToCharacter(character: Model)
	characterTrove:Clean()
	StopPreview()

	for _, child in character:GetChildren() do
		if IsPlaceableTool(child) then
			StartPreview(child :: Tool)
		end
	end

	characterTrove:Connect(character.ChildAdded, function(child)
		if IsPlaceableTool(child) then
			StartPreview(child :: Tool)
		end
	end)
	characterTrove:Connect(character.ChildRemoved, function(child)
		if preview and child == preview.tool then
			StopPreview()
		end
	end)
end

function PlacementPreviewController.Start()
	if localPlayer.Character then
		ListenToCharacter(localPlayer.Character)
	end
	localPlayer.CharacterAdded:Connect(ListenToCharacter)
end

return PlacementPreviewController
