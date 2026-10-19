--[[
	WalkInAreaController

	Shows the matching Main.Notifications.AreasIndicator.<AreaName> banner
	whenever the local player crosses into a new farming area. The areas are
	stacked on top of each other, so on the Animals side of
	workspace.Functional.ZoneBorders.AnimalsBasesAreas the area is just the
	highest floor at or below the player (StaminaAreas.AreaAtHeight) - which
	also means climbing past a floor on the ladder announces it.
]]

--//Services
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

--//Configs
local EggsConfig = require(ReplicatedStorage.Shared.Configs.EggsConfig)

--//Modules
local StaminaAreas = require(ReplicatedStorage.Shared.Modules.StaminaAreas)

--//Packages
local GuiFadeUtils = require(ReplicatedStorage.Shared.Packages.GuiFadeUtils)
local SoundController = require(script.Parent.Parent.Sound.SoundController)
local UIRef = require(script.Parent.UIRef)

local localPlayer = Players.LocalPlayer

local CHECK_INTERVAL = 0.2
local FADE_TIME = 0.4
local HOLD_TIME = 2
local UP_OFFSET = UDim2.new(0, 0, -0.08, 0)
local DOWN_OFFSET = UDim2.new(0, 0, 0.08, 0)

local WalkInAreaController = {}

type FrameData = { restPosition: UDim2, fadableProps: { GuiFadeUtils.FadableProperty } }

local activeGeneration: { [Frame]: number } = {}
local activeTweens: { [Frame]: { Tween } } = {}

-- Only one area banner is allowed to be visible/animating at a time.
local currentlyPlayingFrame: Frame? = nil

local function CancelBanner(frame: Frame, frameData: FrameData)
	activeGeneration[frame] = (activeGeneration[frame] or 0) + 1

	local tweens = activeTweens[frame]
	if tweens then
		for _, tween in tweens do
			tween:Cancel()
		end
		activeTweens[frame] = nil
	end

	frame.Visible = false
	frame.Position = frameData.restPosition
	GuiFadeUtils.SnapFadableProperties(frameData.fadableProps, 1)
end

local function PlayAreaBanner(frame: Frame, frameData: FrameData, allFrameData: { [Frame]: FrameData })
	if currentlyPlayingFrame and currentlyPlayingFrame ~= frame then
		CancelBanner(currentlyPlayingFrame, allFrameData[currentlyPlayingFrame])
	end
	currentlyPlayingFrame = frame

	local restPosition, fadableProps = frameData.restPosition, frameData.fadableProps

	local generation = (activeGeneration[frame] or 0) + 1
	activeGeneration[frame] = generation

	frame.Position = restPosition + UP_OFFSET
	GuiFadeUtils.SnapFadableProperties(fadableProps, 1)
	frame.Visible = true
	SoundController.PlayLocalSound(SoundService.SFX.Count)

	local enterTween = TweenService:Create(frame, TweenInfo.new(FADE_TIME), { Position = restPosition })
	enterTween:Play()
	local tweens = GuiFadeUtils.TweenFadableProperties(fadableProps, function(entry)
		return entry.original
	end, FADE_TIME)
	table.insert(tweens, enterTween)
	activeTweens[frame] = tweens

	enterTween.Completed:Wait()
	if activeGeneration[frame] ~= generation then
		return
	end

	task.wait(HOLD_TIME)
	if activeGeneration[frame] ~= generation then
		return
	end

	local exitTween = TweenService:Create(frame, TweenInfo.new(FADE_TIME), { Position = restPosition + DOWN_OFFSET })
	exitTween:Play()
	local exitTweens = GuiFadeUtils.TweenFadableProperties(fadableProps, function()
		return 1
	end, FADE_TIME)
	table.insert(exitTweens, exitTween)
	activeTweens[frame] = exitTweens

	exitTween.Completed:Wait()
	if activeGeneration[frame] ~= generation then
		return
	end

	frame.Visible = false
	frame.Position = restPosition
	activeTweens[frame] = nil
	if currentlyPlayingFrame == frame then
		currentlyPlayingFrame = nil
	end
end

-- Same Z rule as ZoneController: below the border is the Animals side.
local function GetAreaAtPosition(animalsBasesBorder: BasePart, position: Vector3): string?
	if position.Z >= animalsBasesBorder.Position.Z then
		return nil
	end
	return StaminaAreas.AreaAtHeight(position.Y)
end

function WalkInAreaController.Start()
	local animalsBasesBorder =
		Workspace:WaitForChild("Functional"):WaitForChild("ZoneBorders"):WaitForChild("AnimalsBasesAreas") :: BasePart

	local areasIndicatorFolder = UIRef.Await({ "Main", "Notifications", "AreasIndicator" })

	local frames: { [string]: Frame } = {}
	local allFrameData: { [Frame]: FrameData } = {}

	for _, areaName in EggsConfig.AreaOrder do
		local frame = areasIndicatorFolder:WaitForChild(areaName) :: Frame
		frames[areaName] = frame
		allFrameData[frame] = { restPosition = frame.Position, fadableProps = GuiFadeUtils.CollectFadableProperties(frame) }
		frame.Visible = false
	end

	local currentArea: string? = nil
	local hasResolvedInitialArea = false

	task.spawn(function()
		while true do
			local character = localPlayer.Character
			local rootPart = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?

			if rootPart then
				local newArea = GetAreaAtPosition(animalsBasesBorder, rootPart.Position)

				if not hasResolvedInitialArea then
					currentArea = newArea
					hasResolvedInitialArea = true
				elseif newArea ~= currentArea then
					currentArea = newArea
					local frame = newArea and frames[newArea]
					if frame then
						task.spawn(PlayAreaBanner, frame, allFrameData[frame], allFrameData)
					end
				end
			end

			task.wait(CHECK_INTERVAL)
		end
	end)
end

return WalkInAreaController
