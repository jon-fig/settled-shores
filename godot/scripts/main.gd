extends Node3D
## Entry point. Owns the menu, the current world, the player and save handling.

signal player_death_screen_requested(cause: String)

const WORLD_SCENE := preload("res://scenes/world.tscn")
const PLAYER_SCENE := preload("res://scenes/player.tscn")
## Save location; tests point this at a temporary file.
var save_path: String = WorldConfig.SAVE_PATH
var last_save_warning := ""
## --island-prototype is accepted as a no-op alias: version 9 islands are now the
## ordinary new-world generator, so there is no separate prototype session.

var world: VoxelWorld = null
var player: Player = null
var hud: Hud = null
var menu: MainMenu = null
var dev_console: DevConsole = null
var inventory_ui: InventoryPanel
## Furnace interaction window. It reads live station state and never owns it.
var furnace_ui: FurnacePanel
## Campfire cooking window. Same panel, bound to a campfire's shared FireState.
var campfire_ui: FurnacePanel
var _fire_action_cell := FireSources.NO_CELL
var _fire_action_elapsed := 0.0
var _torch_ignite_cell := FireSources.NO_CELL
var _torch_ignite_station := false
var _torch_ignite_elapsed := 0.0
var _torch_ignite_slot := -1
var _torch_inventory: Inventory
var _last_torch_slot := -1
var pause_menu: PauseMenu
var display := DisplaySettings.new()
## Machine-level preferences. Tests point this at an isolated file.
var settings_path := GameSettings.PATH
var settings: GameSettings = null
## Session audio owner: buses, music schedule, ambience and gameplay effects.
var audio: AudioDirector = null
## Created only when --activity-log is supplied at process launch.
var activity_logger: ActivityEventLogger = null
## --npc-state-log opt-in compact per-villager snapshots.
var npc_state_logger: NpcStateLogger = null
var _player_warning_active := {"satiety": false, "hydration": false}
var _death_overlay: Control = null

var _console_was_captured := false
var _settings_error := ""
var _seen_activity_ids: Dictionary = {}
var _activity_order: Array[String] = []

const INTERACT_RANGE := 3.4
var npc_manager: NpcManager = null
## Developer spectator camera. Session state: it never enters a save.
var npc_spectator: NpcSpectator = null
## Localhost agent bridge. Disabled unless a developer asks for it.
var dev_bridge: DevBridge = null
var dialogue: DialogueUi = null
var chat: ChatUi = null
## Two-inventory villager exchange, opened from the dialogue window.
var npc_exchange: NpcExchangeUi = null
## World-space presentation for the shared speech events.
var speech_bubbles: SpeechBubbleLayer = null
var _talking_to: Villager = null
var _prompt_timer := 0.0

@onready var ui_layer: CanvasLayer = $UI

func _ready() -> void:
	# Round 1's --island-prototype flag is intentionally ignored; every launch
	# uses the same natural-world generator and the same single save slot.
	InputActions.setup()
	randomize()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

	# Preserve player data across the Good Blocks -> Settled Shores rebranding.
	# The default migration is skipped in test/automation runs so disposable
	# test data and the owner's real saves are not touched by the suite.
	if _should_migrate_user_data():
		UserDataMigration.migrate_default()

	settings = GameSettings.new(settings_path)
	_settings_error = settings.load_settings()
	settings.apply_engine_preferences()

	audio = AudioDirector.new()
	audio.name = "Audio"
	add_child(audio)
	audio.apply_settings(settings)

	hud = Hud.new()
	hud.visible = false
	ui_layer.add_child(hud)
	hud.set_debug_visible(settings.debug_overlay_visible)
	_start_activity_logger()
	_start_npc_state_logger()

	dialogue = DialogueUi.new()
	dialogue.name = "Dialogue"
	ui_layer.add_child(dialogue)
	dialogue.closed.connect(_on_dialogue_closed)
	dialogue.order_requested.connect(_on_villager_order)
	dialogue.trade_requested.connect(_on_trade_requested)

	npc_exchange = NpcExchangeUi.new()
	npc_exchange.name = "NpcExchange"
	ui_layer.add_child(npc_exchange)
	npc_exchange.closed.connect(_on_exchange_closed)

	chat = ChatUi.new()
	chat.name = "Chat"
	ui_layer.add_child(chat)
	chat.submitted.connect(_send_chat)
	chat.closed.connect(_on_chat_closed)

	inventory_ui = InventoryPanel.new()
	ui_layer.add_child(inventory_ui)
	inventory_ui.closed.connect(_on_inventory_closed)
	inventory_ui.rest_requested.connect(_on_rest_requested)
	inventory_ui.action_feedback.connect(_on_inventory_feedback)

	furnace_ui = FurnacePanel.new()
	furnace_ui.name = "FurnaceUi"
	ui_layer.add_child(furnace_ui)
	furnace_ui.closed.connect(_on_furnace_closed)
	campfire_ui = FurnacePanel.new()
	campfire_ui.name = "CampfireUi"
	ui_layer.add_child(campfire_ui)
	campfire_ui.closed.connect(_on_furnace_closed)

	pause_menu = PauseMenu.new()
	ui_layer.add_child(pause_menu)
	pause_menu.resume_requested.connect(_resume_game)
	pause_menu.save_requested.connect(_save_from_pause)
	pause_menu.leave_requested.connect(_leave_game)
	pause_menu.preference_changed.connect(_change_pause_preference)
	pause_menu.ai_setting_changed.connect(_change_ai_setting)
	pause_menu.ai_controller_changed.connect(_change_ai_controller)

	menu = MainMenu.new()
	ui_layer.add_child(menu)
	menu.new_world_requested.connect(_on_new_world_requested)
	menu.continue_requested.connect(_on_continue_requested)
	menu.quit_requested.connect(_on_quit_requested)
	var window := get_window()
	window.size_changed.connect(_on_window_size_changed)
	display.apply(window, settings.display_mode, false)
	display.apply_internal_resolution(window, settings.internal_resolution)
	menu.select_display(display.selected)
	if _settings_error != "":
		menu.show_status("Settings: %s (using defaults)." % _settings_error)
	menu.display_requested.connect(func(mode: String) -> void:
		var error := change_display(mode)
		if error != "":
			menu.show_status(error))
	menu.set_continue_available(SaveManager.has_save_file(save_path))

	# Player-only developer tool. It is never exposed through the world API.
	dev_console = DevConsole.new()
	dev_console.name = "DevConsole"
	ui_layer.add_child(dev_console)
	dev_console.setup(self)
	dev_console.opened.connect(_on_console_opened)
	dev_console.closed.connect(_on_console_closed)

	# External agent interface. It shares the console's handlers and stays off
	# unless --dev-bridge is passed or `dev_bridge on` is typed.
	dev_bridge = DevBridge.new()
	dev_bridge.name = "DevBridge"
	add_child(dev_bridge)
	dev_bridge.setup(dev_console.api)
	_start_bridge_from_command_line()

## Enables the bridge only when the developer asked for it on the command line.
func _start_bridge_from_command_line() -> void:
	var arguments: Array = OS.get_cmdline_args()
	arguments.append_array(OS.get_cmdline_user_args())
	var enabled := false
	var requested_port := DevBridge.DEFAULT_PORT
	for raw: Variant in arguments:
		var argument := String(raw)
		if argument == "--dev-bridge":
			enabled = true
		elif argument.begins_with("--dev-bridge-port="):
			enabled = true
			var text := argument.trim_prefix("--dev-bridge-port=")
			if text.is_valid_int():
				requested_port = text.to_int()
	if not enabled:
		return
	var result: Dictionary = dev_bridge.start(requested_port)
	if not bool(result["ok"]):
		push_warning("Dev bridge not started: %s" % String(result["error"]))

func _start_activity_logger() -> void:
	var output_path := _activity_log_path_from_command_line()
	if output_path == "":
		return
	var logger := ActivityEventLogger.new()
	var error := logger.start(output_path)
	if error != "":
		push_warning("Activity log not started: %s" % error)
		return
	activity_logger = logger
	hud.notification_shown.connect(_activity_feed_notification)

func _activity_log_path_from_command_line() -> String:
	var arguments: Array = OS.get_cmdline_args()
	arguments.append_array(OS.get_cmdline_user_args())
	for index in range(arguments.size()):
		var argument := String(arguments[index])
		if argument.begins_with("--activity-log="):
			return argument.trim_prefix("--activity-log=").strip_edges()
		if argument == "--activity-log" and index + 1 < arguments.size():
			return String(arguments[index + 1]).strip_edges()
	return ""

func _start_npc_state_logger() -> void:
	var output_path := _npc_state_log_path_from_command_line()
	if output_path == "":
		return
	var logger := NpcStateLogger.new()
	var error := logger.start(output_path)
	if error != "":
		push_warning("NPC state log not started: %s" % error)
		return
	npc_state_logger = logger

func _npc_state_log_path_from_command_line() -> String:
	var arguments: Array = OS.get_cmdline_args()
	arguments.append_array(OS.get_cmdline_user_args())
	for index in range(arguments.size()):
		var argument := String(arguments[index])
		if argument.begins_with("--npc-state-log="):
			return argument.trim_prefix("--npc-state-log=").strip_edges()
		if argument == "--npc-state-log" and index + 1 < arguments.size():
			return String(arguments[index + 1]).strip_edges()
	return ""

func _exit_tree() -> void:
	if activity_logger != null:
		activity_logger.close()
	if npc_state_logger != null:
		npc_state_logger.close()

