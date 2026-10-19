--[[
	UpgradesShopController

	Drives Main.Frames.UpgradesShop, the capacity upgrade sold at the Hub's
	UpgradeShop:
	  UpgradeCarry    PlayerData.EggCarryCapacity, +1 for Cash, +1 for Robux

	Prices come from EggCarryConfig - the same module the server charges from - so a label can't disagree with what gets taken. At max
	the Cash buttons read "MAX" in the red state and the Robux button hides.

	The frame is hand-authored in Studio. What this reads from it, per panel:
	  Title, ImageLabel                  untouched
	  Capacity                           the current capacity
	  PurchaseButtons."+1Cash"           the raised two-look (Ready/NotReady) button
	  PurchaseButtons.Robux              the raised Robux button (single look)
	Two things about this frame specifically: the button names contain "+", so
	they're only reachable by FindFirstChild; and PurchaseButtons is a Folder
	here, not a Frame. Every button's price is Main.TextLabel;
	the static +1/+10 badge ("Amount") sits in its FreePos and is never touched.
	The Robux buttons have one look only, so the colour states below are for
	the Cash buttons.

	Opening/closing is PopupController's: the frame carries a CloseButton
	ObjectValue (Header.X) so it's registered at Init, and it opens by proximity
	through Workspace.Functional.OpenFrames.UpgradesShop. This
	controller never touches either.
]]

--//Services
local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

--//Configs
local EggCarryConfig = require(ReplicatedStorage.Shared.Configs.EggCarryConfig)
local MonetizationConfig = require(ReplicatedStorage.Shared.Configs.MonetizationConfig)
local RemoteConfig = require(ReplicatedStorage.Shared.Configs.RemoteConfig)

--//Packages
local Net = require(ReplicatedStorage.Shared.Packages.Net)
local NumberFormat = require(ReplicatedStorage.Shared.Packages.NumberFormat)
local RaisedButton = require(script.Parent.RaisedButton)
local UIRef = require(script.Parent.UIRef)
local PlayerDataClient = require(script.Parent.Parent.Data.PlayerDataClient)

local LocalPlayer = Players.LocalPlayer

local UpgradesShopController = {}

-- Takes the label rather than the button, same as ShopController's copy.
local function tryShowLivePrice(label: TextLabel?, productId: number)
	if not label then
		return
	end

	task.spawn(function()
		local ok, info = pcall(function()
			return MarketplaceService:GetProductInfo(productId, Enum.InfoType.Product)
		end)
		if ok and info and info.PriceInRobux then
			label.Text = tostring(info.PriceInRobux)
		end
		-- On failure, leave the authored placeholder text alone.
	end)
end

type Panel = {
	-- The Main.Frames.UpgradesShop child this drives.
	FrameName: string,
	-- PlayerData key holding the current capacity.
	DataKey: string,
	-- Cash cost of buying `count` more from `capacity`, and how many that
	-- actually buys (fewer near the cap).
	CostFor: (capacity: number, count: number) -> (number, number),
	-- Which "+<n>Cash" buttons this panel authored, by the n they buy.
	CashCounts: { number },
	-- The dev product behind the Robux button, and how much it grants.
	ProductId: number,
	-- Remotes: Cash takes the count, Robux takes nothing.
	CashRemote: string,
	RobuxRemote: string,
}

local PANELS: { Panel } = {
	{
		FrameName = "UpgradeCarry",
		DataKey = "EggCarryCapacity",
		-- EggCarryConfig prices one step at a time; wrapped to the CostFor shape
		-- the panel loop reads.
		CostFor = function(capacity: number, count: number): (number, number)
			local total, granted = 0, 0
			local at = capacity
			for _ = 1, count do
				local cost = EggCarryConfig.UpgradeCost(at)
				if not cost then
					break
				end
				total += cost
				granted += EggCarryConfig.CapacityPerUpgrade
				at += EggCarryConfig.CapacityPerUpgrade
			end
			return total, granted
		end,
		CashCounts = { 1 },
		ProductId = MonetizationConfig.DevProducts.EggCarry1,
		CashRemote = RemoteConfig.Eggs.RequestCarryUpgrade.Name,
		RobuxRemote = RemoteConfig.Eggs.RequestCarryRobux.Name,
	},
}

