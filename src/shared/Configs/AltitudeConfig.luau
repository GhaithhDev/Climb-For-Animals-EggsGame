--[[
	AltitudeConfig

	The altitude bar (HUD.AltitudeBar): every player's height against the
	stacked areas, shown on the right while the local player climbs.
	AltitudeService (server) publishes each player's height as a Player
	attribute; AltitudeBarController (client) draws it.
]]

local AltitudeConfig = {}

-- Player attribute holding the character's root height (studs), published by
-- the server so other players' markers work even when their characters have
-- streamed out of this client. nil while a player has no character.
AltitudeConfig.ATTRIBUTE = "Altitude"
AltitudeConfig.PUBLISH_INTERVAL = 0.2 -- seconds between server publishes
AltitudeConfig.PUBLISH_MIN_CHANGE = 0.5 -- studs; smaller moves aren't re-sent

-- Bar layout: one equal-height segment per span, bottom to top - ground up to
-- the first area's floor, then each area's floor up to the next - plus a cap
-- for the top area covering this many studs above its floor.
AltitudeConfig.TOP_CAP_HEIGHT = 300

-- Showing / hiding: the bar slides in from the right while climbing, and
-- HUD.X2Speed plus everything in HUD.Monetization slide out to make room.
AltitudeConfig.TWEEN_TIME = 0.35
AltitudeConfig.HIDDEN_OFFSET = UDim2.fromScale(0.3, 0) -- how far right the hidden things are parked
-- Seconds the bar lingers after a climb ends, so letting go and re-grabbing
-- the ladder doesn't flicker it.
AltitudeConfig.HIDE_DELAY = 0.4

-- How quickly markers glide to their new height (higher = snappier).
AltitudeConfig.MARKER_SMOOTHING = 12

return AltitudeConfig
