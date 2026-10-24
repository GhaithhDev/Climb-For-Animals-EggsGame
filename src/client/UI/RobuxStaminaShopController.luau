--[[
	RobuxStaminaShopController

	Drives Main.Frames.RobuxStaminaShop, the Robux side of MaxStamina. Opened
	from the HUD stamina bar's Plus while climbing (StaminaController) and the
	Cash Stamina Shop's "MORE STAMINA" button (StaminaShopController); both find
	the frame by name and PopupController.Open it. StaminaShopService prompts
	and grants. What this reads from the frame:
	  Packs.<i>              card i of StaminaConfig.ROBUX_PACKS - press to buy
	    Amount               "+<n> STAMINA"
	    Price / Price.Label  live Robux price of DevProducts.StaminaPack[i]
	  Max                    the MAX STAMINA card - press it or its Buy to buy
	    Buy                  the raised button; live price of DevProducts.MaxStamina
	    Maxed                shown in Buy's place once MaxStamina is at the cap

	A placeholder (0) ProductId keeps the authored price text - the server
	answers the press with an "isn't purchasable yet" toast.
]]

--//Services
local ReplicatedStorage = game:GetService("ReplicatedStorage")

--//Configs
local MonetizationConfig = require(ReplicatedStorage.Shared.Configs.MonetizationConfig)
local RemoteConfig = require(ReplicatedStorage.Shared.Configs.RemoteConfig)
local StaminaConfig = require(ReplicatedStorage.Shared.Configs.StaminaConfig)

--//Utils
local MonetizationUtils = require(ReplicatedStorage.Shared.Utils.MonetizationUtils)

--//Packages
local Net = require(ReplicatedStorage.Shared.Packages.Net)

--//Controllers
local PlayerDataClient = require(script.Parent.Parent.Data.PlayerDataClient)
local RaisedButton = require(script.Parent.RaisedButton)
local UIRef = require(script.Parent.UIRef)

local RobuxStaminaShopController = {}

-- Keeps the authored text when the id is a placeholder or the lookup fails.
local function TryShowLivePrice(label: TextLabel?, productId: number?)
	if not label or not productId or productId == 0 then
		return
	end
	task.spawn(function()
		local price = MonetizationUtils.GetProductPriceInRobux(productId)
		if price then
			label.Text = tostring(price)
		end
	end)
end

function RobuxStaminaShopController.Start()
	local frame = UIRef.Await({ "Main", "Frames", "RobuxStaminaShop" })
	local packs = frame:WaitForChild("Packs")
	local maxCard = frame:WaitForChild("Max") :: GuiButton
	local buyButton = maxCard:WaitForChild("Buy") :: GuiButton
	local maxedLabel = maxCard:FindFirstChild("Maxed") :: GuiObject?

	local packCards: { GuiButton } = {}
	for index, amount in StaminaConfig.ROBUX_PACKS do
		local card = packs:FindFirstChild(tostring(index))
		if not (card and card:IsA("GuiButton")) then
			warn(`RobuxStaminaShopController: RobuxStaminaShop.Packs is missing card "{index}"`)
			continue
		end
		packCards[index] = card

		local amountLabel = card:FindFirstChild("Amount")
		if amountLabel and amountLabel:IsA("TextLabel") then
			amountLabel.Text = `+{amount} STAMINA`
		end
		local price = card:FindFirstChild("Price")
		local priceLabel = price and price:FindFirstChild("Label")
		TryShowLivePrice(
			if priceLabel and priceLabel:IsA("TextLabel") then priceLabel else nil,
			MonetizationConfig.DevProducts.StaminaPack[index]
		)

		card.Activated:Connect(function()
			if card.Active then
				Net:RemoteEvent(RemoteConfig.Stamina.RequestRobuxPack.Name):FireServer(index)
			end
		end)
	end

	TryShowLivePrice(RaisedButton.Label(buyButton), MonetizationConfig.DevProducts.MaxStamina)
	local function RequestMax()
		if maxCard.Active then
			Net:RemoteEvent(RemoteConfig.Stamina.RequestMaxRobux.Name):FireServer()
		end
	end
	maxCard.Activated:Connect(RequestMax)
	buyButton.Activated:Connect(RequestMax)

	-- At the cap every product would be refused server-side, so the prices
	-- give way to "MAXED!" rather than offering a click to a toast.
	local function Refresh()
		local maxStamina = PlayerDataClient.Get("MaxStamina") or StaminaConfig.BASE_MAX_STAMINA
		local maxed = StaminaConfig.IsMaxed(maxStamina)

		for _, card in packCards do
			card.Active = not maxed
			local price = card:FindFirstChild("Price")
			if price and price:IsA("GuiObject") then
				price.Visible = not maxed
			end
		end
		maxCard.Active = not maxed
		buyButton.Visible = not maxed
		if maxedLabel then
			maxedLabel.Visible = maxed
		end
	end

	PlayerDataClient.Observe("MaxStamina", Refresh)
	frame:GetPropertyChangedSignal("Visible"):Connect(function()
		if frame.Visible then
			Refresh()
		end
	end)
end

return RobuxStaminaShopController
