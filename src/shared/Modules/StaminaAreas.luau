--[[
	StaminaAreas

	How much stamina each area takes to climb to, and which area a given amount
	of stamina reaches. Drain is per vertical stud (StaminaConfig), so an area's
	requirement is just its floor's height above the ladder bottom
	(WorldConfig.GroundHeight) over STUDS_PER_STAMINA.

	Floor heights come from the Workspace.Functional.SpawnEggFloors.<Area>
	parts, but read off the folder's AreaHeight_<Area> attributes, which
	StaminaService.Start stamps from those parts on the server. With streaming
	on, the high floors are rarely loaded on a client, while the folder itself
	(and its attributes) always is. Areas with no height yet are skipped.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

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

-- Display name of an area key: "CherryBlossom" -> "Cherry Blossom".
function StaminaAreas.DisplayName(area: string): string
	return (area:gsub("(%l)(%u)", "%1 %2"))
end

-- Stamina needed to climb from the ladder bottom to a floor at height `y`.
function StaminaAreas.RequiredForHeight(y: number): number
	return math.max(math.ceil((y - WorldConfig.GroundHeight) / StaminaConfig.STUDS_PER_STAMINA), 0)
end

-- Every area with a known height, in EggsConfig.AreaOrder (lowest first).
function StaminaAreas.GetAreas(): { Area }
	local folder = FloorsFolder()
	local areas = {}
	if not folder then
		return areas
	end
	for _, name in EggsConfig.AreaOrder do
		local height = folder:GetAttribute(StaminaAreas.HEIGHT_ATTRIBUTE_PREFIX .. name)
		if typeof(height) == "number" then
			table.insert(areas, { Name = name, Height = height, Required = StaminaAreas.RequiredForHeight(height) })
		end
	end
	return areas
end

-- The highest area a full tank of `maxStamina` climbs to from the ladder
-- bottom, or nil if not even the first one. Deliberately ignores where the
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

-- The first area `maxStamina` can't reach from the ladder bottom, its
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
