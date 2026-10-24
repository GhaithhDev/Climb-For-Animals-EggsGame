--!strict
--[[
	StaminaService

	Owns every player's climbing stamina: the "Stamina" Player attribute
	(StaminaConfig.ATTRIBUTE), session-only, out of PlayerData.MaxStamina.

	Climbing itself is client-side (ClimbMovement drives the character with
	constraints on the client's own root part), but ladders are preplaced
	Workspace parts the server can see too, so this needs nothing from the
	client: every Heartbeat it checks each character against the Tags.ClimbPart
	hitboxes with the same box ClimbController.CheckHitbox uses.

	  On a ladder, moving up    stamina -= rise / STUDS_PER_STAMINA, floor 0,
	                            counting only rise above the initial push's top
	                            (StaminaAreas.BoostTopForFloor) - the push is free
	  On a ladder, otherwise    unchanged (sideways and down are free)
	  Off the ladder, grounded  refilled to MaxStamina - instantly on landing,
	                            but only at ground level (below the first
	                            area's floor) unless REFILL_ON_AREA_FLOORS
	  Off the ladder, airborne  unchanged (a jump off the wall is still mid-climb)

	"Grounded" is a short raycast down from the root rather than
	Humanoid.FloorMaterial, which the server doesn't keep current for a
	character the client simulates.

	Also stamps each area's floor height onto the SpawnEggFloors folder
	(StaminaAreas) so clients can work out what their stamina reaches without
	the high floors having streamed in.
]]

--//Services
local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerScriptService = game:GetService("ServerScriptService")
local Workspace = game:GetService("Workspace")

--//Configs
local ClimbConfig = require(ReplicatedStorage.Shared.Configs.ClimbConfig)
local StaminaConfig = require(ReplicatedStorage.Shared.Configs.StaminaConfig)
local Tags = require(ReplicatedStorage.Shared.Configs.Tags)

--//Modules
local Notify = require(ReplicatedStorage.Shared.Modules.Notify)
local StaminaAreas = require(ReplicatedStorage.Shared.Modules.StaminaAreas)

--//Services
local DataManager = require(ServerScriptService.Server.Data.Manager)

-- Attribute writes are rounded to this, so a climber standing still on the
-- wall (sub-stud AlignPosition jitter) doesn't replicate a new value per frame.
local WRITE_PRECISION = 0.01

type PlayerState = {
	stamina: number,
	lastY: number?,
	-- Whether the "you're tired" toast has gone out for this tank; cleared on
	-- refill so it fires once per climb rather than every frame spent tired.
	warnedTired: boolean,
}

local states: { [Player]: PlayerState } = {}
-- Lowest area floor height, from PublishAreaHeights; refills happen below it.
local firstFloorY = math.huge
-- Top of the initial push; climbing below it is free. Everything drains until
-- the floor heights are known.
local boostTopY = -math.huge
local ladderParams = OverlapParams.new()
ladderParams.FilterType = Enum.RaycastFilterType.Include

local StaminaService = {}

local function GetMax(player: Player): number
	local max = DataManager.Get(player, "MaxStamina")
	return if typeof(max) == "number" then max else StaminaConfig.BASE_MAX_STAMINA
end

local function Write(player: Player, state: PlayerState, stamina: number)
	stamina = math.floor(stamina / WRITE_PRECISION + 0.5) * WRITE_PRECISION
	if stamina == state.stamina and player:GetAttribute(StaminaConfig.ATTRIBUTE) == stamina then
		return
	end
	state.stamina = stamina
	player:SetAttribute(StaminaConfig.ATTRIBUTE, stamina)

	if StaminaConfig.IsTired(stamina, GetMax(player)) then
		if not state.warnedTired then
			state.warnedTired = true
			Notify.Send(player, "warn", "You're tired! Upgrade your stamina to climb higher.")
		end
	else
		state.warnedTired = false
	end
end

-- Back to full, e.g. after a MaxStamina purchase or a respawn.
function StaminaService.Refill(player: Player)
	local state = states[player]
	if state then
		Write(player, state, GetMax(player))
	end
end

function StaminaService.Get(player: Player): number
	local state = states[player]
	return if state then state.stamina else GetMax(player)
end

local function RefreshLadderFilter()
	ladderParams.FilterDescendantsInstances = CollectionService:GetTagged(Tags.ClimbPart)
end

local function IsOnLadder(rootPart: BasePart): boolean
	return #Workspace:GetPartBoundsInBox(rootPart.CFrame, ClimbConfig.ClimbHitbox, ladderParams) > 0
end

-- Also how ZoneTrackerService tells a carrier has landed.
function StaminaService.IsGrounded(character: Model, rootPart: BasePart): boolean
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { character }
	local result = Workspace:Raycast(
		rootPart.Position,
		Vector3.new(0, -StaminaConfig.GROUND_CHECK_DISTANCE, 0),
		params
	)
	return result ~= nil and result.Instance.CanCollide
end

local function Step()
	for player, state in states do
		local character = player.Character
		local rootPart = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
		if not (character and rootPart) then
			state.lastY = nil
			continue
		end

		local y = rootPart.Position.Y
		local lastY = state.lastY
		state.lastY = y

		if IsOnLadder(rootPart) then
			local rise = if lastY then math.max(y, boostTopY) - math.max(lastY, boostTopY) else 0
			if rise > 0 and state.stamina > 0 then
				Write(player, state, math.max(state.stamina - rise / StaminaConfig.STUDS_PER_STAMINA, 0))
			end
		elseif
			(StaminaConfig.REFILL_ON_AREA_FLOORS or y < firstFloorY - 1)
			and StaminaService.IsGrounded(character, rootPart)
		then
			local max = GetMax(player)
			if state.stamina ~= max then
				Write(player, state, max)
			end
		end
	end
end

local function OnPlayerAdded(player: Player)
	local state: PlayerState = { stamina = StaminaConfig.BASE_MAX_STAMINA, lastY = nil, warnedTired = false }
	states[player] = state

	-- Fill to the saved max once the profile is in. Polled here rather than via
	-- DataManager.YieldUntilLoadedOrReleased, which never returns for a player
	-- who leaves before their profile loads.
	task.spawn(function()
		while states[player] == state and DataManager.Get(player, "MaxStamina") == nil do
			task.wait(0.1)
		end
		if states[player] == state then
			Write(player, state, GetMax(player))
		end
	end)

	player.CharacterAdded:Connect(function()
		state.lastY = nil
		Write(player, state, GetMax(player))
	end)
end

local function PublishAreaHeights()
	local floors = Workspace:WaitForChild("Functional"):WaitForChild("SpawnEggFloors")
	local function stamp(floor: Instance)
		if floor:IsA("BasePart") then
			floors:SetAttribute(StaminaAreas.HEIGHT_ATTRIBUTE_PREFIX .. floor.Name, floor.Position.Y)
			firstFloorY = math.min(firstFloorY, floor.Position.Y)
			boostTopY = StaminaAreas.BoostTopForFloor(firstFloorY)
		end
	end
	for _, floor in floors:GetChildren() do
		stamp(floor)
	end
	floors.ChildAdded:Connect(stamp)
end

function StaminaService.Start()
	RefreshLadderFilter()
	CollectionService:GetInstanceAddedSignal(Tags.ClimbPart):Connect(RefreshLadderFilter)
	CollectionService:GetInstanceRemovedSignal(Tags.ClimbPart):Connect(RefreshLadderFilter)
	if #CollectionService:GetTagged(Tags.ClimbPart) == 0 then
		warn("StaminaService: no ladders tagged ClimbPart in Workspace - stamina will never drain")
	end

	for _, player in Players:GetPlayers() do
		OnPlayerAdded(player)
	end
	Players.PlayerAdded:Connect(OnPlayerAdded)
	Players.PlayerRemoving:Connect(function(player)
		states[player] = nil
	end)

	RunService.Heartbeat:Connect(Step)
	task.spawn(PublishAreaHeights)
end

return StaminaService
