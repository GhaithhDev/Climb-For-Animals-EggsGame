--[[
	StaminaShopService

	Sells PlayerData.MaxStamina, always clamped at StaminaConfig.MAX_STAMINA:
	  * RequestUpgrade     Cash, at the Stamina Shop beside each base
	                       (StaminaShopController / Main.Frames.StaminaShop):
	                       the next +STAMINA_PER_UPGRADE for UpgradeCost
	  * RequestRobuxPack   prompts DevProducts.StaminaPack[i], +ROBUX_PACKS[i]
	  * RequestMaxRobux    prompts DevProducts.MaxStamina, straight to MAX_STAMINA
	The Robux two are sold from Main.Frames.RobuxStaminaShop
	(RobuxStaminaShopController). Their receipts re-read MaxStamina at
	fulfilment, so a purchase that lands after a Cash upgrade still clamps right.

	The shop labels read the same config, so what they show is what gets
	charged here.
]]

--//Services
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

--//Configs
local MonetizationConfig = require(ReplicatedStorage.Shared.Configs.MonetizationConfig)
local RemoteConfig = require(ReplicatedStorage.Shared.Configs.RemoteConfig)
local StaminaConfig = require(ReplicatedStorage.Shared.Configs.StaminaConfig)

--//Modules
local BigNumber = require(ReplicatedStorage.Shared.Modules.BigNumber)
local Notify = require(ReplicatedStorage.Shared.Modules.Notify)
local StaminaAreas = require(ReplicatedStorage.Shared.Modules.StaminaAreas)

--//Packages
local Net = require(ReplicatedStorage.Shared.Packages.Net)

--//Services
local AffordabilityService = require(ServerScriptService.Server.Currency.AffordabilityService)
local CurrencyService = require(ServerScriptService.Server.Currency.CurrencyService)
local DataManager = require(ServerScriptService.Server.Data.Manager)
local MonetizationService = require(ServerScriptService.Server.Monetization.MonetizationService)
local PainPointOffersService = require(ServerScriptService.Server.Monetization.PainPointOffersService)
local StaminaService = require(ServerScriptService.Server.Climb.StaminaService)
local TutorialService = require(ServerScriptService.Server.Tutorial.TutorialService)

local StaminaShopService = {}

-- The one write path for every MaxStamina purchase: clamps, refills the tank
-- and announces it. Same rule as the HUD's "Stamina reaches" label, so the area
-- toast fires exactly when that label moves on to a new area.
local function SetMaxStamina(player: Player, oldMax: number, newMax: number)
	newMax = math.min(newMax, StaminaConfig.MAX_STAMINA)
	DataManager.Set(player, "MaxStamina", newMax)
	StaminaService.Refill(player)
	AffordabilityService.Refresh(player, "Stamina")
	Notify.Send(player, "success", `Max stamina is now {newMax}!`)

	local newArea = StaminaAreas.HighestReachable(newMax)
	if newArea and newArea ~= StaminaAreas.HighestReachable(oldMax) then
		Notify.Send(player, "info", `You can now climb to {StaminaAreas.DisplayName(newArea)}!`)
	end
end

local function GetMaxStamina(player: Player): number?
	local maxStamina = DataManager.Get(player, "MaxStamina")
	return if typeof(maxStamina) == "number" then maxStamina else nil -- nil: profile not loaded (or already released)
end

local function OnRequestUpgrade(player: Player)
	local maxStamina = GetMaxStamina(player)
	if not maxStamina then
		return
	end

	local cost = StaminaConfig.UpgradeCost(maxStamina)
	local amount = StaminaConfig.UpgradeAmount(maxStamina)
	if not cost or amount <= 0 then
		return -- already maxed; the button reads "MAX" so this is a stale click
	end

	if not CurrencyService.TrySpend(player, BigNumber.New(cost)) then
		Notify.Send(player, "error", "Not Enough Money")
		PainPointOffersService.OfferCash(player, cost)
		return
	end

	SetMaxStamina(player, maxStamina, maxStamina + amount)
	TutorialService.CompleteSection(player, "UpgradeStamina")
end

-- Shared by both Robux requests: refuses placeholder ids and a maxed player
-- before Roblox's prompt ever opens.
local function PromptRobux(player: Player, productId: number?, configName: string)
	if not productId or productId == 0 then
		warn(
			`StaminaShopService: DevProducts.{configName} is still a placeholder ProductId - replace it in MonetizationConfig before shipping`
		)
		Notify.Send(player, "error", "That upgrade isn't purchasable yet!")
		return
	end

	local maxStamina = GetMaxStamina(player)
	if not maxStamina then
		return
	end
	if StaminaConfig.IsMaxed(maxStamina) then
		Notify.Send(player, "error", "You already have max stamina!")
		return
	end

	MonetizationService.PromptPurchaseById(player, productId)
end

local function OnRequestRobuxPack(player: Player, packIndex: unknown)
	if typeof(packIndex) ~= "number" or not StaminaConfig.ROBUX_PACKS[packIndex] then
		return -- not one of the cards
	end
	PromptRobux(player, MonetizationConfig.DevProducts.StaminaPack[packIndex], `StaminaPack[{packIndex}]`)
end

local function OnRequestMaxRobux(player: Player)
	PromptRobux(player, MonetizationConfig.DevProducts.MaxStamina, "MaxStamina")
end

-- For the "!" over the Stamina Shop: the next upgrade's target and price, or
-- nothing at max. The id is the max being bought, so the mark re-pops each
-- time the target moves on.
local function GetNextAffordable(player: Player): (string?, number?)
	local maxStamina = GetMaxStamina(player)
	local cost = maxStamina and StaminaConfig.UpgradeCost(maxStamina)
	if not cost then
		return nil, nil
	end
	return tostring(maxStamina + StaminaConfig.UpgradeAmount(maxStamina)), cost
end

function StaminaShopService.Start()
	Net:Connect(RemoteConfig.Stamina.RequestUpgrade.Name, OnRequestUpgrade)
	Net:Connect(RemoteConfig.Stamina.RequestRobuxPack.Name, OnRequestRobuxPack)
	Net:Connect(RemoteConfig.Stamina.RequestMaxRobux.Name, OnRequestMaxRobux)

	-- confirmSave: the grants are persisted, so a crash before the next
	-- autosave would silently eat a paid purchase. Each re-reads MaxStamina at
	-- fulfilment rather than trusting the value when the prompt opened.
	for index, amount in StaminaConfig.ROBUX_PACKS do
		local productId = MonetizationConfig.DevProducts.StaminaPack[index]
		if productId and productId ~= 0 then
			MonetizationService.RegisterConsumable(productId, function(player: Player)
				local maxStamina = GetMaxStamina(player)
				if maxStamina then
					SetMaxStamina(player, maxStamina, maxStamina + amount)
				end
			end, true)
		end
	end

	local maxProductId = MonetizationConfig.DevProducts.MaxStamina
	if maxProductId and maxProductId ~= 0 then
		MonetizationService.RegisterConsumable(maxProductId, function(player: Player)
			local maxStamina = GetMaxStamina(player)
			if maxStamina then
				SetMaxStamina(player, maxStamina, StaminaConfig.MAX_STAMINA)
			end
		end, true)
	end

	AffordabilityService.Register("Stamina", "You can now upgrade your stamina!", GetNextAffordable)
end

return StaminaShopService
