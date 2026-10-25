--This service spawns eggs across every workspace.Functional.SpawnEggFloors part and
--keeps track of what eggs are spawned in each area and their states

--//Services
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local SpawnsEggsService = require(ServerScriptService.Server.Eggs.SpawnsEggsService)

--//Configs
local EggsConfig = require(ReplicatedStorage.Shared.Configs.EggsConfig)
local RemoteConfig = require(ReplicatedStorage.Shared.Configs.RemoteConfig)

--//Packages
local Net = require(ReplicatedStorage.Shared.Packages.Net)
local Vector3Utils = require(ReplicatedStorage.Shared.Packages.Vector3Utils)

--//Cache
local AreaEggsService = {}
-- [areaName] = { { eggModel = Model?, nestModel = Model, position = Vector3, radius = number }, ... }
-- One permanent slot per nest - eggModel is nil while the slot is empty (egg
-- carried away). Slots are never removed once created (see Place/RestockNest)
-- so a slot's index into this array is a stable id an egg can carry forward
-- as its "NestSlotIndex" attribute across carry/drop/re-spawn.
AreaEggsService.EggsInNests = {}
-- [rig] = { Model, ... } in pickup order, for the rig carrying them (player
-- character or NPC). A rig carrying nothing is *absent*, never an empty list:
-- an empty table is truthy, and several call sites gate on
-- `if CarriedEggs[rig] then`. CarryEggsService owns every write; readers should
-- go through the accessors below.
--
-- It lives here rather than in CarryEggsService so services CarryEggsService
-- itself requires can read it without a require cycle.
AreaEggsService.CarriedEggs = {}
AreaEggsService.DroppedEggs = {}

-- The eggs a rig is carrying, oldest first. Always a list, empty when none -
-- callers that need "is it carrying anything" should use GetCarriedCount.
function AreaEggsService.GetCarried(rig: Model): { Model }
	return AreaEggsService.CarriedEggs[rig] or {}
end

function AreaEggsService.GetCarriedCount(rig: Model): number
	local carried = AreaEggsService.CarriedEggs[rig]
	return if carried then #carried else 0
end

type PlacedEgg = { eggModel: Model?, nestModel: Model, position: Vector3, radius: number }
-- World-space box of a Map.Areas part that can block an egg spot (see CollectBlockers)
type Blocker = { minX: number, maxX: number, minZ: number, maxZ: number, minY: number }

-- [areaName] = its workspace.Functional.SpawnEggFloors part. Filled lazily by
-- GetAreaFloor rather than in Start: services start in no particular order
-- (init.server.luau task.spawns each Start), and EggGuardsService runs its
-- first think() the moment a guard spawns, which can land before this
-- service's Start. Hits are re-validated against floor.Parent so a floor
-- replaced in Studio doesn't leave a dead reference behind.
local areaFloors: { [string]: BasePart } = {}

-- Eggs spawned since the last yield - SpawnEggsInAllAreas resets it, Place
-- bumps it and yields a frame every NEST_RESET_BATCH_SIZE so a full reset's
-- clone/replication cost is spread instead of landing in one frame.
local spawnedSinceYield = 0

-- Spawn announcements (SecretEggSpawned) waiting for FlushSpawnAnnouncements -
-- held back so a night reset's Secrets and Eternal all announce together at
-- the start of the morning rather than mid-night behind the barrier.
local pendingAnnouncements: { { eggName: string, area: string } } = {}

