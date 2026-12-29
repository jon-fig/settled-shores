class_name DevConsole
extends Control
## In-game developer console opened with the backtick/tilde key.
##
## This is a player/developer UI feature only. It is not part of the world
## simulation API: future NPCs and LLM agents never receive a way to run these
## commands. The console parses text with [ConsoleCommandRegistry] and only
## calls commands registered here; it never evaluates arbitrary code.

signal opened
signal closed

const NO_SESSION := "Error: no game session is running."
const MAX_HISTORY := 100

var main: Node = null
var registry := ConsoleCommandRegistry.new()
var is_open := false
## Structured operations behind the developer commands. The console renders them
## as text; the local bridge serialises the same results as JSON.
var api := DevApi.new()

var _panel: PanelContainer = null
var _scroll: ScrollContainer = null
var _output: RichTextLabel = null
var _input_line: LineEdit = null
var _history: Array[String] = []
var _history_index := 0
var _draft := ""
var _follow_output := true
var _headless_vsync := true

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build()
	_register_commands()
	visible = false

func setup(p_main: Node) -> void:
	main = p_main
	api.setup(p_main)

# ---------------------------------------------------------------------------
# Open / close
# ---------------------------------------------------------------------------

func toggle() -> void:
	if is_open:
		close()
	else:
		open()

func open() -> void:
	if is_open:
		return
	if main != null and main.has_method("is_playing") and not bool(main.is_playing()):
		return
	is_open = true
	visible = true
	_history_index = _history.size()
	_input_line.text = ""
	_input_line.grab_focus()
	opened.emit()

func close() -> void:
	if not is_open:
		return
	is_open = false
	visible = false
	_input_line.release_focus()
	closed.emit()

## Runs one console line without touching the on-screen history.
func execute(line: String) -> String:
	return registry.execute(line)

## Runs a line and appends the echo plus the output to the scrollable history.
func submit(line: String) -> String:
	var trimmed := line.strip_edges()
	if trimmed.is_empty():
		return ""
	if _history.is_empty() or _history[_history.size() - 1] != trimmed:
		_history.append(trimmed)
		if _history.size() > MAX_HISTORY:
			_history.pop_front()
	_history_index = _history.size()
	_follow_output = true
	_append_line("> " + trimmed)
	var output := execute(trimmed)
	if output != "":
		_append_output(output)
	return output

func clear_history() -> void:
	if _output != null:
		_output.clear()

func get_output_text() -> String:
	if _output == null:
		return ""
	return _output.get_parsed_text()

func is_using_mouse() -> bool:
	return is_open

# ---------------------------------------------------------------------------
# Input
# ---------------------------------------------------------------------------

func _input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		if event.physical_keycode == KEY_QUOTELEFT:
			if is_open or _can_open():
				toggle()
				get_viewport().set_input_as_handled()
			return
		if is_open and event.keycode == KEY_ESCAPE:
			close()
			get_viewport().set_input_as_handled()

func _can_open() -> bool:
	if main == null:
		return false
	if main.has_method("is_playing"):
		return bool(main.is_playing())
	return true

func _on_submitted(text: String) -> void:
	_input_line.text = ""
	submit(text)
	_input_line.grab_focus()

func _on_input_gui_input(event: InputEvent) -> void:
	if not (event is InputEventKey) or not event.pressed or event.echo:
		return
	if event.keycode == KEY_UP:
		_recall_history(-1)
		accept_event()
	elif event.keycode == KEY_DOWN:
		_recall_history(1)
		accept_event()

func _recall_history(direction: int) -> void:
	if _history.is_empty():
		return
	if _history_index == _history.size():
		_draft = _input_line.text
	_history_index = clampi(_history_index + direction, 0, _history.size())
	if _history_index >= _history.size():
		_input_line.text = _draft
	else:
		_input_line.text = _history[_history_index]
	_input_line.caret_column = _input_line.text.length()

# ---------------------------------------------------------------------------
# Output
# ---------------------------------------------------------------------------

func _append_line(text: String) -> void:
	if _output == null:
		return
	_output.append_text(_escape(text) + "\n")


func _append_output(text: String) -> void:
	if _output == null:
		return
	for line: String in text.split("\n"):
		if line.begins_with("Error"):
			_output.append_text("[color=#ff9d9d]%s[/color]\n" % _escape(line))
		else:
			_output.append_text(_escape(line) + "\n")


func _escape(text: String) -> String:
	return text.replace("[", "[lb]")

func _on_scroll_layout() -> void:
	if _follow_output:
		_scroll.scroll_vertical = ceili(_scroll.get_v_scroll_bar().max_value)

func _on_scroll_value(value: float) -> void:
	var bar := _scroll.get_v_scroll_bar()
	_follow_output = value >= bar.max_value - bar.page - 1.0

# ---------------------------------------------------------------------------
# Commands (UI-level handlers; validation lives in the registry / PlayerSafety)
# ---------------------------------------------------------------------------

