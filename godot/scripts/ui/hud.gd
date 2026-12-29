class_name Hud
extends Control
## Gameplay HUD: crosshair, contextual prompt, hotbar, survival reserves, clock,
## notifications, optional performance overlay, help and loading progress.
##
## The HUD is a view only. It reads Player/SurvivalState/VoxelWorld state and
## listens to signals; it never owns or mutates authoritative gameplay data.
signal notification_shown(text: String, kind: String, source: String)
## Every gameplay-changing action still goes through the existing Inventory,
## BuildingTool or VoxelWorld APIs.

const HELP_TEXT := """WASD — move        Mouse — look
Space — jump       Shift — sprint       Ctrl — crouch
I — inventory, crafting, rest, game mode
Survival: hold left to harvest, right to place
1–8 / wheel — select hotbar slot
Creative: left breaks, right places
B — structure mode        R — rotate structure
E — sleep in an aimed bed, wake, or talk to a nearby villager
T — chat with the village      V — show / hide first-person viewmodel
F1 — show / hide HUD      F3 — performance overlay
F5 — save world           F9 — reload saved world
H — toggle this help      ` — developer console
Escape — pause"""

const HOTBAR_SLOT_COUNT := Inventory.HOTBAR_SIZE
const TOAST_LIMIT := 4
const TOAST_COOLDOWN_MS := 1200
const TOAST_SECONDS := 3.0

var _recent_toasts: Dictionary = {}

var world: VoxelWorld = null
var player: Node = null
var tool: Node = null

var _clock_panel: PanelContainer
var _clock_day: Label
var _clock_time: Label
var _mode_label: Label
var _hotbar: HBoxContainer
var _slots: Array[HotbarSlot] = []
var _selected_index := 0
var _selected_block_id := Blocks.GRASS
var _survival_panel: PanelContainer
var _survival_header: Label
var _spectate_task: Label
var _spectate_inventory: Label
var _crosshair: Control
var _spectated_npc: Villager = null
var _survival_bars: Dictionary = {}
var _survival_values := {"satiety": 100.0, "hydration": 100.0, "energy": 100.0}
var _survival_pending := {"satiety": 0.0, "hydration": 0.0, "energy": 0.0}
var _action_progress: ActionProgress
var _action_visible := false
var _action_label_text := ""
var _action_value := 0.0

var _prompt_panel: PanelContainer
var _prompt_label: Label
var _prompt_text := ""
var _toast_stack: VBoxContainer
var _toasts: Array[Dictionary] = []
var _pause_label: Label
var _sleep_overlay: ColorRect
var _help_panel: PanelContainer
var _loading_panel: PanelContainer
var _loading_title: Label
var _loading_detail: Label
var _loading_bar: ProgressBar
var _debug_panel: PanelContainer
var _fps_label: Label
var _perf_label: Label
var _world_label: Label
var _pos_label: Label
var _dev_overlay: VBoxContainer
var _dev_fps_label: Label
var _dev_coords_label: Label
var _dev_fps_enabled := false
var _dev_coords_enabled := false

var _paused := false
var _debug_visible := false
var _loading := false
var _refresh_timer := 0.0
var _debug_timer := 0.0
var _survival_mode_cached := false
var _bound_player: Node = null
var _bound_inventory: Inventory = null

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	theme = HudTheme.make_theme()
	_build()
	_sleep_overlay = ColorRect.new()
	_sleep_overlay.color = Color(0.04, 0.08, 0.13, 0.76)
	_sleep_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_sleep_overlay)
	_sleep_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var sleep_label := _make_label("Sleeping · E or Esc to wake", 22)
	sleep_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	sleep_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	sleep_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_sleep_overlay.add_child(sleep_label)
	sleep_label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_sleep_overlay.hide()
	set_process(true)

func set_sleeping(value: bool) -> void:
	if _sleep_overlay != null:
		_sleep_overlay.visible = value

func set_spectated_npc(npc: Villager) -> void:
	_spectated_npc = npc
	var active := is_instance_valid(npc)
	if _crosshair == null:
		return
	_crosshair.visible = not active
	_hotbar.visible = not active
	_mode_label.visible = not active
	_spectate_task.visible = active
	_spectate_inventory.visible = active
	_survival_panel.offset_top = -170.0 if active else -128.0
	_survival_header.text = npc.display_name.to_upper() if active else "SURVIVAL"
	_refresh_prompt()
	_refresh_action_progress()
	_refresh_live()

