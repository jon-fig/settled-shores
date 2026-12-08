class_name PauseMenu
extends CenterContainer

signal resume_requested
signal save_requested
signal leave_requested(quit_game: bool)
signal preference_changed(key: String, value: Variant)
## Optional external-AI configuration. Credentials are never sent through these.
signal ai_setting_changed(key: String, value: Variant)
signal ai_controller_changed(npc_id: String, enabled: bool)

var _actions: VBoxContainer
var _preferences: VBoxContainer
var _status: Label
var _display: OptionButton
var _internal_resolution: OptionButton
var _graphics: OptionButton
var _texture_quality: OptionButton
var _vegetation_quality: OptionButton
var _draw_distance: OptionButton
var _shadows: CheckButton
var _effect_buttons := {}
var _vsync: CheckButton
var _fps: SpinBox
var _hud: CheckButton
var _debug: CheckButton
var _audio_sliders := {}
var _audio_labels := {}

var _ai_scroll: ScrollContainer
var _ai_page: VBoxContainer
var _ai_enabled: CheckButton
var _ai_provider: OptionButton
var _ai_model: LineEdit
var _ai_credentials: Label
var _ai_villagers: VBoxContainer
var _ai_output: SpinBox
var _ai_rpm: SpinBox
var _ai_tpm: SpinBox
var _ai_session: SpinBox
var _ai_credential_flags := {}

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	theme = HudTheme.make_theme()
	var panel := PanelContainer.new()
	panel.custom_minimum_size.x = 400
	add_child(panel)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 10)
	panel.add_child(column)
	var title := Label.new()
	title.text = "Game menu"
	title.add_theme_font_size_override("font_size", 26)
	column.add_child(title)
	var world_notice := Label.new()
	world_notice.text = "The world continues while this menu is open."
	world_notice.add_theme_color_override("font_color", HudTheme.MUTED)
	column.add_child(world_notice)

	_actions = VBoxContainer.new()
	column.add_child(_actions)
	_button(_actions, "Resume", func() -> void: resume_requested.emit())
	_button(_actions, "Settings", _show_preferences)
	_button(_actions, "AI settings", _show_ai)
	_button(_actions, "Save Game", func() -> void: save_requested.emit())
	_button(_actions, "Return to Main Menu", _confirm_leave.bind(false))
	_button(_actions, "Quit Game", _confirm_leave.bind(true))

	_preferences = VBoxContainer.new()
	column.add_child(_preferences)
	_display = OptionButton.new()
	for choice: String in DisplaySettings.MODES:
		_display.add_item(choice.capitalize())
	_row(_preferences, "Display mode", _display)
	_display.item_selected.connect(func(index: int) -> void:
		preference_changed.emit("display_mode", DisplaySettings.MODES.keys()[index]))
	_internal_resolution = OptionButton.new()
	for key: String in DisplaySettings.INTERNAL_RESOLUTION_ORDER:
		_internal_resolution.add_item(DisplaySettings.internal_resolution_label(key))
		_internal_resolution.set_item_metadata(_internal_resolution.item_count - 1, key)
	_internal_resolution.tooltip_text = "3D rendering size. The window keeps its display-mode size; higher values supersample and lower values improve performance."
	_row(_preferences, "Internal Resolution", _internal_resolution)
	_internal_resolution.item_selected.connect(func(index: int) -> void:
		preference_changed.emit("internal_resolution", _internal_resolution.get_item_metadata(index)))
	_graphics = OptionButton.new()
	for preset: String in GameSettings.GRAPHICS_PRESETS:
		_graphics.add_item("Medium (Recommended)" if preset == "medium" else preset.capitalize())
	_row(_preferences, "Graphics preset", _graphics)
	_texture_quality = OptionButton.new()
	var tex_labels := {
		"auto": "Auto (Follow preset)",
		"legacy": "Legacy (16 px)",
		"standard": "Standard (64 px)",
		"high": "High (128 px)",
		"ultra": "Ultra (256 px)",
	}
	for tkey: String in GameSettings.TEXTURE_QUALITIES:
		_texture_quality.add_item(String(tex_labels.get(tkey, tkey.capitalize())))
		_texture_quality.set_item_metadata(_texture_quality.item_count - 1, tkey)
	_row(_preferences, "Texture quality", _texture_quality)
	_texture_quality.item_selected.connect(func(index: int) -> void:
		preference_changed.emit("texture_quality", _texture_quality.get_item_metadata(index)))
	_vegetation_quality = OptionButton.new()
	var veg_labels := {
		"auto": "Auto (Follow preset)",
		"off": "Off",
		"low": "Low",
		"medium": "Medium",
		"high": "High",
		"ultra": "Ultra",
	}
	for vkey: String in GameSettings.VEGETATION_QUALITIES:
		_vegetation_quality.add_item(String(veg_labels.get(vkey, vkey.capitalize())))
		_vegetation_quality.set_item_metadata(_vegetation_quality.item_count - 1, vkey)
	_row(_preferences, "Grass detail", _vegetation_quality)
	_vegetation_quality.item_selected.connect(func(index: int) -> void:
		preference_changed.emit("vegetation_quality", _vegetation_quality.get_item_metadata(index)))
	_draw_distance = OptionButton.new()
	for key: String in DrawDistance.ORDER:
		_draw_distance.add_item(DrawDistance.label(key))
		_draw_distance.set_item_metadata(_draw_distance.item_count - 1, key)
	_draw_distance.tooltip_text = "Distance at which chunk terrain is rendered. Fog conceals the edge; collision is kept beyond it either way."
	_row(_preferences, "Draw distance", _draw_distance)
	_draw_distance.item_selected.connect(func(index: int) -> void:
		preference_changed.emit("draw_distance", _draw_distance.get_item_metadata(index)))
	_shadows = _toggle(_preferences, "Directional shadows", "shadows_enabled")
	for key: String in GameSettings.EFFECTS:
		_effect_buttons[key] = _toggle(_preferences, GameSettings.EFFECTS[key], key)
	_shadows.tooltip_text = "Available on Medium, High and Ultra."
	_graphics.item_selected.connect(func(index: int) -> void:
		var unlit: bool = GameSettings.GRAPHICS_PRESETS[index] in ["minimum", "low"]
		for button: CheckButton in _effect_buttons.values():
			button.disabled = unlit
		_shadows.disabled = unlit
		preference_changed.emit("graphics_preset", GameSettings.GRAPHICS_PRESETS[index]))
	_vsync = _toggle(_preferences, "V-Sync", "vsync")
	_fps = SpinBox.new()
	_fps.max_value = 10000
	_fps.step = 1
	_row(_preferences, "FPS cap (0 = uncapped)", _fps)
	_fps.value_changed.connect(func(value: float) -> void:
		preference_changed.emit("fps_limit", int(value)))
	_hud = _toggle(_preferences, "Show HUD", "hud_visible")
	_debug = _toggle(_preferences, "Show debug overlay", "debug_overlay_visible")
	for audio_key: String in GameSettings.AUDIO_KEYS:
		_audio_row(_preferences, audio_key.capitalize() + " volume", audio_key)
	_button(_preferences, "Back", _show_actions)

	_build_ai_page(column)

	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(_status)
	hide()