func _register_commands() -> void:
	registry.register("nav_stats", "nav_stats", "Inspect shared NPC navigation workload and queue", 0, 0, _cmd_nav_stats)
	registry.register("help", "help [COMMAND]", "List commands or show usage for one command", 0, 1, _cmd_help)
	registry.register("farm_info", "farm_info X Y Z", "Inspect a soil or crop cell", 3, 3, _cmd_farm.bind("farm_info"))
	registry.register("farm_stats", "farm_stats", "Count plots, mature crops and farming tasks", 0, 0, _cmd_farm.bind("farm_stats"))
	registry.register("crop_list", "crop_list", "List crop durations, yields and planting items", 0, 0, _cmd_farm.bind("crop_list"))
	registry.register("sim_speed", "sim_speed status|reset|1|2|4|8|16", "Observe bounded accelerated simulation", 0, 1, _cmd_farm.bind("sim_speed"))
	registry.register("sim_pause", "sim_pause", "Pause authoritative world simulation", 0, 0, _cmd_sim_pause)
	registry.register("sim_resume", "sim_resume", "Resume authoritative world simulation", 0, 0, _cmd_sim_resume)
	registry.register("sim_status", "sim_status", "Show simulation pause and speed state", 0, 0, _cmd_sim_status)
	registry.register("time_advance", "time_advance 6h|1d", "Advance calendar and moisture-dependent growth", 1, 1, _cmd_farm.bind("time_advance"))
	registry.register("time", "time [set HH:MM]", "Show the world clock or set its time of day", 0, 2, _cmd_time)
	registry.register("rain", "rain [on|off|toggle]", "Set or toggle rain immediately for weather testing", 0, 1, _cmd_rain)
	registry.register("day_length", "day_length [SECONDS]", "Show or set real seconds per simulated day", 0, 1, _cmd_day_length)
	registry.register("mode", "mode survival|creative", "Choose player gathering or free building", 1, 1, _cmd_mode)
	registry.register("freeze_needs", "freeze_needs [on|off]", "Freeze or resume all player needs for testing", 0, 1, _cmd_freeze_needs)
	registry.register("terrain_mode", "terrain_mode [on|off]", "Toggle free developer terrain placement", 0, 1, _cmd_terrain_mode)
	registry.register("display", "display [windowed|fullscreen|borderless]", "Show or save the display mode", 0, 1, _cmd_display)
	registry.register("pos", "pos", "Show the player position", 0, 0, _cmd_pos)
	registry.register("tp", "tp x y z", "Use three space-separated numbers, for example tp 10 24 30 (no commas)", 3, 3, _cmd_tp)
	registry.register("unstuck", "unstuck", "Move to a nearby safe position", 0, 0, _cmd_unstuck)
	registry.register("spawn", "spawn", "Return to the world spawn", 0, 0, _cmd_spawn)
	registry.register("fps", "fps [on|off]", "Show FPS, FPS cap and V-Sync, or toggle its HUD display", 0, 1, _cmd_fps)
	registry.register("coords", "coords [on|off]", "Toggle the player coordinate display", 0, 1, _cmd_coords)
	registry.register("fly", "fly [on|off]", "Toggle collision-preserving developer flight", 0, 1, _cmd_fly)
	registry.register("vsync", "vsync on|off", "Enable or disable V-Sync", 1, 1, _cmd_vsync)
	registry.register("fps_limit", "fps_limit N", "Set the FPS cap (0 = uncapped)", 1, 1, _cmd_fps_limit)
	registry.register("chunks", "chunks", "Show chunk count and world size", 0, 0, _cmd_chunks)
	registry.register("draw_distance", "draw_distance [low|medium|high|very_high]", "Show or set the rendered chunk distance", 0, 1, _cmd_draw_distance)
	registry.register("water_info", "water_info", "Water at player feet", 0, 0, _cmd_water_info)
	registry.register("water_stats", "water_stats", "Water queue workload", 0, 0, _cmd_water_stats)
	registry.register("water_source", "water_source X Y Z [remove]", "Create or remove a source", 3, 4, _cmd_water_source)
	registry.register("water_cell", "water_cell X Y Z", "Inspect one water cell", 3, 3, _cmd_water_cell)
	registry.register("boats", "boats", "List placed boats and occupancy", 0, 0, _cmd_boats)
	registry.register("biome_map", "biome_map", "Export the cached generation map to user://biome_map.svg", 0, 0, _cmd_biome_map)
	registry.register("seed", "seed", "Show the world seed", 0, 0, _cmd_seed)
	registry.register("edit_stats", "edit_stats", "Show recent block-edit timings", 0, 0, _cmd_edit_stats)
	registry.register("profile", "profile [on|off|reset|report]", "Control the opt-in main-thread performance profiler", 0, 1, _cmd_profile)
	registry.register("viewmodel", "viewmodel on|off", "Show or hide the first-person arm", 1, 1, _cmd_viewmodel)
	registry.register("npcs", "npcs", "List active villagers and their states", 0, 0, _cmd_npcs)
	registry.register("npc_info", "npc_info ID", "Inspect one villager (e.g. vlg_1)", 1, 1, _cmd_npc_info)
	registry.register("npc_debug", "npc_debug on|off", "Toggle villager navigation diagnostics", 1, 1, _cmd_npc_debug)
	registry.register("audio_debug", "audio_debug on|off", "Log SFX keys, callers, source and playback rates", 1, 1, _cmd_audio_debug)
	registry.register("npc_audio", "npc_audio on|off", "Temporarily toggle villager sounds", 1, 1, _cmd_npc_audio)
	registry.register("player_steps", "player_steps on|off", "Temporarily toggle player footsteps", 1, 1, _cmd_player_steps)
	registry.register("sfx_list", "sfx_list", "List registered sound effect keys", 0, 0, _cmd_sfx_list)
	registry.register("sfx_play", "sfx_play KEY", "Play a registered sound effect", 1, 1, _cmd_sfx_play)
	registry.register("npc_visit", "npc_visit ID", "Move the player near an existing villager (e.g. vlg_1)", 1, 1, _cmd_npc_visit)
	registry.register("npc_spawn", "npc_spawn", "Create a new villager near the player. Takes no arguments. Use npc_visit ID to visit an existing villager", 0, 0, _cmd_npc_spawn)
	registry.register("npc_controller", "npc_controller ID llm|local", "Switch one villager between the deterministic and LLM controllers", 2, 2, _cmd_npc_controller)
	registry.register("npc_llm_info", "npc_llm_info ID", "Inspect an LLM villager's observation, decision, validation and usage", 1, 1, _cmd_npc_llm_info)
	registry.register("npc_llm_pause", "npc_llm_pause", "Stop dispatching new external AI requests", 0, 0, _cmd_npc_llm_pause)
	registry.register("npc_llm_resume", "npc_llm_resume", "Resume external AI requests", 0, 0, _cmd_npc_llm_resume)
	registry.register("npc_llm_stats", "npc_llm_stats", "Show request, token and queue statistics", 0, 0, _cmd_npc_llm_stats)
	registry.register("npc_list", "npc_list", "List villagers with IDs, state, controller and manual-control flag", 0, 0, _cmd_npc_list)
	registry.register("npc_status", "npc_status ID", "Show one villager's controller, task, needs and failure reason", 1, 1, _cmd_npc_status)
	registry.register("npc_actions", "npc_actions", "List the actions npc_action accepts and their arguments", 0, 0, _cmd_npc_actions)
	registry.register("npc_action", "npc_action ID ACTION [ARGS]", "Dispatch a validated action to one villager, e.g. npc_action vlg_1 gather wood 2", 2, 8, _cmd_npc_action)
	registry.register("settlement_list", "settlement_list", "List settlement IDs, names, hearth cells, radius and members", 0, 0, _cmd_settlement_list)
	registry.register("settlement_assign", "settlement_assign NPC_ID SETTLEMENT_ID", "Assign a villager to one persistent home settlement", 2, 2, _cmd_settlement_assign)
	registry.register("settlement_name", "settlement_name SETTLEMENT_ID NAME...", "Name or rename a settlement", 2, 8, _cmd_settlement_name)
	registry.register("npc_cancel", "npc_cancel ID", "Cancel the selected villager's current action", 1, 1, _cmd_npc_cancel)
	registry.register("npc_control", "npc_control ID on|off", "Take manual control of one villager, or hand it back to its controller", 2, 2, _cmd_npc_control)
	registry.register("spectate", "spectate ID|off|stop|shuffle [seconds]", "Follow a villager or cycle living villagers (default 18 real seconds)", 1, 2, _cmd_spectate)
	registry.register("spectate_orbit", "spectate_orbit YAW PITCH [DISTANCE]", "Aim the spectator camera without the mouse", 2, 3, _cmd_spectate_orbit)
	registry.register("screenshot", "screenshot [PATH]", "Save the rendered frame under .godot/dev_screenshots", 0, 1, _cmd_screenshot)
	registry.register("dev_bridge", "dev_bridge [on|off|status]", "Enable, disable or inspect the localhost agent bridge", 0, 1, _cmd_dev_bridge)
	registry.register("sleep", "sleep [ID]", "Show sleep state, recovery rate and simulated hours for the player or a villager", 0, 1, _cmd_sleep)
	registry.register("say", "say TEXT...", "Publish a test speech event from the player (up to eight words)", 1, 8, _cmd_say)
	registry.register("speech", "speech [COUNT]", "Show recent speech events and active world-space bubbles", 0, 1, _cmd_speech)
	registry.register("visuals", "visuals on|off", "Toggle the procedural sky and sun disk", 1, 1, _cmd_visuals)
	registry.register("save", "save", "Save the world", 0, 0, _cmd_save)
	registry.register("load", "load", "Reload the saved world", 0, 0, _cmd_load)
	registry.register("items", "items [tools|consumables|materials|CATEGORY|all]", "List registered item identifiers, optionally filtered by group", 0, 1, _cmd_items)
	registry.register("give", "give ITEM_ID [QUANTITY]", "Add a registered item to the player inventory, e.g. give berries 20", 1, 2, _cmd_give)
	registry.register("give_all", "give_all tools|consumables|materials|CATEGORY|all [QUANTITY]", "Add every item in a group; tools default to 1, consumables 8, materials 16", 1, 2, _cmd_give_all)
	registry.register("clear", "clear", "Clear the console output", 0, 0, _cmd_clear)