static func spectate_task_text(npc: Villager) -> String:
	var task := npc.tasks.current
	if task.is_empty():
		return "Walking" if npc.is_walking() else "Idle"
	var request: Dictionary = task.get("request", {})
	var action := String(request.get("action", ""))
	if npc.is_walking():
		return "Walking to water" if action == "drink" else "Walking to work"
	if action == "gather":
		var resource := String(request.get("resource", ""))
		return "Gathering " + ("berries" if resource == "food" else resource)
	return {"eat": "Eating", "drink": "Drinking", "rest": "Resting",
		"craft": "Crafting", "harvest": "Harvesting", "water": "Watering",
		"plant": "Planting", "till": "Tilling", "fill_bucket": "Filling bucket"}.get(action, action.capitalize())

static func spectate_inventory_text(npc: Villager) -> String:
	var bag := npc.survival.inventory
	var text := "Food: %d" % VillageController._edible_count(bag)
	var item := bag.equipped
	if Items.DEFINITIONS.get(item, {}).get("category", "") != "tool":
		for stack: Dictionary in bag.stacks():
			if Items.DEFINITIONS.get(stack.item, {}).get("category", "") == "tool":
				item = stack.item
				break
	if Items.DEFINITIONS.get(item, {}).get("category", "") == "tool":
		text += " · " + Items.label(item)
	return text

## Connects the HUD to a live world/player/tool and subscribes to their signals.
func bind(p_world: Node, p_player: Node, p_tool: Node) -> void:
	world = p_world
	player = p_player
	tool = p_tool
	_disconnect_bound_signals()
	# A reload or menu return must not leave an indicator from the old session.
	_action_visible = false
	_action_value = 0.0
	_action_label_text = ""
	if _action_progress != null:
		_action_progress.visible = false
		_action_progress.set_progress(0.0)
		_action_progress.set_label("")
	_set_prompt_offset(false)

	if player != null:
		_bound_player = player
		if player.has_signal("survival_mode_changed") and not player.survival_mode_changed.is_connected(_on_survival_mode_changed):
			player.survival_mode_changed.connect(_on_survival_mode_changed)
		var inventory: Inventory = player.survival.inventory
		if inventory != null and not inventory.changed.is_connected(_on_inventory_changed):
			inventory.changed.connect(_on_inventory_changed)
			_bound_inventory = inventory

	if tool != null:
		if tool.has_signal("selection_changed") and not tool.selection_changed.is_connected(_on_selection_changed):
			tool.selection_changed.connect(_on_selection_changed)
		if tool.has_signal("mode_changed") and not tool.mode_changed.is_connected(_on_mode_changed):
			tool.mode_changed.connect(_on_mode_changed)
		if tool.has_signal("feedback") and not tool.feedback.is_connected(_on_tool_feedback):
			tool.feedback.connect(_on_tool_feedback)
		if tool.has_method("get_selected_block"):
			_selected_block_id = int(tool.get_selected_block())
		if "selected_index" in tool:
			_selected_index = int(tool.selected_index)
	_refresh_all()

func _disconnect_bound_signals() -> void:
	if _bound_player != null and is_instance_valid(_bound_player):
		if _bound_player.has_signal("survival_mode_changed") and _bound_player.survival_mode_changed.is_connected(_on_survival_mode_changed):
			_bound_player.survival_mode_changed.disconnect(_on_survival_mode_changed)
	if _bound_inventory != null and is_instance_valid(_bound_inventory) and _bound_inventory.changed.is_connected(_on_inventory_changed):
		_bound_inventory.changed.disconnect(_on_inventory_changed)
	_bound_player = null
	_bound_inventory = null

# ---------------------------------------------------------------------------
# Public display API
# ---------------------------------------------------------------------------

## "E — Talk to Ada" prompt shown just below the crosshair, or "" to hide it.
func set_interaction_prompt(text: String) -> void:
	_prompt_text = text
	if _prompt_label != null:
		_prompt_label.text = text
	_refresh_prompt()

func set_paused(paused: bool) -> void:
	_paused = paused
	if _pause_label != null:
		_pause_label.visible = paused and not _loading and visible
	_refresh_prompt()

func toggle_help() -> void:
	if _help_panel != null:
		_help_panel.visible = not _help_panel.visible

