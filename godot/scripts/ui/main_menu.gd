class_name MainMenu
extends Control
## Simple startup screen. The game world is created only after "Play".
##
## New worlds can be created at four sizes. Because the game has a single save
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
## Advanced panel. Hidden for every standard island, so a standard selection
## always shows that preset's fixed values and can never inherit a Custom edit.
var _custom_group: VBoxContainer
var _base_option: OptionButton
var _wetland_option: OptionButton
var _wetland_hint: Label
var _water_option: OptionButton
var _reset_button: Button
var _sliders: Dictionary = {}
var _value_labels: Dictionary = {}
## Editable copy of the selected base environment. Never aliases
## [constant GenerationSettings.PRESETS].
var _custom_settings: Dictionary = {}
var _last_standard_preset := GenerationSettings.PRESET_ORDER[0]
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

	var title := _make_label("Settled Shores", 40)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(title)

	var subtitle := _make_label("A voxel survival and settlement simulation", 16)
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
		"A saved world already exists, and Settled Shores has a single save slot.\n"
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
	preset_label.custom_minimum_size = Vector2(150, 0)
	row.add_child(preset_label)
	_preset_option = OptionButton.new()
	_preset_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for key: String in GenerationSettings.PRESET_ORDER:
		_preset_option.add_item(String(GenerationSettings.PRESETS[key]["label"]))
		_preset_option.set_item_metadata(_preset_option.item_count - 1, key)
	_preset_option.add_item("Custom — advanced controls")
	_preset_option.set_item_metadata(_preset_option.item_count - 1, GenerationSettings.CUSTOM_KEY)
	_preset_option.item_selected.connect(_on_preset_selected)
	row.add_child(_preset_option)

	var note := _make_label(
		"Temperate favors broad lowlands; Highland adds a mountainous interior; Tropical grows denser woods and wider shores; Arid is sandy and sparse. World size controls the physical island area.",
		11
	)
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	note.modulate = Color(0.68, 0.74, 0.8)
	parent.add_child(note)

	# Advanced controls only. Everything here is a copy of a base environment,
	# so selecting a standard island hides this panel and uses its fixed values.
	_custom_group = VBoxContainer.new()
	_custom_group.add_theme_constant_override("separation", 4)
	parent.add_child(_custom_group)

	var base_row := HBoxContainer.new()
	_custom_group.add_child(base_row)
	var base_label := _make_label("Base environment", 13)
	base_label.custom_minimum_size = Vector2(150, 0)
	base_row.add_child(base_label)
	_base_option = OptionButton.new()
	_base_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for key: String in GenerationSettings.CUSTOM_BASES:
		_base_option.add_item(String(GenerationSettings.PRESETS[key]["label"]))
		_base_option.set_item_metadata(_base_option.item_count - 1, key)
	_base_option.item_selected.connect(_on_base_selected)
	base_row.add_child(_base_option)

	for key: String in GenerationSettings.CUSTOM_CONTROL_ORDER:
		var control: Dictionary = GenerationSettings.CUSTOM_CONTROLS[key]
		var slider := _add_slider_row(
			_custom_group,
			String(control["label"]),
			roundi(float(control["min"]) * 100.0),
			roundi(float(control["max"]) * 100.0),
			maxi(1, roundi(float(control["step"]) * 100.0)),
			roundi(float(control["min"]) * 100.0),
			"%",
			"%s ↔ %s" % [String(control["low"]), String(control["high"])]
		)
		_sliders[key] = slider

	var water_row := HBoxContainer.new()
	_custom_group.add_child(water_row)
	var water_label := _make_label("Inland water", 13)
	water_label.custom_minimum_size = Vector2(150, 0)
	water_row.add_child(water_label)
	_water_option = OptionButton.new()
	_water_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for key: String in GenerationSettings.WATER_FEATURES:
		_water_option.add_item(String(GenerationSettings.WATER_LABELS[key]))
		_water_option.set_item_metadata(_water_option.item_count - 1, key)
	_water_option.item_selected.connect(func(_index: int) -> void: _on_control_edited())
	water_row.add_child(_water_option)
	var wetland_row := HBoxContainer.new()
	_custom_group.add_child(wetland_row)
	var wetland_label := _make_label("Wetlands", 13)
	wetland_label.custom_minimum_size = Vector2(150, 0)
	wetland_row.add_child(wetland_label)
	_wetland_option = OptionButton.new()
	_wetland_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for level: String in GenerationSettings.WETLAND_LEVELS:
		_wetland_option.add_item(level.capitalize())
	_wetland_option.item_selected.connect(func(_index: int) -> void: _on_control_edited())
	wetland_row.add_child(_wetland_option)
	_wetland_hint = _make_label("Wetlands need inland rivers or lakes.", 12)
	_custom_group.add_child(_wetland_hint)

	var actions := HBoxContainer.new()
	_custom_group.add_child(actions)
	var fill := Control.new()
	fill.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	actions.add_child(fill)
	_reset_button = Button.new()
	_reset_button.text = "Reset to base defaults"
	_reset_button.tooltip_text = "Restore every control to the selected base environment"
	_reset_button.pressed.connect(_on_reset_custom)
	actions.add_child(_reset_button)

	_custom_group.visible = false

func _add_slider_row(
	parent: VBoxContainer,
	text: String,
	minimum: int,
	maximum: int,
	step: int,
	value: int,
	suffix := "",
	tooltip := ""
) -> HSlider:
	var row := HBoxContainer.new()
	parent.add_child(row)
	var label := _make_label(text, 13)
	label.custom_minimum_size = Vector2(150, 0)
	row.add_child(label)
	var slider := HSlider.new()
	slider.min_value = minimum
	slider.max_value = maximum
	slider.step = step
	slider.value = value
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	if tooltip != "":
		slider.tooltip_text = tooltip
	row.add_child(slider)
	var value_label := _make_label("%d%s" % [value, suffix], 12)
	value_label.custom_minimum_size = Vector2(44, 0)
	value_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	row.add_child(value_label)
	_value_labels[slider] = value_label
	slider.value_changed.connect(func(new_value: float) -> void:
		value_label.text = "%d%s" % [roundi(new_value), suffix]
		_on_control_edited())
	return slider