func _cmd_sim_pause(_args: PackedStringArray) -> String:
	if main == null or not main.has_method("set_simulation_paused"):
		return NO_SESSION
	return main.set_simulation_paused(true)

func _cmd_sim_resume(_args: PackedStringArray) -> String:
	if main == null or not main.has_method("set_simulation_paused"):
		return NO_SESSION
	return main.set_simulation_paused(false)

func _cmd_nav_stats(_args: PackedStringArray) -> String:
	var world := _world()
	return NO_SESSION if world == null else JSON.stringify(world.navigation.diagnostics())

func _cmd_sim_status(_args: PackedStringArray) -> String:
	var world := _world()
	if world == null:
		return NO_SESSION
	return "Simulation %s at %dx." % ["paused" if world.simulation_paused else "running", world.sim_speed]

func _cmd_help(args: PackedStringArray) -> String:
	return registry.help_text(args[0] if not args.is_empty() else "")

func _cmd_time(args: PackedStringArray) -> String:
	var world := _world()
	if world == null:
		return NO_SESSION
	if not args.is_empty():
		if args.size() != 2 or args[0].to_lower() != "set":
			return "Error: usage: time set HH:MM"
		var parts := args[1].split(":")
		if parts.size() != 2 or not parts[0].is_valid_int() or not parts[1].is_valid_int():
			return "Error: expected HH:MM."
		if not world.clock.set_time(int(parts[0]), int(parts[1])):
			return "Error: time must be 00:00–23:59."
		world.update_daylight()
		main.hud.refresh_stats()
	return world.clock.label()

func _cmd_rain(args: PackedStringArray) -> String:
	var world := _world()
	if world == null:
		return NO_SESSION
	var mode := String(args[0]).to_lower() if not args.is_empty() else "toggle"
	if mode not in ["on", "off", "toggle"]:
		return "Error: usage: rain [on|off|toggle]"
	var enabled := not world.is_raining if mode == "toggle" else mode == "on"
	world.set_raining(enabled)
	return "Rain %s." % ("enabled" if enabled else "disabled")

func _cmd_farm(args: PackedStringArray, command: String) -> String:
	var result := api.farm_command(command, args)
	if not result.ok:
		return "Error: " + String(result.error)
	return JSON.stringify(result.data)

func _cmd_day_length(args: PackedStringArray) -> String:
	var world := _world()
	if world == null:
		return NO_SESSION
	if not args.is_empty():
		var number := ConsoleCommandRegistry.parse_number(args[0])
		if not number.ok or number.value < 1 or number.value > 86400:
			return "Error: expected 1–86400 seconds."
		world.clock.day_seconds = number.value
	return "Day length: %.1f seconds." % world.clock.day_seconds

func _cmd_mode(args: PackedStringArray) -> String:
	if _player() == null:
		return NO_SESSION
	var mode := args[0].to_lower()
	if mode not in ["survival", "creative"]:
		return "Error: usage: mode survival|creative"
	_player().set_terrain_placement_mode(mode == "creative")
	return "Player mode: %s." % mode

func _cmd_freeze_needs(args: PackedStringArray) -> String:
	var actor := _player()
	if actor == null:
		return NO_SESSION
	if args.is_empty():
		actor.needs_frozen = not actor.needs_frozen
	else:
		var value := String(args[0]).to_lower()
		if value not in ["on", "off"]:
			return "Error: usage: freeze_needs [on|off]"
		actor.needs_frozen = value == "on"
	return "Player needs %s." % ("frozen" if actor.needs_frozen else "unfrozen")

func _cmd_terrain_mode(args: PackedStringArray) -> String:
	var player := _player()
	if player == null:
		return NO_SESSION
	if args.is_empty():
		return "Terrain Placement Mode: %s." % ("on" if player.terrain_placement_mode else "off")
	var value := String(args[0]).to_lower()
	if value not in ["on", "off"]:
		return "Error: usage: terrain_mode [on|off]"
	player.set_terrain_placement_mode(value == "on")
	return "Terrain Placement Mode %s." % value

func _cmd_display(args: PackedStringArray) -> String:
	if main == null:
		return NO_SESSION
	if not args.is_empty():
		var error: String = main.change_display(args[0].to_lower())
		if error != "":
			return "Error: " + error
	return "Display: %s." % main.display.selected

func _cmd_pos(_args: PackedStringArray) -> String:
	var player := _player()
	if player == null:
		return NO_SESSION
	var position: Vector3 = player.global_position
	return "Position: %.2f, %.2f, %.2f" % [position.x, position.y, position.z]

func _cmd_tp(args: PackedStringArray) -> String:
	var player := _player()
	var world := _world()
	if player == null or world == null:
		return NO_SESSION

	var values: Array[float] = []
	for arg: String in args:
		var parsed := ConsoleCommandRegistry.parse_number(arg)
		if not parsed["ok"]:
			return "Error: invalid %s coordinate. %s. Use three space-separated numbers (no commas)." % [["x", "y", "z"][values.size()], parsed.error]
		values.append(float(parsed["value"]))

	var result := PlayerSafety.resolve_teleport(world, Vector3(values[0], values[1], values[2]), _body_size())
	if not result["ok"]:
		return "Error: " + String(result["error"])

	player.teleport_to(result["position"])
	var text := "Teleported to %.2f, %.2f, %.2f." % [
		result["position"].x, result["position"].y, result["position"].z
	]
	if bool(result["adjusted"]):
		text += " That spot was solid, so the nearest safe position was used."
	return text

func _cmd_unstuck(_args: PackedStringArray) -> String:
	var player := _player()
	var world := _world()
	if player == null or world == null:
		return NO_SESSION

	var feet: Vector3 = player.global_position
	var size := Player.BODY_SIZE
	if PlayerSafety.is_safe_standing_position(world, feet, size) and PlayerSafety.has_exit(world, feet):
		return "Already standing safely at %.2f, %.2f, %.2f." % [feet.x, feet.y, feet.z]

	var found := PlayerSafety.find_safe_position(world, feet, size, 8, 8, true)
	if not found["ok"]:
		return "Error: " + String(found["error"])

	player.teleport_to(found["position"])
	var spot: Vector3 = found["position"]
	return "Moved to a safe spot at %.2f, %.2f, %.2f." % [spot.x, spot.y, spot.z]

func _cmd_spawn(_args: PackedStringArray) -> String:
	var player := _player()
	var world := _world()
	if player == null or world == null:
		return NO_SESSION
	if not player.return_to_spawn():
		return "Error: no safe position near the world spawn."
	return "Returned to the world spawn."