func set_debug_visible(enabled: bool) -> void:
	_debug_visible = enabled
	if _debug_panel != null:
		_debug_panel.visible = enabled and not _loading
	_update_dev_overlay_visibility()
	if enabled:
		_refresh_debug()

func is_debug_visible() -> bool:
	return _debug_visible

func set_fps_overlay(enabled: bool) -> void:
	_dev_fps_enabled = enabled
	_update_dev_overlay_visibility()
	_refresh_dev_overlay()

func set_coords_overlay(enabled: bool) -> void:
	_dev_coords_enabled = enabled
	_update_dev_overlay_visibility()
	_refresh_dev_overlay()

func is_loading_visible() -> bool:
	return _loading and _loading_panel != null and _loading_panel.visible

func get_loading_progress() -> float:
	return _loading_bar.value / 100.0 if _loading_bar != null else 0.0

func show_loading(title := "Preparing world", detail := "") -> void:
	_loading = true
	if _loading_title != null:
		_loading_title.text = title
	if _loading_detail != null:
		_loading_detail.text = detail
	if _loading_bar != null:
		_loading_bar.value = 0.0
	if _loading_panel != null:
		_loading_panel.visible = true
	_refresh_prompt()
	if _pause_label != null:
		_pause_label.visible = false

func set_loading_progress(ratio: float, detail := "") -> void:
	if _loading_bar != null:
		_loading_bar.value = clampf(ratio, 0.0, 1.0) * 100.0
	if detail != "" and _loading_detail != null:
		_loading_detail.text = detail

func hide_loading() -> void:
	_loading = false
	if _loading_panel != null:
		_loading_panel.visible = false
	if _debug_panel != null:
		_debug_panel.visible = _debug_visible
	_refresh_prompt()
	if _pause_label != null:
		_pause_label.visible = _paused and visible

func show_message(text: String, seconds := TOAST_SECONDS, kind := "") -> void:
	show_notification(text, seconds, kind)

func show_notification(text: String, seconds := TOAST_SECONDS, kind := "", source := "gameplay") -> void:
	if text.strip_edges().is_empty() or _toast_stack == null:
		return
	var key := source + ":" + text
	for entry: Dictionary in _toasts:
		if entry.key == key:
			return
	var now := Time.get_ticks_msec()
	for previous: String in _recent_toasts.keys():
		if int(_recent_toasts[previous]) <= now:
			_recent_toasts.erase(previous)
	if _recent_toasts.has(key):
		return
	var resolved_kind := kind if kind != "" else _infer_kind(text)
	var style := HudTheme.notification_style(resolved_kind)
	var panel := PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.size_flags_horizontal = Control.SIZE_SHRINK_END
	panel.add_theme_stylebox_override("panel", style)
	var label := _make_label(text, 13, HudTheme.TEXT)
	label.custom_minimum_size = Vector2(285, 0)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	panel.add_child(label)
	_toast_stack.add_child(panel)

	_toasts.append({"node": panel, "text": text, "key": key, "time": seconds})
	notification_shown.emit(text, resolved_kind, source)
	while _toasts.size() > TOAST_LIMIT:
		var oldest: Dictionary = _toasts.pop_front()
		var node: PanelContainer = oldest["node"]
		if is_instance_valid(node):
			_retire_toast(oldest)

func clear_notifications() -> void:
	for entry: Dictionary in _toasts:
		_retire_toast(entry)
	_toasts.clear()
	_recent_toasts.clear()

func _retire_toast(entry: Dictionary) -> void:
	var node: Control = entry.node
	_toast_stack.remove_child(node)
	node.queue_free()
	_recent_toasts[entry.key] = Time.get_ticks_msec() + TOAST_COOLDOWN_MS
	if _recent_toasts.size() > 32:
		_recent_toasts.erase(_recent_toasts.keys()[0])

func set_selected(index: int, block_id: int) -> void:
	_selected_index = index
	_selected_block_id = block_id
	if player == null or not _is_survival():
		_refresh_hotbar()
	_refresh_mode()

## Kept for the developer console's `time` command and compatibility.
func refresh_stats() -> void:
	_refresh_live()
	_refresh_debug()

# ---------------------------------------------------------------------------
# Test/inspection helpers (read-only)
# ---------------------------------------------------------------------------

func get_hotbar_slot_count() -> int:
	return _slots.size()

