--!strict
--[[
	AltitudeService

	Publishes each player's height (their HumanoidRootPart's Y) as the
	AltitudeConfig.ATTRIBUTE Player attribute for the altitude bar. Server-side
	because with streaming on, another player's character is often not on a
	given client at all - but Player attributes always are.

	Throttled to PUBLISH_INTERVAL and skipped for moves under
	PUBLISH_MIN_CHANGE, so a player standing still costs nothing.
]]

--//Services
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

--//Configs
local AltitudeConfig = require(ReplicatedStorage.Shared.Configs.AltitudeConfig)

local AltitudeService = {}

local function Publish()
	for _, player in Players:GetPlayers() do
		local character = player.Character
		local rootPart = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
		if not rootPart then
			if player:GetAttribute(AltitudeConfig.ATTRIBUTE) ~= nil then
				player:SetAttribute(AltitudeConfig.ATTRIBUTE, nil)
			end
			continue
		end
		local y = rootPart.Position.Y
		local last = player:GetAttribute(AltitudeConfig.ATTRIBUTE)
		if typeof(last) ~= "number" or math.abs(y - last) >= AltitudeConfig.PUBLISH_MIN_CHANGE then
			player:SetAttribute(AltitudeConfig.ATTRIBUTE, math.floor(y * 10 + 0.5) / 10)
		end
	end
end

function AltitudeService.Start()
	task.spawn(function()
		while true do
			Publish()
			task.wait(AltitudeConfig.PUBLISH_INTERVAL)
		end
	end)
end

return AltitudeService