func _cmd_coords(args: PackedStringArray) -> String:
	if main == null or main.hud == null:
		return NO_SESSION
	var enabled: bool = not main.hud._dev_coords_enabled if args.is_empty() else args[0].to_lower() == "on"
	if not args.is_empty() and args[0].to_lower() not in ["on", "off"]:
		return "Error: usage: coords [on|off]"
	main.hud.set_coords_overlay(enabled)
	return "Coordinate display %s." % ("on" if enabled else "off")

func _cmd_fly(args: PackedStringArray) -> String:
	var player := _player()
	if player == null:
		return NO_SESSION
	var enabled: bool = not player.flying if args.is_empty() else args[0].to_lower() == "on"
	if not args.is_empty() and args[0].to_lower() not in ["on", "off"]:
		return "Error: usage: fly [on|off]"
	var error: String = player.set_flying(enabled)
	if error != "":
		return "Error: " + error
	return "Flight %s (Space ascends, Ctrl descends)." % ("on" if enabled else "off")

func _cmd_fps(args: PackedStringArray) -> String:
	if not args.is_empty():
		if args[0].to_lower() not in ["on", "off"]:
			return "Error: usage: fps [on|off]"
		if main == null or main.hud == null:
			return NO_SESSION
		var enabled := args[0].to_lower() == "on"
		main.hud.set_fps_overlay(enabled)
		return "FPS display %s." % ("on" if enabled else "off")
	var cap := Engine.max_fps
	return "FPS: %d   cap: %s   vsync: %s" % [
		Engine.get_frames_per_second(),
		"uncapped" if cap == 0 else str(cap),
		_vsync_state(),
	]

func _cmd_vsync(args: PackedStringArray) -> String:
	var mode := String(args[0]).to_lower()
	if mode != "on" and mode != "off":
		return "Error: usage: vsync on|off"
	var enabled := mode == "on"
	_headless_vsync = enabled
	if main != null and main.has_method("apply_vsync"):
		main.apply_vsync(enabled)
	elif DisplayServer.get_name() != "headless":
		DisplayServer.window_set_vsync_mode(
			DisplayServer.VSYNC_ENABLED if enabled else DisplayServer.VSYNC_DISABLED
		)
	if DisplayServer.get_name() == "headless":
		return "VSync %s (headless; saved for the next window)." % ("on" if enabled else "off")
	return "VSync %s." % _vsync_state()

func _cmd_fps_limit(args: PackedStringArray) -> String:
	var text := String(args[0]).strip_edges()
	if not text.is_valid_int():
		return "Error: fps_limit expects a whole number (0 = uncapped)"
	var cap := text.to_int()
	if cap < 0 or cap > 10000:
		return "Error: fps_limit must be between 0 and 10000"
	if main != null and main.has_method("apply_fps_limit"):
		main.apply_fps_limit(cap)
	else:
		Engine.max_fps = cap
	return "FPS cap set to %s." % ("uncapped" if cap == 0 else str(cap))

func _cmd_chunks(_args: PackedStringArray) -> String:
	var world := _world()
	if world == null:
		return NO_SESSION
	var state: Dictionary = world.get_world_state()
	var streaming: Dictionary = world.chunk_streaming_state()
	return "Chunks: %d (%dx%d), world %dx%d blocks, height %d, %d modified; %d/%d rendered at %s (%d blocks), %d collision, %d pending." % [
		int(state["chunks_loaded"]),
		int(state["chunks_x"]),
		int(state["chunks_z"]),
		int(state["chunks_x"]) * int(state["chunk_size"]),
		int(state["chunks_z"]) * int(state["chunk_size"]),
		int(state["height"]),
		int(state["chunks_modified"]),
		int(streaming["chunks_resident"]),
		int(streaming["chunks_total"]),
		String(streaming["draw_distance"]),
		int(streaming["draw_blocks"]),
		int(streaming["chunks_collision"]),
		int(streaming["stream_pending"]),
	]

func _cmd_draw_distance(args: PackedStringArray) -> String:
	var world := _world()
	if world == null:
		return NO_SESSION
	if args.is_empty():
		var state: Dictionary = world.chunk_streaming_state()
		return "Draw distance: %s (%d chunks, %d blocks); %d/%d chunks rendered, %d with collision, %d pending." % [
			String(state["draw_distance"]),
			int(state["draw_chunks"]),
			int(state["draw_blocks"]),
			int(state["chunks_resident"]),
			int(state["chunks_total"]),
			int(state["chunks_collision"]),
			int(state["stream_pending"]),
		]
	var key := String(args[0]).strip_edges().to_lower()
	if not DrawDistance.is_key(key):
		return "Error: draw_distance expects one of %s" % ", ".join(DrawDistance.ORDER)
	if main != null and main.has_method("apply_draw_distance"):
		var error: String = main.apply_draw_distance(key)
		if error != "":
			return "Error: %s" % error
	else:
		world.set_draw_distance(key)
	var applied: Dictionary = world.chunk_streaming_state()
	return "Draw distance set to %s: %d chunks (%d blocks), fog ends at %d m." % [
		key, int(applied["draw_chunks"]), int(applied["draw_blocks"]), int(DrawDistance.fog_end(key)),
	]

func _cmd_seed(_args: PackedStringArray) -> String:
	var world := _world()
	if world == null:
		return NO_SESSION
	return "World seed: %d" % world.world_seed

func _cmd_edit_stats(_args: PackedStringArray) -> String:
	var world := _world()
	if world == null:
		return NO_SESSION
	return world.edit_profiler.report()

func _cmd_viewmodel(args: PackedStringArray) -> String:
	var mode := String(args[0]).to_lower()
	if mode != "on" and mode != "off":
		return "Error: usage: viewmodel on|off"
	var player := _player()
	if player == null:
		return NO_SESSION
	player.set_viewmodel_visible(mode == "on")
	return "Viewmodel %s." % mode

func _cmd_npcs(_args: PackedStringArray) -> String:
	var manager := _manager()
	if manager == null:
		return NO_SESSION
	return manager.list_report()

func _cmd_npc_info(args: PackedStringArray) -> String:
	var manager := _manager()
	if manager == null:
		return NO_SESSION
	return manager.info_report(String(args[0]))

func _cmd_npc_debug(args: PackedStringArray) -> String:
	var mode := String(args[0]).to_lower()
	if mode != "on" and mode != "off":
		return "Error: usage: npc_debug on|off"
	var manager := _manager()
	if manager == null:
		return NO_SESSION
	manager.set_debug(mode == "on")
	return "Villager navigation debug %s." % mode

func _cmd_audio_debug(args: PackedStringArray) -> String:
	var mode := String(args[0]).to_lower()
	if mode not in ["on", "off"]:
		return "Error: usage: audio_debug on|off"
	var director := _audio_director()
	if director == null:
		return NO_SESSION
	director.audio_debug_enabled = mode == "on"
	return "Audio playback logging %s." % mode

func _cmd_npc_audio(args: PackedStringArray) -> String:
	var value: Variant = _audio_toggle(args)
	if value == null:
		return "Error: usage: npc_audio on|off"
	var director := _audio_director()
	if director == null:
		return NO_SESSION
	director.npc_audio_enabled = bool(value)
	return "Villager sounds %s." % String(args[0]).to_lower()

func _cmd_player_steps(args: PackedStringArray) -> String:
	var value: Variant = _audio_toggle(args)
	if value == null:
		return "Error: usage: player_steps on|off"
	var director := _audio_director()
	if director == null:
		return NO_SESSION
	director.player_footsteps_enabled = bool(value)
	return "Player footsteps %s." % String(args[0]).to_lower()