func get_prompt_text() -> String:
	return _prompt_text

func is_prompt_visible() -> bool:
	return _prompt_panel != null and _prompt_panel.visible

func get_clock_text() -> String:
	if _clock_day == null or _clock_time == null:
		return ""
	return "%s · %s" % [_clock_day.text, _clock_time.text]

func get_notification_texts() -> PackedStringArray:
	var result := PackedStringArray()
	for entry: Dictionary in _toasts:
		result.append(String(entry["text"]))
	return result

func get_survival_values() -> Dictionary:
	return _survival_values.duplicate()

## Pending (not yet delivered) meter restoration, for test inspection.
func get_pending_values() -> Dictionary:
	return _survival_pending.duplicate()

func is_action_progress_visible() -> bool:
	return _action_progress != null and _action_progress.visible

func get_action_progress() -> float:
	return _action_value

func get_action_label() -> String:
	return _action_label_text

func get_hotbar_entries() -> Array:
	var result := []
	for slot: HotbarSlot in _slots:
		if not slot.visible:
			continue
		result.append({"item": slot.item_id, "block": slot.block_id, "count": slot.count, "selected": slot.selected})
	return result

func is_survival_panel_visible() -> bool:
	return _survival_panel != null and _survival_panel.visible

func get_mode_text() -> String:
	return _mode_label.text if _mode_label != null else ""

# ---------------------------------------------------------------------------
# Layout
# ---------------------------------------------------------------------------

func _build() -> void:
	_build_crosshair()
	_build_action_progress()
	_build_prompt()
	_build_clock()
	_build_debug_overlay()
	_build_dev_overlay()
	_build_survival_panel()
	_build_hotbar()
	_build_toasts()
	_build_pause_label()
	_build_help_panel()
	_build_loading_panel()

func _build_crosshair() -> void:
	var crosshair := Crosshair.new()
	_crosshair = crosshair
	crosshair.set_anchors_preset(Control.PRESET_CENTER)
	crosshair.offset_left = -9.0
	crosshair.offset_top = -9.0
	crosshair.offset_right = 9.0
	crosshair.offset_bottom = 9.0
	add_child(crosshair)

func _build_prompt() -> void:
	_prompt_panel = PanelContainer.new()
	_prompt_panel.set_anchors_preset(Control.PRESET_CENTER)
	_prompt_panel.offset_left = -180.0
	_prompt_panel.offset_top = 30.0
	_prompt_panel.offset_right = 180.0
	_prompt_panel.offset_bottom = 60.0
	_prompt_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var style := HudTheme.panel_style(Color(0.035, 0.045, 0.047, 0.86), HudTheme.ACCENT_DIM, 1, 5, 5)
	_prompt_panel.add_theme_stylebox_override("panel", style)
	_prompt_label = _make_label("", 14, HudTheme.ACCENT)
	_prompt_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_prompt_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_prompt_panel.add_child(_prompt_label)
	_prompt_panel.visible = false
	add_child(_prompt_panel)

## Compact sustained-action indicator below the crosshair. Visible only while
## the building tool reports an active action.
func _build_action_progress() -> void:
	_action_progress = ActionProgress.new()
	_action_progress.set_anchors_preset(Control.PRESET_CENTER)
	_action_progress.offset_left = -84.0
	_action_progress.offset_top = 18.0
	_action_progress.offset_right = 84.0
	_action_progress.offset_bottom = 46.0
	add_child(_action_progress)

## Reads the action state once per frame while something is running, and only
## touches the controls when the value, label or visibility actually changes.
func _refresh_action_progress() -> void:
	if _action_progress == null:
		return
	var active: bool = (
		tool != null and is_instance_valid(tool) and tool.has_method("action_active")
		and bool(tool.action_active()) and visible and not _loading and not _paused
		and not is_instance_valid(_spectated_npc)
	)
	if not active:
		if _action_visible:
			_action_visible = false
			_action_value = 0.0
			_action_label_text = ""
			_action_progress.visible = false
			_action_progress.set_progress(0.0)
			_action_progress.set_label("")
			_set_prompt_offset(false)
		return
	if not _action_visible:
		_action_visible = true
		_action_progress.visible = true
		_set_prompt_offset(true)
	_action_value = tool.action_progress()
	_action_progress.set_progress(_action_value)
	var label: String = tool.action_label()
	if label != _action_label_text:
		_action_label_text = label
		_action_progress.set_label(label)

