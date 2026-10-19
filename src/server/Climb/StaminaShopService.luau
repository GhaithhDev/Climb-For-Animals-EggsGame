--[[
	StaminaShopService

	Sells PlayerData.MaxStamina at the Stamina Shop beside each base
	(StaminaShopController / Main.Frames.StaminaShop): RequestUpgrade buys the
	next +StaminaConfig.STAMINA_PER_UPGRADE for StaminaConfig.UpgradeCost Cash,
	clamped at MAX_STAMINA. The shop's label reads the same config, so what it
	shows is what gets charged here.

	The frame's "MORE STAMINA" Robux button is UI only for now - no product is
	wired up yet.
]]

--//Services
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

--//Configs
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
local PainPointOffersService = require(ServerScriptService.Server.Monetization.PainPointOffersService)
local StaminaService = require(ServerScriptService.Server.Climb.StaminaService)
local TutorialService = require(ServerScriptService.Server.Tutorial.TutorialService)

local StaminaShopService = {}

local function OnRequestUpgrade(player: Player)
	local maxStamina = DataManager.Get(player, "MaxStamina")
	if typeof(maxStamina) ~= "number" then
		return -- profile not loaded (or already released)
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

	local newMax = maxStamina + amount
	DataManager.Set(player, "MaxStamina", newMax)
	StaminaService.Refill(player)
	AffordabilityService.Refresh(player, "Stamina")
	Notify.Send(player, "success", `Max stamina is now {newMax}!`)

	-- Same rule as the HUD's "Stamina reaches" label, so the toast fires exactly
	-- when that label moves on to a new area.
	local newArea = StaminaAreas.HighestReachable(newMax)
	if newArea and newArea ~= StaminaAreas.HighestReachable(maxStamina) then
		Notify.Send(player, "info", `You can now climb to {StaminaAreas.DisplayName(newArea)}!`)
	end
	TutorialService.CompleteSection(player, "UpgradeStamina")
end

-- For the "!" over the Stamina Shop: the next upgrade's target and price, or
-- nothing at max. The id is the max being bought, so the mark re-pops each
-- time the target moves on.
local function GetNextAffordable(player: Player): (string?, number?)
	local maxStamina = DataManager.Get(player, "MaxStamina")
	local cost = typeof(maxStamina) == "number" and StaminaConfig.UpgradeCost(maxStamina)
	if not cost then
		return nil, nil
	end
	return tostring(maxStamina + StaminaConfig.UpgradeAmount(maxStamina)), cost
end

function StaminaShopService.Start()
	Net:Connect(RemoteConfig.Stamina.RequestUpgrade.Name, OnRequestUpgrade)
	AffordabilityService.Register("Stamina", "You can now upgrade your stamina!", GetNextAffordable)
end

return StaminaShopService
