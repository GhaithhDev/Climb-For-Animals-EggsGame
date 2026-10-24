-- GamePasses: permanent one-time unlocks (ownership-tracked, idempotent).
-- Names must be globally unique across all GamePasses categories - they all
-- write into the same flat DataManager "OwnedPasses" store.

-- DevProducts: repeatable/consumable purchases, fulfilled dynamically via
-- MonetizationService.RegisterConsumable by whichever feature owns them.

-- PLACEHOLDER ProductIds (0) - replace with real Developer Product IDs from
-- the Creator Dashboard. MonetizationService.Start() warns loudly for any
-- entry still at 0.
return {
	GamePasses = {
		SpeedPass = {
			Tier2 = 3716223637,
			Tier4 = 3716223690,
			Tier8 = 3716223732,
			Tier16 = 3716223809,
		},

		-- Permanent multiplier unlocks sold in the Shop's Gamepasses section.
		-- Keys must stay in sync with BoostPassesConfig.
		Boosts = {
			Money2x = 3716224418,
			HatchSpeed2x = 3716224488,
		},

		Trails = {
			Green = 3716224706,
			Blue = 3716224739,
			Purple = 3716224791,
			Red = 3716224833,
			Yellow = 3716224882,
		},
		Auras = {
			Purple = 3716224939,
			Red = 3716224972,
			Yellow = 3716225015,
			Green = 3716225073,
			Blue = 3716225125,
		},
	},

	DevProducts = {

		ServerBoost = {
			3716225716, --2x
			3716225778, --4x
			3716225820, -- 6x
			3716225867, --8x
			3716225907, --10x
		},

		SpeedBoost = {
			3716225964, -- 10 minutes
			3716226017, -- 30 minutes
			3716226062, -- 60 minutes
		},

		MoneyPack = {
			3716226125, -- Small Cash pack
			3716226162, -- Big Cash pack
			3716226188, -- Huge Cash pack
			3716226232, -- Mega Cash pack
			3716226272, -- Ultra Cash pack
		},

		SpeedPack = {
			3716226371, -- Small Speed Pack
			3716226491, -- Big Speed Pack
			3716226551, -- Huge Speed Pack
			3716226591, -- Mega Speed Pack
			3716226632, -- Ultra Speed Pack
		},

		GrowAllEggs = 3716226674,
		GrowOneEgg = 3716226719,

		-- Freezes every egg guard server-wide for EggGuardsConfig.FREEZE_DURATION
		-- (FreezeGuardsService). PLACEHOLDER - replace before shipping.
		FreezeGuards = 3716226750,

		-- The UpgradesShop Robux button (Main.Frames.UpgradesShop). Grants
		-- cumulative, persisted capacity, so it registers with
		-- RegisterConsumable's confirmSave flag - see the note beside the
		-- consumable branch in MonetizationService.processReceipt.
		-- PLACEHOLDER - create it in the Creator Dashboard before shipping.
		EggCarry1 = 3716226912, -- +1 EggCarryCapacity, up to EggCarryConfig.MaxCapacity

		-- The Robux Stamina Shop (Main.Frames.RobuxStaminaShop, StaminaShopService).
		-- Persisted MaxStamina, so both register with confirmSave like EggCarry1.
		-- PLACEHOLDER (0) - create them in the Creator Dashboard before shipping;
		-- until then the cards toast "isn't purchasable yet".
		StaminaPack = {
			0, -- +StaminaConfig.ROBUX_PACKS[1] MaxStamina
			0, -- +StaminaConfig.ROBUX_PACKS[2] MaxStamina
			0, -- +StaminaConfig.ROBUX_PACKS[3] MaxStamina
		},
		MaxStamina = 0, -- MaxStamina straight to StaminaConfig.MAX_STAMINA
	},
}