func _cmd_sfx_list(_args: PackedStringArray) -> String:
	var keys: Array = AudioLibrary.SFX.keys()
	keys.sort()
	return "Sound effects: " + ", ".join(keys)

func _cmd_sfx_play(args: PackedStringArray) -> String:
	var key := String(args[0])
	var director := _audio_director()
	if director == null:
		return NO_SESSION
	if not AudioLibrary.SFX.has(key):
		return "Error: unknown sound effect key. Use sfx_list."
	return "Played %s." % key if director.play_sfx(key) else "Error: %s could not be played." % key

func _audio_toggle(args: PackedStringArray) -> Variant:
	var mode := String(args[0]).to_lower()
	if mode not in ["on", "off"]:
		return null
	return mode == "on"

func _audio_director() -> AudioDirector:
	if main == null or not is_instance_valid(main):
		return null
	var director: AudioDirector = main.get("audio")
	return director if is_instance_valid(director) else null

func _cmd_npc_visit(args: PackedStringArray) -> String:
	if _manager() == null or _player() == null:
		return NO_SESSION
	var npc := _manager().get_by_id(args[0])
	if npc == null:
		return "Error: unknown villager ID. Use npcs to list IDs."
	var spot := PlayerSafety.find_safe_position(_world(), npc.get_world_position() + Vector3.RIGHT * 2.0, _body_size(), 4, 4, true)
	if not spot.ok:
		return "Error: " + String(spot.error)
	_player().teleport_to(spot.position)
	return "Visited " + npc.display_name

func _cmd_npc_spawn(_args: PackedStringArray) -> String:
	var manager := _manager()
	var player := _player()
	if manager == null or player == null:
		return NO_SESSION
	var result: Dictionary = manager.spawn_extra(player.global_position + Vector3(2.0, 0.0, 0.0))
	if not bool(result["ok"]):
		return "Error: " + String(result["error"])
	var villager: Villager = result["villager"]
	return "Spawned %s (%s) nearby." % [villager.display_name, villager.npc_id]

func _cmd_npc_controller(args: PackedStringArray) -> String:
	var manager := _manager()
	if manager == null or manager.llm == null:
		return NO_SESSION
	var mode := String(args[1]).to_lower()
	if mode in ["local", "deterministic", "off"]:
		mode = "local"
	elif mode in ["llm", "on"]:
		mode = "llm"
	else:
		return "Error: usage: npc_controller ID llm|local"
	var result: Dictionary = manager.set_controller_mode(String(args[0]), mode)
	if not bool(result.get("ok", false)):
		return "Error: " + String(result.get("error", "controller change failed"))
	var villager: Villager = manager.get_by_id(String(args[0]))
	var name := villager.display_name if villager != null else String(args[0])
	var text := "%s now uses the %s controller." % [name, "LLM" if mode == "llm" else "deterministic"]
	if mode == "llm":
		var configuration_error: String = manager.llm.config.validate()
		if configuration_error != "":
			text += " External requests are unavailable: %s. Deterministic fallback is active." % configuration_error
	return text

func _cmd_npc_llm_info(args: PackedStringArray) -> String:
	var manager := _manager()
	if manager == null or manager.llm == null:
		return NO_SESSION
	return manager.llm.inspector_report(String(args[0]))

func _cmd_npc_llm_pause(_args: PackedStringArray) -> String:
	var manager := _manager()
	if manager == null or manager.llm == null:
		return NO_SESSION
	manager.llm.set_requests_paused(true)
	return "External AI requests paused. Selected villagers use deterministic fallback."

func _cmd_npc_llm_resume(_args: PackedStringArray) -> String:
	var manager := _manager()
	if manager == null or manager.llm == null:
		return NO_SESSION
	manager.llm.set_requests_paused(false)
	return "External AI requests resumed."

func _cmd_npc_llm_stats(_args: PackedStringArray) -> String:
	var manager := _manager()
	if manager == null or manager.llm == null:
		return NO_SESSION
	return manager.llm.stats_report()

func _cmd_npc_list(_args: PackedStringArray) -> String:
	var report := api.npc_list()
	if not bool(report["ok"]):
		return "Error: " + String(report["error"])
	var villagers: Array = report["villagers"]
	if villagers.is_empty():
		return "No villagers are active."
	var lines: Array[String] = ["Villagers (%d):" % villagers.size()]
	for entry: Dictionary in villagers:
		var position: Array = entry["position"]
		lines.append("  %-7s %-6s state=%-11s controller=%-8s manual=%-3s pos=(%.1f, %.1f, %.1f)%s" % [
			String(entry["id"]), String(entry["name"]), String(entry["state"]),
			String(entry["controller"]), "yes" if bool(entry["manual"]) else "no",
			float(position[0]), float(position[1]), float(position[2]),
			"  busy: " + String(entry["action"]) if bool(entry["busy"]) else "",
		])
	return "\n".join(lines)

func _cmd_npc_status(args: PackedStringArray) -> String:
	var report := api.npc_status(String(args[0]))
	if not bool(report["ok"]):
		return "Error: " + String(report["error"])
	var npc: Dictionary = report["npc"]
	var position: Array = npc["position"]
	var job := "idle" if not bool(npc["busy"]) else "%s (%s, %ds left)" % [
		String(npc["action"]), String(npc["task_status"]), int(float(npc["remaining_seconds"])),
	]
	var lines: Array[String] = [
		"ID: %s   Name: %s   State: %s" % [String(npc["id"]), String(npc["name"]), String(npc["state"])],
		"Controller: %s   Manual: %s   Previous: %s" % [
			String(npc["controller"]), "yes" if bool(npc["manual"]) else "no",
			String(npc["previous_controller"]) if String(npc["previous_controller"]) != "" else "(none)",
		],
		"Position: %.2f, %.2f, %.2f   Swimming: %s (depth %d)" % [
			float(position[0]), float(position[1]), float(position[2]),
			"yes" if bool(npc["swimming"]) else "no", int(npc["swim_depth"]),
		],
		"Path: %d remaining, valid=%s, replans=%d" % [
			int(npc["path_remaining"]), str(npc["path_valid"]), int(npc["replans"]),
		],
		"Task: %s" % job,
		"Last failure: %s" % (String(npc["last_failure"]) if String(npc["last_failure"]) != "" else "(none)"),
		"Last result: %s" % JSON.stringify(npc["last_result"]),
		"Needs: %s" % JSON.stringify(npc["needs"]),
	]
	return "\n".join(lines)

func _cmd_npc_actions(_args: PackedStringArray) -> String:
	var report := api.npc_actions()
	var lines: Array[String] = ["Actions for npc_action ID ACTION [ARGS]:"]
	for entry: Dictionary in report["actions"]:
		var usage := String(entry["action"])
		if String(entry["arguments"]) != "":
			usage += " " + String(entry["arguments"])
		lines.append("  %-32s %s" % [usage, String(entry["description"])])
	return "\n".join(lines)

