return {
	EdgeMargin = 48, -- px the off-screen arrow stays inside the gui edge
	ArrowGap = 12, -- px between the top of the target's bounds and the arrow (on screen)
	BoundsPadding = 8, -- px added around the projected bounds of the target
	MinBoundsSize = 40, -- px, so tiny or far away targets still get room around them
	LabelGap = 6, -- px between the arrow and the label
	BobAmplitude = 6, -- px the arrow nudges toward the target
	BobPeriod = 0.8, -- seconds per bob cycle
	DefaultColor = Color3.new(1, 1, 1),

	-- Focus overlay (Options.Focus): the dark screen with a soft hole. On screen the hole
	-- sits on the target's bounds; off screen (or FocusBounds = false) it follows the arrow.
	FocusSize = 320, -- px, minimum hole diameter (clear middle plus its soft falloff)
	FocusBoundsScale = 2.6, -- hole diameter = bounds diagonal x this. The mask is fully clear out to
	-- ~19% of a hole diameter, so 2.6 (≈ 1 / 0.38) keeps the whole target inside the clear middle
	FocusTransparency = 1, -- of the dark layer; higher = slighter
	FocusFadeTime = 0.25, -- seconds to fade the overlay in / out
}
