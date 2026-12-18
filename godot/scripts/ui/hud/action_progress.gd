class_name ActionProgress
extends Control
## Compact sustained-action indicator drawn just below the crosshair: one short
## contextual label and a thin normalized bar. The HUD owns visibility and feeds
## it read-only progress from the building tool.

const BAR_HEIGHT := 5.0
const TRACK := Color(0.02, 0.03, 0.035, 0.72)
const EDGE := Color(0.0, 0.0, 0.0, 0.55)
const FILL := Color(1.0, 0.84, 0.42, 0.95)
const FILL_BRIGHT := Color(1.0, 0.94, 0.72, 0.95)

var ratio := 0.0
var label := ""
var _label_node: Label

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	custom_minimum_size = Vector2(168, 28)
	_label_node = Label.new()
	_label_node.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_label_node.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	_label_node.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_label_node.add_theme_font_size_override("font_size", 11)
	_label_node.add_theme_color_override("font_color", HudTheme.TEXT)
	_label_node.add_theme_color_override("font_outline_color", Color(0.0, 0.0, 0.0, 0.88))
	_label_node.add_theme_constant_override("outline_size", 3)
	add_child(_label_node)
	_label_node.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_label_node.offset_bottom = -(BAR_HEIGHT + 4.0)
	visible = false

func set_progress(value: float) -> void:
	var next := clampf(value, 0.0, 1.0)
	if is_equal_approx(next, ratio):
		return
	ratio = next
	queue_redraw()

func set_label(text: String) -> void:
	if text == label:
		return
	label = text
	if _label_node != null:
		_label_node.text = text

func get_progress() -> float:
	return ratio

func get_label() -> String:
	return label

func _draw() -> void:
	var bar := Rect2(0.0, size.y - BAR_HEIGHT, maxf(1.0, size.x), BAR_HEIGHT)
	draw_rect(bar.grow(1.0), EDGE)
	draw_rect(bar, TRACK)
	if ratio <= 0.0:
		return
	var fill := Rect2(bar.position, Vector2(bar.size.x * ratio, bar.size.y))
	draw_rect(fill, FILL)
	draw_rect(Rect2(fill.position, Vector2(fill.size.x, maxf(1.0, fill.size.y * 0.4))), FILL_BRIGHT)
