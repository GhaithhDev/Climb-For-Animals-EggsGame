local PlotConfig = {}

PlotConfig.OWNER_ATTRIBUTE = "Owner"
PlotConfig.UNOWNED_OWNER_ID = 0
PlotConfig.DEFAULT_UPGRADE_LEVEL = "1"

PlotConfig.ICON_EDGE_PADDING = 50
PlotConfig.ICON_ACTION_DEBOUNCE = 0.5
PlotConfig.ICON_TWEEN_INFO = TweenInfo.new(0.4)
PlotConfig.ICON_SIZE = UDim2.fromScale(15, 15)
PlotConfig.ICON_HIDDEN_SIZE = UDim2.fromOffset(0, 0)
PlotConfig.ICON_WORLD_OFFSET = Vector3.new(0, -5, 0)

-- How far above the base's bounding box the player still counts as in it
-- (PlotController.InBaseChanged).
PlotConfig.IN_BASE_HEIGHT_PADDING = 10

return PlotConfig
