--[[
	StaminaShopSpawnController

	Owner-only, single-plot setup, same convention as PlotUpgradeController's
	UpgradeSign: when the local player's own plot is (re)assigned, clones
	Shared.Assets.BaseModels.StaminaShop at this plot's
	BaseItemsSpawnCFrames.<n>.StaminaShopCFrame marker, purely client-side -
	nobody else ever sees or can open your stamina shop.

	The model carries two parts this cares about:
	  Anchor       the "!" (AffordNoticeController, key "Stamina") hangs off it
	  StaminaShop  the proximity zone. Moved into Workspace.Functional.OpenFrames,
	               where PopupController's proximity loop already picks up any
	               part by name and opens Main.Frames.<same name> while the
	               player stands inside it - so this adds no popup code of its own.
]]

--//Services
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

--//Configs
local AffordabilityConfig = require(ReplicatedStorage.Shared.Configs.AffordabilityConfig)
local PlotConfig = require(ReplicatedStorage.Shared.Configs.PlotConfig)

--//Controllers
local AffordNoticeController = require(script.Parent.Parent.UI.AffordNoticeController)

local TRIGGER_NAME = "StaminaShop" -- must match the Main.Frames child it opens
local MARKER_NAME = "StaminaShopCFrame"

local localPlayer = Players.LocalPlayer

local StaminaShopSpawnController = {}

local setupContainer: Folder? = nil
local trigger: BasePart? = nil
local ownedPlotFolder: Instance? = nil

local function ClearSetup()
	if setupContainer then
		setupContainer:Destroy()
		setupContainer = nil
	end
	-- Lives outside the container (in OpenFrames), so it goes separately.
	if trigger then
		trigger:Destroy()
		trigger = nil
	end
	ownedPlotFolder = nil
end

local function SpawnShop(plotFolder: Instance)
	ClearSetup()

	local plotNumber = plotFolder.Name:match("%d+")
	local markers = plotNumber
		and Workspace:WaitForChild("Functional"):WaitForChild("BaseItemsSpawnCFrames"):FindFirstChild(plotNumber)
	local marker = markers and markers:WaitForChild(MARKER_NAME, 10)
	if not (marker and marker:IsA("BasePart")) then
		warn(`StaminaShopSpawnController: no {MARKER_NAME} marker found for plot '{plotFolder.Name}'`)
		return
	end

	local template = ReplicatedStorage.Shared.Assets.BaseModels:FindFirstChild("StaminaShop")
	if not (template and template:IsA("Model")) then
		warn("StaminaShopSpawnController: Shared.Assets.BaseModels.StaminaShop is missing - no stamina shop")
		return
	end

	local container = Instance.new("Folder")
	container.Name = "ClientStaminaShop"
	container.Parent = plotFolder
	setupContainer = container

	local shop = template:Clone()
	shop:PivotTo(marker.CFrame)
	shop.Parent = container

	local zone = shop:FindFirstChild(TRIGGER_NAME)
	if zone and zone:IsA("BasePart") then
		zone.Parent = Workspace:WaitForChild("Functional"):WaitForChild("OpenFrames")
		trigger = zone
	else
		warn(`StaminaShopSpawnController: StaminaShop model has no "{TRIGGER_NAME}" trigger part`)
	end

	local anchor = shop:FindFirstChild("Anchor")
	if anchor and anchor:IsA("BasePart") then
		AffordNoticeController.Attach(anchor, { "Stamina" }, AffordabilityConfig.NOTICE_SIZE_SHOP)
	end
end

local function SetupPlot(plotFolder: Instance)
	local isOwner = plotFolder:GetAttribute(PlotConfig.OWNER_ATTRIBUTE) == localPlayer.UserId
	if not isOwner then
		-- Start() calls this for every plot; only tear down the one ours lives in.
		if ownedPlotFolder == plotFolder then
			ClearSetup()
		end
		return
	end
	SpawnShop(plotFolder) -- clears the previous setup first, ownedPlotFolder included
	ownedPlotFolder = plotFolder
end

-- The local shop model, for the tutorial's indicator. nil until spawned.
function StaminaShopSpawnController.GetShop(): Model?
	local shop = setupContainer and setupContainer:FindFirstChildWhichIsA("Model")
	return shop
end

function StaminaShopSpawnController.Start()
	local plotsFolder = Workspace:WaitForChild("Functional"):WaitForChild("Spawns"):WaitForChild("Plots")

	local function ListenToPlot(plotFolder: Instance)
		local function Refresh()
			SetupPlot(plotFolder)
		end
		Refresh()
		plotFolder:GetAttributeChangedSignal(PlotConfig.OWNER_ATTRIBUTE):Connect(Refresh)
	end

	for _, plotFolder in plotsFolder:GetChildren() do
		ListenToPlot(plotFolder)
	end
	plotsFolder.ChildAdded:Connect(ListenToPlot)
end

return StaminaShopSpawnController
