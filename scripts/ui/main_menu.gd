class_name MainMenu
extends Control
## Simple startup screen. The game world is created only after "Play".
##
## New worlds can be created at three sizes. Because the game has a single save
## slot, creating a new world while a save exists asks for confirmation before
## it replaces that save.
##
## Version 9 natural islands are the default for every launch. The expandable
## panel exposes a preset, biome palette and the generation sliders; no launch
## argument is required.

signal new_world_requested(seed_value: int, preset_key: String, generation_settings: Dictionary)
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
var _pending_settings: Dictionary = {}

var _customize_toggle: CheckButton
var _custom_panel: VBoxContainer
var _preset_option: OptionButton
var _biomes_auto: CheckButton
var _biome_checks: Dictionary = {}
var _land_slider: HSlider
var _relief_slider: HSlider
var _mountain_slider: HSlider
var _forest_slider: HSlider
var _vegetation_slider: HSlider
var _water_option: OptionButton
var _value_labels: Dictionary = {}
var _syncing := false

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

## Kept as a compatibility alias for older scripts. Generation controls are
## always available now, so the argument is ignored.
func set_prototype_mode(_enabled: bool) -> void:
	if _customize_toggle != null:
		_customize_toggle.visible = true

func _build() -> void:
	var background := ColorRect.new()
	background.color = Color(0.06, 0.08, 0.11)
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(background)

	# The expanded generation panel can be taller than a 720p window. A vertical
	# scroll container keeps every control reachable instead of clipping the
	# Play, Continue and Quit buttons below the screen.
	var scroll := ScrollContainer.new()
	scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(scroll)

	var center := CenterContainer.new()
	center.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	center.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.add_child(center)

	var column := VBoxContainer.new()
	column.custom_minimum_size = Vector2(480, 0)
	column.add_theme_constant_override("separation", 8)
	center.add_child(column)

	var title := _make_label("GOOD BLOCKS", 40)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(title)

	var subtitle := _make_label("A lightweight voxel sandbox", 16)
	subtitle.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	subtitle.modulate = Color(0.75, 0.8, 0.85)
	column.add_child(subtitle)

	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(0, 8)
	column.add_child(spacer)

	_seed_input = LineEdit.new()
	_seed_input.placeholder_text = "World seed (optional, blank = random)"
	_seed_input.custom_minimum_size = Vector2(0, 34)
	column.add_child(_seed_input)

	_size_option = OptionButton.new()
	_size_option.custom_minimum_size = Vector2(0, 34)
	for key: String in WorldConfig.PRESET_ORDER:
		_size_option.add_item(String(WorldConfig.WORLD_PRESETS[key]["label"]))
		_size_option.set_item_metadata(_size_option.item_count - 1, key)
	_size_option.select(maxi(0, WorldConfig.PRESET_ORDER.find(WorldConfig.DEFAULT_PRESET)))
	column.add_child(_size_option)

	_custom_panel = VBoxContainer.new()
	_custom_panel.visible = true
	_custom_panel.add_theme_constant_override("separation", 5)
	column.add_child(_custom_panel)
	_build_custom_panel(_custom_panel)

	_display_option = OptionButton.new()
	for mode: String in DisplaySettings.MODES:
		_display_option.add_item("Display · " + ("Borderless fullscreen" if mode == "borderless" else mode.capitalize()))
		_display_option.set_item_metadata(_display_option.item_count - 1, mode)
	_display_option.item_selected.connect(func(index: int) -> void:
		display_requested.emit(_display_option.get_item_metadata(index)))
	column.add_child(_display_option)

	var new_button := Button.new()
	new_button.text = "Play / Create World"
	new_button.custom_minimum_size = Vector2(0, 40)
	new_button.pressed.connect(_on_new_world)
	column.add_child(new_button)

	_continue_button = Button.new()
	_continue_button.text = "Continue Saved World"
	_continue_button.custom_minimum_size = Vector2(0, 40)
	_continue_button.disabled = true
	_continue_button.pressed.connect(func() -> void: continue_requested.emit())
	column.add_child(_continue_button)

	var quit_button := Button.new()
	quit_button.text = "Quit"
	quit_button.custom_minimum_size = Vector2(0, 32)
	quit_button.pressed.connect(func() -> void: quit_requested.emit())
	column.add_child(quit_button)

	var hint := _make_label(CONTROLS_HINT, 12)
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hint.modulate = Color(0.7, 0.75, 0.8)
	column.add_child(hint)

	_status_label = _make_label("", 13)
	_status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status_label.modulate = Color(1.0, 0.75, 0.6)
	_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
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

	_apply_preset(GenerationSettings.PRESET_ORDER[0])