func _on_preset_selected(index: int) -> void:
	if _syncing:
		return
	var key := String(_preset_option.get_item_metadata(index))
	if key == GenerationSettings.CUSTOM_KEY:
		_enter_custom_mode()
	else:
		_apply_preset(key)

## Applies a standard preset's fixed configuration and hides the Custom panel.
## Standard worlds never read [member _custom_settings] again, so no edit can
## leak into them.
func _apply_preset(key: String) -> void:
	if not GenerationSettings.PRESETS.has(key):
		key = GenerationSettings.PRESET_ORDER[0]
	_last_standard_preset = key
	var settings := GenerationSettings.preset(key)
	_syncing = true
	var preset_index := GenerationSettings.PRESET_ORDER.find(key)
	if preset_index >= 0 and _preset_option != null:
		_preset_option.select(preset_index)
	_sync_controls(settings)
	if _custom_group != null:
		_custom_group.visible = false
	_syncing = false

## Custom mode starts from a copy of the last standard island, so the player's
## first action is a real adjustment rather than a reset.
func _enter_custom_mode() -> void:
	var base := String(_custom_settings.get("custom_base", ""))
	if not GenerationSettings.CUSTOM_BASES.has(base):
		base = _last_standard_preset
	if not GenerationSettings.CUSTOM_BASES.has(base):
		base = GenerationSettings.CUSTOM_BASES[0]
	_custom_settings = GenerationSettings.custom_from_base(base)
	_syncing = true
	_sync_controls(_custom_settings)
	_custom_group.visible = true
	_syncing = false

func _on_base_selected(index: int) -> void:
	if _syncing or _base_option == null:
		return
	var base := String(_base_option.get_item_metadata(index))
	_custom_settings = GenerationSettings.custom_from_base(base)
	_syncing = true
	_sync_controls(_custom_settings)
	_syncing = false

func _on_reset_custom() -> void:
	if _base_option == null or _base_option.selected < 0:
		return
	var base := String(_base_option.get_item_metadata(_base_option.selected))
	_custom_settings = GenerationSettings.custom_from_base(base)
	_syncing = true
	_sync_controls(_custom_settings)
	_syncing = false

## Writes a settings dictionary into the widgets without emitting edits.
func _sync_controls(settings: Dictionary) -> void:
	for key: String in _sliders:
		var slider: HSlider = _sliders[key]
		slider.value = roundi(float(settings.get(key, 0.0)) * 100.0)
		var label: Label = _value_labels.get(slider)
		if label != null:
			label.text = "%d%%" % roundi(slider.value)
	if _water_option != null:
		var water_index := GenerationSettings.WATER_FEATURES.find(String(settings.get("water", "river")))
		_water_option.select(maxi(0, water_index))
	if _wetland_option != null:
		_wetland_option.select(maxi(0, GenerationSettings.WETLAND_LEVELS.find(settings.get("wetlands", "off"))))
		_wetland_option.disabled = settings.get("water", "none") == "none"
		_wetland_hint.visible = _wetland_option.disabled
	if _base_option != null:
		var base := String(settings.get("custom_base", ""))
		_base_option.select(maxi(0, GenerationSettings.CUSTOM_BASES.find(base)))

func _on_control_edited() -> void:
	if _syncing or _preset_option == null:
		return
	# Editing any advanced control switches the island to Custom while keeping
	# the values currently shown.
	_custom_settings = _read_controls()
	_wetland_option.disabled = _custom_settings.water == "none"
	_wetland_hint.visible = _wetland_option.disabled
	var custom_index := GenerationSettings.PRESET_ORDER.size()
	_syncing = true
	if _preset_option.selected != custom_index:
		_preset_option.select(custom_index)
	if _custom_group != null:
		_custom_group.visible = true
	_syncing = false

## Rebuilds the editable settings from the widgets. The result is always a fresh
## dictionary clamped to the documented safe ranges.
func _read_controls() -> Dictionary:
	var settings: Dictionary = _custom_settings.duplicate(true)
	var base := String(settings.get("custom_base", ""))
	if not GenerationSettings.CUSTOM_BASES.has(base):
		base = _last_standard_preset
	if not GenerationSettings.CUSTOM_BASES.has(base):
		base = GenerationSettings.CUSTOM_BASES[0]
	if not GenerationSettings.CUSTOM_BASES.has(String(settings.get("custom_base", ""))):
		settings = GenerationSettings.custom_from_base(base)
	for key: String in _sliders:
		var slider: HSlider = _sliders[key]
		settings[key] = slider.value / 100.0
	if _water_option != null and _water_option.selected >= 0:
		settings["water"] = String(_water_option.get_item_metadata(_water_option.selected))
	if _wetland_option != null:
		settings["wetlands"] = GenerationSettings.WETLAND_LEVELS[_wetland_option.selected]
	return GenerationSettings.clamp_custom(settings)

func get_generation_settings() -> Dictionary:
	if _preset_option == null or _preset_option.selected < 0:
		return GenerationSettings.defaults()
	var key := String(_preset_option.get_item_metadata(_preset_option.selected))
	if key == GenerationSettings.CUSTOM_KEY:
		return GenerationSettings.clamp_custom(_custom_settings)
	return GenerationSettings.preset(key)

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