function UpgradesShopController.Start()
	local frame = UIRef.Await({ "Main", "Frames", "UpgradesShop" })
	local playerData = PlayerDataClient.AwaitFolder()

	local refreshers: { () -> () } = {}

	for _, panel in PANELS do
		local panelFrame = frame:WaitForChild(panel.FrameName)
		local purchaseButtons = panelFrame:WaitForChild("PurchaseButtons")
		local capacityLabel = panelFrame:FindFirstChild("Capacity")
		local capacityValue = playerData:WaitForChild(panel.DataKey) :: NumberValue

		-- [count] = the "+<count>Cash" button, for the counts this panel authored.
		local cashButtons: { [number]: GuiButton } = {}
		for _, count in panel.CashCounts do
			local button = purchaseButtons:FindFirstChild(`+{count}Cash`)
			if button and button:IsA("GuiButton") then
				cashButtons[count] = button
				button.Activated:Connect(function()
					if not button.Active then
						return -- maxed out; the label reads MAX
					end
					Net:RemoteEvent(panel.CashRemote):FireServer(count)
				end)
			else
				warn(`UpgradesShopController: {panel.FrameName} has no "+{count}Cash" button`)
			end
		end

		-- Always wired, even while the product id is still a 0 placeholder: the
		-- button stays alongside Cash so both ways to buy are on show, and the
		-- server answers a placeholder with its "not purchasable yet" toast.
		-- The live price only replaces the authored label once there's a real
		-- product to ask about.
		local robuxButton = purchaseButtons:FindFirstChild("Robux")
		if robuxButton and robuxButton:IsA("GuiButton") then
			if panel.ProductId and panel.ProductId ~= 0 then
				tryShowLivePrice(RaisedButton.Label(robuxButton), panel.ProductId)
			end
			robuxButton.Activated:Connect(function()
				Net:RemoteEvent(panel.RobuxRemote):FireServer()
			end)
		end

		local function Refresh()
			local capacity = capacityValue.Value

			if capacityLabel and capacityLabel:IsA("TextLabel") then
				capacityLabel.Text = tostring(capacity)
			end

			for count, button in cashButtons do
				local cost, granted = panel.CostFor(capacity, count)
				if granted <= 0 then
					-- Nothing left to buy. The frame has no authored MAX state,
					-- so the price label carries it and the NotReady look marks
					-- it as unbuyable.
					RaisedButton.SetText(button, "MAX")
					RaisedButton.SetReady(button, false)
					button.Active = false
				else
					RaisedButton.SetText(button, `${NumberFormat.Format(cost)}`)
					RaisedButton.SetReady(button, RaisedButton.CanAfford(cost))
					button.Active = true
				end
			end

			if robuxButton then
				-- Hidden at max: the product would be refused server-side, so
				-- offering it would only take a click to a toast.
				local _, granted = panel.CostFor(capacity, 1)
				robuxButton.Visible = granted > 0
			end
		end

		table.insert(refreshers, Refresh)
		capacityValue:GetPropertyChangedSignal("Value"):Connect(Refresh)
	end

	local function RefreshAll()
		for _, refresh in refreshers do
			refresh()
		end
	end

	-- Cash changing only moves the can-afford colour, and the capacities have
	-- their own listeners - no server round trip anywhere in here.
	LocalPlayer:GetAttributeChangedSignal("CashMantissa"):Connect(RefreshAll)
	LocalPlayer:GetAttributeChangedSignal("CashExponent"):Connect(RefreshAll)

	-- A Robux purchase resolves async through Roblox's own purchase-finished
	-- signal. The capacity NumberValue changing covers the normal case; this
	-- catches a grant that lands while the shop is already open.
	MarketplaceService.PromptProductPurchaseFinished:Connect(function(userId, _productId, isPurchased)
		if isPurchased and userId == LocalPlayer.UserId then
			RefreshAll()
		end
	end)

	frame:GetPropertyChangedSignal("Visible"):Connect(function()
		if frame.Visible then
			RefreshAll()
		end
	end)

	RefreshAll()
end

return UpgradesShopController
