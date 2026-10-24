--[[
	StaminaShopController

	Drives Main.Frames.StaminaShop, the MaxStamina upgrade sold at the Stamina
	Shop beside the player's base (spawned by StaminaShopSpawnController, which
	also hands PopupController the proximity trigger that opens this frame).

	Prices come from StaminaConfig - the same module StaminaShopService charges
	from - so the label can't disagree with what gets taken. What this reads
	from the frame:
	  Content.Amount                     "+<n> Stamina"
	  Content.Current / Content.Next     current max -> max after buying
	  Content.PurchaseButtons.Cash       the raised two-look button (RaisedButton)
	  Content.PurchaseButtons.Robux      "MORE STAMINA" - swaps to Main.Frames.RobuxStaminaShop
	  Progress.Fill / Progress.Label     "<n> UPGRADES TO REACH <AREA>", filled
	                                     from the previous area's requirement to
	                                     the next one's (StaminaAreas.NextArea)
]]

--//Services
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

--//Configs
local RemoteConfig = require(ReplicatedStorage.Shared.Configs.RemoteConfig)
local StaminaConfig = require(ReplicatedStorage.Shared.Configs.StaminaConfig)

--//Modules
local StaminaAreas = require(ReplicatedStorage.Shared.Modules.StaminaAreas)

--//Packages
local Net = require(ReplicatedStorage.Shared.Packages.Net)
local NumberFormat = require(ReplicatedStorage.Shared.Packages.NumberFormat)

--//Controllers
local PlayerDataClient = require(script.Parent.Parent.Data.PlayerDataClient)
local PopupController = require(script.Parent.PopupController)
local RaisedButton = require(script.Parent.RaisedButton)
local UIRef = require(script.Parent.UIRef)

local LocalPlayer = Players.LocalPlayer

local StaminaShopController = {}

local function SetText(parent: Instance?, name: string, text: string)
	local label = parent and parent:FindFirstChild(name)
	if label and label:IsA("TextLabel") then
		label.Text = text
	end
end

-- How many upgrades from `maxStamina` it takes to reach `required`.
local function UpgradesUntil(maxStamina: number, required: number): number
	local count, at = 0, maxStamina
	while at < required and not StaminaConfig.IsMaxed(at) do
		at += StaminaConfig.UpgradeAmount(at)
		count += 1
	end
	return count
end

function StaminaShopController.Start()
	local frame = UIRef.Await({ "Main", "Frames", "StaminaShop" })
	local content = frame:WaitForChild("Content")
	local progress = frame:FindFirstChild("Progress")
	local purchaseButtons = content:WaitForChild("PurchaseButtons")
	local cashButton = purchaseButtons:WaitForChild("Cash") :: GuiButton
	local robuxButton = purchaseButtons:FindFirstChild("Robux")

	local function Refresh()
		local maxStamina = PlayerDataClient.Get("MaxStamina") or StaminaConfig.BASE_MAX_STAMINA
		local cost = StaminaConfig.UpgradeCost(maxStamina)
		local amount = StaminaConfig.UpgradeAmount(maxStamina)

		SetText(content, "Current", tostring(maxStamina))
		if cost and amount > 0 then
			SetText(content, "Amount", `+{amount} Stamina`)
			SetText(content, "Next", tostring(maxStamina + amount))
			RaisedButton.SetText(cashButton, `${NumberFormat.Format(cost)}`)
			RaisedButton.SetReady(cashButton, RaisedButton.CanAfford(cost))
			cashButton.Active = true
		else
			SetText(content, "Amount", "Max Stamina")
			SetText(content, "Next", tostring(maxStamina))
			RaisedButton.SetText(cashButton, "MAX")
			RaisedButton.SetReady(cashButton, false)
			cashButton.Active = false
		end

		if progress then
			local area, required, previousRequired = StaminaAreas.NextArea(maxStamina)
			local fill = progress:FindFirstChild("Fill")
			local ratio = 1
			if area then
				local upgrades = UpgradesUntil(maxStamina, required)
				SetText(progress, "Label", `{upgrades} UPGRADE{if upgrades == 1 then "" else "S"} TO REACH {StaminaAreas.DisplayName(area):upper()}`)
				local span = required - previousRequired
				ratio = if span > 0 then (maxStamina - previousRequired) / span else 0
			else
				SetText(progress, "Label", "ALL AREAS REACHABLE")
			end
			if fill and fill:IsA("GuiObject") then
				fill.Size = UDim2.fromScale(math.clamp(ratio, 0, 1), 1)
			end
		end
	end

	cashButton.Activated:Connect(function()
		if not cashButton.Active then
			return -- maxed out; the label reads MAX
		end
		Net:RemoteEvent(RemoteConfig.Stamina.RequestUpgrade.Name):FireServer()
	end)

	-- PopupController.Open closes this frame on the way, so it's a swap.
	if robuxButton and robuxButton:IsA("GuiButton") then
		robuxButton.Activated:Connect(function()
			local robuxShop = frame.Parent and frame.Parent:FindFirstChild("RobuxStaminaShop")
			if robuxShop and robuxShop:IsA("Frame") then
				PopupController.Open(robuxShop)
			end
		end)
	end

	PlayerDataClient.Observe("MaxStamina", Refresh)
	-- Cash changing only moves the can-afford colour.
	LocalPlayer:GetAttributeChangedSignal("CashMantissa"):Connect(Refresh)
	LocalPlayer:GetAttributeChangedSignal("CashExponent"):Connect(Refresh)
	frame:GetPropertyChangedSignal("Visible"):Connect(function()
		if frame.Visible then
			Refresh()
		end
	end)
	task.spawn(StaminaAreas.OnChanged, Refresh)
end

return StaminaShopController