## Keeps the interaction prompt clear of the progress indicator.
func _set_prompt_offset(active: bool) -> void:
	if _prompt_panel == null:
		return
	_prompt_panel.offset_top = 54.0 if active else 30.0
	_prompt_panel.offset_bottom = 84.0 if active else 60.0

func _build_clock() -> void:
	_clock_panel = PanelContainer.new()
	_clock_panel.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	_clock_panel.offset_left = -208.0
	_clock_panel.offset_top = 14.0
	_clock_panel.offset_right = -16.0
	_clock_panel.offset_bottom = 52.0
	_clock_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_clock_panel.add_theme_stylebox_override("panel", HudTheme.panel_style(HudTheme.BG, HudTheme.BORDER_SOFT, 1, 6, 7))
	add_child(_clock_panel)

	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", 9)
	_clock_panel.add_child(row)

	var dot := Panel.new()
	dot.custom_minimum_size = Vector2(10, 10)
	dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var dot_style := StyleBoxFlat.new()
	dot_style.bg_color = HudTheme.ACCENT
	dot_style.set_corner_radius_all(5)
	dot.add_theme_stylebox_override("panel", dot_style)
	row.add_child(dot)

	_clock_day = _make_label("DAY 1", 11, HudTheme.MUTED)
	_clock_day.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(_clock_day)
	_clock_time = _make_label("08:00", 17, HudTheme.TEXT)
	_clock_time.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(_clock_time)

func _build_debug_overlay() -> void:
	_debug_panel = PanelContainer.new()
	_debug_panel.set_anchors_preset(Control.PRESET_TOP_LEFT)
	_debug_panel.offset_left = 14.0
	_debug_panel.offset_top = 12.0
	_debug_panel.offset_right = 310.0
	_debug_panel.offset_bottom = 118.0
	_debug_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_debug_panel.add_theme_stylebox_override("panel", HudTheme.panel_style(HudTheme.BG_DEEP, HudTheme.BORDER_SOFT, 1, 5, 7))
	_debug_panel.visible = false
	add_child(_debug_panel)

	var column := VBoxContainer.new()
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_theme_constant_override("separation", 1)
	_debug_panel.add_child(column)
	_fps_label = _make_label("FPS  --", 13, HudTheme.TEXT)
	_perf_label = _make_label("", 11, HudTheme.MUTED)
	_world_label = _make_label("", 11, HudTheme.MUTED)
	_pos_label = _make_label("", 11, HudTheme.MUTED)
	for label: Label in [_fps_label, _perf_label, _world_label, _pos_label]:
		column.add_child(label)

func _build_dev_overlay() -> void:
	_dev_overlay = VBoxContainer.new()
	_dev_overlay.set_anchors_preset(Control.PRESET_TOP_LEFT)
	_dev_overlay.offset_left = 14.0
	_dev_overlay.offset_top = 12.0
	_dev_overlay.offset_right = 190.0
	_dev_overlay.offset_bottom = 56.0
	_dev_overlay.add_theme_constant_override("separation", 1)
	_dev_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_dev_fps_label = _make_label("FPS: --", 14, HudTheme.TEXT)
	_dev_coords_label = _make_label("XYZ: --", 14, HudTheme.TEXT)
	for label: Label in [_dev_fps_label, _dev_coords_label]:
		label.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.85))
		label.add_theme_constant_override("shadow_offset_x", 1)
		label.add_theme_constant_override("shadow_offset_y", 1)
		_dev_overlay.add_child(label)
	add_child(_dev_overlay)
	_update_dev_overlay_visibility()

func _update_dev_overlay_visibility() -> void:
	if _dev_overlay == null:
		return
	_dev_overlay.offset_top = 124.0 if _debug_visible else 12.0
	_dev_overlay.offset_bottom = _dev_overlay.offset_top + 44.0
	_dev_fps_label.visible = _dev_fps_enabled
	_dev_coords_label.visible = _dev_coords_enabled
	_dev_overlay.visible = _dev_fps_enabled or _dev_coords_enabled

func _refresh_dev_overlay() -> void:
	if _dev_fps_label == null:
		return
	if _dev_fps_enabled:
		_dev_fps_label.text = "FPS: %d" % Engine.get_frames_per_second()
	if _dev_coords_enabled and player != null and is_instance_valid(player):
		var position: Vector3 = player.global_position
		_dev_coords_label.text = "XYZ: %.1f, %.1f, %.1f" % [position.x, position.y, position.z]

