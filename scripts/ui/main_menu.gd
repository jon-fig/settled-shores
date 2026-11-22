class_name MainMenu
extends Control
## Simple startup screen. The game world is created only after "Play".
##
## New worlds can be created at three sizes. Because the game has a single save
## slot, creating a new world while a save exists asks for confirmation before
## it replaces that save.

signal new_world_requested(seed_value: int, preset_key: String)
signal continue_requested
signal quit_requested
signal display_requested(mode: String)

const CONTROLS_HINT := """Move: WASD    Jump: Space    Sprint: Shift    Crouch: Ctrl
Hold left click to gather    Inventory & crafting: I    Talk: E
Use the developer console's terrain_mode command for free terrain building
Viewmodel: V    Save: F5    Reload: F9    Help: H    Console: `"""

var _seed_input: LineEdit
var _size_option: OptionButton
var _display_option: OptionButton
var _continue_button: Button
var _status_label: Label
var _confirm: ConfirmationDialog
var _save_available := false
var _pending_seed := 0
var _pending_preset := WorldConfig.DEFAULT_PRESET

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_build()

func set_continue_available(available: bool) -> void:
	_save_available = available
	if _continue_button != null:
		_continue_button.disabled = not available
		_continue_button.tooltip_text = "" if available else "No save file found yet"

func show_status(text: String) -> void:
	if _status_label != null:
		_status_label.text = text

func _build() -> void:
	var background := ColorRect.new()
	background.color = Color(0.06, 0.08, 0.11)
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(background)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(center)

	var column := VBoxContainer.new()
	column.custom_minimum_size = Vector2(460, 0)
	column.add_theme_constant_override("separation", 10)
	center.add_child(column)

	var title := _make_label("GOOD BLOCKS", 44)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(title)

	var subtitle := _make_label("A lightweight voxel sandbox", 16)
	subtitle.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	subtitle.modulate = Color(0.75, 0.8, 0.85)
	column.add_child(subtitle)

	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(0, 12)
	column.add_child(spacer)

	_seed_input = LineEdit.new()
	_seed_input.placeholder_text = "World seed (optional, blank = random)"
	_seed_input.custom_minimum_size = Vector2(0, 36)
	column.add_child(_seed_input)

	_size_option = OptionButton.new()
	_size_option.custom_minimum_size = Vector2(0, 36)
	for key: String in WorldConfig.PRESET_ORDER:
		_size_option.add_item(String(WorldConfig.WORLD_PRESETS[key]["label"]))
		_size_option.set_item_metadata(_size_option.item_count - 1, key)
	_size_option.select(maxi(0, WorldConfig.PRESET_ORDER.find(WorldConfig.DEFAULT_PRESET)))
	column.add_child(_size_option)

	_display_option = OptionButton.new()
	for mode: String in DisplaySettings.MODES:
		_display_option.add_item("Display · " + ("Borderless fullscreen" if mode == "borderless" else mode.capitalize()))
		_display_option.set_item_metadata(_display_option.item_count - 1, mode)
	_display_option.item_selected.connect(func(index: int) -> void:
		display_requested.emit(_display_option.get_item_metadata(index)))
	column.add_child(_display_option)

	var new_button := Button.new()
	new_button.text = "Play / Create World"
	new_button.custom_minimum_size = Vector2(0, 42)
	new_button.pressed.connect(_on_new_world)
	column.add_child(new_button)

	_continue_button = Button.new()
	_continue_button.text = "Continue Saved World"
	_continue_button.custom_minimum_size = Vector2(0, 42)
	_continue_button.disabled = true
	_continue_button.pressed.connect(func() -> void: continue_requested.emit())
	column.add_child(_continue_button)

	var quit_button := Button.new()
	quit_button.text = "Quit"
	quit_button.custom_minimum_size = Vector2(0, 36)
	quit_button.pressed.connect(func() -> void: quit_requested.emit())
	column.add_child(quit_button)

	var hint := _make_label(CONTROLS_HINT, 13)
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hint.modulate = Color(0.7, 0.75, 0.8)
	column.add_child(hint)

	_status_label = _make_label("", 13)
	_status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status_label.modulate = Color(1.0, 0.75, 0.6)
	column.add_child(_status_label)

	# Only shown when a save already exists: the single save slot would be
	# replaced the next time the player saves the new world.
	_confirm = ConfirmationDialog.new()
	_confirm.title = "Replace saved world?"
	_confirm.dialog_text = (
		"A saved world already exists, and Good Blocks has a single save slot.\n"
		+ "Creating a new world will replace that save the next time you press F5."
	)
	_confirm.ok_button_text = "Create New World"
	_confirm.cancel_button_text = "Keep Saved World"
	_confirm.confirmed.connect(_create_pending_world)
	add_child(_confirm)

func _on_new_world() -> void:
	var seed_value := _parse_seed()
	var preset_key := _selected_preset()
	if _save_available:
		_pending_seed = seed_value
		_pending_preset = preset_key
		_confirm.popup_centered()
		return
	new_world_requested.emit(seed_value, preset_key)

func _create_pending_world() -> void:
	new_world_requested.emit(_pending_seed, _pending_preset)

func _selected_preset() -> String:
	if _size_option == null or _size_option.selected < 0:
		return WorldConfig.DEFAULT_PRESET
	var metadata: Variant = _size_option.get_item_metadata(_size_option.selected)
	if typeof(metadata) != TYPE_STRING:
		return WorldConfig.DEFAULT_PRESET
	return String(metadata)

func select_display(mode: String) -> void:
	_display_option.select(DisplaySettings.MODES.keys().find(mode))

func _parse_seed() -> int:
	var text := _seed_input.text.strip_edges()
	if text.is_empty():
		return int(randi())
	if text.is_valid_int():
		return int(text)
	return absi(text.hash())

func _make_label(text: String, size: int) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", Color(1.0, 1.0, 1.0))
	return label
