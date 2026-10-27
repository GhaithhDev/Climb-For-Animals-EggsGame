-- GamePasses: permanent one-time unlocks (ownership-tracked, idempotent).
-- Names must be globally unique across all GamePasses categories - they all
-- write into the same flat DataManager "OwnedPasses" store.

-- DevProducts: repeatable/consumable purchases, fulfilled dynamically via
-- MonetizationService.RegisterConsumable by whichever feature owns them.

-- Every id is a Developer Product of this experience (universe 10771917011).
-- A ProductId of 0 is a placeholder: MonetizationService.Start() warns loudly
-- for any entry still at 0.
return {
	GamePasses = {
		SpeedPass = {
			Tier2 = 3723044749,
			Tier4 = 3723044758,
			Tier8 = 3723044767,
			Tier16 = 3723044776,
		},

		-- Permanent multiplier unlocks sold in the Shop's Gamepasses section.
		-- Keys must stay in sync with BoostPassesConfig.
		Boosts = {
			Money2x = 3723044785,
			HatchSpeed2x = 3723044794,
		},

		Trails = {
			Green = 3723044803,
			Blue = 3723044809,
			Purple = 3723044815,
			Red = 3723044816,
			Yellow = 3723044820,
		},
		Auras = {
			Purple = 3723044822,
			Red = 3723044829,
			Yellow = 3723044835,
			Green = 3723044838,
			Blue = 3723044844,
		},
	},

	DevProducts = {

		ServerBoost = {
			3723044848, --2x
			3723044854, --4x
			3723044859, -- 6x
			3723044864, --8x
			3723044870, --10x
		},

		SpeedBoost = {
			3723044877, -- 10 minutes
			3723044883, -- 30 minutes
			3723044887, -- 60 minutes
		},

		MoneyPack = {
			3723044891, -- Small Cash pack
			3723044898, -- Big Cash pack
			3723044904, -- Huge Cash pack
			3723044907, -- Mega Cash pack
			3723044911, -- Ultra Cash pack
		},

		SpeedPack = {
			3723044917, -- Small Speed Pack
			3723044923, -- Big Speed Pack
			3723044930, -- Huge Speed Pack
			3723044933, -- Mega Speed Pack
			3723044938, -- Ultra Speed Pack
		},

		GrowAllEggs = 3723044940,
		GrowOneEgg = 3723044944,

		-- Freezes every egg guard server-wide for EggGuardsConfig.FREEZE_DURATION
		-- (FreezeGuardsService).
		FreezeGuards = 3723044946,

		-- The UpgradesShop Robux button (Main.Frames.UpgradesShop). Grants
		-- cumulative, persisted capacity, so it registers with
		-- RegisterConsumable's confirmSave flag - see the note beside the
		-- consumable branch in MonetizationService.processReceipt.
		EggCarry1 = 3723044950, -- +1 EggCarryCapacity, up to EggCarryConfig.MaxCapacity

		-- The Robux Stamina Shop (Main.Frames.RobuxStaminaShop, StaminaShopService).
		-- Persisted MaxStamina, so both register with confirmSave like EggCarry1.
		StaminaPack = {
			3723044956, -- +StaminaConfig.ROBUX_PACKS[1] MaxStamina
			3723044959, -- +StaminaConfig.ROBUX_PACKS[2] MaxStamina
			3723044968, -- +StaminaConfig.ROBUX_PACKS[3] MaxStamina
		},
		MaxStamina = 3723044974, -- MaxStamina straight to StaminaConfig.MAX_STAMINA
	},
}