func _build_survival_panel() -> void:
	_survival_panel = PanelContainer.new()
	_survival_panel.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	_survival_panel.offset_left = 16.0
	_survival_panel.offset_top = -128.0
	_survival_panel.offset_right = 256.0
	_survival_panel.offset_bottom = -18.0
	_survival_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_survival_panel.add_theme_stylebox_override("panel", HudTheme.panel_style(HudTheme.BG, HudTheme.BORDER_SOFT, 1, 6, 8))
	add_child(_survival_panel)

	var column := VBoxContainer.new()
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_theme_constant_override("separation", 3)
	_survival_panel.add_child(column)
	_survival_header = _make_label("SURVIVAL", 10, HudTheme.MUTED)
	_survival_header.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	column.add_child(_survival_header)
	for kind: String in ["satiety", "hydration", "energy"]:
		var bar := SurvivalBar.new()
		bar.setup(kind)
		column.add_child(bar)
		_survival_bars[kind] = bar
	_spectate_task = _make_label("", 11, HudTheme.MUTED)
	_spectate_inventory = _make_label("", 11, HudTheme.MUTED)
	for label: Label in [_spectate_task, _spectate_inventory]:
		label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		label.clip_text = true
		label.hide()
		column.add_child(label)

func _build_hotbar() -> void:
	var bottom := VBoxContainer.new()
	bottom.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	bottom.offset_left = 0.0
	bottom.offset_top = -112.0
	bottom.offset_right = 0.0
	bottom.offset_bottom = -14.0
	bottom.alignment = BoxContainer.ALIGNMENT_END
	bottom.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bottom.add_theme_constant_override("separation", 4)
	add_child(bottom)

	_mode_label = _make_label("", 13, HudTheme.TEXT)
	_mode_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	bottom.add_child(_mode_label)

	_hotbar = HBoxContainer.new()
	_hotbar.alignment = BoxContainer.ALIGNMENT_CENTER
	_hotbar.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_hotbar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hotbar.add_theme_constant_override("separation", 5)
	bottom.add_child(_hotbar)
	for index in range(HOTBAR_SLOT_COUNT):
		var slot := HotbarSlot.new()
		slot.setup(index)
		_hotbar.add_child(slot)
		_slots.append(slot)


func _build_toasts() -> void:
	_toast_stack = VBoxContainer.new()
	_toast_stack.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	_toast_stack.offset_left = -398.0
	_toast_stack.offset_top = -330.0
	_toast_stack.offset_right = -18.0
	_toast_stack.offset_bottom = -126.0
	_toast_stack.alignment = BoxContainer.ALIGNMENT_END
	_toast_stack.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_toast_stack.add_theme_constant_override("separation", 6)
	add_child(_toast_stack)

func _build_pause_label() -> void:
	_pause_label = _make_label("Paused — click to resume", 20, HudTheme.TEXT)
	_pause_label.set_anchors_preset(Control.PRESET_CENTER)
	_pause_label.offset_left = -220.0
	_pause_label.offset_top = 76.0
	_pause_label.offset_right = 220.0
	_pause_label.offset_bottom = 112.0
	_pause_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_pause_label.visible = false
	add_child(_pause_label)

func _build_help_panel() -> void:
	_help_panel = PanelContainer.new()
	_help_panel.set_anchors_preset(Control.PRESET_CENTER_RIGHT)
	_help_panel.offset_left = -408.0
	_help_panel.offset_right = -18.0
	_help_panel.offset_top = -232.0
	_help_panel.offset_bottom = 232.0
	_help_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_help_panel.add_theme_stylebox_override("panel", HudTheme.panel_style(HudTheme.BG_DEEP, HudTheme.BORDER, 1, 6, 14))
	_help_panel.visible = false
	add_child(_help_panel)

	var column := VBoxContainer.new()
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_theme_constant_override("separation", 8)
	_help_panel.add_child(column)
	var title := _make_label("CONTROLS", 14, HudTheme.ACCENT)
	column.add_child(title)
	var text := _make_label(HELP_TEXT, 12, HudTheme.TEXT)
	text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(text)

