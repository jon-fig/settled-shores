class_name HotbarSlot
extends PanelContainer
## A single hotbar slot. It is display-only: the HUD decides which item or block
## occupies it, so no gameplay state is duplicated here.

var slot_index := 0
var item_id := ""
var block_id := -1
var count := -1
var selected := false
var _icon: ItemIcon
var _key_label: Label
var _count_label: Label

func setup(p_index: int) -> void:
	slot_index = p_index
	if is_inside_tree():
		_build()

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	custom_minimum_size = Vector2(54, 60)
	_build()

func _build() -> void:
	if _icon != null:
		return
	var content := Control.new()
	content.mouse_filter = Control.MOUSE_FILTER_IGNORE
	content.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(content)

	_icon = ItemIcon.new()
	_icon.set_anchors_preset(Control.PRESET_CENTER)
	_icon.offset_left = -16.0
	_icon.offset_top = -16.0
	_icon.offset_right = 16.0
	_icon.offset_bottom = 16.0
	content.add_child(_icon)

	_key_label = Label.new()
	_key_label.position = Vector2(5, 1)
	_key_label.add_theme_font_size_override("font_size", 10)
	_key_label.add_theme_color_override("font_color", HudTheme.MUTED)
	_key_label.add_theme_color_override("font_outline_color", Color(0.0, 0.0, 0.0, 0.9))
	_key_label.add_theme_constant_override("outline_size", 3)
	_key_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	content.add_child(_key_label)

	_count_label = Label.new()
	_count_label.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	_count_label.offset_left = -34.0
	_count_label.offset_top = -19.0
	_count_label.offset_right = -4.0
	_count_label.offset_bottom = -2.0
	_count_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_count_label.add_theme_font_size_override("font_size", 12)
	_count_label.add_theme_color_override("font_outline_color", Color(0.0, 0.0, 0.0, 0.95))
	_count_label.add_theme_constant_override("outline_size", 4)
	_count_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	content.add_child(_count_label)
	_apply_style()

func set_block(id: int) -> void:
	block_id = id
	item_id = ""
	count = -1
	if _icon != null:
		_icon.show_block(id)
	if _count_label != null:
		_count_label.text = ""
	_apply_style()

func set_item(id: String, amount: int) -> void:
	item_id = id
	block_id = -1
	count = amount
	if _icon != null:
		_icon.show_item(id)
	if _count_label != null:
		_count_label.text = ("×%d" % amount) if amount > 1 else ""
	_apply_style()

func set_empty(p_index: int) -> void:
	slot_index = p_index
	item_id = ""
	block_id = -1
	count = -1
	if _icon != null:
		_icon.clear_icon()
	if _count_label != null:
		_count_label.text = ""
	_apply_style()

func set_selected(value: bool) -> void:
	selected = value
	_apply_style()

func set_key(text: String) -> void:
	if _key_label != null:
		_key_label.text = text

func _apply_style() -> void:
	add_theme_stylebox_override("panel", HudTheme.slot_style(selected))
