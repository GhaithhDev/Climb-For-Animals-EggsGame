--[[
	StaminaController

	The client's view of climbing stamina. The number itself is the server's:
	StaminaService drains the local player's "Stamina" attribute
	(StaminaConfig.ATTRIBUTE) as they climb and refills it when they land; this
	only reads it, alongside PlayerData.MaxStamina.

	Two jobs:
	  * IsTired() for ClimbMovement, which drops to StaminaConfig.TIRED_CLIMB_SPEED
	    while it's true.
	  * HUD.Stamina, shown only while climbing (ClimbMovement calls SetClimbing):
	      Reaches             "Stamina reaches: <area>", the highest area a full
	                          tank of MaxStamina climbs to from the ladder
	                          bottom - not where they are or what's left
	      Bar.Fill            width = stamina / max, TiredColor while tired
	      Bar.Amount          "<stamina>/<max>"
	      Plus                opens Main.Frames.RobuxStaminaShop
]]

--//Services
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

--//Configs
local StaminaConfig = require(ReplicatedStorage.Shared.Configs.StaminaConfig)

--//Modules
local StaminaAreas = require(ReplicatedStorage.Shared.Modules.StaminaAreas)

--//Controllers
local PlayerDataClient = require(script.Parent.Parent.Data.PlayerDataClient)
local PopupController = require(script.Parent.Parent.UI.PopupController)
local UIRef = require(script.Parent.Parent.UI.UIRef)

local LocalPlayer = Players.LocalPlayer

local NORMAL_COLOR = Color3.fromRGB(70, 200, 255)
local TIRED_COLOR = Color3.fromRGB(255, 80, 80)
local AREA_COLOR = "#FFC83D"

--//Cache
local hud: Frame? = nil
local isClimbing = false

local StaminaController = {}

function StaminaController.GetMax(): number
	return PlayerDataClient.Get("MaxStamina") or StaminaConfig.BASE_MAX_STAMINA
end

-- Full until the server's first write lands, so a fresh spawn never reads tired.
function StaminaController.GetStamina(): number
	local stamina = LocalPlayer:GetAttribute(StaminaConfig.ATTRIBUTE)
	return if typeof(stamina) == "number" then stamina else StaminaController.GetMax()
end

function StaminaController.IsTired(): boolean
	return StaminaConfig.IsTired(StaminaController.GetStamina(), StaminaController.GetMax())
end

local function RefreshReaches()
	if not hud then
		return
	end
	local reaches = hud:FindFirstChild("Reaches")
	if not (reaches and reaches:IsA("TextLabel")) then
		return
	end

	local area = StaminaAreas.HighestReachable(StaminaController.GetMax())
	local text = if area
		then `Stamina reaches: <font color="{AREA_COLOR}">{StaminaAreas.DisplayName(area)}</font>`
		else "Stamina reaches: -"
	reaches.RichText = true
	reaches.Text = text
end

local function RefreshBar()
	if not hud then
		return
	end
	local bar = hud:FindFirstChild("Bar")
	if not bar then
		return
	end

	local stamina, max = StaminaController.GetStamina(), StaminaController.GetMax()
	local fill = bar:FindFirstChild("Fill")
	if fill and fill:IsA("GuiObject") then
		fill.Size = UDim2.fromScale(math.clamp(if max > 0 then stamina / max else 0, 0, 1), 1)
		fill.BackgroundColor3 = if StaminaConfig.IsTired(stamina, max) then TIRED_COLOR else NORMAL_COLOR
	end
	local amount = bar:FindFirstChild("Amount")
	if amount and amount:IsA("TextLabel") then
		amount.Text = `{math.ceil(stamina)}/{max}`
	end
end

function StaminaController.SetClimbing(climbing: boolean)
	isClimbing = climbing
	if hud then
		hud.Visible = climbing
	end
	if climbing then
		RefreshBar()
	end
end

function StaminaController.Start()
	LocalPlayer:GetAttributeChangedSignal(StaminaConfig.ATTRIBUTE):Connect(RefreshBar)
	PlayerDataClient.Observe("MaxStamina", function()
		RefreshBar()
		RefreshReaches()
	end)
	-- The area floor heights arrive from the server on their own schedule.
	task.spawn(StaminaAreas.OnChanged, RefreshReaches)

	UIRef.OnReady({ "HUD", "Stamina" }, function(resolved)
		hud = resolved :: Frame
		hud.Visible = isClimbing
		RefreshBar()
		RefreshReaches()

		local plus = hud:FindFirstChild("Plus")
		if plus and plus:IsA("GuiButton") then
			plus.Activated:Connect(function()
				local shop = UIRef.Main():FindFirstChild("Frames")
				shop = shop and shop:FindFirstChild("RobuxStaminaShop")
				if shop and shop:IsA("Frame") then
					PopupController.Open(shop)
				end
			end)
		end
	end)
end

return StaminaController