func _activity_feed_notification(text: String, kind: String, source: String) -> void:
	if activity_logger == null:
		return
	var actor_id := "session"
	var actor_name := "Game"
	if text.begins_with("Player:") or text.begins_with("You:"):
		actor_id = "player"
		actor_name = "Player"
	elif npc_manager != null:
		for villager: Villager in npc_manager.npcs:
			if text.begins_with(villager.display_name + ":") or text.begins_with(villager.display_name + " "):
				actor_id = villager.npc_id
				actor_name = villager.display_name
				break
	_log_activity("feed", actor_id, actor_name, _activity_controller_mode(actor_id), text, {
		"source": source, "kind": kind,
	})

func _log_world_activity(event: Dictionary, actor: Villager) -> void:
	if activity_logger == null:
		return
	var event_kind := String(event.get("type", ""))
	var metadata: Dictionary = (event.get("metadata", {}) as Dictionary).duplicate(true)
	var actor_id := String(event.get("source", ""))
	var actor_name := String(metadata.get("speaker_name", actor.display_name if actor != null else ("Player" if actor_id == "player" else "Game")))
	var text := String(event.get("text", ""))
	var event_type := "feed"
	match event_kind:
		WorldEvent.TYPE_SPEECH:
			event_type = "dialogue"
			text = "%s: \"%s\"" % [actor_name, text]
		WorldEvent.TYPE_TASK_STARTED:
			event_type = "task_start"
			text = "%s started %s." % [actor_name, _task_summary(metadata)]
		WorldEvent.TYPE_TASK_COMPLETED:
			event_type = "task_complete"
			text = "%s finished %s." % [actor_name, _task_summary(metadata)]
		WorldEvent.TYPE_TASK_FAILED:
			event_type = "task_fail"
			text = "%s: %s" % [actor_name, String(metadata.get("reason", "the task could not be completed"))]
		WorldEvent.TYPE_NEED_CHANGED:
			if String(metadata.get("band", "")) != SocialPipeline.NEED_BAND_CRITICAL:
				return
			event_type = "need_alert"
			text = "%s is in urgent need of %s." % [actor_name, String(metadata.get("need", "rest"))]
		WorldEvent.TYPE_STATUS:
			event_type = "feed"
		WorldEvent.TYPE_WORLD:
			event_type = String(metadata.get("activity_event_type", "feed"))
	if actor == null and actor_id != "player":
		actor_name = String(metadata.get("actor_name", actor_name))
	_log_activity(event_type, actor_id, actor_name, _activity_controller_mode(actor_id), text, metadata)
	if event_kind == WorldEvent.TYPE_TASK_COMPLETED:
		var action := String(metadata.get("action", ""))
		var milestone_type := ""
		match action:
			"craft": milestone_type = "craft"
			"tend_furnace", "tend_campfire": milestone_type = "cook"
			"harvest": milestone_type = "harvest"
			"give_item": milestone_type = "trade"
		if milestone_type != "":
			_log_activity(milestone_type, actor_id, actor_name, _activity_controller_mode(actor_id), text, metadata)

func _activity_controller_mode(actor_id: String) -> String:
	if actor_id == "player" or npc_manager == null:
		return "deterministic"
	var actor := npc_manager.get_by_id(actor_id)
	return "llm" if actor != null and actor.controller is LlmVillagerController else "deterministic"

func _log_activity(event_type: String, actor_id: String, actor_name: String, controller_mode: String, text: String, metadata: Dictionary) -> void:
	if activity_logger == null:
		return
	activity_logger.record(event_type, actor_id, actor_name, controller_mode, text, metadata)

func _on_new_world_requested(
	seed_value: int,
	preset_key := WorldConfig.DEFAULT_PRESET,
	generation_settings: Dictionary = {}
) -> void:
	_start_new_world(seed_value, preset_key, generation_settings)

## Shows the generation status for two frames, then builds the world with
## incremental render preparation so the window keeps responding.
func _start_new_world(
	seed_value: int,
	preset_key: String,
	generation_settings: Dictionary = {}
) -> void:
	var dims := WorldConfig.preset_chunks(preset_key)
	if menu != null:
		menu.show_status("Generating %d x %d chunks (%d x %d blocks)..." % [
			dims.x, dims.y, dims.x * WorldConfig.CHUNK_SIZE, dims.y * WorldConfig.CHUNK_SIZE,
		])
	await get_tree().process_frame
	await get_tree().process_frame
	await start_new_game_prepared(seed_value, false, preset_key, generation_settings)

func _on_continue_requested() -> void:
	await start_new_game_prepared(int(Time.get_unix_time_from_system()), true)

func _on_quit_requested() -> void:
	get_tree().quit()

## Creates a fresh session synchronously. Tests and callers that need collision
## immediately use this path; the menu uses start_new_game_prepared() instead.
func start_new_game(
	seed_value: int,
	load_save := false,
	preset_key := WorldConfig.DEFAULT_PRESET,
	generation_settings: Dictionary = {}
) -> void:
	if not _create_session():
		return
	if load_save:
		var loaded := SaveManager.load_file(save_path)
		if not loaded["ok"]:
			_fail_start(String(loaded["error"]))
			return
		var data: Dictionary = loaded["data"]
		var apply_error := world.apply_save_data(data)
		if apply_error != "":
			_fail_start(apply_error)
			return
		_restore_actors(data)
		_finish_start(String(loaded.get("warning", "Loaded saved world (seed %d, %d × %d chunks)." % [
			world.world_seed, world.chunks_x, world.chunks_z,
		])), "info" if loaded.get("recovered", false) else "success")
	else:
		world.generation_version = WorldGenerator.NATURAL_VERSION
		_populate_new_world(seed_value, preset_key, generation_settings)
		_finish_start("Hold left click on a trunk for logs. Press I to open inventory and craft.", "info", 6.0)

## Interactive entry point: generation data is created immediately, then chunk
## meshes and collision are committed in small slices with a progress overlay.
func start_new_game_prepared(
	seed_value: int,
	load_save := false,
	preset_key := WorldConfig.DEFAULT_PRESET,
	generation_settings: Dictionary = {}
) -> void:
	if not _create_session():
		return
	if load_save:
		var loaded := SaveManager.load_file(save_path)
		if not loaded["ok"]:
			_fail_start(String(loaded["error"]))
			return
		var data: Dictionary = loaded["data"]
		var apply_error := world.apply_save_data(data, true)
		if apply_error != "":
			_fail_start(apply_error)
			return
		await _prepare_render("Loading saved world")
		if world == null or not is_instance_valid(world):
			return
		_restore_actors(data)
		_finish_start(String(loaded.get("warning", "Loaded saved world (seed %d, %d × %d chunks)." % [
			world.world_seed, world.chunks_x, world.chunks_z,
		])), "info" if loaded.get("recovered", false) else "success")
	else:
		_populate_new_world_data(seed_value, preset_key, generation_settings)
		var dims := world.get_world_state()
		await _prepare_render("Preparing %d × %d world" % [int(dims["chunks_x"]), int(dims["chunks_z"])])
		if world == null or not is_instance_valid(world):
			return
		npc_manager.spawn_default_villagers()
		_finish_start("Hold left click on a trunk for logs. Press I to open inventory and craft.", "info", 6.0)

## Shared session construction: teardown, nodes, HUD bindings and the NPC manager.
func _create_session() -> bool:
	_teardown_session()

	world = WORLD_SCENE.instantiate()
	add_child(world)
	# Runtime edits coalesce affected chunks and apply at most a bounded slice
	# per physics frame. Initial generation/load still uses its preparation queue.
	world.async_terrain = true
	world.defer_runtime_rebuilds = true
	world.defer_water_rebuilds = true
	world.apply_graphics(settings.graphics_preset, settings.shadows_enabled, settings.effects, settings.texture_quality, settings.vegetation_quality)
	# Only chunks near the player keep rendered geometry and collision. Voxel
	# data stays complete for navigation, harvesting, saves and villagers.
	world.enable_streaming(true)
	world.set_draw_distance(settings.draw_distance)

	player = PLAYER_SCENE.instantiate()
	add_child(player)
	player.setup(world, hud)
	player.died.connect(_on_player_died)
	var fire_lighting := FireLighting.new()
	fire_lighting.name = "FireLighting"
	world.add_child(fire_lighting)
	fire_lighting.setup(world, player.get_camera(), player)
	audio.attach_world(world, player)

	# Loading progress needs a visible overlay even if the HUD preference is off.
	hud.visible = true
	hud.bind(world, player, player.building_tool)
	hud.set_debug_visible(settings.debug_overlay_visible)
	player.mouse_capture_changed.connect(_on_mouse_capture_changed)
	menu.visible = false

	npc_manager = NpcManager.new()
	npc_manager.name = "NpcManager"
	world.add_child(npc_manager)
	npc_manager.setup(world, player)
	npc_manager.villager_died.connect(_on_villager_died)
	if activity_logger != null:
		activity_logger.set_clock(world.clock)
	if _death_overlay != null and is_instance_valid(_death_overlay):
		_death_overlay.queue_free()
		_death_overlay = null
	npc_manager.apply_ai_settings(settings)
	audio.bind_npcs(npc_manager)
	npc_spectator = NpcSpectator.new()
	npc_spectator.name = "NpcSpectator"
	add_child(npc_spectator)
	npc_spectator.setup(self)
	npc_manager.events.published.connect(_on_world_event)
	speech_bubbles = SpeechBubbleLayer.new()
	speech_bubbles.name = "SpeechBubbles"
	world.add_child(speech_bubbles)
	speech_bubbles.setup(npc_manager, player)
	_seen_activity_ids.clear()
	_activity_order.clear()
	return true

