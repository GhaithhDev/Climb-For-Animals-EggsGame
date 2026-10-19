--[[
	EggCarryConfig

	PlayerData.EggCarryCapacity is how many eggs a player can hold at once:
	CarryEggsService refuses a pickup once that many are already welded on, and
	EggCarryCapacityService sells +CapacityPerUpgrade at a time for Cash (or the
	EggCarry1 dev product for Robux), up to MaxCapacity.

	The cost table lives here rather than in the service so the shop's button
	label (UpgradesShopController) and the server's charge (EggCarryCapacityService)
	can't drift apart (same as StaminaConfig).

	The grid layout below is the other half of the job: with more than one egg on
	board there is no single CARRY_OFFSET any more, so SlotCFrame in
	CarryEggsService lays them out in rows in front of the player, centred on
	EggsConfig.CARRY_OFFSET.
]]

local EggCarryConfig = {}

------------------------------------------------------------------------
-- Capacity
------------------------------------------------------------------------

EggCarryConfig.BaseCapacity = 1 -- starting capacity; must match Data/Template.lua's EggCarryCapacity
EggCarryConfig.MaxCapacity = 5
EggCarryConfig.CapacityPerUpgrade = 1 -- eggs gained per purchase

-- Cash cost of the upgrade that takes you TO this capacity, so
-- UpgradeCosts[c + 1] is what the player at capacity c pays next. Only four
-- steps in the whole game, so a table beats a curve, each priced against the
-- income of the area it lands in.
--   2: ~Wetlands      3: ~SandLands
--   4: ~LavaLands     5: ~AncientLands
EggCarryConfig.UpgradeCosts = {
	[2] = 2500000, -- $2.5M
	[3] = 25000000, -- $25M
	[4] = 250000000, -- $250M
	[5] = 2500000000, -- $2.5B
}

------------------------------------------------------------------------
-- Layout of the carried eggs
------------------------------------------------------------------------

-- Slots fill left to right, then start a new row above. 3 across covers
-- MaxCapacity in two rows.
EggCarryConfig.Columns = 3
-- Studs between slot centres. Eggs are carried at full size, so this is wide
-- enough that the biggest ones don't intersect.
EggCarryConfig.Pitch = Vector3.new(4.5, 4.5, 0)
-- Max random tilt per egg, in degrees, so a full load reads as a pile rather
-- than a lattice. Seeded by slot index, so a re-layout doesn't reshuffle.
EggCarryConfig.JitterDegrees = 8

------------------------------------------------------------------------
-- Numbers the client and the server have to agree on
------------------------------------------------------------------------

function EggCarryConfig.IsMaxed(capacity: number): boolean
	return capacity >= EggCarryConfig.MaxCapacity
end

-- Cash cost of the next +CapacityPerUpgrade from this capacity, or nil once
-- MaxCapacity is reached, so every caller has to nil-check.
function EggCarryConfig.UpgradeCost(capacity: number): number?
	if EggCarryConfig.IsMaxed(capacity) then
		return nil
	end
	return EggCarryConfig.UpgradeCosts[capacity + EggCarryConfig.CapacityPerUpgrade]
end

return EggCarryConfig
