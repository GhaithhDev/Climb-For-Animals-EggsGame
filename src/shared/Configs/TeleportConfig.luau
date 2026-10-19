local TeleportConfig = {}

-- Keys are what the client sends over Teleport.Request and what the HUD buttons
-- are named (HUD.Teleport.<key>); Shops is also the marker part name
-- under MARKER_FOLDER_PATH. Pen has no marker - it resolves to the player's own
-- plot at request time.
TeleportConfig.Destinations = {
	Shops = "Shops",
	Pen = "Pen",
}

TeleportConfig.MARKER_FOLDER_PATH = { "Functional", "PlayerTeleport" }

-- Seconds between accepted requests per player. Rejected requests inside the
-- window are dropped silently - it only exists to stop a mashed button
-- re-pivoting the character every frame.
TeleportConfig.COOLDOWN = .2

-- Seconds to yield between telling a client to let go of its ladder and actually
-- moving its character - climbing is client-side, so the teardown is a round trip.
-- Callers that can't afford the delay skip it; ClimbLoop's displacement guard catches
-- the move a frame late instead. See TeleportPrep.
TeleportConfig.CLIENT_PREP_GRACE = .15

-- The floor raycast starts FLOOR_RAY_UP studs above the marker and casts
-- FLOOR_RAY_DOWN studs down. Markers sit at ground level; the base pivot sits
-- ~3 studs above the pen's ground with nothing collidable between them, and the
-- base models have no roof, so 10 up is safely under anything above the floor.
TeleportConfig.FLOOR_RAY_UP = 10
TeleportConfig.FLOOR_RAY_DOWN = 30

-- Rigs (other players, NPCs, a parked dummy) standing on the landing spot are
-- skipped rather than landed on - this caps how many the raycast steps past.
TeleportConfig.FLOOR_RAY_MAX_RIG_SKIPS = 4

return TeleportConfig