func _populate_new_world(seed_value: int, preset_key: String, generation_settings: Dictionary = {}) -> void:
	_populate_new_world_data(seed_value, preset_key, generation_settings)
	world.rebuild_all()
	npc_manager.spawn_default_villagers()

## Generates deterministic voxel data without committing any chunk geometry.
func _populate_new_world_data(
	seed_value: int,
	preset_key: String,
	generation_settings: Dictionary = {}
) -> void:
	world.generation_version = WorldGenerator.NATURAL_VERSION
	world.generation_settings = GenerationSettings.normalized(generation_settings)
	var dims := WorldConfig.preset_chunks(preset_key)
	world.generate(seed_value, dims.x, dims.y, false)
	world.establish_spring()
	player.apply_saved_transform(world.spawn_position, [0.0, 0.0])
	world.set_stream_focus(player.global_position)

## Steps the world's bounded preparation queue once per frame.
func _prepare_render(title: String) -> void:
	if world == null or not is_instance_valid(world):
		return
	world.simulation_paused = true
	ChunkMesher.warm_up()
	Vegetation.warm_up()
	if not world.is_preparing():
		# A small region is enough to start playing; the rest of the draw
		# distance streams in while the player looks around.
		world.begin_preparation(DrawDistance.INITIAL_CHUNKS)
	var state := world.get_preparation_progress()
	hud.visible = true
	hud.show_loading(title, "0 / %d chunks" % int(state["total"]))
	while world.is_preparing():
		state = world.step_preparation(5.0)
		hud.set_loading_progress(
			float(state["progress"]),
			"%d / %d chunks" % [int(state["completed"]), int(state["total"])]
		)
		await get_tree().process_frame
		if world == null or not is_instance_valid(world):
			return
	hud.set_loading_progress(1.0, "Ready")
	hud.hide_loading()

func _finish_start(message: String, kind := "info", seconds := 4.0) -> void:
	hud.hide_loading()
	hud.visible = settings.hud_visible
	player.activate()
	world.simulation_paused = false
	hud.show_notification(message, seconds, kind)

func _fail_start(message: String) -> void:
	if dialogue != null and dialogue.is_open:
		dialogue.close()
	_teardown_session()
	menu.visible = true
	menu.show_status("Could not load save: %s" % message)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

func _teardown_session() -> void:
	# Stop music, loops and effects before the scene they read disappears.
	if audio != null:
		audio.detach_world()
	# Spectating and manual control are session state; let go of both before the
	# player and villagers are freed, or a stale camera target survives the load.
	if npc_spectator != null and is_instance_valid(npc_spectator):
		npc_spectator.reset()
		remove_child(npc_spectator)
		npc_spectator.queue_free()
		npc_spectator = null
	if dev_console != null:
		dev_console.api.manual.clear()
	hud.clear_notifications()
	hud.bind(null, null, null)
	if inventory_ui != null:
		inventory_ui.close()
	if npc_exchange != null and npc_exchange.is_open:
		npc_exchange.close()
	if dialogue != null and dialogue.is_open:
		dialogue.close()
	if chat != null and chat.is_open:
		chat.close()
	_talking_to = null
	if dev_console != null and dev_console.is_open:
		dev_console.close()
	if player != null:
		if player.mouse_capture_changed.is_connected(_on_mouse_capture_changed):
			player.mouse_capture_changed.disconnect(_on_mouse_capture_changed)
		player.deactivate()
		remove_child(player)
		player.queue_free()
		player = null
	if npc_manager != null and npc_manager.events.published.is_connected(_on_world_event):
		npc_manager.events.published.disconnect(_on_world_event)
	if npc_manager != null and is_instance_valid(npc_manager) and npc_manager.llm != null:
		npc_manager.llm.reset_session()
	if world != null:
		world.cancel_preparation()
		remove_child(world)
		world.queue_free()
		world = null
	npc_manager = null
	speech_bubbles = null
	hud.visible = false
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

func _on_mouse_capture_changed(captured: bool) -> void:
	hud.set_paused(not captured)

func _input(event: InputEvent) -> void:
	if _death_overlay != null and is_instance_valid(_death_overlay):
		return
	if pause_menu != null and pause_menu.visible:
		return
	# Chat owns Escape and Enter while its input line has focus. The frame
	# guard keeps the closing Escape from also opening the pause menu.
	if chat != null and (chat.is_open or chat.last_closed_frame == Engine.get_process_frames()):
		return
	# Escape leaves spectator mode instead of opening the pause menu, so the
	# window keeps the mouse captured for orbiting.
	if (
		event.is_action_pressed("release_mouse")
		and npc_spectator != null and is_instance_valid(npc_spectator)
		and npc_spectator.is_spectating()
		and dev_console != null and not dev_console.is_open
	):
		npc_spectator.stop()
		get_viewport().set_input_as_handled()
		return
	if not event.is_action_pressed("release_mouse") or not is_playing() or world.is_preparing():
		return
	if (inventory_ui.visible or dialogue.is_open or dev_console.is_open
		or (npc_exchange != null and npc_exchange.is_open)
		or (furnace_ui != null and furnace_ui.is_open)
		or (campfire_ui != null and campfire_ui.is_open)):
		return
	if player.is_sleeping():
		player.wake()
		get_viewport().set_input_as_handled()
		return
	player.building_tool.cancel_harvest()
	player.building_tool.hide_target()
	hud.set_interaction_prompt("")
	player.set_controls_enabled(false)
	player.set_mouse_captured(false)
	hud.set_paused(false)
	pause_menu.open(settings, _ai_snapshot())
	get_viewport().set_input_as_handled()

func _resume_game() -> void:
	pause_menu.hide()
	player.set_controls_enabled(not world.simulation_paused)
	player.set_mouse_captured(true)

func _save_from_pause() -> void:
	var error := save_world()
	pause_menu.show_status("World saved." if error == "" else "Save failed. " + error)

func _leave_game(quit_game: bool) -> void:
	pause_menu.hide()
	_teardown_session()
	if quit_game:
		get_tree().quit()
	else:
		menu.set_continue_available(SaveManager.has_save_file(save_path))
		menu.show()

func _ai_snapshot() -> Dictionary:
	var villagers: Array = []
	if npc_manager != null and is_instance_valid(npc_manager):
		for villager: Villager in npc_manager.npcs:
			if not is_instance_valid(villager):
				continue
			villagers.append({
				"id": villager.npc_id,
				"name": villager.display_name,
				"mode": "llm" if npc_manager.llm != null and npc_manager.llm.is_llm_controlled(villager.npc_id) else "local",
			})
	return {
		"enabled": settings.ai_enabled,
		"provider": settings.ai_provider,
		"model": settings.ai_model,
		"max_output_tokens": settings.ai_max_output_tokens,
		"requests_per_minute": settings.ai_requests_per_minute,
		"tokens_per_minute": settings.ai_tokens_per_minute,
		"session_token_budget": settings.ai_session_token_budget,
		"credentials": {
			"groq": LlmConfig.credential_available("groq"),
			"nvidia": LlmConfig.credential_available("nvidia"),
			"gemini": LlmConfig.credential_available("gemini"),
			"mock": true,
		},
		"villagers": villagers,
	}

func _change_ai_setting(key: String, value: Variant) -> void:
	var error := ""
	match key:
		"ai_enabled":
			error = settings.set_ai_enabled(bool(value))
		"ai_provider":
			error = settings.set_ai_provider(String(value))
		"ai_model":
			error = settings.set_ai_model(String(value))
		"max_output_tokens", "requests_per_minute", "tokens_per_minute", "session_token_budget":
			error = settings.set_ai_budget(key, int(value))
		_:
			error = "Unknown AI setting."
	if npc_manager != null and is_instance_valid(npc_manager):
		npc_manager.apply_ai_settings(settings)
	pause_menu.show_status(error if error != "" else "AI settings updated.")

func _change_ai_controller(npc_id: String, enabled: bool) -> void:
	if npc_manager == null or not is_instance_valid(npc_manager):
		return
	var result := npc_manager.set_controller_mode(npc_id, "llm" if enabled else "local")
	if not bool(result.get("ok", false)):
		pause_menu.show_status(String(result.get("error", "Controller change failed.")))
		return
	var villager: Villager = npc_manager.get_by_id(npc_id)
	var name := villager.display_name if villager != null else npc_id
	if enabled and not permissions_ready_for_ai():
		var reason := "enable external AI and configure the provider and model."
		if settings.ai_provider != "mock" and not LlmConfig.credential_available(settings.ai_provider):
			reason = "%s is not set." % LlmConfig.env_var_for(settings.ai_provider)
		pause_menu.show_status("%s uses the LLM controller, but external requests are unavailable: %s" % [name, reason])
		return
	pause_menu.show_status("%s now uses the %s controller." % [name, "LLM" if enabled else "deterministic"])

func permissions_ready_for_ai() -> bool:
	if not settings.ai_enabled:
		return false
	if settings.ai_provider == "mock":
		return true
	return settings.ai_model.strip_edges() != "" and LlmConfig.credential_available(settings.ai_provider)