-- Every BasePart under workspace.Map.Areas[<floor name>] that pokes more than
-- EGG_BLOCKING_PROP_MIN_HEIGHT above the floor top, as a world-space AABB.
-- A manual box test rather than a spatial query because many decorations
-- (bushes, palms, skeletons, stones...) have CanQuery off on every part, which
-- makes GetPartBoundsInBox/Raycast silently miss them. Rotated parts get their
-- (conservative) axis-aligned bounds.
local function CollectBlockers(floor: BasePart, floorTop: number): { Blocker }
    local blockers: { Blocker } = {}
    local areaFolder = workspace.Map.Areas:FindFirstChild(floor.Name)
    if not areaFolder then
        warn(`AreaEggsService: no workspace.Map.Areas.{floor.Name} folder - eggs on {floor:GetFullName()} won't avoid any props`)
        return blockers
    end

    local minTop = floorTop + EggsConfig.EGG_BLOCKING_PROP_MIN_HEIGHT
    for _, part in areaFolder:GetDescendants() do
        if not part:IsA("BasePart") then
            continue
        end

        local cframe = part.CFrame
        local halfSize = part.Size / 2
        local halfExtents = (cframe.XVector * halfSize.X):Abs() + (cframe.YVector * halfSize.Y):Abs() + (cframe.ZVector * halfSize.Z):Abs()
        local position = cframe.Position
        if position.Y + halfExtents.Y <= minTop then
            continue -- the ground itself, flat patches on it, anything below the floor
        end

        table.insert(blockers, {
            minX = position.X - halfExtents.X,
            maxX = position.X + halfExtents.X,
            minZ = position.Z - halfExtents.Z,
            maxZ = position.Z + halfExtents.Z,
            minY = position.Y - halfExtents.Y,
        })
    end
    return blockers
end

-- Circle-vs-box in XZ: the box's nearest point to the spot has to be at least
-- `radius` away. Blockers whose bottom is above `eggTop` (a tree's canopy over
-- the spot) don't count - only what's actually beside the egg does.
local function IsBlockedByProp(blockers: { Blocker }, position: Vector3, radius: number, eggTop: number): boolean
    for _, blocker in blockers do
        if blocker.minY > eggTop then
            continue
        end
        local nearestX = math.clamp(position.X, blocker.minX, blocker.maxX)
        local nearestZ = math.clamp(position.Z, blocker.minZ, blocker.maxZ)
        local dx = position.X - nearestX
        local dz = position.Z - nearestZ
        if dx * dx + dz * dz < radius * radius then
            return true
        end
    end
    return false
end