func _cmd_npc_action(args: PackedStringArray) -> String:
	var result: Dictionary = api.npc_action(String(args[0]), String(args[1]), args.slice(2))
	api._last_action = result
	if not bool(result["ok"]):
		return "Error: " + String(result["error"])
	var request: Dictionary = result["request"]
	var detail := String(request.get("action", ""))
	if request.has("resource"):
		detail += " " + String(request["resource"])
	if request.has("recipe"):
		detail += " " + String(request["recipe"])
	if request.has("destination"):
		detail += " %s" % str(request["destination"])
	var suffix := "" if bool(result["manual"]) else " Manual control is off, so the villager's own controller may take over afterwards (npc_control ID on)."
	return "%s started %s.%s" % [String(result["npc_id"]), detail, suffix]

func _cmd_settlement_list(_args: PackedStringArray) -> String:
	var result := api.settlement_list()
	if not bool(result.get("ok", false)):
		return "Error: " + String(result.get("error", "No active world."))
	var settlements: Array = result.get("settlements", [])
	if settlements.is_empty():
		return "No settlements have been established."
	var lines: Array[String] = ["Settlements:"]
	for settlement: Dictionary in settlements:
		var members := PackedStringArray()
		for member: Variant in settlement.get("members", []):
			members.append(String(member))
		lines.append("  %s  %s  hearth=%s  radius=%d  members=%s" % [String(settlement.id), String(settlement.name), str(settlement.cell), int(settlement.radius), ", ".join(members)])
	return "\n".join(lines)

func _cmd_settlement_assign(args: PackedStringArray) -> String:
	var result := api.settlement_assign(String(args[0]), String(args[1]))
	return "Error: " + String(result.error) if not bool(result.ok) else "%s now belongs to %s." % [String(result.villager_id), String(result.settlement_id)]

func _cmd_settlement_name(args: PackedStringArray) -> String:
	var display_name := " ".join(args.slice(1)).strip_edges()
	var result := api.settlement_name(String(args[0]), display_name)
	return "Error: " + String(result.error) if not bool(result.ok) else "Settlement %s is now named %s." % [String(result.settlement_id), String(result.name)]

func _cmd_npc_cancel(args: PackedStringArray) -> String:
	var result: Dictionary = api.npc_cancel(String(args[0]))
	api._last_cancel = result
	if not bool(result["ok"]):
		return "Error: " + String(result["error"])
	return "%s: task %s." % [String(result["npc_id"]), String(result["status"])]

func _cmd_npc_control(args: PackedStringArray) -> String:
	var mode := String(args[1]).to_lower()
	if mode not in ["on", "off"]:
		return "Error: usage: npc_control ID on|off"
	var result: Dictionary = api.npc_control(String(args[0]), mode == "on")
	api._last_control = result
	if not bool(result["ok"]):
		return "Error: " + String(result["error"])
	var cancelled: Variant = result.get("cancelled")
	var note := ""
	if cancelled is Dictionary and not (cancelled as Dictionary).is_empty():
		note = " Cancelled its previous task (%s)." % String((cancelled as Dictionary).get("reason", "replaced"))
	if mode == "on":
		return "%s is under manual control (controller: %s).%s" % [
			String(result["npc_id"]), String(result.get("controller", "manual")), note,
		]
	return "%s returned to automatic control (controller: %s)." % [
		String(result["npc_id"]), String(result.get("controller", "none")),
	]

func _cmd_spectate(args: PackedStringArray) -> String:
	var seconds := 18.0
	if args.size() == 2:
		if args[0].to_lower() != "shuffle":
			return "Error: only spectate shuffle accepts seconds."
		var parsed := ConsoleCommandRegistry.parse_number(args[1])
		if not parsed.ok or not is_finite(float(parsed.value)) or float(parsed.value) <= 0.0:
			return "Error: shuffle seconds must be a positive finite number."
		seconds = float(parsed.value)
	var result: Dictionary = api.spectate(String(args[0]), seconds)
	api._last_spectate = result
	if not bool(result["ok"]):
		return "Error: " + String(result["error"])
	if String(result.get("npc_id", "")) == "":
		return "Spectator off. The player camera is active again."
	var camera: Dictionary = result.get("camera", {})
	var npc_part: Dictionary = camera.get("camera", {})
	return "Spectating %s at %.1f m. Close this console, then use the mouse wheel to zoom and hold the mouse to orbit; `spectate off` restores the player camera." % [
		String(result["npc_id"]), float(npc_part.get("distance", 0.0)),
	]

func _cmd_spectate_orbit(args: PackedStringArray) -> String:
	var yaw := ConsoleCommandRegistry.parse_number(args[0])
	var pitch := ConsoleCommandRegistry.parse_number(args[1])
	if not yaw.ok or not pitch.ok:
		return "Error: yaw and pitch must be numbers."
	var distance := NAN
	if args.size() == 3:
		var parsed := ConsoleCommandRegistry.parse_number(args[2])
		if not parsed.ok:
			return "Error: distance must be a number."
		distance = float(parsed.value)
	var result: Dictionary = api.spectate_orbit(float(yaw.value), float(pitch.value), distance)
	api._last_orbit = result
	if not bool(result["ok"]):
		return "Error: " + String(result["error"])
	var camera: Dictionary = result["camera"].get("camera", {})
	return "Spectator camera yaw=%.2f pitch=%.2f distance=%.2f." % [
		float(camera.get("yaw", 0.0)), float(camera.get("pitch", 0.0)), float(camera.get("distance", 0.0)),
	]

func _cmd_screenshot(args: PackedStringArray) -> String:
	var result: Dictionary = api.screenshot(args[0] if not args.is_empty() else "")
	api._last_screenshot = result
	if not bool(result["ok"]):
		return "Error: " + String(result["error"])
	return "Screenshot: " + String(result["path"])

func _cmd_dev_bridge(args: PackedStringArray) -> String:
	if main == null or not is_instance_valid(main) or main.dev_bridge == null:
		return NO_SESSION
	var bridge: DevBridge = main.dev_bridge
	var mode := "status" if args.is_empty() else String(args[0]).to_lower()
	match mode:
		"on":
			var started: Dictionary = bridge.start(bridge.port)
			if not bool(started["ok"]):
				return "Error: " + String(started["error"])
			return "Dev bridge listening on 127.0.0.1:%d (session %s). Token: %s" % [
				int(started["port"]), String(started["session"]),
				bridge.status().get("token_path", ""),
			]
		"off":
			var stopped: Dictionary = bridge.stop()
			return "Dev bridge stopped." if bool(stopped["was_enabled"]) else "The dev bridge is already off."
		"status":
			var state := bridge.status()
			if not bool(state["enabled"]):
				return "Dev bridge: off (disabled by default). Use dev_bridge on to start it."
			return "Dev bridge: on   127.0.0.1:%d   session %s   connections %d   token file %s" % [
				int(state["port"]), String(state["session"]), int(state["connections"]), String(state["token_path"]),
			]
		_:
			return "Error: usage: dev_bridge [on|off|status]"

func _cmd_sleep(args: PackedStringArray) -> String:
	var world := _world()
	if world == null:
		return NO_SESSION
	if args.is_empty():
		var player := _player()
		if player == null:
			return NO_SESSION
		return "Player: sleeping=%s   energy=%.1f   bed=%.1f/h   ground=%.1f/h" % [
			str(player.is_sleeping()), player.survival.needs.energy,
			SurvivalState.BED_GAIN_PER_HOUR, SurvivalState.GROUND_GAIN_PER_HOUR,
		]
	var npc := _manager().get_by_id(String(args[0])) if _manager() != null else null
	if npc == null:
		return "Error: unknown villager ID. Use npcs to list IDs."
	var rest: Dictionary = npc.tasks.rest_context(npc)
	return "%s: phase=%s   energy=%.1f   recovery=%.1f/h   slept=%.2f h   bed=%s   preferred=%s" % [
		npc.display_name, String(rest.get("rest_phase", "")), float(rest.get("energy", 0.0)),
		float(rest.get("recovery_per_hour", 0.0)), float(rest.get("slept_hours", 0.0)),
		str(rest.get("reserved_bed", [])), str(rest.get("preferred_bed", [])),
	]