func _change_pause_preference(key: String, value: Variant) -> void:
	var error := ""
	var status := ""
	match key:
		"display_mode":
			error = change_display(String(value))
		"internal_resolution":
			var resolution_key := String(value)
			error = settings.set_internal_resolution(resolution_key)
			if error == "":
				error = display.apply_internal_resolution(get_window(), settings.internal_resolution)
				if error == "":
					status = "Internal resolution set to %s." % DisplaySettings.internal_resolution_label(resolution_key)
		"graphics_preset":
			error = settings.set_graphics_preset(String(value))
			world.apply_graphics(settings.graphics_preset, settings.shadows_enabled, settings.effects, settings.texture_quality, settings.vegetation_quality)
		"texture_quality":
			error = settings.set_texture_quality(String(value))
			world.apply_graphics(settings.graphics_preset, settings.shadows_enabled, settings.effects, settings.texture_quality, settings.vegetation_quality)
		"vegetation_quality":
			error = settings.set_vegetation_quality(String(value))
			world.apply_graphics(settings.graphics_preset, settings.shadows_enabled, settings.effects, settings.texture_quality, settings.vegetation_quality)
		"ao", "fog", "clouds", "wind", "water":
			settings.effects[key] = bool(value)
			error = settings.save_settings()
			world.apply_graphics(settings.graphics_preset, settings.shadows_enabled, settings.effects, settings.texture_quality, settings.vegetation_quality)
		"shadows_enabled":
			error = settings.set_shadows_enabled(bool(value))
			world.apply_graphics(settings.graphics_preset, settings.shadows_enabled, settings.effects, settings.texture_quality, settings.vegetation_quality)
		"draw_distance":
			error = apply_draw_distance(String(value))
		"vsync":
			error = settings.set_vsync(bool(value))
			settings.apply_engine_preferences()
		"fps_limit":
			error = settings.set_fps_limit(int(value))
			settings.apply_engine_preferences()
		"hud_visible":
			error = settings.set_hud_visible(bool(value))
			hud.visible = settings.hud_visible
		"debug_overlay_visible":
			error = settings.set_debug_overlay_visible(bool(value))
			hud.set_debug_visible(settings.debug_overlay_visible)
		"audio_master", "audio_music", "audio_ambience", "audio_sfx":
			error = settings.set_audio_volume(String(key).trim_prefix("audio_"), float(value))
			if error == "" and audio != null:
				audio.apply_settings(settings)
	pause_menu.show_status(error if error != "" else status)

func _unhandled_input(event: InputEvent) -> void:
	if world == null or player == null:
		return
	# While chat is open every key belongs to the chat input line.
	if chat != null and chat.is_open:
		return
	# While the console is open every key belongs to the console input line.
	if dev_console != null and dev_console.is_open:
		return
	if npc_exchange != null and npc_exchange.is_open:
		if event.is_action_pressed("ui_cancel") or event.is_action_pressed("release_mouse"):
			npc_exchange.close()
			get_viewport().set_input_as_handled()
		return
	if campfire_ui != null and campfire_ui.is_open:
		if event.is_action_pressed("inventory") or event.is_action_pressed("release_mouse") or event.is_action_pressed("ui_cancel") or event.is_action_pressed("cook"):
			campfire_ui.close()
			get_viewport().set_input_as_handled()
		return
	if furnace_ui != null and furnace_ui.is_open:
		if event.is_action_pressed("inventory") or event.is_action_pressed("release_mouse") or event.is_action_pressed("ui_cancel"):
			furnace_ui.close()
			get_viewport().set_input_as_handled()
		return
	if inventory_ui.visible:
		if event.is_action_pressed("inventory") or event.is_action_pressed("release_mouse") or event.is_action_pressed("ui_cancel"):
			inventory_ui.close()
			get_viewport().set_input_as_handled()
		return

	# A dialogue freezes gameplay input but stays dismissable with E/Escape.
	if dialogue != null and dialogue.is_open:
		if (
			event.is_action_pressed("interact")
			or event.is_action_pressed("release_mouse")
			or event.is_action_pressed("ui_cancel")
		):
			dialogue.close()
			get_viewport().set_input_as_handled()
		return

	if event.is_action_pressed("toggle_debug_overlay"):
		var debug_enabled := not hud.is_debug_visible()
		hud.set_debug_visible(debug_enabled)
		if settings != null:
			settings.set_debug_overlay_visible(debug_enabled)
		get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("toggle_hud") and is_playing():
		var show_hud := (not settings.hud_visible) if settings != null else (not hud.visible)
		if settings != null:
			settings.set_hud_visible(show_hud)
		hud.visible = show_hud
		hud.set_paused(player != null and not player.mouse_captured)
		get_viewport().set_input_as_handled()
		return

	if event.is_action_pressed("chat") and player.is_controlling() and not player.is_sleeping():
		_open_chat()
		get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("inventory") and player.is_controlling() and not player.is_sleeping():
		_open_inventory()
		get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("interact"):
		_try_interact()
		get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("cook"):
		_try_cook()
		get_viewport().set_input_as_handled()
		return

	if event.is_action_pressed("save_world"):
		_save_game()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("reload_world"):
		_reload_saved_game()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("toggle_help"):
		hud.toggle_help()
		get_viewport().set_input_as_handled()

func _save_game() -> void:
	var error := save_world()
	if error != "":
		hud.show_notification("Save failed: %s" % error, 5.0, "error")
		return
	hud.show_notification("World saved.", 2.5, "success")

func _reload_saved_game() -> void:
	var error := reload_world()
	if error != "":
		hud.show_notification("Load failed: %s" % error, 5.0, "error")
		return
	hud.show_notification(last_save_warning if last_save_warning != "" else "World reloaded from save.", 5.0 if last_save_warning != "" else 2.5, "info" if last_save_warning != "" else "success")

## Saves the active session. Returns "" on success or an error message.
## Shared by the F5 hotkey and the developer console.
func save_world() -> String:
	if world == null or player == null:
		return "no world is loaded"
	if world.is_preparing():
		return "the world is still preparing"
	var payload := world.to_save_data(player.global_position, player.get_look_angles(), player.survival, player.survival_mode, player.crouched)
	payload.player.aboard_boat = player.boat.boat_id if player.is_in_boat() else ""
	payload.player.aboard_standing = player.is_standing_in_boat()
	if npc_manager != null:
		payload["npcs"] = npc_manager.to_save_array()
	var error := SaveManager.write_payload(payload, save_path)
	if error != "":
		return error
	if menu != null:
		menu.set_continue_available(true)
	return ""

## Reloads the saved world without restarting the session.
func reload_world() -> String:
	last_save_warning = ""
	if world == null or player == null:
		return "no world is loaded"
	if world.is_preparing():
		return "the world is still preparing"
	var loaded := SaveManager.load_file(save_path)
	if not loaded["ok"]:
		return String(loaded["error"])
	var data: Dictionary = loaded["data"]
	var apply_error := world.apply_save_data(data)
	if apply_error != "":
		return apply_error
	_restore_actors(data)
	last_save_warning = String(loaded.get("warning", ""))
	return ""

func _restore_actors(data: Dictionary) -> void:
	# The reload freed every boat entity; drop the stale attachment before the
	# saved boat is boarded again.
	player.detach_from_boat()
	# Villagers are recreated by this restore, so a spectator target and any
	# manual-control assignment would point at soon-to-be-freed nodes.
	if npc_spectator != null and is_instance_valid(npc_spectator):
		npc_spectator.reset()
	if dev_console != null:
		dev_console.api.manual.clear()
	# A reload replaces NPCs and resets the event bus, so old activity IDs must
	# not suppress the replayed session's first events.
	_seen_activity_ids.clear()
	_activity_order.clear()
	var entry: Dictionary = data.get("player", {})
	var modern := int(data.format_version) >= 3
	if inventory_ui.visible:
		inventory_ui.close()
	if furnace_ui != null and furnace_ui.is_open:
		furnace_ui.close()
	if campfire_ui != null and campfire_ui.is_open:
		campfire_ui.close()
	player.survival = SurvivalState.new(Inventory.PLAYER_CAPACITY)
	if modern:
		player.survival.restore(entry.survival, entry.get("hotbar", []))
	player.set_survival_mode(modern and entry.get("mode") == "survival")
	player.set_body_height(Player.CROUCH_HEIGHT if modern and entry.crouched else Player.BODY_SIZE.y)
	var position_value := _to_vector3(entry.get("position"), world.spawn_position)
	var resolved := PlayerSafety.resolve_teleport(world, position_value, player.get_body_size())
	if not resolved.ok:
		resolved = PlayerSafety.find_safe_position(world, world.spawn_position, player.get_body_size())
	player.apply_saved_transform(resolved.get("position", world.spawn_position), entry.get("look", [0.0, 0.0]))
	# The loading pass prepared the region around spawn. A save restored far
	# from spawn needs its own collision before the player gains control.
	world.set_stream_focus(player.global_position)
	world.step_streaming(8.0)
	# A save made while rowing restores the boat first and re-seats the player.
	# If the boat is missing or occupied, the normal safe position above stands.
	var attachment := String(entry.get("aboard_boat", ""))
	if attachment != "":
		var saved_boat := world.get_boat(attachment)
		if saved_boat != null and saved_boat.can_board():
			player.global_position = saved_boat.global_position
			if player.board_boat(saved_boat) == "":
				player.apply_saved_transform(saved_boat.seat_position(), entry.get("look", [0.0, 0.0]))
				# A save made while standing on the deck restores that state, so a
				# reload never leaves the player either stuck rowing or unsupported.
				if bool(entry.get("aboard_standing", false)):
					player.stand_in_boat()
					player.apply_saved_transform(player.global_position, entry.get("look", [0.0, 0.0]))
	player.building_tool.cancel_harvest()
	hud.clear_notifications()
	hud.bind(world, player, player.building_tool)
	npc_manager.apply_save_array(_saved_npcs(data), not modern or not data.has("npcs"))

