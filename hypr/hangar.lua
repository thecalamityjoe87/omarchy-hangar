-- Hyprland settings the dock needs, installed as ~/.config/hypr/hangar.lua and
-- pulled in from hyprland.lua with `pcall(require, "hypr.hangar")`.
--
-- Blur behind the dock (thecalamityjoe87.hangar), the same
-- frosted glass Omarchy puts behind a glassy bar or dock: its own glass
-- settings (default/hypr/glass.lua) rather than a second set, so the dock's
-- blur matches the bar's exactly and turns on blur only as Omarchy would.
-- Windows keep whatever blur Omarchy gives them.
--
-- ignore_alpha keeps the blur from bleeding through the transparent parts
-- of the dock's surface (label band, edge strip), so only the card is
-- frosted; the dock's glass style never draws its card below 0.3.
-- The layer namespaces stay "omarchy-dock*" on purpose: Omarchy's own
-- layer rules (no animation, glassy toggle) match those names.
local ok, glass = pcall(require, "default.hypr.glass")
if ok and type(glass) == "function" then glass() end

hl.layer_rule({ match = { namespace = "^omarchy-dock$" }, blur = true, ignore_alpha = 0.3 })
