class_name HudTheme
extends RefCounted
## Shared colours, styleboxes and theme defaults for the in-game interface.
##
## Everything is generated in code so the project stays asset-free. The palette
## keeps Settled Shores' earthy voxel look: warm brass highlights over dark, slightly
## green-tinted panels, with muted text that stays readable on bright terrain.

const BG := Color(0.045, 0.060, 0.062, 0.90)
const BG_SOFT := Color(0.075, 0.095, 0.098, 0.86)
const BG_DEEP := Color(0.025, 0.034, 0.036, 0.94)
const BORDER := Color(0.72, 0.68, 0.52, 0.55)
const BORDER_SOFT := Color(0.46, 0.50, 0.48, 0.55)
const ACCENT := Color(1.0, 0.84, 0.42)
const ACCENT_DIM := Color(0.86, 0.70, 0.34)
const TEXT := Color(0.95, 0.96, 0.97)
const MUTED := Color(0.68, 0.73, 0.75)
const GOOD := Color(0.58, 0.92, 0.58)
const WARN := Color(1.0, 0.77, 0.38)
const BAD := Color(1.0, 0.54, 0.47)

const NEED_COLORS := {
	"satiety": Color(0.95, 0.68, 0.30),
	"hydration": Color(0.38, 0.70, 0.94),
	"energy": Color(0.55, 0.88, 0.48),
}

static func make_theme() -> Theme:
	var theme := Theme.new()
	theme.default_font_size = 14
	theme.set_color("font_color", "Label", TEXT)
	theme.set_stylebox("panel", "PanelContainer", panel_style())
	theme.set_stylebox("panel", "Panel", panel_style())
	theme.set_color("font_color", "Button", TEXT)
	theme.set_color("font_hover_color", "Button", Color(1.0, 1.0, 1.0))
	theme.set_color("font_disabled_color", "Button", Color(MUTED, 0.55))
	theme.set_stylebox("normal", "Button", button_style(BG_SOFT, BORDER_SOFT))
	theme.set_stylebox("hover", "Button", button_style(Color(0.12, 0.145, 0.145, 0.95), ACCENT_DIM))
	theme.set_stylebox("pressed", "Button", button_style(Color(0.04, 0.055, 0.055, 0.98), ACCENT))
	theme.set_stylebox("disabled", "Button", button_style(Color(0.05, 0.06, 0.06, 0.6), BORDER_SOFT))
	theme.set_color("font_color", "ItemList", TEXT)
	theme.set_color("font_selected_color", "ItemList", ACCENT)
	theme.set_stylebox("panel", "ItemList", panel_style(BG_DEEP, BORDER_SOFT, 1, 4, 4))
	theme.set_stylebox("selected", "ItemList", panel_style(Color(0.16, 0.18, 0.17, 0.9), ACCENT_DIM, 1, 3, 2))
	theme.set_stylebox("selected_focus", "ItemList", panel_style(Color(0.16, 0.18, 0.17, 0.9), ACCENT, 1, 3, 2))
	return theme

static func button_style(bg: Color, border: Color) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = bg
	style.border_color = border
	style.set_border_width_all(1)
	style.set_corner_radius_all(4)
	style.set_content_margin_all(5)
	style.content_margin_left = 10
	style.content_margin_right = 10
	return style

static func panel_style(
	bg := BG,
	border := BORDER,
	width := 1,
	radius := 6,
	margin := 8
) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = bg
	style.border_color = border
	style.set_border_width_all(width)
	style.set_corner_radius_all(radius)
	style.set_content_margin_all(margin)
	return style

static func slot_style(selected: bool, equipped := false, hovered := false) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.13, 0.15, 0.15, 0.92) if selected else Color(0.07, 0.085, 0.088, 0.86)
	style.border_color = ACCENT if selected else BORDER_SOFT
	style.set_border_width_all(2 if selected else 1)
	style.set_corner_radius_all(5)
	style.set_content_margin_all(2)
	if equipped and not selected:
		style.border_color = GOOD
	elif hovered and not selected:
		style.border_color = ACCENT_DIM
		style.bg_color = BG_SOFT
	return style

static func notification_style(kind: String) -> StyleBoxFlat:
	var accent := _kind_color(kind)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.045, 0.058, 0.060, 0.94)
	style.border_color = accent
	style.border_width_left = 3
	style.border_width_top = 1
	style.border_width_right = 1
	style.border_width_bottom = 1
	style.set_corner_radius_all(4)
	style.set_content_margin_all(8)
	return style

static func progress_style(fill: bool) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.set_corner_radius_all(3)
	if fill:
		style.bg_color = ACCENT
	else:
		style.bg_color = Color(0.02, 0.03, 0.03, 0.85)
		style.border_color = BORDER_SOFT
		style.set_border_width_all(1)
	return style

static func kind_color(kind: String) -> Color:
	return _kind_color(kind)

static func _kind_color(kind: String) -> Color:
	match kind:
		"success":
			return GOOD
		"warning":
			return WARN
		"error":
			return BAD
		_:
			return ACCENT_DIM