func _build_ai_page(column: VBoxContainer) -> void:
	_ai_scroll = ScrollContainer.new()
	_ai_scroll.name = "AiScroll"
	_ai_scroll.custom_minimum_size = Vector2(0, 462)
	_ai_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_ai_scroll.visible = false
	column.add_child(_ai_scroll)

	_ai_page = VBoxContainer.new()
	_ai_page.add_theme_constant_override("separation", 6)
	_ai_page.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_ai_scroll.add_child(_ai_page)

	_ai_enabled = CheckButton.new()
	_ai_enabled.text = "Allow external AI requests"
	_ai_enabled.toggled.connect(_on_ai_enabled_toggled)
	_ai_page.add_child(_ai_enabled)

	_ai_provider = OptionButton.new()
	for id: String in LlmConfig.PROVIDERS:
		_ai_provider.add_item("Mock (testing)" if id == "mock" else id.capitalize())
	_row(_ai_page, "Provider", _ai_provider)
	_ai_provider.item_selected.connect(_on_ai_provider_selected)

	_ai_model = LineEdit.new()
	_ai_model.placeholder_text = "Provider model identifier"
	_ai_model.custom_minimum_size = Vector2(210, 0)
	_ai_model.text_submitted.connect(_on_ai_model_submitted)
	_ai_model.focus_exited.connect(func() -> void: _on_ai_model_submitted(_ai_model.text))
	_row(_ai_page, "Model", _ai_model)

	_ai_credentials = Label.new()
	_ai_credentials.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_ai_credentials.add_theme_font_size_override("font_size", 11)
	_ai_page.add_child(_ai_credentials)

	var separator := HSeparator.new()
	_ai_page.add_child(separator)
	var villagers_title := Label.new()
	villagers_title.text = "Villager controllers"
	villagers_title.add_theme_font_size_override("font_size", 13)
	_ai_page.add_child(villagers_title)
	_ai_villagers = VBoxContainer.new()
	_ai_page.add_child(_ai_villagers)

	var budget_title := Label.new()
	budget_title.text = "Requests and token budget"
	budget_title.add_theme_font_size_override("font_size", 13)
	_ai_page.add_child(budget_title)
	_ai_output = _ai_spin("Max output tokens", 32, 2048, 32, "max_output_tokens")
	_ai_rpm = _ai_spin("Requests per minute", 1, 240, 1, "requests_per_minute")
	_ai_tpm = _ai_spin("Tokens per minute", 256, 500000, 256, "tokens_per_minute")
	_ai_session = _ai_spin("Session token budget (0 = none)", 0, 10000000, 1000, "session_token_budget")

	var note := Label.new()
	note.text = "Credentials stay outside the game settings. Set GROQ_API_KEY, NVIDIA_API_KEY or GEMINI_API_KEY, or use user://llm.cfg."
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	note.add_theme_font_size_override("font_size", 11)
	note.add_theme_color_override("font_color", HudTheme.MUTED)
	_ai_page.add_child(note)
	_button(_ai_page, "Back", _show_actions)