## Saves the last drawn frame of the active camera. Only the ignored
## `.godot/dev_screenshots` directory is writable so agent captures never enter
## the repository working tree.
func capture_screenshot(requested := "") -> Dictionary:
	if DisplayServer.get_name() == "headless":
		return {
			"ok": false,
			"error": "headless Godot renders no frames; run the game windowed to capture a screenshot.",
		}
	var path := String(requested).strip_edges()
	if path == "":
		var stamp := Time.get_datetime_string_from_system().replace(":", "-").replace("T", "_")
		path = "%s/screenshot_%s.png" % [DevApi.SCREENSHOT_DIR, stamp]
	var path_error := DevApi.validate_screenshot_path(path)
	if path_error != "":
		return {"ok": false, "error": path_error}
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(DevApi.SCREENSHOT_DIR))
	var image: Image = get_viewport().get_texture().get_image() if get_viewport() != null else null
	if image == null or image.is_empty():
		return {"ok": false, "error": "the viewport has not drawn a frame yet."}
	var absolute := ProjectSettings.globalize_path(path)
	var error := image.save_png(absolute)
	if error != OK:
		return {"ok": false, "error": "could not write the screenshot (%s)." % error_string(error)}
	var active := get_viewport().get_camera_3d()
	return {
		"ok": true,
		"error": "",
		"path": absolute,
		"resource_path": path,
		"size": [image.get_width(), image.get_height()],
		"camera": active.name if active != null else "",
	}

func change_display(mode: String) -> String:
	var error := display.apply(get_window(), mode, false)
	menu.select_display(display.selected)
	if error == "" and settings != null:
		error = display.apply_internal_resolution(get_window(), settings.internal_resolution)
		if error == "":
			error = settings.set_display_mode(display.selected)
	call_deferred("_restore_display_mouse")
	return error

func _on_window_size_changed() -> void:
	if settings != null:
		display.apply_internal_resolution(get_window(), settings.internal_resolution)

func _restore_display_mouse() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED if player != null and player.controls_active and player.mouse_captured else Input.MOUSE_MODE_VISIBLE

func _on_inventory_closed() -> void:
	hud.visible = is_playing() and (settings == null or settings.hud_visible)
	if player != null and not dev_console.is_open:
		player.set_controls_enabled(true)
		player.set_mouse_captured(true)

func _on_inventory_feedback(text: String, kind: String) -> void:
	if hud != null and text != "":
		hud.show_notification(text, 4.0, kind)

## Opens the furnace window for a station in reach. Closing it later restores
## the same input state as closing the inventory; the furnace keeps smelting.
func _open_furnace(cell: Vector3i) -> void:
	if furnace_ui == null or world == null or player == null:
		return
	var station := world.stations.get_station(cell)
	if station == null:
		return
	player.building_tool.cancel_harvest()
	player.building_tool.hide_target()
	hud.set_interaction_prompt("")
	player.set_controls_enabled(false)
	player.set_mouse_captured(false)
	hud.set_paused(false)
	hud.hide()
	var error := furnace_ui.open(player, world, station)
	if error != "":
		hud.show_notification(error, 3.0, "warning")
		_on_furnace_closed()

func _on_furnace_closed() -> void:
	hud.visible = is_playing() and (settings == null or settings.hud_visible)
	if player != null and not dev_console.is_open:
		player.set_controls_enabled(true)
		player.set_mouse_captured(true)

## F on an aimed campfire opens cooking without disturbing E (light/extinguish)
## or right-click (refuel). The same key closes the window again.
func _try_cook() -> void:
	if world == null or player == null or not player.is_controlling() or player.is_sleeping():
		return
	if world.sim_speed > 1:
		return
	var camera := player.get_camera()
	var campfire := world.aimed_campfire(camera.global_position, -camera.global_basis.z, INTERACT_RANGE)
	if campfire == FireSources.NO_CELL:
		return
	_open_campfire_cooking(campfire)

func _open_campfire_cooking(cell: Vector3i) -> void:
	if campfire_ui == null or world == null or player == null:
		return
	var station := world.campfire_station(cell)
	if station == null:
		return
	player.building_tool.cancel_harvest()
	player.building_tool.hide_target()
	hud.set_interaction_prompt("")
	player.set_controls_enabled(false)
	player.set_mouse_captured(false)
	hud.set_paused(false)
	hud.hide()
	var error := campfire_ui.open(player, world, station)
	if error != "":
		hud.show_notification(error, 3.0, "warning")
		_on_furnace_closed()

## Applies and persists V-Sync. Shared by the console and future settings UI.
func apply_vsync(enabled: bool) -> void:
	if settings != null:
		settings.set_vsync(enabled)
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_vsync_mode(
			DisplayServer.VSYNC_ENABLED if enabled else DisplayServer.VSYNC_DISABLED
		)

## Applies and persists the FPS cap (0 = uncapped).
func apply_fps_limit(cap: int) -> void:
	Engine.max_fps = cap
	if settings != null:
		settings.set_fps_limit(cap)

func _on_rest_requested() -> void:
	if not player.is_on_floor():
		inventory_ui.show_message("Stand on firm ground to rest.")
		return
	if player.survival.needs.energy >= 99.99:
		inventory_ui.show_message("Energy is already full.")
		return
	inventory_ui.close()
	player.resting_on_ground = true
	hud.show_message("Resting. Move to get up.")

func _physics_process(delta: float) -> void:
	if world == null or player == null or npc_manager == null or world.simulation_paused or world.is_preparing():
		return
	# Gradual nutrition drips in real time for every actor. The accelerated
	# observation mode scales it with the simulation so pacing stays consistent.
	var frame_seconds := delta * float(maxi(1, world.sim_speed))
	if not player.is_dead:
		player.survival.tick_restoration(frame_seconds)
	for npc: Villager in npc_manager.npcs:
		if not npc.is_dead:
			npc.survival.tick_restoration(frame_seconds)
	# Placed stations keep working while the interface is closed, while the
	# player walks away and while their chunk has no visual node at all.
	world.stations.advance(frame_seconds)
	# Campfire cooking reads the fire state before the fire burns this frame's
	# seconds, so the last sliver of a flame can still finish a cycle.
	world.campfire_cooking.advance(frame_seconds, world.fire_sources)
	world.fire_sources.advance(frame_seconds)
	_advance_inventory_torch(frame_seconds)
	var observing: bool = world.sim_speed > 1
	var started := Time.get_ticks_usec() if observing or world.profiler.enabled else 0
	var steps := 0
	for i in range(world.sim_speed):
		var minutes := world.clock.advance(delta)
		world.advance_weather(minutes)
		world.farm.advance(minutes)
		if not observing:
			player.advance_needs(minutes)
			_check_player_need_warnings()
		if world.simulation_paused:
			break
		else:
			world.step_water(delta)
			for boat: Boat in world.boats:
				if boat.occupied_by == null:
					boat.track_surface(delta)
		for npc: Villager in npc_manager.npcs:
			if npc.is_dead:
				continue
			npc.advance_needs(minutes)
			if npc.survival.is_dead():
				npc_manager.kill_villager(npc, "dehydration")
			else:
				npc_manager.social.observe_needs(npc)
			if observing:
				npc.simulate_step(delta)
		npc_manager.advance_dead_bodies()
		steps += 1
		# Finish an entire fixed step. Never accumulate a catch-up debt.
		if observing and Time.get_ticks_usec() - started >= OBSERVATION_BUDGET_US:
			break
	world.last_sim_steps = steps
	if npc_state_logger != null:
		npc_state_logger.tick(npc_manager)
	world.update_daylight()
	if world.profiler.enabled:
		world.profiler.record("simulation", Time.get_ticks_usec() - started)
		world.profiler.set_gauge("sim_steps", steps)
		world.profiler.set_gauge("sim_requested", world.sim_speed)

func _check_player_need_warnings() -> void:
	if player == null or player.is_dead or player.hud == null:
		return
	var satiety := float(player.survival.needs.satiety)
	var hydration := float(player.survival.needs.hydration)
	var warnings := {
		"satiety": "You're extremely hungry! Eat soon or dehydration will accelerate.",
		"hydration": "You're extremely dehydrated! Drink water soon or you will die.",
	}
	for key: String in ["satiety", "hydration"]:
		var value := satiety if key == "satiety" else hydration
		if value > 25.0:
			_player_warning_active[key] = false
		elif value <= 20.0 and not bool(_player_warning_active[key]):
			_player_warning_active[key] = true
			hud.show_notification(String(warnings[key]), 6.0, "warning")

func _on_villager_died(villager: Villager, details: Dictionary) -> void:
	var message := "%s died from %s." % [villager.display_name, String(details.get("cause", "dehydration"))]
	if npc_exchange != null and npc_exchange.is_open and npc_exchange.villager == villager:
		npc_exchange.close()
	if _talking_to == villager and dialogue != null and dialogue.is_open:
		dialogue.close()
	hud.show_notification(message, 8.0, "warning")
	_log_activity("death", villager.npc_id, villager.display_name,
		String(details.get("controller_mode", "deterministic")),
		message, details)

func _on_player_died(cause: String) -> void:
	player_death_screen_requested.emit(cause)
	if world == null or player == null:
		return
	world.simulation_paused = true
	hud.set_paused(false)
	hud.show_notification("You died from %s." % cause, 8.0, "warning")
	_log_activity("death", "player", "Player", "deterministic", "Player died from %s." % cause, {
		"cause": cause, "position": [player.global_position.x, player.global_position.y, player.global_position.z],
	})
	_show_player_death_screen(cause)

