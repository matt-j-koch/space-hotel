class_name NeedBarColors
extends RefCounted
## Shared need-bar colouring for the inspector window and the
## People tab (Matt, 2026-12-14): the fill colour follows the
## need LEVEL, red when low through yellow at half to green
## when full, so a starving or exhausted agent reads at a
## glance in either place. Continuous lerp, not stepped
## thresholds: red at 0, yellow at 50, green at 100, clamped
## outside that range. The bar's background/track is untouched
## — only the "fill" stylebox is overridden, once per bar, and
## its colour updated with the value.

const NEED_COLOR_LOW := Color(0.85, 0.25, 0.20)  # red, need at 0
const NEED_COLOR_MID := Color(0.95, 0.80, 0.25)  # yellow, need at 50
const NEED_COLOR_HIGH := Color(0.35, 0.80, 0.35)  # green, need at 100
const NEED_COLOR_NOT_DEMANDED := Color(0.45, 0.45, 0.45)  # grey: a need this guest does not have (Matt, 2026-12-14)
const HP_BAR_COLOR := Color(0.85, 0.25, 0.20)  # red at every HP level (Matt, 2026-12-28)
const SKILL_BAR_COLOR := Color.WHITE  # white at every skill level (Matt, 2026-12-28)


## The fill colour for a need value on the 0-100 scale. A
## need the agent does not demand (a Diner's rest and
## recreation, pinned at 100) renders grey instead of green,
## so a full bar only reads as satisfied when the need is
## real (Matt, 2026-12-14).
static func color_for(value: float, demanded: bool = true) -> Color:
	if not demanded:
		return NEED_COLOR_NOT_DEMANDED
	var t: float = clampf(value / 100.0, 0.0, 1.0)
	if t < 0.5:
		return NEED_COLOR_LOW.lerp(NEED_COLOR_MID, t * 2.0)
	return NEED_COLOR_MID.lerp(NEED_COLOR_HIGH, (t - 0.5) * 2.0)


## Set a need bar's value and its level colour together, so
## the two can never drift apart. The fill stylebox override
## is created on first use and reused after that.
static func set_need_value(bar: ProgressBar, value: float, demanded: bool = true) -> void:
	set_fixed_value(bar, value, color_for(value, demanded))


## Set a bar's value with a fixed fill colour, for bars whose
## colour names the stat rather than its level: HP always red,
## skills always white (Matt, 2026-12-28).
static func set_fixed_value(bar: ProgressBar, value: float, color: Color) -> void:
	bar.value = value
	var fill: StyleBoxFlat = bar.get_theme_stylebox("fill") as StyleBoxFlat
	if not bar.has_theme_stylebox_override("fill"):
		# Duplicate the theme fill so corner radius and margins
		# keep the stock look; only the colour becomes ours.
		fill = fill.duplicate() as StyleBoxFlat if fill != null else StyleBoxFlat.new()
		bar.add_theme_stylebox_override("fill", fill)
	fill.bg_color = color