func open(settings: GameSettings, ai := {}) -> void:
	_display.select(DisplaySettings.MODES.keys().find(settings.display_mode))
	_internal_resolution.select(maxi(0, DisplaySettings.INTERNAL_RESOLUTION_ORDER.find(settings.internal_resolution)))
	_graphics.select(maxi(0, GameSettings.GRAPHICS_PRESETS.find(settings.graphics_preset)))
	_texture_quality.select(maxi(0, GameSettings.TEXTURE_QUALITIES.find(settings.texture_quality)))
	_vegetation_quality.select(maxi(0, GameSettings.VEGETATION_QUALITIES.find(settings.vegetation_quality)))
	_draw_distance.select(maxi(0, DrawDistance.ORDER.find(settings.draw_distance)))
	var unlit := settings.graphics_preset in ["minimum", "low"]
	_shadows.disabled = unlit
	_shadows.set_pressed_no_signal(settings.shadows_enabled)
	for key: String in _effect_buttons:
		_effect_buttons[key].disabled = unlit
		_effect_buttons[key].set_pressed_no_signal(settings.effects.get(key, true))
	_vsync.set_pressed_no_signal(settings.vsync_enabled)
	_fps.set_value_no_signal(settings.fps_limit)
	_hud.set_pressed_no_signal(settings.hud_visible)
	_debug.set_pressed_no_signal(settings.debug_overlay_visible)
	for audio_key: String in _audio_sliders:
		var level: float = settings.audio_volume(audio_key)
		_audio_sliders[audio_key].set_value_no_signal(level)
		_audio_labels[audio_key].text = "%d%%" % roundi(level * 100.0)
	_populate_ai(ai, settings)
	show_status("")
	show()
	_show_actions()

func show_status(message: String) -> void:
	_status.text = message
	_status.visible = message != ""

func _populate_ai(ai: Dictionary, settings: GameSettings) -> void:
	var enabled := bool(ai.get("enabled", settings.ai_enabled))
	var provider := String(ai.get("provider", settings.ai_provider))
	var model := String(ai.get("model", settings.ai_model))
	_ai_enabled.set_pressed_no_signal(enabled)
	_ai_provider.select(maxi(0, LlmConfig.PROVIDERS.find(provider)))
	_ai_model.text = model
	_ai_credential_flags = ai.get("credentials", {
		"groq": LlmConfig.credential_available("groq"),
		"nvidia": LlmConfig.credential_available("nvidia"),
		"gemini": LlmConfig.credential_available("gemini"),
		"mock": true,
	})
	_update_credential_label()
	_ai_output.set_value_no_signal(int(ai.get("max_output_tokens", settings.ai_max_output_tokens)))
	_ai_rpm.set_value_no_signal(int(ai.get("requests_per_minute", settings.ai_requests_per_minute)))
	_ai_tpm.set_value_no_signal(int(ai.get("tokens_per_minute", settings.ai_tokens_per_minute)))
	_ai_session.set_value_no_signal(int(ai.get("session_token_budget", settings.ai_session_token_budget)))
	for child: Node in _ai_villagers.get_children():
		child.queue_free()
	var villagers: Array = ai.get("villagers", [])
	if villagers.is_empty():
		var empty := Label.new()
		empty.text = "Start a world to choose a villager."
		empty.add_theme_font_size_override("font_size", 12)
		_ai_villagers.add_child(empty)
		return
	for entry: Variant in villagers:
		if not entry is Dictionary:
			continue
		var data: Dictionary = entry
		var npc_id := String(data.get("id", ""))
		var check := CheckButton.new()
		check.text = "%s (%s)" % [String(data.get("name", npc_id)), npc_id]
		check.set_pressed_no_signal(String(data.get("mode", "local")) == "llm")
		check.toggled.connect(_on_ai_villager_toggled.bind(npc_id))
		_ai_villagers.add_child(check)

