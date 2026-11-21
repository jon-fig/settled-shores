extends Node3D
## Entry point. Owns the menu, the current world, the player and save handling.

const WORLD_SCENE := preload("res://scenes/world.tscn")
const PLAYER_SCENE := preload("res://scenes/player.tscn")
## Save location; tests point this at a temporary file.
var save_path: String = WorldConfig.SAVE_PATH

var world: VoxelWorld = null
var player: Player = null
var hud: Hud = null
var menu: MainMenu = null
var dev_console: DevConsole = null

var _console_was_captured := false

const INTERACT_RANGE := 3.4
var npc_manager: NpcManager = null
var dialogue: DialogueUi = null
var _talking_to: Villager = null
var _prompt_timer := 0.0

@onready var ui_layer: CanvasLayer = $UI

func _ready() -> void:
	InputActions.setup()
	randomize()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

	hud = Hud.new()
	hud.visible = false
	ui_layer.add_child(hud)

	dialogue = DialogueUi.new()
	dialogue.name = "Dialogue"
	ui_layer.add_child(dialogue)
	dialogue.closed.connect(_on_dialogue_closed)

	menu = MainMenu.new()
	ui_layer.add_child(menu)
	menu.new_world_requested.connect(_on_new_world_requested)
	menu.continue_requested.connect(_on_continue_requested)
	menu.quit_requested.connect(_on_quit_requested)
	menu.set_continue_available(FileAccess.file_exists(save_path))

	# Player-only developer tool. It is never exposed through the world API.
	dev_console = DevConsole.new()
	dev_console.name = "DevConsole"
	ui_layer.add_child(dev_console)
	dev_console.setup(self)
	dev_console.opened.connect(_on_console_opened)
	dev_console.closed.connect(_on_console_closed)

func _on_new_world_requested(seed_value: int, preset_key := WorldConfig.DEFAULT_PRESET) -> void:
	_start_new_world(seed_value, preset_key)

## Shows the generation status for two frames, then builds the world.
## Generation itself is synchronous, so the status must be on screen first.
func _start_new_world(seed_value: int, preset_key: String) -> void:
	var dims := WorldConfig.preset_chunks(preset_key)
	if menu != null:
		menu.show_status("Generating %d x %d chunks (%d x %d blocks)..." % [
			dims.x, dims.y, dims.x * WorldConfig.CHUNK_SIZE, dims.y * WorldConfig.CHUNK_SIZE,
		])
	await get_tree().process_frame
	await get_tree().process_frame
	start_new_game(seed_value, false, preset_key)

func _on_continue_requested() -> void:
	start_new_game(int(Time.get_unix_time_from_system()), true)

func _on_quit_requested() -> void:
	get_tree().quit()

## Creates a fresh session. When [param load_save] is true the seed comes from
## the save file and edits plus the player transform are restored.
func start_new_game(
	seed_value: int,
	load_save := false,
	preset_key := WorldConfig.DEFAULT_PRESET
) -> void:
	_teardown_session()

	world = WORLD_SCENE.instantiate()
	add_child(world)

	player = PLAYER_SCENE.instantiate()
	add_child(player)
	player.setup(world, hud)

	hud.visible = true
	hud.bind(world, player, player.building_tool)
	player.mouse_capture_changed.connect(_on_mouse_capture_changed)
	menu.visible = false

	npc_manager = NpcManager.new()
	npc_manager.name = "NpcManager"
	world.add_child(npc_manager)
	npc_manager.setup(world)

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
		var saved_position := _to_vector3(_player_field(data, "position"), world.spawn_position)
		var look: Variant = _player_field(data, "look")
		player.apply_saved_transform(saved_position, look if typeof(look) == TYPE_ARRAY else [0.0, 0.0])
		npc_manager.apply_save_array(_saved_npcs(data))
		player.activate()
		hud.show_message("Loaded saved world (seed %d, %d x %d chunks)." % [
			world.world_seed, world.chunks_x, world.chunks_z,
		])
	else:
		var dims := WorldConfig.preset_chunks(preset_key)
		world.generate(seed_value, dims.x, dims.y)
		player.apply_saved_transform(world.spawn_position, [0.0, 0.0])
		npc_manager.spawn_default_villagers()
		player.activate()
		hud.show_message("New %d x %d chunk world generated (seed %d). Press H for controls." % [
			dims.x, dims.y, world.world_seed,
		], 5.0)

func _fail_start(message: String) -> void:
	if dialogue != null and dialogue.is_open:
		dialogue.close()
	_teardown_session()
	menu.visible = true
	menu.show_status("Could not load save: %s" % message)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

