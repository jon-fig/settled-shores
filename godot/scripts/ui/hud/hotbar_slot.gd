class_name HotbarSlot
extends PanelContainer
## Shared presentation for the HUD, inventory grid and held-stack preview.

signal activated(index: int, split: bool, quick: bool)

var interactive := false
var equipped := false

var slot_index := 0
var item_id := ""
var block_id := -1
var count := -1
var selected := false
var _icon: ItemIcon
var _key_label: Label
var _count_label: Label
var drag_data_provider: Callable
var drop_validator: Callable
var drop_handler: Callable
var _drop_state := 0

func setup(p_index: int) -> void:
	slot_index = p_index
	if is_inside_tree():
		_build()

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP if interactive else Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_ALL if interactive else Control.FOCUS_NONE
	custom_minimum_size = Vector2(48, 48) if interactive else Vector2(54, 60)
	for changed_signal: Signal in [mouse_entered, mouse_exited, focus_entered, focus_exited]:
		changed_signal.connect(_apply_style)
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
	if id == item_id and amount == count:
		return
	if interactive:
		tooltip_text = Items.label(id) + "\n" + Items.description(id)
	item_id = id
	block_id = -1
	count = amount
	if _icon != null:
		_icon.show_item(id)
	if _count_label != null:
		_count_label.text = ("×%d" % amount) if amount > 1 or interactive else ""
	_apply_style()

func set_empty(p_index: int) -> void:
	slot_index = p_index
	tooltip_text = "Empty slot" if interactive else ""
	if item_id == "" and block_id == -1:
		return
	item_id = ""
	block_id = -1
	count = -1
	if _icon != null:
		_icon.clear_icon()
	if _count_label != null:
		_count_label.text = ""
	_apply_style()

func set_selected(value: bool) -> void:
	if selected == value:
		return
	selected = value
	_apply_style()

func set_key(text: String) -> void:
	if _key_label != null:
		_key_label.text = text

func set_equipped(value: bool) -> void:
	if equipped != value:
		equipped = value
		_apply_style()

func _gui_input(event: InputEvent) -> void:
	if not interactive:
		return
	if event is InputEventMouseButton and event.pressed and event.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]:
		grab_focus()
		activated.emit(slot_index, event.button_index == MOUSE_BUTTON_RIGHT, event.shift_pressed)
		accept_event()
	elif event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_ENTER or event.keycode == KEY_SPACE:
			activated.emit(slot_index, event.alt_pressed, event.shift_pressed)
			accept_event()

func _get_drag_data(_at_position: Vector2) -> Variant:
	if not interactive or not drag_data_provider.is_valid():
		return null
	var payload: Variant = drag_data_provider.call(self)
	if not payload is Dictionary or payload.is_empty():
		return null
	var preview := HotbarSlot.new()
	preview.interactive = false
	preview.custom_minimum_size = Vector2(48, 48)
	preview.setup(slot_index)
	if item_id != "":
		preview.set_item(item_id, int(payload.get("count", count)))
	set_drag_preview(preview)
	return payload

func _can_drop_data(_at_position: Vector2, data: Variant) -> bool:
	_drop_state = 0
	if interactive and drop_validator.is_valid() and data is Dictionary:
		_drop_state = 1 if bool(drop_validator.call(self, data)) else -1
	_apply_style()
	return _drop_state == 1

func _drop_data(_at_position: Vector2, data: Variant) -> void:
	_drop_state = 0
	_apply_style()
	if interactive and drop_handler.is_valid() and data is Dictionary:
		drop_handler.call(self, data)

func _notification(what: int) -> void:
	if what == NOTIFICATION_DRAG_END:
		_drop_state = 0
		_apply_style()

func _apply_style() -> void:
	var highlighted := interactive and (has_focus() or Rect2(Vector2.ZERO, size).has_point(get_local_mouse_position()))
	var style := HudTheme.slot_style(selected, equipped, highlighted)
	if _drop_state != 0:
		style.border_color = HudTheme.GOOD if _drop_state > 0 else HudTheme.BAD
		style.set_border_width_all(3)
	add_theme_stylebox_override("panel", style)