func _show_player_death_screen(cause: String) -> void:
	if _death_overlay != null and is_instance_valid(_death_overlay):
		return
	var overlay := Control.new()
	overlay.name = "DeathScreen"
	overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	var shade := ColorRect.new()
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	shade.color = Color(0.015, 0.025, 0.035, 0.82)
	overlay.add_child(shade)
	var panel := PanelContainer.new()
	panel.anchor_left = 0.5
	panel.anchor_top = 0.5
	panel.anchor_right = 0.5
	panel.anchor_bottom = 0.5
	panel.offset_left = -220
	panel.offset_top = -130
	panel.offset_right = 220
	panel.offset_bottom = 130
	overlay.add_child(panel)
	var layout := VBoxContainer.new()
	layout.add_theme_constant_override("separation", 18)
	panel.add_child(layout)
	var title := Label.new()
	title.text = "You Died"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 34)
	layout.add_child(title)
	var cause_label := Label.new()
	cause_label.text = "Cause: %s" % cause.capitalize()
	cause_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	layout.add_child(cause_label)
	var button := Button.new()
	button.text = "Continue"
	button.pressed.connect(_return_to_main_menu_after_death)
	layout.add_child(button)
	ui_layer.add_child(overlay)
	_death_overlay = overlay
	player.set_mouse_captured(false)

func _return_to_main_menu_after_death() -> void:
	if _death_overlay != null and is_instance_valid(_death_overlay):
		_death_overlay.queue_free()
		_death_overlay = null
	_teardown_session()
	menu.set_continue_available(SaveManager.has_save_file(save_path))
	menu.show()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

const OBSERVATION_BUDGET_US := 7000
const SIM_SPEEDS := [1, 2, 4, 8, 16]

func set_sim_speed(speed: int) -> String:
	if not is_playing() or not SIM_SPEEDS.has(speed):
		return "Choose 1, 2, 4, 8 or 16 in an active world."
	if speed > 1 and player.is_in_boat():
		return "Leave the boat before starting observation mode."
	if speed > 1 and npc_manager.llm != null:
		if npc_manager.llm.pending_request_count() > 0:
			return "Wait for outstanding LLM requests before accelerating."
		for npc: Villager in npc_manager.npcs:
			if npc_manager.llm.is_llm_controlled(npc.npc_id) or npc.controller is LlmVillagerController:
				return "Switch LLM villagers to local control before accelerating."
	world.sim_speed = speed
	world.last_sim_steps = 1
	player.building_tool.cancel_harvest()
	if speed > 1:
		player.velocity = Vector3.ZERO
	return ""

## Explicit developer pause is independent of UI visibility and simulation
## speed. Physics ticks are skipped outright, so no elapsed-time debt is queued.
func set_simulation_paused(paused: bool) -> String:
	if not is_playing() or world.is_preparing():
		return "Simulation controls require a ready world."
	if world.simulation_paused == paused:
		return "Simulation is already %s." % ("paused" if paused else "running")
	world.simulation_paused = paused
	if paused:
		world.last_sim_steps = 0
	return "Simulation %s at %dx." % ["paused" if paused else "running", world.sim_speed]

## A calendar jump contributes elapsed farm time exactly once. Social clocks,
## physiology, movement, and the physics accumulator retain their current values.
func advance_calendar(minutes: float) -> String:
	if (not is_playing() or world.simulation_paused or world.is_preparing()
		or not is_finite(minutes) or minutes <= 0 or minutes > 365 * SimulationClock.DAY_MINUTES):
		return "Choose a positive duration in an active, unpaused world (maximum 365 days)."
	if world.clock.total_minutes + minutes > 1e12:
		return "That date is outside the supported calendar."
	world.clock.total_minutes += minutes
	world.advance_weather(minutes)
	world.farm.advance(minutes)
	# A calendar shortcut must not leave a plot's growth pending for a later
	# frame; normal observation deliberately settles plots in bounded slices.
	world.farm.settle_all()
	world.update_daylight()
	if npc_manager.llm != null:
		npc_manager.llm.calendar_changed()
	return ""

## True while a world and player are active (used by the developer console).
## Avoids touching real application data while the automated suite runs.
func _should_migrate_user_data() -> bool:
	for raw: Variant in OS.get_cmdline_args() + OS.get_cmdline_user_args():
		var argument := String(raw).to_lower()
		if argument.contains("test") or argument.contains("smoke") or argument.contains("bench"):
			return false
	return true

func is_playing() -> bool:
	return world != null and player != null

func _on_console_opened() -> void:
	# The console takes over input; close dialogue so the player is not left in
	# two "frozen" states with conflicting mouse handling.
	_console_was_captured = player != null and (player.mouse_captured or dialogue.is_open or inventory_ui.visible or chat.is_open)
	if inventory_ui.visible:
		inventory_ui.close()
	if furnace_ui != null and furnace_ui.is_open:
		furnace_ui.close()
	if campfire_ui != null and campfire_ui.is_open:
		campfire_ui.close()
	if npc_exchange != null and npc_exchange.is_open:
		npc_exchange.close()
	if dialogue != null and dialogue.is_open:
		dialogue.close()
	if chat != null and chat.is_open:
		chat.close()
	if player != null and is_instance_valid(player):
		player.set_controls_enabled(false)
		player.set_mouse_captured(false)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if hud != null:
		hud.set_paused(false)
	if npc_spectator != null and is_instance_valid(npc_spectator):
		npc_spectator.set_input_enabled(false)

func _on_console_closed() -> void:
	if player == null or not is_instance_valid(player):
		return
	player.set_controls_enabled(world == null or not world.simulation_paused)
	# Closing the console must not hand movement back while the spectator owns
	# the view; the camera stays the only consumer of input until `spectate off`.
	if npc_spectator != null and is_instance_valid(npc_spectator):
		npc_spectator.set_input_enabled(true)
		if npc_spectator.is_spectating():
			player.set_controls_enabled(false)
	if _console_was_captured:
		player.set_mouse_captured(true)
	else:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		if hud != null:
			hud.set_paused(true)

# ---------------------------------------------------------------------------
# Villagers and dialogue
# ---------------------------------------------------------------------------

## Presentation for the event stream. Bus events are published once; this guard
## also suppresses a duplicate delivery after a reload or manual replay.
func _on_world_event(event: Dictionary) -> void:
	if event.is_empty():
		return
	var event_id := String(event.get("id", ""))
	if event_id == "" or _seen_activity_ids.has(event_id):
		return
	_seen_activity_ids[event_id] = true
	_activity_order.append(event_id)
	while _activity_order.size() > 64:
		var oldest: String = _activity_order.pop_front()
		_seen_activity_ids.erase(oldest)

	var type := String(event.get("type", ""))
	var metadata: Dictionary = event.get("metadata", {})
	var actor = npc_manager.get_by_id(String(event.get("source", ""))) if npc_manager != null else null
	_log_world_activity(event, actor)
	if hud == null:
		return
	var who := String(metadata.get("speaker_name", actor.display_name if actor != null else "Someone"))
	var text := ""
	var kind := "info"
	var seconds := 4.0
	match type:
		WorldEvent.TYPE_SPEECH:
			text = "%s: \"%s\"" % [who, String(event.get("text", ""))]
			seconds = 5.0
		WorldEvent.TYPE_TASK_STARTED:
			if not bool(metadata.get("maintenance", false)):
				return
			text = "%s stopped to %s." % [who, _need_action_phrase(String(metadata.get("action", "rest")))]
		WorldEvent.TYPE_TASK_COMPLETED:
			text = "%s finished %s." % [who, _task_summary(metadata)]
			kind = "success"
		WorldEvent.TYPE_TASK_FAILED:
			var status := String(metadata.get("status", ""))
			if status == "cancelled":
				text = "%s's task was cancelled." % who
			else:
				text = "%s: %s" % [who, String(metadata.get("reason", "the task could not be completed"))]
			kind = "warning"
		WorldEvent.TYPE_NEED_CHANGED:
			if String(metadata.get("band", "")) != SocialPipeline.NEED_BAND_CRITICAL:
				return
			text = "%s is in urgent need of %s." % [who, String(metadata.get("need", "rest"))]
			kind = "warning"
		WorldEvent.TYPE_STATUS:
			match String(metadata.get("status", "")):
				"sleeping":
					text = "%s went to sleep." % who
				"awake":
					text = "%s woke up." % who
		WorldEvent.TYPE_WORLD:
			text = String(event.get("text", ""))
		_:
			return
	if not text.is_empty():
		hud.show_notification(text, seconds, kind, "world")

func _need_action_phrase(action: String) -> String:
	match action:
		"eat":
			return "eat"
		"drink":
			return "drink water"
		"rest":
			return "rest"
		_:
			return action

func _task_summary(result: Dictionary) -> String:
	var action := String(result.get("action", "the task"))
	match action:
		"gather":
			var resource := String(result.get("resource", "resources"))
			var collected := int(result.get("collected", 1))
			return "gathering %d %s" % [collected, resource]
		"craft":
			return "crafting %s" % String(result.get("recipe", "an item"))
		"move":
			return "walking to the destination"
		"eat", "drink", "rest":
			return action
		"give_item":
			var count := int(result.get("count", 1))
			var item_name := Items.label(String(result.get("item_id", "item")))
			var target_name := String(result.get("target_villager", "another villager"))
			if npc_manager != null:
				var target := npc_manager.get_by_id(target_name)
				if target != null:
					target_name = target.display_name
			return "giving %d × %s to %s" % [count, item_name, target_name]
		_:
			return "the task"

## Applies a draw-distance preference to the running world without regenerating
## terrain, and remembers it for the next session.
func apply_draw_distance(key: String) -> String:
	var error := settings.set_draw_distance(key)
	if error != "":
		return error
	if world != null and is_instance_valid(world):
		world.set_draw_distance(settings.draw_distance)
	return ""

