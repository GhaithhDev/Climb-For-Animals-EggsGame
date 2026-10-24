# CLAUDE.md

## UI: prebuilt assets, not runtime-built

Build UI (BillboardGuis, ScreenGui frames, popups, overhead labels) as a
prebuilt template in Studio under `ReplicatedStorage.Shared.Assets` (world
billboards go in `Assets.BillBoards`), and have scripts only `:Clone()` it and
fill in the dynamic parts: text, size, position, adornee. Don't construct the
visuals with `Instance.new` in code. Templates can then be restyled in Studio
without touching scripts. `AnimalStatsGui` and `HappyBubbleGui` are the pattern
to follow.

`Assets` lives only in the place file (Rojo maps `src/shared` onto
`ReplicatedStorage.Shared` with `$ignoreUnknownInstances`), so a template
created through the Studio MCP must be saved in Studio to persist. Say so when
handing over.