-- Walks a grid across the floor part and puts an egg (in a nest) on every spot
-- that isn't blocked - by the floor edge, an already-placed nest, or a prop.
-- Blocked spots are simply skipped, so the floor's size and the grid spacing
-- decide how many eggs an area gets; nothing specifies a count.
local function SpawnEggsInArea(floor: BasePart)
    local placedEggs: { PlacedEgg } = {}
    AreaEggsService.EggsInNests[floor.Name] = placedEggs

    local spacing = floor:GetAttribute("EggSpacing") or EggsConfig.EGG_GRID_SPACING
    local floorSize = floor.Size
    local columns = math.floor(floorSize.X / spacing)
    local rows = math.floor(floorSize.Z / spacing)
    if columns < 1 or rows < 1 then
        warn(`AreaEggsService: {floor:GetFullName()} is {floorSize.X} x {floorSize.Z}, smaller than one {spacing} stud egg spot - nothing spawned`)
        return
    end

    local floorTop = floor.Position.Y + floorSize.Y / 2
    local blockers = CollectBlockers(floor, floorTop)
    local padding = EggsConfig.EGG_PLACEMENT_PADDING
    local jitter = spacing * EggsConfig.EGG_GRID_JITTER

    local function IsFree(position: Vector3, radius: number): boolean
        for _, placed in placedEggs do
            local minDistance = radius + placed.radius + padding
            local distance = (Vector2.new(position.X, position.Z) - Vector2.new(placed.position.X, placed.position.Z)).Magnitude
            if distance < minDistance then
                return false
            end
        end
        return true
    end

    local function Place(position: Vector3, eggName: string, eggScale: number, radius: number)
        local eggModel = SpawnsEggsService.SpawnEgg(eggName, eggScale, position, true, floor.Name, EggsConfig.BABY_SCALE_FRACTION)
        if eggModel then
            -- SpawnEgg(addNest = true) reparents eggModel into a nest Model
            -- before returning - grab that as the slot's permanent nest.
            local nestModel = eggModel.Parent :: Model
            table.insert(placedEggs, { eggModel = eggModel, nestModel = nestModel, position = position, radius = radius })
            eggModel:SetAttribute("NestSlotIndex", #placedEggs)

            -- Only fresh rolls announce - RestockNest re-spawns an egg that was
            -- already announced when it first landed in the nest.
            if EggsConfig.Eggs[eggName].Rarity == "Secret" then
                table.insert(pendingAnnouncements, { eggName = eggName, area = floor.Name })
            end

            spawnedSinceYield += 1
            if spawnedSinceYield >= EggsConfig.NEST_RESET_BATCH_SIZE then
                spawnedSinceYield = 0
                task.wait()
            end
        end
    end

    -- Centre the grid on the floor so the floored-away remainder becomes an even
    -- margin on each side rather than a gap along two edges.
    local originX = -(columns - 1) * spacing / 2
    local originZ = -(rows - 1) * spacing / 2
    for column = 0, columns - 1 do
        for row = 0, rows - 1 do
            local localX = originX + column * spacing + (math.random() * 2 - 1) * jitter
            local localZ = originZ + row * spacing + (math.random() * 2 - 1) * jitter

            local eggName, eggScale = EggsConfig.GetRandomEgg(floor.Name)
            local eggRadius = SpawnsEggsService.GetEggFootprintRadius(eggName, eggScale, EggsConfig.BABY_SCALE_FRACTION)
            if not eggRadius then
                continue
            end
            local nestRadius = eggRadius * EggsConfig.NEST_SCALE_MULTIPLIER
            local clearance = nestRadius + padding

            -- The whole nest (plus padding) has to stay on the floor
            if math.abs(localX) + clearance > floorSize.X / 2 or math.abs(localZ) + clearance > floorSize.Z / 2 then
                continue
            end

            -- Built on the floor's own axes so a rotated floor still works; local
            -- +Y half-size is the floor top, where SpawnEgg puts the egg's bottom.
            local position = floor.CFrame:PointToWorldSpace(Vector3.new(localX, floorSize.Y / 2, localZ))

            if not IsFree(position, nestRadius) then
                continue -- a bigger neighbour already reaches into this spot
            end

            -- Eggs are roughly as tall as they are wide - close enough to tell a
            -- trunk beside the egg from a canopy far above it
            if IsBlockedByProp(blockers, position, clearance, floorTop + nestRadius * 2) then
                continue
            end

            Place(position, eggName, eggScale, nestRadius)
        end
    end
end

local function ClearEggsInAllAreas()
    local destroyed = 0
    for _, placedEggs in AreaEggsService.EggsInNests do
        for _, placed in placedEggs do
            placed.nestModel:Destroy() -- cascades to the egg too, if occupied
            destroyed += 1
            if destroyed >= EggsConfig.NEST_RESET_BATCH_SIZE then
                destroyed = 0
                task.wait()
            end
        end
    end
    table.clear(AreaEggsService.EggsInNests)
end

-- One floor part per area under workspace.Functional.SpawnEggFloors, named after
-- the area - areas without a floor part simply get no eggs.
local function SpawnEggsInAllAreas()
    ClearEggsInAllAreas()
    spawnedSinceYield = 0
    for _, floor in workspace.Functional.SpawnEggFloors:GetChildren() do
        if not floor:IsA("BasePart") then
            continue
        end
        if not EggsConfig.EggsPerArea[floor.Name] then
            warn(`AreaEggsService: {floor:GetFullName()} has no EggsConfig.EggsPerArea pool - skipped`)
            continue
        end
        SpawnEggsInArea(floor)
    end
end

-- Which area (by name) a position currently falls in. The areas are stacked
-- on top of each other, so it's the highest SpawnEggFloors top at or below the
-- position (a stud of slack for standing on it) - nil under the first floor.
-- Independent of any egg's own "Area" attribute (that tracks origin, not
-- current location).
function AreaEggsService.GetAreaAtPosition(position: Vector3): string?
    local best: string? = nil
    for _, areaName in EggsConfig.AreaOrder do
        local floor = AreaEggsService.GetAreaFloor(areaName)
        if floor and floor.Position.Y + floor.Size.Y / 2 <= position.Y + 1 then
            best = areaName
        end
    end
    return best
