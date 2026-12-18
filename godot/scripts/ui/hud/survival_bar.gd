class_name SurvivalBar
extends HBoxContainer
## One survival reserve row: glyph, short name, meter and numeric value. The HUD
## creates three of these; each row only knows how to display a 0..100 value.

var kind := "satiety"
var _icon: NeedIcon
var _name_label: Label
var _meter: NeedMeter
var _value_label: Label

func setup(p_kind: String) -> void:
	kind = p_kind
	_apply_kind()

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	custom_minimum_size = Vector2(200, 20)
	add_theme_constant_override("separation", 6)
	_icon = NeedIcon.new()
	_icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	add_child(_icon)
	_name_label = Label.new()
	_name_label.custom_minimum_size = Vector2(54, 0)
	_name_label.add_theme_font_size_override("font_size", 12)
	_name_label.add_theme_color_override("font_color", HudTheme.MUTED)
	add_child(_name_label)
	_meter = NeedMeter.new()
	_meter.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_meter.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	add_child(_meter)
	_value_label = Label.new()
	_value_label.custom_minimum_size = Vector2(30, 0)
	_value_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_value_label.add_theme_font_size_override("font_size", 12)
	_value_label.add_theme_color_override("font_outline_color", Color(0.0, 0.0, 0.0, 0.85))
	_value_label.add_theme_constant_override("outline_size", 3)
	add_child(_value_label)
	_apply_kind()

func set_value(value: float, pending := 0.0) -> void:
	var clamped := clampf(value, 0.0, 100.0)
	if _meter == null:
		return
	_meter.set_ratio(clamped / 100.0)
	_meter.set_pending(pending / 100.0)
	_value_label.text = "%d" % roundi(clamped)
	_value_label.add_theme_color_override(
		"font_color",
		HudTheme.BAD if clamped <= SurvivalState.CRITICAL_RESERVE else HudTheme.TEXT
	)

func _apply_kind() -> void:
	if _icon == null:
		return
	_icon.setup(kind)
	_name_label.text = String(kind).capitalize()
	var color: Color = HudTheme.NEED_COLORS.get(kind, HudTheme.ACCENT)
	_meter.set_fill_color(color)