func _update_credential_label() -> void:
	var provider: String = String(LlmConfig.PROVIDERS[clampi(_ai_provider.selected, 0, LlmConfig.PROVIDERS.size() - 1)])
	if provider == "mock":
		_ai_credentials.text = "Credential: mock provider, no key needed."
		return
	var available := bool(_ai_credential_flags.get(provider, false))
	var env_name := LlmConfig.env_var_for(provider)
	_ai_credentials.text = "Credential: %s — %s" % [
		("found for " + env_name) if available else ("not set (" + env_name + ")"),
		"external requests will run." if available else "deterministic fallback remains active.",
	]

func _show_preferences() -> void:
	_actions.hide()
	_ai_scroll.hide()
	_preferences.show()
	show_status("")
	_display.grab_focus()

func _show_ai() -> void:
	_actions.hide()
	_preferences.hide()
	_ai_scroll.show()
	show_status("")
	_ai_enabled.grab_focus()

func _show_actions() -> void:
	_preferences.hide()
	_ai_scroll.hide()
	_actions.show()
	_actions.get_child(0).grab_focus()

func _on_ai_enabled_toggled(value: bool) -> void:
	ai_setting_changed.emit("ai_enabled", value)

func _on_ai_provider_selected(index: int) -> void:
	_ai_provider.select(index)
	_update_credential_label()
	ai_setting_changed.emit("ai_provider", LlmConfig.PROVIDERS[clampi(index, 0, LlmConfig.PROVIDERS.size() - 1)])

func _on_ai_model_submitted(value: String) -> void:
	if value.strip_edges() != _ai_model.text.strip_edges():
		_ai_model.text = _ai_model.text.strip_edges()
	ai_setting_changed.emit("ai_model", _ai_model.text.strip_edges())

func _on_ai_villager_toggled(value: bool, npc_id: String) -> void:
	ai_controller_changed.emit(npc_id, value)

func _ai_spin(caption: String, minimum: float, maximum: float, step: float, key: String) -> SpinBox:
	var spin := SpinBox.new()
	spin.min_value = minimum
	spin.max_value = maximum
	spin.step = step
	spin.value_changed.connect(_on_ai_budget_changed.bind(key))
	_row(_ai_page, caption, spin)
	return spin

func _on_ai_budget_changed(value: float, key: String) -> void:
	ai_setting_changed.emit(key, int(value))

## Independent volume row: the value label makes zero (mute) unambiguous.
func _audio_row(parent: Control, caption: String, key: String) -> void:
	var row := HBoxContainer.new()
	parent.add_child(row)
	var label := Label.new()
	label.text = caption
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(label)
	var value_label := Label.new()
	value_label.custom_minimum_size.x = 42
	value_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	value_label.add_theme_color_override("font_color", HudTheme.MUTED)
	row.add_child(value_label)
	var slider := HSlider.new()
	slider.min_value = 0.0
	slider.max_value = 1.0
	slider.step = 0.05
	slider.custom_minimum_size.x = 150
	slider.value_changed.connect(func(value: float) -> void:
		value_label.text = "%d%%" % roundi(value * 100.0)
		preference_changed.emit("audio_" + key, value))
	row.add_child(slider)
	_audio_sliders[key] = slider
	_audio_labels[key] = value_label

func _row(parent: Control, caption: String, control: Control) -> void:
	var row := HBoxContainer.new()
	parent.add_child(row)
	var label := Label.new()
	label.text = caption
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(label)
	row.add_child(control)

func _toggle(parent: Control, caption: String, key: String) -> CheckButton:
	var button := CheckButton.new()
	button.text = caption
	parent.add_child(button)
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
		if _ai_scroll.visible:
			_show_actions()
		elif _preferences.visible:
			_show_actions()
		else:
			resume_requested.emit()
		get_viewport().set_input_as_handled()