func _build_loading_panel() -> void:
	_loading_panel = PanelContainer.new()
	_loading_panel.set_anchors_preset(Control.PRESET_CENTER)
	_loading_panel.offset_left = -230.0
	_loading_panel.offset_top = -78.0
	_loading_panel.offset_right = 230.0
	_loading_panel.offset_bottom = 78.0
	_loading_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_loading_panel.add_theme_stylebox_override("panel", HudTheme.panel_style(HudTheme.BG_DEEP, HudTheme.BORDER, 1, 8, 18))
	_loading_panel.visible = false
	add_child(_loading_panel)

	var column := VBoxContainer.new()
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_theme_constant_override("separation", 10)
	_loading_panel.add_child(column)
	_loading_title = _make_label("Preparing world", 19, HudTheme.ACCENT)
	_loading_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(_loading_title)
	_loading_bar = ProgressBar.new()
	_loading_bar.min_value = 0.0
	_loading_bar.max_value = 100.0
	_loading_bar.value = 0.0
	_loading_bar.show_percentage = false
	_loading_bar.custom_minimum_size = Vector2(0, 14)
	_loading_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_loading_bar.add_theme_stylebox_override("background", HudTheme.progress_style(false))
	_loading_bar.add_theme_stylebox_override("fill", HudTheme.progress_style(true))
	column.add_child(_loading_bar)
	_loading_detail = _make_label("", 12, HudTheme.MUTED)
	_loading_detail.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(_loading_detail)

# ---------------------------------------------------------------------------
# Runtime refresh
# ---------------------------------------------------------------------------

func _process(delta: float) -> void:
	_update_toasts(delta)
	if not is_visible_in_tree():
		return
	_refresh_action_progress()
	_refresh_timer += delta
	if _refresh_timer >= 0.2:
		_refresh_timer = 0.0
		_refresh_live()
	_debug_timer += delta
	if _debug_timer >= 0.25:
		_debug_timer = 0.0
		if _debug_visible:
			_refresh_debug()
		if _dev_fps_enabled or _dev_coords_enabled:
			_refresh_dev_overlay()

func _refresh_all() -> void:
	_refresh_hotbar()
	_refresh_mode()
	_refresh_live()

func _refresh_live() -> void:
	if world == null or not is_instance_valid(world):
		return
	_refresh_clock()
	if player == null or not is_instance_valid(player):
		return
	var spectating := is_instance_valid(_spectated_npc)
	var survival := _is_survival() or spectating
	if survival != _survival_mode_cached:
		_survival_mode_cached = survival
		_refresh_hotbar()
	if survival:
		var state: SurvivalState = _spectated_npc.survival if spectating else player.survival
		var needs: Dictionary = state.needs
		if spectating:
			_survival_header.text = _spectated_npc.display_name.to_upper()
			_spectate_task.text = spectate_task_text(_spectated_npc)
			_spectate_inventory.text = spectate_inventory_text(_spectated_npc)
		for key: String in _survival_bars:
			var value := float(needs.get(key, 0.0))
			var pending: float = state.pending_gain(key) if key != "energy" else 0.0
			_survival_values[key] = value
			_survival_pending[key] = pending
			_survival_bars[key].set_value(value, pending)
		if _survival_panel != null:
			_survival_panel.visible = not _loading
	else:
		if _survival_panel != null:
			_survival_panel.visible = false
	_refresh_mode()

func _refresh_clock() -> void:
	if world == null or not is_instance_valid(world):
		return
	var day := world.clock.day()
	var minute := world.clock.minute_of_day()
	if _clock_day != null:
		_clock_day.text = "DAY %d" % day
	if _clock_time != null:
		_clock_time.text = "%02d:%02d" % [minute / 60, minute % 60]

func _refresh_mode() -> void:
	if _mode_label == null:
		return
	if _loading:
		return
	if player == null or not is_instance_valid(player):
		_mode_label.text = ""
		return
	if player.terrain_placement_mode:
		_mode_label.text = "Terrain Placement Mode   ·   %s" % Blocks.get_display_name(_selected_block_id)
		return
	if _is_survival():
		# Sustained work reports through the progress indicator under the
		# crosshair, so this hint line stays stable during an action.
		var active: String = player.survival.inventory.active_item()
		var tool_name := Items.label(active) if active != "" else "Bare hands"
		_mode_label.text = "Survival   ·   %s   ·   I  Inventory" % tool_name
	else:
		if tool != null and is_instance_valid(tool) and tool.structure_mode:
			_mode_label.text = "Structure   ·   %s   ·   R rotates" % StructureLibrary.display_name(tool.template_id)
		else:
			_mode_label.text = "Creative   ·   %s" % Blocks.get_display_name(_selected_block_id)