func _cmd_say(args: PackedStringArray) -> String:
	var manager := _manager()
	if manager == null:
		return NO_SESSION
	var text := " ".join(args)
	var result: Dictionary = manager.speak(SocialPipeline.PLAYER_ID, text)
	if not bool(result.get("ok", false)):
		return "Error: " + String(result.get("error", "speech failed"))
	var event: Dictionary = result.get("event", {})
	return "Player spoke (%s), heard by %d." % [String(event.get("id", "")), (result.get("heard_by", []) as Array).size()]

func _cmd_speech(args: PackedStringArray) -> String:
	var manager := _manager()
	if manager == null:
		return NO_SESSION
	var limit := 8
	if not args.is_empty():
		var parsed := ConsoleCommandRegistry.parse_number(args[0])
		if not parsed.ok or parsed.value < 1 or parsed.value > 20:
			return "Error: expected a count from 1 to 20."
		limit = int(parsed.value)
	var lines: Array[String] = []
	var spoken := 0
	for event: Dictionary in manager.events.recent(64):
		if String(event.get("type", "")) != WorldEvent.TYPE_SPEECH:
			continue
		spoken += 1
		if lines.size() >= limit:
			continue
		var who := String(event.get("metadata", {}).get("speaker_name", event.get("source", "")))
		lines.append("  %s [%s]: \"%s\"" % [who, String(event.get("id", "")), String(event.get("text", ""))])
	if lines.is_empty():
		lines.append("  (no speech in the current history)")
	var bubbles: int = 0
	if main != null and main.speech_bubbles != null:
		bubbles = int(main.speech_bubbles.active_count())
	lines.append("Bubbles: %d active   speech events retained: %d" % [bubbles, spoken])
	return "\n".join(lines)

func _cmd_visuals(args: PackedStringArray) -> String:
	var mode := String(args[0]).to_lower()
	if mode != "on" and mode != "off":
		return "Error: usage: visuals on|off"
	var world := _world()
	if world == null:
		return NO_SESSION
	world.set_enhanced_visuals(mode == "on")
	return "Procedural sky %s." % mode

func _cmd_save(_args: PackedStringArray) -> String:
	if main == null:
		return NO_SESSION
	var error: String = main.save_world()
	if error != "":
		return "Error: save failed: %s" % error
	return "World saved."

func _cmd_load(_args: PackedStringArray) -> String:
	if main == null:
		return NO_SESSION
	var error: String = main.reload_world()
	if error != "":
		return "Error: load failed: %s" % error
	return "World reloaded from save."

func _cmd_clear(_args: PackedStringArray) -> String:
	clear_history()
	return ""

# ---------------------------------------------------------------------------
# Item discovery and developer grants
# ---------------------------------------------------------------------------

## A single grant may not request an allocation larger than this. Stack limits
## and inventory capacity still apply afterwards; this only rejects absurd input
## before it reaches the inventory planner.
const MAX_GIVE_QUANTITY := 2048

func _cmd_items(args: PackedStringArray) -> String:
	var group := "all" if args.is_empty() else String(args[0]).to_lower()
	if not Items.is_known_group(group):
		return "Error: unknown item group '%s'. Try: all, %s, %s." % [
			group, _join_groups(), _join_categories(),
		]
	var ids := Items.ids_for_group(group)
	var heading := "All items" if group == "all" else ("Items in '%s'" % group)
	var lines: Array[String] = ["%s (%d):" % [heading, ids.size()]]
	for id: String in ids:
		var item: Dictionary = Items.DEFINITIONS[id]
		lines.append("  %s — %s [%s] stack %d" % [
			id, String(item.get("name", id)), String(item.get("category", "")), int(item.get("stack", 1)),
		])
	lines.append("Groups: all, %s, %s." % [_join_groups(), _join_categories()])
	return "\n".join(lines)

func _cmd_give(args: PackedStringArray) -> String:
	var player := _player()
	if player == null:
		return NO_SESSION
	var id := String(args[0])
	if not Items.DEFINITIONS.has(id):
		return "Error: unknown item '%s'. Type 'items' for the registered identifiers." % id
	var quantity := 1
	if args.size() > 1:
		var parsed := _give_quantity(args[1])
		if parsed.error != "":
			return "Error: " + String(parsed.error)
		quantity = int(parsed.value)
	var bag: Inventory = player.survival.inventory
	var error: String = bag.add(id, quantity)
	if error != "":
		return "Error: %s Nothing was added." % error
	return "Gave %d × %s ('%s'). Inventory now holds %d." % [
		quantity, Items.label(id), id, bag.count(id),
	]

func _cmd_give_all(args: PackedStringArray) -> String:
	var player := _player()
	if player == null:
		return NO_SESSION
	var group := String(args[0]).to_lower()
	if not Items.is_known_group(group):
		return "Error: unknown item group '%s'. Try: all, %s." % [group, _join_groups()]
	var quantity := Items.default_bulk_quantity(group)
	if args.size() > 1:
		var parsed := _give_quantity(args[1])
		if parsed.error != "":
			return "Error: " + String(parsed.error)
		quantity = int(parsed.value)
	var bag: Inventory = player.survival.inventory
	var added: Array[String] = []
	var failed: Array[String] = []
	var item_ids := Items.ids_for_group(group)
	if group == "consumables":
		item_ids.append("melon_seeds")
	for id: String in item_ids:
		var error: String = bag.add(id, quantity)
		if error == "":
			added.append("%s ×%d" % [id, quantity])
		else:
			failed.append("%s (%s)" % [id, error])
	var lines: Array[String] = ["give_all %s ×%d: added %d, not added %d." % [
		group, quantity, added.size(), failed.size(),
	]]
	if not added.is_empty():
		lines.append("  Added: " + ", ".join(added))
	if not failed.is_empty():
		lines.append("  Not added: " + ", ".join(failed))
	return "\n".join(lines)

func _join_groups() -> String:
	return ", ".join(PackedStringArray(Items.group_names()))

func _join_categories() -> String:
	return ", ".join(PackedStringArray(Items.categories()))

## Shared quantity validation: whole numbers only, no negatives, no overflow and
## an explicit upper bound so a mistyped value cannot request a huge allocation.
func _give_quantity(text: String) -> Dictionary:
	var stripped := text.strip_edges()
	if not stripped.is_valid_int():
		return {"error": "quantity must be a whole number between 1 and %d." % MAX_GIVE_QUANTITY}
	var value := stripped.to_int()
	if value < 1 or value > MAX_GIVE_QUANTITY:
		return {"error": "quantity must be a whole number between 1 and %d." % MAX_GIVE_QUANTITY}
	return {"error": "", "value": value}

func _player() -> Node:
	if main == null:
		return null
	var node: Node = main.player
	if node == null or not is_instance_valid(node):
		return null
	return node

