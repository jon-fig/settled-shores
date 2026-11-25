class_name PauseMenu
extends CenterContainer

signal resume_requested
signal save_requested
signal leave_requested(quit_game: bool)
signal preference_changed(key: String, value: Variant)

var _actions: VBoxContainer
var _preferences: VBoxContainer
var _status: Label
var _display: OptionButton
var _graphics: OptionButton
var _shadows: CheckButton
var _effect_buttons := {}
var _vsync: CheckButton
var _fps: SpinBox
var _hud: CheckButton
var _debug: CheckButton

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_WHEN_PAUSED
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	theme = HudTheme.make_theme()
	var panel := PanelContainer.new()
	panel.custom_minimum_size.x = 320
	add_child(panel)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 10)
	panel.add_child(column)
	var title := Label.new()
	title.text = "Game paused"
	title.add_theme_font_size_override("font_size", 26)
	column.add_child(title)

	_actions = VBoxContainer.new()
	column.add_child(_actions)
	_button(_actions, "Resume", func() -> void: resume_requested.emit())
	_button(_actions, "Settings", _show_preferences)
	_button(_actions, "Save Game", func() -> void: save_requested.emit())
	_button(_actions, "Return to Main Menu", _confirm_leave.bind(false))
	_button(_actions, "Quit Game", _confirm_leave.bind(true))

	_preferences = VBoxContainer.new()
	column.add_child(_preferences)
	_display = OptionButton.new()
	for choice: String in DisplaySettings.MODES:
		_display.add_item(choice.capitalize())
	_row("Display mode", _display)
	_display.item_selected.connect(func(index: int) -> void:
		preference_changed.emit("display_mode", DisplaySettings.MODES.keys()[index]))
	_graphics = OptionButton.new()
	for preset: String in GameSettings.GRAPHICS_PRESETS:
		_graphics.add_item("Medium (Recommended)" if preset == "medium" else preset.capitalize())
	_row("Graphics preset", _graphics)
	_shadows = _toggle("Directional shadows", "shadows_enabled")
	for key: String in GameSettings.EFFECTS:
		_effect_buttons[key] = _toggle(GameSettings.EFFECTS[key], key)
	_shadows.tooltip_text = "Available on Medium and High."
	_graphics.item_selected.connect(func(index: int) -> void:
		for button: CheckButton in _effect_buttons.values():
			button.disabled = GameSettings.GRAPHICS_PRESETS[index] == "low"
		_shadows.disabled = GameSettings.GRAPHICS_PRESETS[index] == "low"
		preference_changed.emit("graphics_preset", GameSettings.GRAPHICS_PRESETS[index]))
	_vsync = _toggle("V-Sync", "vsync")
	_fps = SpinBox.new()
	_fps.max_value = 10000
	_fps.step = 1
	_row("FPS cap (0 = uncapped)", _fps)
	_fps.value_changed.connect(func(value: float) -> void:
		preference_changed.emit("fps_limit", int(value)))
	_hud = _toggle("Show HUD", "hud_visible")
	_debug = _toggle("Show debug overlay", "debug_overlay_visible")
	_button(_preferences, "Back", _show_actions)

	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(_status)
	hide()

func open(settings: GameSettings) -> void:
	_display.select(DisplaySettings.MODES.keys().find(settings.display_mode))
	_graphics.select(GameSettings.GRAPHICS_PRESETS.find(settings.graphics_preset))
	_shadows.disabled = settings.graphics_preset == "low"
	_shadows.set_pressed_no_signal(settings.shadows_enabled)
	for key: String in _effect_buttons:
		_effect_buttons[key].disabled = settings.graphics_preset == "low"
		_effect_buttons[key].set_pressed_no_signal(settings.effects.get(key, true))
	_vsync.set_pressed_no_signal(settings.vsync_enabled)
	_fps.set_value_no_signal(settings.fps_limit)
	_hud.set_pressed_no_signal(settings.hud_visible)
	_debug.set_pressed_no_signal(settings.debug_overlay_visible)
	show_status("")
	show()
	_show_actions()

func show_status(message: String) -> void:
	_status.text = message
	_status.visible = message != ""

func _show_preferences() -> void:
	_actions.hide()
	_preferences.show()
	show_status("")
	_display.grab_focus()

func _show_actions() -> void:
	_preferences.hide()
	_actions.show()
	_actions.get_child(0).grab_focus()

func _row(caption: String, control: Control) -> void:
	var row := HBoxContainer.new()
	_preferences.add_child(row)
	var label := Label.new()
	label.text = caption
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(label)
	row.add_child(control)

func _toggle(caption: String, key: String) -> CheckButton:
	var button := CheckButton.new()
	button.text = caption
	_preferences.add_child(button)
	button.toggled.connect(func(value: bool) -> void: preference_changed.emit(key, value))
	return button

func _button(parent: Control, caption: String, callback: Callable) -> void:
	var button := Button.new()
	button.text = caption
	parent.add_child(button)
	button.pressed.connect(callback)

func _confirm_leave(quit_game: bool) -> void:
	var dialog := ConfirmationDialog.new()
	dialog.title = "Quit Game" if quit_game else "Return to Main Menu"
	dialog.dialog_text = "Leave this world? Progress since the last save will be lost."
	add_child(dialog)
	dialog.confirmed.connect(func() -> void:
		dialog.queue_free()
		leave_requested.emit(quit_game))
	dialog.canceled.connect(dialog.queue_free)
	dialog.popup_centered()

func _input(event: InputEvent) -> void:
	if visible and event.is_action_pressed("release_mouse"):
		if _preferences.visible:
			_show_actions()
		else:
			resume_requested.emit()
		get_viewport().set_input_as_handled()
