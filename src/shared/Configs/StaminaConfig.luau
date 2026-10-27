--[[
	StaminaConfig

	Climbing costs stamina. StaminaService (server) drains the player's
	"Stamina" attribute by 1 for every STUDS_PER_STAMINA studs they climb
	upward on a ladder and refills it to PlayerData.MaxStamina the moment they
	stand on the ground off the ladder. At or under TIRED_THRESHOLD of their max
	they're tired, and ClimbMovement drops them to TIRED_CLIMB_SPEED.

	The initial push (ClimbConfig.Boost*) is free, and the drain is per vertical
	stud, so the stamina an area needs is its floor's height above the push's
	top over STUDS_PER_STAMINA (StaminaAreas.RequiredForHeight) -
	which is what the HUD's "Stamina reaches" label and the Stamina Shop's
	"N upgrades to reach" bar are drawn from.

	MaxStamina is sold +STAMINA_PER_UPGRADE at a time for Cash at the Stamina
	Shop beside each base (StaminaShopService). The cost formula lives here so
	the shop's label (StaminaShopController) and the server's charge can't
	drift apart. The Robux Stamina Shop sells ROBUX_PACKS on top (and a straight
	jump to MAX_STAMINA), both clamped at MAX_STAMINA.

	Every number below is a placeholder to tune against the real map.
]]

local StaminaConfig = {}

-- Name of the Player attribute StaminaService keeps the current stamina in.
-- Session-only (never saved) - it's full again every time they touch ground.
StaminaConfig.ATTRIBUTE = "Stamina"

StaminaConfig.BASE_MAX_STAMINA = 40 -- starting MaxStamina (reaches GreenFields, 60 studs up); must match Data/Template.lua's MaxStamina
StaminaConfig.MAX_STAMINA = 1250 -- hard cap on MaxStamina; Stormpeak Highlands, the top area, needs 1222
StaminaConfig.STAMINA_PER_UPGRADE = 4 -- MaxStamina gained per Cash purchase

-- MaxStamina granted by each Robux pack, by card (RobuxStaminaShop.Packs.<i>).
-- Index matches MonetizationConfig.DevProducts.StaminaPack.
StaminaConfig.ROBUX_PACKS = { 8, 44, 68 }

-- Studs of upward climbing that cost 1 stamina. Only upward movement drains;
-- sideways and downward climbing are free.
StaminaConfig.STUDS_PER_STAMINA = 6

-- Tired at or below this fraction of MaxStamina (0.05 = 5% left).
StaminaConfig.TIRED_THRESHOLD = 0.05

-- Climb speed (studs/s) while tired - flat, not scaled by WalkSpeed, so a
-- maxed-out Speed stat can't power through being out of stamina.
StaminaConfig.TIRED_CLIMB_SPEED = 5

-- false: stamina only refills back on the ground under the areas, so a climb
-- to any area has to come out of one tank - which is what "Stamina reaches" and
-- the shop's "N upgrades to reach" are computed from. true: stepping off onto
-- any area's floor refills too, so only the single biggest gap matters.
StaminaConfig.REFILL_ON_AREA_FLOORS = false

-- How far below the HumanoidRootPart StaminaService looks for a floor when
-- deciding "standing on the ground". HipHeight + half the root's height is
-- about 3 for an R15 default rig; the rest is slack for slopes and steps.
StaminaConfig.GROUND_CHECK_DISTANCE = 4.5

-- Power curve: the upgrade bought at max stamina m costs
-- UpgradeCostScale * (m / BASE_MAX_STAMINA) ^ UpgradeCostExponent + UpgradeCostFlat.
StaminaConfig.UpgradeCostScale = 3000
StaminaConfig.UpgradeCostExponent = 4.5
StaminaConfig.UpgradeCostFlat = 8000

------------------------------------------------------------------------
-- Numbers the client and the server have to agree on
------------------------------------------------------------------------

function StaminaConfig.IsTired(stamina: number, maxStamina: number): boolean
	return stamina <= maxStamina * StaminaConfig.TIRED_THRESHOLD
end

function StaminaConfig.IsMaxed(maxStamina: number): boolean
	return maxStamina >= StaminaConfig.MAX_STAMINA
end

-- What the next upgrade from this max grants (clamped at MAX_STAMINA), or 0
-- once maxed.
function StaminaConfig.UpgradeAmount(maxStamina: number): number
	return math.max(math.min(StaminaConfig.STAMINA_PER_UPGRADE, StaminaConfig.MAX_STAMINA - maxStamina), 0)
end

-- Cash cost of the next upgrade from this max, or nil once MAX_STAMINA is
-- reached. Whole dollars, so the label and the charge match.
function StaminaConfig.UpgradeCost(maxStamina: number): number?
	if StaminaConfig.IsMaxed(maxStamina) then
		return nil
	end
	local ratio = math.max(maxStamina, StaminaConfig.BASE_MAX_STAMINA) / StaminaConfig.BASE_MAX_STAMINA
	return math.floor(
		StaminaConfig.UpgradeCostScale * ratio ^ StaminaConfig.UpgradeCostExponent + StaminaConfig.UpgradeCostFlat
	)
end

return StaminaConfig