func _world() -> VoxelWorld:
	if main == null:
		return null
	var node: VoxelWorld = main.world
	if node == null or not is_instance_valid(node):
		return null
	return node

func _manager() -> NpcManager:
	if main == null:
		return null
	var node: NpcManager = main.npc_manager
	if node == null or not is_instance_valid(node):
		return null
	return node

func _body_size() -> Vector3:
	var player := _player()
	if player != null and player.has_method("get_body_size"):
		return player.get_body_size()
	return PlayerSafety.DEFAULT_BODY_SIZE

func _vsync_state() -> String:
	if DisplayServer.get_name() == "headless":
		if main != null and main.settings != null:
			return "on" if main.settings.vsync_enabled else "off"
		return "on" if _headless_vsync else "off"
	match DisplayServer.window_get_vsync_mode():
		DisplayServer.VSYNC_ENABLED:
			return "on"
		DisplayServer.VSYNC_DISABLED:
			return "off"
		_:
			return "adaptive"

# ---------------------------------------------------------------------------
# Layout
# ---------------------------------------------------------------------------

func _build() -> void:
	_panel = PanelContainer.new()
	_panel.name = "ConsolePanel"
	_panel.set_anchors_preset(Control.PRESET_TOP_WIDE)
	_panel.offset_left = 24.0
	_panel.offset_right = -24.0
	_panel.offset_top = 20.0
	_panel.offset_bottom = 356.0
	_panel.mouse_filter = Control.MOUSE_FILTER_STOP

	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.03, 0.04, 0.05, 0.9)
	style.set_border_width_all(1)
	style.border_color = Color(0.6, 0.7, 0.8, 0.55)
	style.set_corner_radius_all(4)
	style.set_content_margin_all(10)
	_panel.add_theme_stylebox_override("panel", style)
	add_child(_panel)

	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 6)
	_panel.add_child(column)

	var title := Label.new()
	title.text = "Developer console — ` closes — Up/Down recall history"
	title.add_theme_font_size_override("font_size", 13)
	title.add_theme_color_override("font_color", Color(0.75, 0.8, 0.85))
	column.add_child(title)

	_scroll = ScrollContainer.new()
	_scroll.custom_minimum_size = Vector2(0, 272)
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(_scroll)
	var bar := _scroll.get_v_scroll_bar()
	bar.changed.connect(_on_scroll_layout)
	bar.value_changed.connect(_on_scroll_value)

	_output = RichTextLabel.new()
	_output.bbcode_enabled = true
	_output.fit_content = true
	_output.scroll_active = false
	_output.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_output.custom_minimum_size = Vector2(0, 260)
	_scroll.add_child(_output)

	_input_line = LineEdit.new()
	_input_line.keep_editing_on_text_submit = true
	_input_line.placeholder_text = "Command (help lists commands)"
	_input_line.custom_minimum_size = Vector2(0, 32)
	_input_line.text_submitted.connect(_on_submitted)
	_input_line.gui_input.connect(_on_input_gui_input)
	column.add_child(_input_line)

func _cmd_biome_map(_args: PackedStringArray) -> String:
	var world := _world()
	if world == null:
		return NO_SESSION
	var error: Error = preload("res://scripts/world/biome_map.gd").export_svg(world.biome_environment, world.spawn_position, "user://biome_map.svg")
	if error != OK:
		return "Map unavailable: %s (requires generation version 5)" % error_string(error)
	return "Generation map: " + ProjectSettings.globalize_path("user://biome_map.svg")

func _cmd_water_info(_args: PackedStringArray) -> String:
	var world := _world()
	if world == null:
		return NO_SESSION
	var player := _player()
	var cell := Vector3i(floori(player.global_position.x), floori(player.global_position.y), floori(player.global_position.z))
	var id := world.get_block(cell)
	return "Water=%s source=%s level=%d swimming=%s submerged=%s" % [Blocks.is_water(id), id == Blocks.SPRING, Blocks.water_level(id), player.swimming, player.head_submerged]

func _cmd_water_stats(_args: PackedStringArray) -> String:
	var world := _world()
	if world == null:
		return NO_SESSION
	var mesh := world.water_mesh_stats()
	return "Pending=%d processed=%d budget=%d interval=%.2fs rebuild_pending=%d water_chunks=%d water_triangles=%d" % [
		world.water.pending.size(), world.water.processed, world.water.budget, world.water.interval,
		world.pending_water_rebuilds(), int(mesh["chunks"]), int(mesh["triangles"]),
	]

## Enables, inspects or clears the world's aggregated profiling counters. The
## report lists per-section averages, worst cases, live queue gauges and a
## bounded log of frames or operations above the spike threshold.
func _cmd_profile(args: PackedStringArray) -> String:
	var world := _world()
	if world == null:
		return NO_SESSION
	var action := "report"
	if not args.is_empty():
		action = String(args[0]).to_lower()
	match action:
		"on":
			world.profiler.set_enabled(true)
			return "Profiling on (spike threshold %.1f ms). Use `profile` to read the report." % PerfProfiler.SPIKE_MS
		"off":
			var text := world.profiler.report()
			world.profiler.set_enabled(false)
			return text + "\nProfiling off."
		"reset":
			var was_enabled := world.profiler.enabled
			world.profiler.reset()
			return "Profiling counters cleared." if was_enabled else "Profiling counters cleared (profiling is off)."
		"report", "":
			return world.profiler.report()
		_:
			return "Error: usage: profile [on|off|reset|report]"

func _cmd_water_cell(args: PackedStringArray) -> String:
	var world := _world()
	if world == null:
		return NO_SESSION
	for i in range(3):
		if not args[i].is_valid_int():
			return "Coordinates must be integers."
	var cell := Vector3i(int(args[0]), int(args[1]), int(args[2]))
	var id := world.get_block(cell)
	if not world.is_inside(cell):
		return "Cell is outside the world."
	return "Cell %s block=%d %s water=%s level=%d surface=%.3f" % [
		str(cell), id, Blocks.get_display_name(id), Blocks.is_water(id),
		Blocks.water_level(id), float(cell.y) + WaterMesh.height(id) if Blocks.is_water(id) else 0.0,
	]

func _cmd_boats(_args: PackedStringArray) -> String:
	var world := _world()
	if world == null:
		return NO_SESSION
	if world.boats.is_empty():
		return "No boats are placed."
	var lines: Array[String] = ["Boats (%d):" % world.boats.size()]
	for boat: Boat in world.boats:
		if not is_instance_valid(boat):
			continue
		lines.append("  %s pos=(%.1f, %.1f, %.1f) heading=%.2f occupied=%s" % [
			boat.boat_id, boat.global_position.x, boat.global_position.y, boat.global_position.z,
			boat.heading, str(boat.occupied_by != null),
		])
	return "\n".join(lines)

func _cmd_water_source(args: PackedStringArray) -> String:
	var world := _world()
	if world == null:
		return NO_SESSION
	for i in range(3):
		if not args[i].is_valid_int():
			return "Coordinates must be integers."
	if args.size() == 4 and args[3] != "remove":
		return "Use water_source X Y Z [remove]."
	var cell := Vector3i(int(args[0]), int(args[1]), int(args[2]))
	return "Water updated." if world.set_block(cell, Blocks.AIR if args.size() == 4 else Blocks.SPRING) else "No change; check bounds and occupied cells."