func _refresh_hotbar() -> void:
	if _slots.is_empty() or player == null or not is_instance_valid(player):
		return
	var survival := _is_survival()
	var bag: Inventory = player.survival.inventory
	for index in range(HOTBAR_SLOT_COUNT):
		var slot: HotbarSlot = _slots[index]
		slot.set_key(str(index + 1))
		if survival:
			var stack := bag.slot_at(index)
			if stack.is_empty():
				slot.set_empty(index)
			else:
				slot.set_item(stack.item, stack.count)
			slot.set_selected(index == bag.selected_slot)
		else:
			slot.set_block(int(Blocks.PLACEABLE[index]))
			slot.set_selected(index == _selected_index)

func _refresh_prompt() -> void:
	if _prompt_panel == null:
		return
	var allowed := _prompt_text != "" and not _paused and not _loading and visible and not is_instance_valid(_spectated_npc)
	_prompt_panel.visible = allowed
	if allowed:
		_prompt_label.text = _prompt_text

func _refresh_debug() -> void:
	if _fps_label == null:
		return
	var fps := Engine.get_frames_per_second()
	_fps_label.text = "FPS  %d" % fps
	_perf_label.text = "Frame  %.2f ms" % (1000.0 / maxf(1.0, float(fps)))
	if world != null and is_instance_valid(world):
		# Streaming counters only. get_world_state() scans every chunk, so it is
		# deliberately not called from a per-frame overlay.
		var state: Dictionary = world.chunk_streaming_state()
		_world_label.text = "Chunks %d/%d   ·   Draw %d m   ·   Seed %d" % [
			int(state["chunks_resident"]),
			int(state["chunks_total"]),
			int(state["draw_blocks"]),
			world.world_seed,
		]
	if player != null and is_instance_valid(player):
		var position: Vector3 = player.global_position
		_pos_label.text = "XYZ  %.1f, %.1f, %.1f" % [position.x, position.y, position.z]

func _update_toasts(delta: float) -> void:
	for index in range(_toasts.size() - 1, -1, -1):
		var entry: Dictionary = _toasts[index]
		entry["time"] = float(entry["time"]) - delta
		var node: PanelContainer = entry["node"]
		if not is_instance_valid(node):
			_toasts.remove_at(index)
			continue
		if float(entry["time"]) <= 0.0:
			_retire_toast(entry)
			_toasts.remove_at(index)
			continue
		if float(entry["time"]) < 0.6:
			node.modulate.a = clampf(float(entry["time"]) / 0.6, 0.0, 1.0)

# ---------------------------------------------------------------------------
# Signal handlers
# ---------------------------------------------------------------------------

func _on_selection_changed(index: int, block_id: int) -> void:
	set_selected(index, block_id)

func _on_mode_changed(_structure_mode: bool, _description: String) -> void:
	_refresh_mode()
	_refresh_hotbar()

func _on_tool_feedback(message: String) -> void:
	show_message(message)

func _on_survival_mode_changed(_enabled: bool) -> void:
	_refresh_hotbar()
	_refresh_live()

func _on_inventory_changed() -> void:
	_refresh_hotbar()
	_refresh_mode()

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

func _is_survival() -> bool:
	return player != null and is_instance_valid(player) and bool(player.survival_mode)

func _make_label(text: String, size: int, color := HudTheme.TEXT) -> Label:
	var label := Label.new()
	label.text = text
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	label.add_theme_color_override("font_outline_color", Color(0.0, 0.0, 0.0, 0.88))
	label.add_theme_constant_override("outline_size", 4 if size >= 15 else 3)
	return label

func _infer_kind(text: String) -> String:
	var lower := text.to_lower()
	for word: String in ["equip a", "failed", "cannot", "unavailable", "missing", "full", "rejected", "interrupted", "invalid"]:
		if lower.contains(word):
			return "warning"
	for word: String in ["saved", "loaded", "collected", "crafted", "placed", "rested", "equipped", "filled", "transferred"]:
		if lower.contains(word):
			return "success"
	return "info"
