--[[
	StaminaAreas

	How much stamina each area takes to climb to, and which area a given amount
	of stamina reaches. Drain is per vertical stud (StaminaConfig), but the
	initial push (ClimbConfig.Boost*) up to BoostTopY is free, so an area's
	requirement is its floor's height above the push's top over
	STUDS_PER_STAMINA.

	Floor heights come from the Workspace.Functional.SpawnEggFloors.<Area>
	parts, but read off the folder's HeightAttribute(<Area>) attributes, which
	StaminaService.Start stamps from those parts on the server. With streaming
	on, the high floors are rarely loaded on a client, while the folder itself
	(and its attributes) always is. Areas with no height yet are skipped.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local ClimbConfig = require(ReplicatedStorage.Shared.Configs.ClimbConfig)
local EggsConfig = require(ReplicatedStorage.Shared.Configs.EggsConfig)
local StaminaConfig = require(ReplicatedStorage.Shared.Configs.StaminaConfig)
local WorldConfig = require(ReplicatedStorage.Shared.Configs.WorldConfig)

local StaminaAreas = {}

StaminaAreas.HEIGHT_ATTRIBUTE_PREFIX = "AreaHeight_"

export type Area = { Name: string, Height: number, Required: number }

local function FloorsFolder(): Instance?
	local functional = Workspace:FindFirstChild("Functional")
	return functional and functional:FindFirstChild("SpawnEggFloors")
end

-- Name of the SpawnEggFloors attribute holding an area's floor height. Attribute
-- names only take letters, digits and underscores, and some area keys have
-- spaces ("Stormpeak Highlands"), so everything else is stripped.
function StaminaAreas.HeightAttribute(area: string): string
	return StaminaAreas.HEIGHT_ATTRIBUTE_PREFIX .. area:gsub("[^%w_]", "")
end

-- Display name of an area key: "CherryBlossom" -> "Cherry Blossom".
function StaminaAreas.DisplayName(area: string): string
	return (area:gsub("(%l)(%u)", "%1 %2"))
end

-- Where the initial push stops: BoostDistanceFraction of the way from the
-- ground to the first area's floor at `firstFloorY`. Climbing below it is free.
function StaminaAreas.BoostTopForFloor(firstFloorY: number): number
	local ground = WorldConfig.GroundHeight
	return ground + ClimbConfig.BoostDistanceFraction * (firstFloorY - ground)
end

-- Stamina needed to climb from the push's top (`boostTop`) to a floor at height `y`.
function StaminaAreas.RequiredForHeight(y: number, boostTop: number): number
	return math.max(math.ceil((y - boostTop) / StaminaConfig.STUDS_PER_STAMINA), 0)
end

-- Every area with a known height, in EggsConfig.AreaOrder (lowest first).
function StaminaAreas.GetAreas(): { Area }
	local folder = FloorsFolder()
	local areas = {}
	if not folder then
		return areas
	end
	local boostTop = nil
	for _, name in EggsConfig.AreaOrder do
		local height = folder:GetAttribute(StaminaAreas.HeightAttribute(name))
		if typeof(height) == "number" then
			boostTop = boostTop or StaminaAreas.BoostTopForFloor(height)
			table.insert(areas, { Name = name, Height = height, Required = StaminaAreas.RequiredForHeight(height, boostTop) })
		end
	end
	return areas
end

-- Top of the initial push, or nil until the first area's height is published.
function StaminaAreas.BoostTopY(): number?
	local firstArea = StaminaAreas.GetAreas()[1]
	return if firstArea then StaminaAreas.BoostTopForFloor(firstArea.Height) else nil
end

-- The highest area a full tank of `maxStamina` climbs to from the top of the
-- initial push, or nil if not even the first one. Deliberately ignores where the
-- player is and what they have left: it's what their max buys, the same
-- requirement the shop's progress bar counts towards.
function StaminaAreas.HighestReachable(maxStamina: number): string?
	local best = nil
	for _, area in StaminaAreas.GetAreas() do
		if area.Required <= maxStamina then
			best = area.Name
		end
	end
	return best
end

-- The area whose floor a body at height `y` is on or above - the highest floor
-- at or under it (with a stud of slack for standing on it), nil below the
-- first one. Areas are stacked, so height alone says which one you're in.
function StaminaAreas.AreaAtHeight(y: number): string?
	local best = nil
	for _, area in StaminaAreas.GetAreas() do
		if area.Height <= y + 1 then
			best = area.Name
		end
	end
	return best
end

-- The first area `maxStamina` can't reach from the push's top, its
-- requirement, and the requirement of the area before it (0 if none) - the
-- two ends of the shop's progress bar. nil area once everything is reachable.
function StaminaAreas.NextArea(maxStamina: number): (string?, number, number)
	local previousRequired = 0
	for _, area in StaminaAreas.GetAreas() do
		if area.Required > maxStamina then
			return area.Name, area.Required, previousRequired
		end
		previousRequired = area.Required
	end
	return nil, previousRequired, previousRequired
end

-- Fires `callback` whenever the published heights change (and once now).
-- Yields until the SpawnEggFloors folder has replicated.
function StaminaAreas.OnChanged(callback: () -> ()): RBXScriptConnection
	local folder = Workspace:WaitForChild("Functional"):WaitForChild("SpawnEggFloors")
	callback()
	return folder.AttributeChanged:Connect(callback)
end

return StaminaAreas
