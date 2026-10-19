--[[
	EggCarryCapacityService

	Sells PlayerData.EggCarryCapacity from the UpgradesShop's UpgradeCarry panel:
	  * RequestEggCarryUpgrade   Cash, +1 at a time
	  * RequestEggCarryRobux     prompts the EggCarry1 dev product
	  * the EggCarry1 receipt     grants +1, re-derived at fulfilment

	EggCarryConfig's cost table (rather than a formula) prices the four steps
	from 1 to MaxCapacity. The shop's buttons read the same config for their labels, so what they show is what
	gets charged here.

	The stat itself is read by CarryEggsService, which refuses a pickup once
	that many eggs are already welded on.
]]

--//Services
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

--//Configs
local EggCarryConfig = require(ReplicatedStorage.Shared.Configs.EggCarryConfig)
local MonetizationConfig = require(ReplicatedStorage.Shared.Configs.MonetizationConfig)
local RemoteConfig = require(ReplicatedStorage.Shared.Configs.RemoteConfig)

--//Modules
local BigNumber = require(ReplicatedStorage.Shared.Modules.BigNumber)
local Notify = require(ReplicatedStorage.Shared.Modules.Notify)

--//Packages
local Net = require(ReplicatedStorage.Shared.Packages.Net)

--//Services
local AffordabilityService = require(ServerScriptService.Server.Currency.AffordabilityService)
local CurrencyService = require(ServerScriptService.Server.Currency.CurrencyService)
local DataManager = require(ServerScriptService.Server.Data.Manager)
local MonetizationService = require(ServerScriptService.Server.Monetization.MonetizationService)
local PainPointOffersService = require(ServerScriptService.Server.Monetization.PainPointOffersService)

local EggCarryCapacityService = {}

local function Plural(count: number): string
	return if count == 1 then "egg" else "eggs"
end

-- Raises the stat and reports the new value, clamped at MaxCapacity. Shared by
-- the Cash and Robux paths so both clamp identically.
local function GrantCapacity(player: Player, capacity: number): number
	local newCapacity = math.min(capacity + EggCarryConfig.CapacityPerUpgrade, EggCarryConfig.MaxCapacity)
	DataManager.Set(player, "EggCarryCapacity", newCapacity)
	AffordabilityService.Refresh(player, "EggCarry")
	return newCapacity
end

local function OnRequestUpgrade(player: Player)
	local capacity = DataManager.Get(player, "EggCarryCapacity")
	if not capacity then
		return -- profile not loaded (or already released)
	end

	local cost = EggCarryConfig.UpgradeCost(capacity)
	if not cost then
		return -- already at MaxCapacity; the button reads "MAX" so this is a stale click
	end

	if not CurrencyService.TrySpend(player, BigNumber.New(cost)) then
		Notify.Send(player, "error", "Not Enough Money")
		PainPointOffersService.OfferCash(player, cost)
		return
	end

	local newCapacity = GrantCapacity(player, capacity)
	Notify.Send(player, "success", `You can now carry {newCapacity} {Plural(newCapacity)}!`)
end

local function OnRequestRobux(player: Player)
	local productId = MonetizationConfig.DevProducts.EggCarry1
	if not productId or productId == 0 then
		warn(
			"EggCarryCapacityService: DevProducts.EggCarry1 is still a placeholder ProductId - replace it in MonetizationConfig before shipping"
		)
		Notify.Send(player, "error", "That upgrade isn't purchasable yet!")
		return
	end

	local capacity = DataManager.Get(player, "EggCarryCapacity")
	if not capacity then
		return
	end
	if EggCarryConfig.IsMaxed(capacity) then
		Notify.Send(player, "error", "You already carry the maximum!")
		return
	end

	MonetizationService.PromptPurchaseById(player, productId)
end

-- Reads the capacity fresh rather than trusting anything from the request - the
-- receipt can arrive long after the prompt, and the player may have bought the
-- last step with Cash in between (the clamp in GrantCapacity covers that).
local function GrantRobuxUpgrade(player: Player)
	local capacity = DataManager.Get(player, "EggCarryCapacity")
	if not capacity then
		return
	end

	local newCapacity = GrantCapacity(player, capacity)
	Notify.Send(player, "success", `You can now carry {newCapacity} {Plural(newCapacity)}!`)
end

-- For the "!" over the Hub's UpgradeShop: the next step's target and price, or
-- nothing at max.
local function GetNextAffordable(player: Player): (string?, number?)
	local capacity = DataManager.Get(player, "EggCarryCapacity")
	local cost = capacity and EggCarryConfig.UpgradeCost(capacity)
	if not cost then
		return nil, nil
	end
	return tostring(capacity + EggCarryConfig.CapacityPerUpgrade), cost
end

function EggCarryCapacityService.Start()
	Net:Connect(RemoteConfig.Eggs.RequestCarryUpgrade.Name, OnRequestUpgrade)
	Net:Connect(RemoteConfig.Eggs.RequestCarryRobux.Name, OnRequestRobux)

	local productId = MonetizationConfig.DevProducts.EggCarry1
	if productId and productId ~= 0 then
		-- confirmSave: the grant is cumulative and persisted, so a crash before
		-- the next autosave would silently eat a paid purchase.
		MonetizationService.RegisterConsumable(productId, GrantRobuxUpgrade, true)
	end

	AffordabilityService.Register("EggCarry", "You can now carry more eggs!", GetNextAffordable)
end

return EggCarryCapacityService
