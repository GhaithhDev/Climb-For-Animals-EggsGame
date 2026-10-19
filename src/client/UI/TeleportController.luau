--[[
	TeleportController

	Wires HUD.Teleport's Shops / Pen buttons to Teleport.Request. The
	move itself is the server's (PlayerTeleportService) - there's no client
	prediction, it just fires the button's name as the destination and plays
	the click.

	The whole frame hides while the character is carrying an egg: the server
	refuses those requests anyway (teleporting into the Bases zone would claim
	the egg), so the buttons shouldn't be offered. CarryEggsController drives
	that through SetCarrying, the same way it drives DangerCornersController.
	It also hides for the tutorial (SetTutorialHidden, from TutorialController).
	Both reasons go through one Apply so neither can undo the other - an egg
	being placed mid-tutorial used to bring the buttons back.
]]

--//Services
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")

--//Configs
local RemoteConfig = require(ReplicatedStorage.Shared.Configs.RemoteConfig)
local TeleportConfig = require(ReplicatedStorage.Shared.Configs.TeleportConfig)

--//Packages
local Net = require(ReplicatedStorage.Shared.Packages.Net)

--//Controllers
local SoundController = require(script.Parent.Parent.Sound.SoundController)
local UIRef = require(script.Parent.UIRef)


local TeleportController = {}

local teleportFrame: Frame?
local isCarrying = false
local isTutorialHidden = false

-- Both flags are kept whether or not the frame has replicated yet, so whatever
-- the latest state is gets applied the moment it does.
local function Apply()
	if not teleportFrame then
		return
	end
	teleportFrame.Visible = not isCarrying and not isTutorialHidden
end

-- exposed so CarryEggsController can hide the buttons while an egg is carried
function TeleportController.SetCarrying(carrying: boolean)
	if carrying == isCarrying then
		return
	end
	isCarrying = carrying
	Apply()
end

-- exposed so TutorialController can keep the buttons away for the whole tutorial
function TeleportController.SetTutorialHidden(hidden: boolean)
	if hidden == isTutorialHidden then
		return
	end
	isTutorialHidden = hidden
	Apply()
end

-- Resolved off the main bootstrap thread: Init is called inline for every
-- controller, and HUD is regularly the last ScreenGui to replicate - waiting for
-- it here froze every controller's Init, and every Start behind them, for as long
-- as it took (5+ seconds on a heavy join). SetCarrying / SetTutorialHidden stay
-- callable throughout because Apply tolerates an unresolved frame.
function TeleportController.Init()
	task.spawn(function()
		teleportFrame = UIRef.Await({ "HUD", "Teleport" }) :: Frame
		Apply()

		local requestRemote = Net:RemoteEvent(RemoteConfig.Teleport.Request.Name)
		for destination in TeleportConfig.Destinations do
			local button = (teleportFrame :: Frame):WaitForChild(destination) :: GuiButton
			button.Activated:Connect(function()
				SoundController.PlayLocalSound(SoundService.SFX.Click)
				requestRemote:FireServer(destination)
			end)
		end
	end)
end

return TeleportController