end

-- The SpawnEggFloors part named after `area` - the same part SpawnEggsInAllAreas
-- seeds eggs across, so "the area" means exactly the ground the eggs sit on.
-- nil for an area with no floor part yet (LavaLands/OceanDepths/AncientLands).
function AreaEggsService.GetAreaFloor(area: string): BasePart?
    local cached = areaFloors[area]
    if cached and cached.Parent then
        return cached
    end

    local floorsFolder = workspace.Functional:FindFirstChild("SpawnEggFloors")
    local floor = floorsFolder and floorsFolder:FindFirstChild(area)
    if not (floor and floor:IsA("BasePart")) then
        areaFloors[area] = nil
        return nil
    end

    areaFloors[area] = floor
    return floor
end

-- Whether a world position is standing on `area`'s floor: over it in XZ (with
-- `padding` studs of slack past the edge) and no more than `maxHeight` studs
-- above its top surface. Y is otherwise ignored - players jump, stand on
-- nests, and the floors never overlap in XZ - and there's no lower bound
-- either, since dropping off a terrace edge means leaving the XZ box anyway.
-- Both tests run in the floor's own axes so a rotated floor still works.
-- Always false for an area with no floor part.
function AreaEggsService.IsPositionInArea(position: Vector3, area: string, padding: number?, maxHeight: number?): boolean
    local floor = AreaEggsService.GetAreaFloor(area)
    if not floor then
        return false
    end
    if not Vector3Utils.isInsideBoxXZ(position, floor, padding) then
        return false
    end
    if maxHeight then
        local localY = floor.CFrame:PointToObjectSpace(position).Y
        -- Below the floor counts as outside too: the areas are stacked, so
        -- anyone in the XZ box but under it is on a lower area.
        if localY > floor.Size.Y / 2 + maxHeight or localY < -floor.Size.Y / 2 - maxHeight then
            return false
        end
    end
    return true
end

-- A random point on the top surface of `area`'s floor, at least `edgeMargin`
-- studs in from every edge (or the centre line, on a floor too narrow for
-- that). Built on the floor's own axes like SpawnEggsInArea, so a rotated
-- floor still works. nil for an area with no floor part.
function AreaEggsService.GetRandomFloorPoint(area: string, edgeMargin: number): Vector3?
    local floor = AreaEggsService.GetAreaFloor(area)
    if not floor then
        return nil
    end

    local floorSize = floor.Size
    local halfX = math.max(0, floorSize.X / 2 - edgeMargin)
    local halfZ = math.max(0, floorSize.Z / 2 - edgeMargin)
    local localX = (math.random() * 2 - 1) * halfX
    local localZ = (math.random() * 2 - 1) * halfZ
    return floor.CFrame:PointToWorldSpace(Vector3.new(localX, floorSize.Y / 2, localZ))
end

-- The nest slot an egg's NestSlotIndex points at in its origin `area`, or nil
-- if there's no such slot or its nest has since been destroyed.
function AreaEggsService.GetNestSlot(area: string, nestSlotIndex: number?): PlacedEgg?
    local slots = AreaEggsService.EggsInNests[area]
    local slot = slots and nestSlotIndex and slots[nestSlotIndex]
    if not (slot and slot.nestModel and slot.nestModel.Parent) then
        return nil
    end
    return slot
end