func _stream_extras() -> Array[Vector3]:
	var points: Array[Vector3] = []
	if npc_manager == null or not is_instance_valid(npc_manager):
		return points
	for npc: Villager in npc_manager.npcs:
		if npc != null and is_instance_valid(npc):
			points.append(npc.global_position)
	return points

func _process(delta: float) -> void:
	_advance_fire_interaction(delta)
	_advance_torch_ignition(delta)
	if dialogue != null and dialogue.is_open:
		if (_talking_to == null or not is_instance_valid(_talking_to)
			or player == null or not is_instance_valid(player)
			or _talking_to.get_world_position().distance_to(player.global_position) > INTERACT_RANGE):
			dialogue.close()
	if world != null and is_instance_valid(world) and player != null and is_instance_valid(player):
		world.set_stream_focus(player.global_position, _stream_extras())
	if not is_playing() or hud == null:
		return
	if player.collision_preparing:
		hud.set_interaction_prompt("Preparing destination…")
		return
	if world.is_preparing() or world.sim_speed > 1:
		hud.set_interaction_prompt("Observing — speed %dx" % int(world.sim_speed) if world.sim_speed > 1 else "")
		return
	_prompt_timer -= delta
	if _prompt_timer > 0.0:
		return
	_prompt_timer = 0.15
	if dialogue != null and dialogue.is_open:
		hud.set_interaction_prompt("")
		return
	if npc_exchange != null and npc_exchange.is_open:
		hud.set_interaction_prompt("")
		return
	if dev_console != null and dev_console.is_open:
		hud.set_interaction_prompt("")
		return
	if player == null or not player.is_controlling() or npc_manager == null:
		hud.set_interaction_prompt("")
		return
	if player.is_sleeping():
		hud.set_interaction_prompt("")
		return
	if player.is_in_boat():
		if player.is_standing_in_boat():
			hud.set_interaction_prompt("E — Aim at the boat to row, or away from it to step off")
		else:
			hud.set_interaction_prompt("E — Stand up (stop rowing)")
		return
	var camera := player.get_camera()
	var held_item := player.survival.inventory.active_item()
	if held_item == "lit_torch":
		var target_fire := world.aimed_fire_source(camera.global_position, -camera.global_basis.z, INTERACT_RANGE)
		if target_fire != FireSources.NO_CELL and world.fire_sources.kind_at(target_fire) == "torch" and not world.fire_sources.is_burning(target_fire):
			hud.set_interaction_prompt("E — Transfer flame to torch")
		else:
			hud.set_interaction_prompt("E — Extinguish held torch")
		return
	if held_item in ["torch", "used_torch"]:
		var fire_cell := world.aimed_fire_source(camera.global_position, -camera.global_basis.z, INTERACT_RANGE)
		if fire_cell != FireSources.NO_CELL and world.fire_sources.is_burning(fire_cell):
			hud.set_interaction_prompt("E — Light torch (hold)")
			return
		var furnace_cell := world.aimed_station(camera.global_position, -camera.global_basis.z, INTERACT_RANGE)
		var furnace := world.stations.get_station(furnace_cell)
		if furnace != null and furnace.is_active():
			hud.set_interaction_prompt("E — Light torch (hold)")
			return
	if world.aimed_boat(camera.global_position, -camera.global_basis.z, INTERACT_RANGE) != null:
		hud.set_interaction_prompt("E — Board boat")
		return
	if world.aimed_station(camera.global_position, -camera.global_basis.z, INTERACT_RANGE) != ProcessingStations.NO_CELL:
		hud.set_interaction_prompt("E — Use furnace · Hold left click — Dismantle")
		return
	var campfire := world.aimed_campfire(camera.global_position, -camera.global_basis.z, INTERACT_RANGE)
	if campfire != FireSources.NO_CELL:
		var fire := "E — Light campfire (hold)" if not world.fire_sources.is_burning(campfire) else "Use water bucket to extinguish campfire"
		hud.set_interaction_prompt("%s · F — Cook · Hold left click — Dismantle" % fire)
		return
	var hearth := world.aimed_hearth(camera.global_position, -camera.global_basis.z, INTERACT_RANGE)
	if hearth != FireSources.NO_CELL:
		var home := world.settlement_at_cell(hearth)
		var label := String(home.get("name", "Settlement"))
		var fire := "E — Light hearth (hold)" if not world.fire_sources.is_burning(hearth) else "E — Extinguish hearth"
		hud.set_interaction_prompt("%s · %s · Hold left click — Dismantle" % [label, fire])
		return
	var fire_cell := world.aimed_fire_source(camera.global_position, -camera.global_basis.z, INTERACT_RANGE)
	if fire_cell != FireSources.NO_CELL and world.fire_sources.kind_at(fire_cell) == "torch":
		var torch_action := "E — Extinguish torch · " if world.fire_sources.is_burning(fire_cell) else ""
		hud.set_interaction_prompt("%sHold left click — Dismantle torch" % torch_action)
		return
	if player.aimed_sleeping_place(INTERACT_RANGE) != BedSites.NONE:
		hud.set_interaction_prompt("E — Sleep in bed")
		return
	var nearest := npc_manager.find_nearest(player.global_position, INTERACT_RANGE)
	hud.set_interaction_prompt("" if nearest == null else "E — Talk to %s" % nearest.display_name)

func _open_chat() -> void:
	if chat == null or chat.is_open:
		return
	if inventory_ui.visible or dialogue.is_open or dev_console.is_open:
		return
	if npc_exchange != null and npc_exchange.is_open:
		return
	player.building_tool.cancel_harvest()
	player.building_tool.hide_target()
	hud.set_interaction_prompt("")
	player.set_controls_enabled(false)
	player.set_mouse_captured(false)
	hud.set_paused(false)
	chat.open()

func _on_chat_closed() -> void:
	if player == null or not is_instance_valid(player):
		return
	if dev_console != null and dev_console.is_open:
		return
	player.set_controls_enabled(true)
	player.set_mouse_captured(true)
	if hud != null:
		hud.set_paused(false)

## Validates and publishes one player message through the shared event pipeline.
func _send_chat(text: String) -> void:
	if npc_manager == null:
		return
	var result: Dictionary = npc_manager.speak(SocialPipeline.PLAYER_ID, text)
	if not bool(result.get("ok", false)):
		if chat != null and chat.is_open:
			chat.show_error(String(result.get("error", "Message was not sent.")))
		return
	if chat != null and chat.is_open:
		chat.close()

func _open_inventory() -> void:
	player.set_controls_enabled(false)
	player.set_mouse_captured(false)
	hud.set_paused(false)
	hud.set_interaction_prompt("")
	hud.hide()
	inventory_ui.open(player, world)

## An aimed bed takes precedence over nearby villager dialogue.
func _advance_inventory_torch(seconds: float) -> void:
	var bag := player.survival.inventory
	if _torch_inventory != bag:
		_torch_inventory = bag
		_last_torch_slot = -1
	if _last_torch_slot >= 0 and (_last_torch_slot != bag.selected_slot or bag.slot_at(_last_torch_slot).get("item") != "lit_torch"):
		bag.extinguish_torch(_last_torch_slot)
		_last_torch_slot = -1
	if bag.active_item() == "lit_torch":
		var slot := bag.selected_slot
		bag.advance_selected_torch(seconds)
		_last_torch_slot = slot if bag.slot_at(slot).get("item") == "lit_torch" else -1

func _advance_torch_ignition(delta: float) -> void:
	if _torch_ignite_slot < 0:
		return
	var bag: Inventory = player.survival.inventory if player != null else null
	if (world == null or bag == null or world.simulation_paused or not Input.is_action_pressed("interact")
		or bag.selected_slot != _torch_ignite_slot or bag.active_item() not in ["torch", "used_torch"]):
		_torch_ignite_slot = -1
		_torch_ignite_elapsed = 0.0
		return
	var camera := player.get_camera()
	var aimed := world.aimed_station(camera.global_position, -camera.global_basis.z, INTERACT_RANGE) if _torch_ignite_station else world.aimed_campfire(camera.global_position, -camera.global_basis.z, INTERACT_RANGE)
	var is_active := false
	if aimed == _torch_ignite_cell:
		is_active = world.stations.get_station(aimed) != null and world.stations.get_station(aimed).is_active() if _torch_ignite_station else world.fire_sources.is_burning(aimed)
	if not is_active:
		_torch_ignite_slot = -1
		_torch_ignite_elapsed = 0.0
		return
	_torch_ignite_elapsed += delta
	if _torch_ignite_elapsed < FireBalance.TORCH_IGNITION_SECONDS:
		return
	var slot := _torch_ignite_slot
	_torch_ignite_slot = -1
	_torch_ignite_elapsed = 0.0
	var error := bag.ignite_torch(slot)
	hud.show_message("Torch lit." if error == "" else error)

