class_name Hud
extends Control
## Lightweight in-game interface built in code (no complex theme resources).
## Shows crosshair, hotbar, selected block, FPS/chunk stats, save feedback,
## pause hint and a controls overlay toggled with H.

const HELP_TEXT := """WASD — move
Mouse — look around
Space — jump
Shift — sprint    Ctrl — crouch
I — inventory, crafting, rest, game mode
Hold left click — harvest in survival
Creative: left breaks, right places
1-7 / wheel — select block
B — structure mode
R — rotate structure (structure mode)
E — talk to a nearby villager
V — show / hide first-person viewmodel
F5 — save world
F9 — reload saved world
H — toggle this help
` — developer console
Escape — release / recapture mouse"""

var world: Node = null
var player: Node = null
var tool: Node = null

var _fps_label: Label
var _stats_label: Label
var _block_label: Label
var _mode_label: Label
var _hotbar: HBoxContainer
var _prompt_label: Label
var _toast_label: Label
var _pause_label: Label
var _help_panel: PanelContainer
var _slots: Array[Control] = []
var _selected_index := 0
var _toast_time := 0.0
var _fps_timer := 0.0

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build()

## Connects the HUD to a live world/player/tool.
func bind(p_world: Node, p_player: Node, p_tool: Node) -> void:
	world = p_world
	player = p_player
	tool = p_tool

	if tool != null:
		if tool.has_signal("selection_changed") and not tool.selection_changed.is_connected(_on_selection_changed):
			tool.selection_changed.connect(_on_selection_changed)
		if tool.has_signal("mode_changed") and not tool.mode_changed.is_connected(_on_mode_changed):
			tool.mode_changed.connect(_on_mode_changed)
		if tool.has_signal("feedback") and not tool.feedback.is_connected(show_message):
			tool.feedback.connect(show_message)
		_on_selection_changed(int(tool.selected_index), int(tool.get_selected_block()))
		_on_mode_changed(bool(tool.structure_mode), String(tool.get_mode_description()))

## "E — Talk to Ada" style prompt shown above the hotbar, or "" to hide it.
func set_interaction_prompt(text: String) -> void:
	if _prompt_label == null:
		return
	_prompt_label.text = text
	_prompt_label.visible = text != ""

func show_message(text: String, seconds := 3.0) -> void:
	if _toast_label == null:
		return
	_toast_label.text = text
	_toast_label.modulate.a = 1.0
	_toast_time = seconds

func set_paused(paused: bool) -> void:
	if _pause_label != null:
		_pause_label.visible = paused

func toggle_help() -> void:
	if _help_panel != null:
		_help_panel.visible = not _help_panel.visible

func set_selected(index: int, block_id: int) -> void:
	_selected_index = index
	if _block_label != null:
		_block_label.text = Blocks.get_display_name(block_id)
	_refresh_slots()

# ---------------------------------------------------------------------------
# Layout
# ---------------------------------------------------------------------------

func _build() -> void:
	var stats := VBoxContainer.new()
	stats.position = Vector2(14, 10)
	stats.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(stats)

	_fps_label = _make_label("FPS: --", 16)
	stats.add_child(_fps_label)
	_stats_label = _make_label("", 13)
	stats.add_child(_stats_label)

	var crosshair := Crosshair.new()
	crosshair.set_anchors_preset(Control.PRESET_CENTER)
	crosshair.offset_left = -9.0
	crosshair.offset_top = -9.0
	crosshair.offset_right = 9.0
	crosshair.offset_bottom = 9.0
	add_child(crosshair)

	var bottom := VBoxContainer.new()
	bottom.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	bottom.offset_left = 0.0
	bottom.offset_right = 0.0
	bottom.offset_top = -140.0
	bottom.offset_bottom = -14.0
	bottom.alignment = BoxContainer.ALIGNMENT_END
	bottom.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bottom.add_theme_constant_override("separation", 4)
	add_child(bottom)

	_mode_label = _make_label("", 14)
	_mode_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	bottom.add_child(_mode_label)

	_block_label = _make_label("", 18)
	_block_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	bottom.add_child(_block_label)

	var hotbar := HBoxContainer.new()
	_hotbar = hotbar
	hotbar.alignment = BoxContainer.ALIGNMENT_CENTER
	hotbar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hotbar.add_theme_constant_override("separation", 6)
	bottom.add_child(hotbar)

	for index in range(Blocks.PLACEABLE.size()):
		var slot := _make_slot(index, Blocks.PLACEABLE[index])
		hotbar.add_child(slot)
		_slots.append(slot)

	_prompt_label = _make_label("", 15)
	_prompt_label.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_prompt_label.offset_left = -260.0
	_prompt_label.offset_right = 260.0
	_prompt_label.offset_top = -212.0
	_prompt_label.offset_bottom = -184.0
	_prompt_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_prompt_label.add_theme_color_override("font_color", Color(1.0, 0.92, 0.62))
	_prompt_label.visible = false
	add_child(_prompt_label)

	_toast_label = _make_label("", 16)
	_toast_label.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_toast_label.offset_left = -260.0
	_toast_label.offset_right = 260.0
	_toast_label.offset_top = -180.0
	_toast_label.offset_bottom = -152.0
	_toast_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	add_child(_toast_label)

	_pause_label = _make_label("Paused — click to resume", 22)
	_pause_label.set_anchors_preset(Control.PRESET_CENTER)
	_pause_label.offset_left = -200.0
	_pause_label.offset_right = 200.0
	_pause_label.offset_top = 40.0
	_pause_label.offset_bottom = 76.0
	_pause_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_pause_label.visible = false
	add_child(_pause_label)

	_help_panel = _make_help_panel()
	add_child(_help_panel)