-- Places a fresh egg back into the nest slot it originally came from (see
-- the NestSlotIndex attribute threaded through CarryEggsService's carry/drop
-- handling). No-ops if the slot can't be found - a rare edge case, not worth
-- a fallback that could reintroduce a retrieval loop.
function AreaEggsService.RestockNest(area: string, nestSlotIndex: number?, eggName: string, eggScale: number)
    local slot = AreaEggsService.GetNestSlot(area, nestSlotIndex)
    if not slot then
        return
    end

    local eggModel = SpawnsEggsService.SpawnEgg(eggName, eggScale, slot.position, false, area, EggsConfig.BABY_SCALE_FRACTION)
    if not eggModel then
        return
    end

    eggModel.Parent = slot.nestModel
    eggModel:SetAttribute("NestSlotIndex", nestSlotIndex)
    slot.eggModel = eggModel
end

-- Swaps whatever egg sits in a random occupied nest of `area` for eggName,
-- nest and all - the new egg gets a nest sized for itself. Returns false if
-- the area has no occupied nest.
local function PlaceInRandomNest(area: string, eggName: string, eggScale: number): boolean
    local candidates = {}
    for slotIndex, slot in AreaEggsService.EggsInNests[area] or {} do
        if slot.eggModel and slot.eggModel.Parent then
            table.insert(candidates, slotIndex)
        end
    end
    if #candidates == 0 then
        warn(`AreaEggsService: no occupied nest in {area} to put {eggName} in`)
        return false
    end

    local slotIndex = candidates[math.random(#candidates)]
    local slot = AreaEggsService.EggsInNests[area][slotIndex]
    local eggModel = SpawnsEggsService.SpawnEgg(eggName, eggScale, slot.position, true, area, EggsConfig.BABY_SCALE_FRACTION)
    if not eggModel then
        return false
    end

    slot.nestModel:Destroy() -- takes the egg it held with it
    slot.nestModel = eggModel.Parent :: Model
    slot.eggModel = eggModel
    eggModel:SetAttribute("NestSlotIndex", slotIndex)
    return true
end

-- Clears every nest on the map (destroying whatever egg each one currently
-- holds, if any - an unstolen Eternal included) and repopulates all of them
-- fresh - the "as if the server just started" reset NestResetService runs on
-- its periodic night event.
--
-- eternalEggName (an Eternal night) places that Eternal into a random nest of
-- its area and queues its announcement. Announcements go out on
-- FlushSpawnAnnouncements, which NestResetService calls when morning starts.
function AreaEggsService.ResetAllNests(eternalEggName: string?)
    SpawnEggsInAllAreas()

    if eternalEggName then
        local area
        for _, eternal in EggsConfig.GetEternalEggs() do
            if eternal.Name == eternalEggName then
                area = eternal.Area
                break
            end
        end
        if not area then
            warn(`AreaEggsService: {eternalEggName} isn't an Eternal egg in any EggsPerArea pool`)
        elseif PlaceInRandomNest(area, eternalEggName, EggsConfig.RollGlobalScalePercent()) then
            table.insert(pendingAnnouncements, { eggName = eternalEggName, area = area })
        end
    end
end

-- Sends every queued spawn announcement to all players.
function AreaEggsService.FlushSpawnAnnouncements()
    local announcements = pendingAnnouncements
    pendingAnnouncements = {}
    local remote = Net:RemoteEvent(RemoteConfig.Notifications.SecretEggSpawned.Name)
    for _, announcement in announcements do
        remote:FireAllClients(announcement.eggName, announcement.area)
    end
end

-- Destroys every egg currently lying dropped in the wild (voluntarily dropped
-- or force-dropped by a guard catch) - these sit outside any nest Model, so
-- ResetAllNests/ClearEggsInAllAreas never touches them on its own.
function AreaEggsService.ClearDroppedEggs()
    for eggModel in AreaEggsService.DroppedEggs do
        eggModel:Destroy()
    end
    table.clear(AreaEggsService.DroppedEggs)
end

function AreaEggsService.Start(Services)
    SpawnsEggsService = Services.SpawnsEggsService
    SpawnEggsInAllAreas()
    AreaEggsService.FlushSpawnAnnouncements()
end

return AreaEggsService