func _advance_fire_interaction(delta: float) -> void:
	if _fire_action_cell == FireSources.NO_CELL:
		return
	if (world == null or player == null or world.simulation_paused or not Input.is_action_pressed("interact")
		or not player.is_controlling() or not world.fire_sources.entries.has(_fire_action_cell)):
		_fire_action_cell = FireSources.NO_CELL
		_fire_action_elapsed = 0.0
		return
	var camera := player.get_camera()
	var aimed_fire := world.aimed_fire_source(camera.global_position, -camera.global_basis.z, INTERACT_RANGE)
	if aimed_fire != _fire_action_cell or world.fire_sources.kind_at(aimed_fire) not in ["campfire", "hearth"]:
		_fire_action_cell = FireSources.NO_CELL
		_fire_action_elapsed = 0.0
		return
	_fire_action_elapsed += delta
	if _fire_action_elapsed < FireBalance.CAMPFIRE_IGNITION_SECONDS:
		return
	var cell: Vector3i = _fire_action_cell
	_fire_action_cell = FireSources.NO_CELL
	_fire_action_elapsed = 0.0
	if world.fire_sources.ignite(cell):
		hud.show_message("Hearth lit." if world.fire_sources.kind_at(cell) == "hearth" else "Campfire lit.")
	else:
		hud.show_message("The hearth needs fuel." if world.fire_sources.kind_at(cell) == "hearth" else "The campfire could not be lit.")

func _try_interact() -> void:
	if world != null and world.sim_speed > 1:
		return
	if npc_exchange != null and npc_exchange.is_open:
		return
	if npc_manager == null or player == null or not player.is_controlling():
		return
	if player.is_sleeping():
		player.wake()
		return
	if player.is_in_boat():
		# One key, three predictable outcomes: seated E stands up, a standing
		# player looking at the boat sits back down, and looking anywhere else
		# steps off into water or onto land.
		if not player.is_standing_in_boat():
			var stand_error := player.stand_in_boat()
			if stand_error != "":
				hud.show_message(stand_error)
			return
		var boat_camera := player.get_camera()
		var aimed_again := world.aimed_boat(boat_camera.global_position, -boat_camera.global_basis.z, INTERACT_RANGE)
		if aimed_again == player.boat:
			var sit_error := player.sit_in_boat()
			if sit_error != "":
				hud.show_message(sit_error)
			return
		var exit_error := player.leave_boat()
		if exit_error != "":
			hud.show_message(exit_error)
		return
	var camera := player.get_camera()
	var active_item := player.survival.inventory.active_item()
	if active_item == "lit_torch":
		var target_fire := world.aimed_fire_source(camera.global_position, -camera.global_basis.z, INTERACT_RANGE)
		if target_fire != FireSources.NO_CELL and world.fire_sources.kind_at(target_fire) == "torch" and not world.fire_sources.is_burning(target_fire):
			var transfer_error := world.fire_sources.ignite_placed_torch_from_inventory(target_fire, player.survival.inventory, player.survival.inventory.selected_slot)
			hud.show_message("Placed torch lit." if transfer_error == "" else transfer_error)
			return
		player.survival.inventory.extinguish_torch(player.survival.inventory.selected_slot)
		hud.show_message("Torch extinguished. Remaining fuel is preserved.")
		return
	if active_item in ["torch", "used_torch"]:
		var fire_cell := world.aimed_fire_source(camera.global_position, -camera.global_basis.z, INTERACT_RANGE)
		if fire_cell != FireSources.NO_CELL and world.fire_sources.is_burning(fire_cell):
			_torch_ignite_cell = fire_cell
			_torch_ignite_station = false
			_torch_ignite_elapsed = 0.0
			_torch_ignite_slot = player.survival.inventory.selected_slot
			hud.show_message("Hold E to light the torch.")
			return
		var furnace_cell := world.aimed_station(camera.global_position, -camera.global_basis.z, INTERACT_RANGE)
		var furnace := world.stations.get_station(furnace_cell)
		if furnace != null and furnace.is_active():
			_torch_ignite_cell = furnace_cell
			_torch_ignite_station = true
			_torch_ignite_elapsed = 0.0
			_torch_ignite_slot = player.survival.inventory.selected_slot
			hud.show_message("Hold E to light the torch.")
			return
	var boat := world.aimed_boat(camera.global_position, -camera.global_basis.z, INTERACT_RANGE)
	if boat != null:
		var board_error := player.board_boat(boat)
		if board_error != "":
			hud.show_message(board_error)
		return
	var station_cell := world.aimed_station(camera.global_position, -camera.global_basis.z, INTERACT_RANGE)
	if station_cell != ProcessingStations.NO_CELL:
		_open_furnace(station_cell)
		return
	var campfire := world.aimed_campfire(camera.global_position, -camera.global_basis.z, INTERACT_RANGE)
	if campfire != FireSources.NO_CELL:
		if world.fire_sources.is_burning(campfire):
			if player.survival.inventory.active_item() == "bucket_water":
				var error := world.fire_sources.extinguish_with_bucket(campfire, player.survival.inventory,
					player.survival.inventory.selected_slot)
				if error == "":
					player.viewmodel.play_bucket_change(player.survival.inventory.active_item())
				hud.show_message("Campfire extinguished." if error == "" else error)
			else:
				hud.show_message("Use a water bucket to extinguish this campfire.")
		else:
			_fire_action_cell = campfire
			_fire_action_elapsed = 0.0
			hud.show_message("Hold E to light the campfire.")
		return
	var hearth := world.aimed_hearth(camera.global_position, -camera.global_basis.z, INTERACT_RANGE)
	if hearth != FireSources.NO_CELL:
		if world.fire_sources.is_burning(hearth):
			world.fire_sources.extinguish(hearth)
			hud.show_message("Hearth extinguished. Its remaining fuel is preserved.")
		else:
			_fire_action_cell = hearth
			_fire_action_elapsed = 0.0
			hud.show_message("Hold E to light the hearth.")
		return
	var placed_torch := world.aimed_fire_source(camera.global_position, -camera.global_basis.z, INTERACT_RANGE)
	if placed_torch != FireSources.NO_CELL and world.fire_sources.kind_at(placed_torch) == "torch" and world.fire_sources.is_burning(placed_torch):
		world.fire_sources.extinguish(placed_torch)
		hud.show_message("Torch extinguished. Remaining fuel is preserved.")
		return
	var bed := player.aimed_sleeping_place(INTERACT_RANGE)
	if bed != BedSites.NONE:
		var error := player.begin_sleep(bed)
		if error != "":
			hud.show_message(error)
		return
	var nearest := npc_manager.find_nearest(player.global_position, INTERACT_RANGE)
	if nearest == null:
		return
	_talking_to = nearest
	var text := nearest.begin_interaction(player.global_position)
	npc_manager.social.speak_dialogue(nearest, text)
	dialogue.open(nearest.npc_id, nearest.display_name, text)
	player.set_controls_enabled(false)
	player.set_mouse_captured(false)
	hud.set_paused(false)
	hud.set_interaction_prompt("")

func _on_dialogue_closed() -> void:
	if _talking_to != null and is_instance_valid(_talking_to):
		_talking_to.end_interaction()
	_talking_to = null
	if player == null or not is_instance_valid(player):
		return
	if dev_console != null and dev_console.is_open:
		return
	player.set_controls_enabled(true)
	player.set_mouse_captured(true)
	if hud != null:
		hud.set_paused(false)

## Opens the exchange from the dialogue's trade button. The conversation closes
## first so only one panel owns input at a time.
func _on_trade_requested() -> void:
	if not dialogue.is_open or not is_instance_valid(_talking_to) or _talking_to.is_dead or player == null:
		return
	var npc := _talking_to
	if npc.get_world_position().distance_to(player.global_position) > INTERACT_RANGE:
		dialogue.close()
		return
	dialogue.close()
	_open_npc_exchange(npc)

func _open_npc_exchange(npc: Villager) -> void:
	if npc_exchange == null or player == null or npc == null or npc.is_dead:
		return
	player.building_tool.cancel_harvest()
	player.building_tool.hide_target()
	hud.set_interaction_prompt("")
	player.set_controls_enabled(false)
	player.set_mouse_captured(false)
	hud.set_paused(false)
	hud.hide()
	npc_exchange.open(npc, player)

func _on_exchange_closed() -> void:
	hud.visible = is_playing() and (settings == null or settings.hud_visible)
	if player == null or not is_instance_valid(player):
		return
	if dev_console != null and dev_console.is_open:
		return
	player.set_controls_enabled(true)
	player.set_mouse_captured(true)
	if hud != null:
		hud.set_paused(false)

## "npcs" list from a save payload; old saves have none.
func _saved_npcs(data: Dictionary) -> Array:
	if not data.has("npcs") or typeof(data["npcs"]) != TYPE_ARRAY:
		return []
	return data["npcs"]

func _on_villager_order(choice: String) -> void:
	if not dialogue.is_open or not is_instance_valid(_talking_to):
		return
	var npc := _talking_to
	if npc.get_world_position().distance_to(player.global_position) > INTERACT_RANGE:
		dialogue.close()
		return
	var result := {}
	match choice:
		"Gather logs":
			result = npc.request_task({"action": "gather", "resource": "wood", "quantity": 2})
		"Mine stone":
			result = npc.request_task({"action": "gather", "resource": "stone"})
		"Cancel task":
			result = npc.cancel_task()
		"Give berries", "Take log":
			var error := player.survival.inventory.transfer(npc.survival.inventory, "food", 1) if choice == "Give berries" else npc.survival.inventory.transfer(player.survival.inventory, "log", 1)
			dialogue.set_text(error if error != "" else "Transferred one item.")
			return
	var reply := String(result.get("reason", "I’ll get started." if result.get("status") == "pending" else "Done."))
	dialogue.set_text(reply)
	if not result.has("reason"):
		npc_manager.social.speak_dialogue(npc, reply)

func _to_vector3(values: Variant, fallback: Vector3) -> Vector3:
	if typeof(values) != TYPE_ARRAY:
		return fallback
	var array: Array = values
	if array.size() < 3:
		return fallback
	return Vector3(float(array[0]), float(array[1]), float(array[2]))