func _build_custom_panel(parent: VBoxContainer) -> void:
	var row := HBoxContainer.new()
	parent.add_child(row)
	var preset_label := _make_label("Island type", 13)
	preset_label.custom_minimum_size = Vector2(132, 0)
	row.add_child(preset_label)
	_preset_option = OptionButton.new()
	_preset_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for key: String in GenerationSettings.PRESET_ORDER:
		_preset_option.add_item(String(GenerationSettings.PRESETS[key]["label"]))
		_preset_option.set_item_metadata(_preset_option.item_count - 1, key)
	_preset_option.item_selected.connect(_on_preset_selected)
	row.add_child(_preset_option)

	var note := _make_label(
		"Temperate favors broad lowlands; Highland adds a mountainous interior; Tropical grows denser woods and wider shores; Arid is sandy and sparse. World size controls the physical island area.",
		11
	)
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	note.modulate = Color(0.68, 0.74, 0.8)
	parent.add_child(note)

func _add_slider_row(parent: VBoxContainer, text: String, minimum: int, maximum: int, step: int, value: int) -> HSlider:
	var row := HBoxContainer.new()
	parent.add_child(row)
	var label := _make_label(text, 13)
	label.custom_minimum_size = Vector2(132, 0)
	row.add_child(label)
	var slider := HSlider.new()
	slider.min_value = minimum
	slider.max_value = maximum
	slider.step = step
	slider.value = value
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(slider)
	var value_label := _make_label("%d" % value, 12)
	value_label.custom_minimum_size = Vector2(38, 0)
	value_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	row.add_child(value_label)
	_value_labels[slider] = value_label
	slider.value_changed.connect(func(new_value: float) -> void:
		value_label.text = "%d" % roundi(new_value)
		_on_control_edited())
	return slider

func _on_preset_selected(index: int) -> void:
	if _syncing:
		return
	var key := String(_preset_option.get_item_metadata(index))
	if key != "custom":
		_apply_preset(key)

func _apply_preset(key: String) -> void:
	var settings := GenerationSettings.preset(key)
	_syncing = true
	var preset_index := GenerationSettings.PRESET_ORDER.find(key)
	if preset_index >= 0 and _preset_option != null:
		_preset_option.select(preset_index)
	var allowed: Array = settings["allowed_biomes"]
	var automatic := (allowed as Array).is_empty()
	if _biomes_auto != null:
		_biomes_auto.button_pressed = automatic
	for id: String in _biome_checks:
		var check: CheckBox = _biome_checks[id]
		check.disabled = automatic
		check.button_pressed = automatic or (allowed as Array).has(id)
	if _land_slider != null:
		_land_slider.value = roundi(float(settings["land_coverage"]) * 100.0)
		_relief_slider.value = roundi(float(settings["relief"]) * 100.0)
		_mountain_slider.value = roundi(float(settings["mountains"]) * 100.0)
		_forest_slider.value = roundi(float(settings["forest"]) * 100.0)
		_vegetation_slider.value = roundi(float(settings["vegetation"]) * 100.0)
		var water_index := GenerationSettings.WATER_FEATURES.find(String(settings["water"]))
		_water_option.select(maxi(0, water_index))
	_syncing = false

func _on_auto_biomes_toggled(pressed: bool) -> void:
	for id: String in _biome_checks:
		var check: CheckBox = _biome_checks[id]
		check.disabled = pressed
		if pressed:
			check.button_pressed = true
	_on_control_edited()

func _on_control_edited() -> void:
	if _syncing or _preset_option == null:
		return
	# Any manual change moves the preset selector to Custom without changing
	# the values the player just set.
	var index := GenerationSettings.PRESET_ORDER.size()
	if _preset_option.selected != index:
		_syncing = true
		_preset_option.select(index)
		_syncing = false

func get_generation_settings() -> Dictionary:
	if _preset_option == null or _preset_option.selected < 0:
		return GenerationSettings.defaults()
	return GenerationSettings.preset(String(_preset_option.get_item_metadata(_preset_option.selected)))

func _on_new_world() -> void:
	var seed_value := _parse_seed()
	var preset_key := _selected_preset()
	var generation_settings := get_generation_settings()
	if _save_available:
		_pending_seed = seed_value
		_pending_preset = preset_key
		_pending_settings = generation_settings
		_confirm.popup_centered()
		return
	new_world_requested.emit(seed_value, preset_key, generation_settings)

func _create_pending_world() -> void:
	new_world_requested.emit(_pending_seed, _pending_preset, _pending_settings)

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