func _teardown_session() -> void:
	if dialogue != null and dialogue.is_open:
		dialogue.close()
	_talking_to = null
	if dev_console != null and dev_console.is_open:
		dev_console.close()
	if player != null:
		if player.mouse_capture_changed.is_connected(_on_mouse_capture_changed):
			player.mouse_capture_changed.disconnect(_on_mouse_capture_changed)
		player.queue_free()
		player = null
	if world != null:
		world.queue_free()
		world = null
	npc_manager = null
	hud.visible = false
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

func _on_mouse_capture_changed(captured: bool) -> void:
	hud.set_paused(not captured)

func _unhandled_input(event: InputEvent) -> void:
	if world == null or player == null:
		return
	# While the console is open every key belongs to the console input line.
	if dev_console != null and dev_console.is_open:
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

	if event.is_action_pressed("interact"):
		_try_interact()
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
		hud.show_message("Save failed: %s" % error, 5.0)
		return
	hud.show_message("World saved.", 2.5)

func _reload_saved_game() -> void:
	var error := reload_world()
	if error != "":
		hud.show_message("Load failed: %s" % error, 5.0)
		return
	hud.show_message("World reloaded from save.", 2.5)

## Saves the active session. Returns "" on success or an error message.
## Shared by the F5 hotkey and the developer console.
func save_world() -> String:
	if world == null or player == null:
		return "no world is loaded"
	var payload := world.to_save_data(player.global_position, player.get_look_angles())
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
	if world == null or player == null:
		return "no world is loaded"
	var loaded := SaveManager.load_file(save_path)
	if not loaded["ok"]:
		return String(loaded["error"])
	var data: Dictionary = loaded["data"]
	var apply_error := world.apply_save_data(data)
	if apply_error != "":
		return apply_error
	var saved_position := _to_vector3(_player_field(data, "position"), world.spawn_position)
	var look: Variant = _player_field(data, "look")
	player.apply_saved_transform(saved_position, look if typeof(look) == TYPE_ARRAY else [0.0, 0.0])
	if npc_manager != null:
		npc_manager.apply_save_array(_saved_npcs(data))
	return ""

## True while a world and player are active (used by the developer console).
func is_playing() -> bool:
	return world != null and player != null

func _on_console_opened() -> void:
	# The console takes over input; close dialogue so the player is not left in
	# two "frozen" states with conflicting mouse handling.
	if dialogue != null and dialogue.is_open:
		dialogue.close()
	_console_was_captured = Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
	if player != null and is_instance_valid(player):
		player.set_controls_enabled(false)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if hud != null:
		hud.set_paused(false)

func _on_console_closed() -> void:
	if player == null or not is_instance_valid(player):
		return
	player.set_controls_enabled(true)
	if _console_was_captured:
		player.set_mouse_captured(true)
	else:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		if hud != null:
			hud.set_paused(true)

# ---------------------------------------------------------------------------
# Villagers and dialogue
# ---------------------------------------------------------------------------

func _process(delta: float) -> void:
	if not is_playing() or hud == null:
		return
	_prompt_timer -= delta
	if _prompt_timer > 0.0:
		return
	_prompt_timer = 0.15
	if dialogue != null and dialogue.is_open:
		hud.set_interaction_prompt("")
		return
	if dev_console != null and dev_console.is_open:
		hud.set_interaction_prompt("")
		return
	if player == null or not player.controls_active or npc_manager == null:
		hud.set_interaction_prompt("")
		return
	var nearest := npc_manager.find_nearest(player.global_position, INTERACT_RANGE)
	hud.set_interaction_prompt("" if nearest == null else "E — Talk to %s" % nearest.display_name)

## Opens the dialogue of the closest villager inside interaction range.
func _try_interact() -> void:
	if npc_manager == null or player == null or not player.controls_active:
		return
	var nearest := npc_manager.find_nearest(player.global_position, INTERACT_RANGE)
	if nearest == null:
		return
	_talking_to = nearest
	var text := nearest.begin_interaction(player.global_position)
	dialogue.open(nearest.npc_id, nearest.display_name, text)
	player.set_controls_enabled(false)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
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

## "npcs" list from a save payload; old saves have none.
func _saved_npcs(data: Dictionary) -> Array:
	if not data.has("npcs") or typeof(data["npcs"]) != TYPE_ARRAY:
		return []
	return data["npcs"]

func _player_field(data: Dictionary, key: String) -> Variant:
	if not data.has("player") or typeof(data["player"]) != TYPE_DICTIONARY:
		return null
	var player_data: Dictionary = data["player"]
	return player_data.get(key, null)

func _to_vector3(values: Variant, fallback: Vector3) -> Vector3:
	if typeof(values) != TYPE_ARRAY:
		return fallback
	var array: Array = values
	if array.size() < 3:
		return fallback
	return Vector3(float(array[0]), float(array[1]), float(array[2]))