func _make_help_panel() -> PanelContainer:
	var panel := PanelContainer.new()
	panel.set_anchors_preset(Control.PRESET_CENTER_RIGHT)
	panel.offset_left = -320.0
	panel.offset_right = -16.0
	panel.offset_top = -190.0
	panel.offset_bottom = 150.0
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.visible = false

	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.06, 0.07, 0.09, 0.82)
	style.set_border_width_all(1)
	style.border_color = Color(0.5, 0.55, 0.6, 0.6)
	style.set_corner_radius_all(4)
	style.set_content_margin_all(12)
	panel.add_theme_stylebox_override("panel", style)

	var label := _make_label(HELP_TEXT, 13)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	panel.add_child(label)
	return panel

func _make_slot(index: int, block_id: int) -> Control:
	var slot := Control.new()
	slot.custom_minimum_size = Vector2(52, 52)
	slot.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var background := Panel.new()
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	slot.add_child(background)

	var swatch := ColorRect.new()
	swatch.color = Blocks.get_color(block_id)
	swatch.position = Vector2(8, 8)
	swatch.size = Vector2(36, 36)
	swatch.mouse_filter = Control.MOUSE_FILTER_IGNORE
	slot.add_child(swatch)

	var number := _make_label(str(index + 1), 11)
	number.position = Vector2(4, 1)
	slot.add_child(number)

	slot.set_meta("background", background)
	return slot

func _refresh_slots() -> void:
	for index in range(_slots.size()):
		var background: Panel = _slots[index].get_meta("background")
		if background != null:
			background.add_theme_stylebox_override("panel", _make_slot_style(index == _selected_index))

func _make_slot_style(selected: bool) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.08, 0.09, 0.11, 0.78)
	style.border_color = Color(1.0, 0.86, 0.32) if selected else Color(0.55, 0.58, 0.62, 0.8)
	style.set_border_width_all(3 if selected else 1)
	style.set_corner_radius_all(3)
	return style

func _make_label(text: String, size: int) -> Label:
	var label := Label.new()
	label.text = text
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", Color(1.0, 1.0, 1.0))
	label.add_theme_color_override("font_outline_color", Color(0.0, 0.0, 0.0, 0.85))
	label.add_theme_constant_override("outline_size", 4)
	return label

# ---------------------------------------------------------------------------
# Runtime
# ---------------------------------------------------------------------------

func _process(delta: float) -> void:
	if _toast_time > 0.0:
		_toast_time -= delta
		if _toast_time < 0.8 and _toast_label != null:
			_toast_label.modulate.a = clampf(_toast_time / 0.8, 0.0, 1.0)

	_fps_timer += delta
	if _fps_timer >= 0.25:
		_fps_timer = 0.0
		refresh_stats()

func refresh_stats() -> void:
	if _fps_label == null:
		return
	_fps_label.text = "FPS: %d" % Engine.get_frames_per_second()
	if world == null or not is_instance_valid(world):
		return
	var state: Dictionary = world.get_world_state()
	var line := "Chunks: %d   Seed: %d" % [int(state["chunks_loaded"]), int(state["seed"])]
	if player != null and is_instance_valid(player):
		var position: Vector3 = player.global_position
		line += "\nXYZ: %.1f, %.1f, %.1f" % [position.x, position.y, position.z]
		line += "\n" + world.clock.label()
		if player.survival_mode:
			var needs: Dictionary = player.survival.needs
			line += "\nFood %d   Water %d   Energy %d" % [roundi(needs.satiety), roundi(needs.hydration), roundi(needs.energy)]
			if not player.survival.can_sprint():
				line += "\nReplenish low reserves to sprint."
			_mode_label.text = tool.get_mode_description()
			if tool.work.active:
				_mode_label.text = "Harvesting %s   %d%%" % [Blocks.get_display_name(tool.work.block), roundi(100.0 * (1.0 - tool.work.remaining / tool.work.duration))]
	_stats_label.text = line

func _on_selection_changed(index: int, block_id: int) -> void:
	set_selected(index, block_id)

func _on_mode_changed(structure_mode: bool, description: String) -> void:
	if _mode_label != null:
		_hotbar.visible = player == null or not player.survival_mode
		_block_label.visible = _hotbar.visible
		_mode_label.text = description
		_mode_label.add_theme_color_override(
			"font_color",
			Color(0.85, 1.0, 0.85) if structure_mode else Color(1.0, 1.0, 1.0)
		)
