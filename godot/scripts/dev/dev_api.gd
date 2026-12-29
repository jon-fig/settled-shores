class_name DevApi
extends RefCounted
## Structured developer operations shared by the in-game console and the local
## bridge.
##
## The console formats these results as text; the bridge serialises the same
## results as JSON. Both therefore reach the same handlers, the same validation
## and the same [VillagerTasks] executor. Nothing here evaluates GDScript, runs a
## shell command or writes files outside the ignored screenshot directory.

## Actions a developer may dispatch, in the order `npc_actions` lists them.
const ACTIONS := [
	{"action": "move", "arguments": "x y z", "description": "Walk to a standing voxel cell."},
	{"action": "gather", "arguments": "resource [1-32]", "description": "Harvest a nearby resource with the carried tool."},
	{"action": "craft", "arguments": "recipe [1-32]", "description": "Craft a defined recipe from the villager's bag."},
	{"action": "till", "arguments": "x y z", "description": "Hoe clear grass or dirt."},
	{"action": "plant", "arguments": "crop x y z", "description": "Plant carried seed in a clear plot."},
	{"action": "water", "arguments": "x y z", "description": "Use a filled bucket on soil."},
	{"action": "fill_bucket", "arguments": "", "description": "Collect a reachable water source with an empty bucket."},
	{"action": "harvest", "arguments": "x y z", "description": "Pick a mature crop."},
	{"action": "eat", "arguments": "", "description": "Eat carried food, gathering berries first if needed."},
	{"action": "drink", "arguments": "", "description": "Drink carried water, refilling a flask at water if needed."},
	{"action": "rest", "arguments": "", "description": "Rest on the ground or in a reserved bed."},
	{"action": "tend_furnace", "arguments": "", "description": "Load a nearby furnace and collect its finished output."},
]

## Default screenshot directory. Ignored by Git, so agent captures never land in
## the repository working tree.
const SCREENSHOT_DIR := "res://.godot/dev_screenshots"

var main: Node = null
var manual := NpcManualControl.new()

## The console handlers store their structured result here, so a line-based call
## and a direct call never disagree.
var _last_action: Dictionary = {}
var _last_control: Dictionary = {}
var _last_cancel: Dictionary = {}
var _last_spectate: Dictionary = {}
var _last_orbit: Dictionary = {}
var _last_farm := {}
var _last_screenshot: Dictionary = {}

func setup(p_main: Node) -> void:
	main = p_main

# ---------------------------------------------------------------------------
# Command passthrough
# ---------------------------------------------------------------------------

## Runs one console line through the registered console handlers and attaches
## structured data for the commands that have it.
func execute(line: String) -> Dictionary:
	var console: DevConsole = _console()
	if console == null:
		return {"ok": false, "error": "no game session is running.", "output": "", "data": {}}
	var parsed: Dictionary = console.registry.parse(line)
	if not bool(parsed["ok"]):
		return {"ok": false, "error": String(parsed["error"]), "output": "Error: " + String(parsed["error"]), "data": {}}
	var output: String = console.execute(line)
	var command := String(parsed["name"])
	var args: PackedStringArray = parsed["args"]
	return {
		"ok": not output.begins_with("Error"),
		"error": output.trim_prefix("Error: ") if output.begins_with("Error") else "",
		"command": command,
		"output": output,
		"data": structured(command, args),
	}

func structured(command: String, args: PackedStringArray) -> Dictionary:
	match command:
		"farm_info", "farm_stats", "crop_list", "sim_speed", "time_advance":
			# A failed command must not surface the previous success as its data.
			if String(_last_farm.get("command", "")) != command or not bool(_last_farm.get("ok", false)):
				return {}
			return _last_farm.get("data", {})
		"nav_stats":
			return main.world.navigation.diagnostics() if main != null and main.world != null else {}
		"npc_list":
			return npc_list()
		"npc_status":
			return npc_status(String(args[0])) if args.size() == 1 else {}
		"npc_actions":
			return npc_actions()
		"npc_action":
			return _last_action
		"npc_control":
			return _last_control
		"npc_cancel":
			return _last_cancel
		"spectate":
			return _last_spectate
		"spectate_orbit":
			return _last_orbit
		"screenshot":
			return _last_screenshot
		_:
			return {}

# ---------------------------------------------------------------------------
# Villagers
# ---------------------------------------------------------------------------

func farm_command(command: String, args: PackedStringArray) -> Dictionary:
	_last_farm = _farm_command(command, args)
	_last_farm["command"] = command
	return _last_farm

func _farm_command(command: String, args: PackedStringArray) -> Dictionary:
	var data := {}
	if command == "crop_list":
		return {"ok": true, "data": Crops.TYPES.duplicate(true)}
	if main == null or not main.is_playing():
		return _result("No active world.")
	var world: VoxelWorld = main.world
	match command:
		"farm_info":
			if args.size() != 3 or not args[0].is_valid_int() or not args[1].is_valid_int() or not args[2].is_valid_int():
				return _result("Use farm_info X Y Z with whole coordinates.")
			var cell := Vector3i(args[0].to_int(), args[1].to_int(), args[2].to_int())
			if Blocks.is_crop(world.get_block(cell)):
				cell += Vector3i.DOWN
			data = world.farm.info(cell)
			if data.is_empty():
				return _result("There is no farmland here.")
		"farm_stats":
			# Read-only: do not settle plots here, because that would advance
			# growth and mark chunks dirty merely because the developer looked.
			data = {"plots": world.farm.plots.size(), "planted": 0, "mature": 0, "moist": 0, "farming_tasks": 0}
			for plot: Agriculture.Plot in world.farm.plots.values():
				data.planted += int(plot.crop != "")
				data.mature += int(plot.mature())
				data.moist += int(plot.moisture > 0)
			var manager := _manager()
			if manager != null:
				for npc: Villager in manager.npcs:
					var action: String = npc.tasks.current.get("request", {}).get("action", "")
					data.farming_tasks += int(FarmActions.ACTIONS.has(action) or action == "fill_bucket")
		"sim_speed":
			var value := "status" if args.is_empty() else args[0]
			if value != "status":
				if value == "reset":
					value = "1"
				if not value.is_valid_int():
					return _result("Use sim_speed status, reset, 1, 2, 4, 8 or 16.")
				var error: String = main.set_sim_speed(value.to_int())
				if error != "":
					return _result(error)
			data = {"requested": world.sim_speed, "last_tick_steps": world.last_sim_steps, "observing": world.sim_speed > 1}
		"time_advance":
			var value := args[0] if args.size() == 1 else ""
			var amount := value.left(-1)
			if (not value.ends_with("h") and not value.ends_with("d")) or not amount.is_valid_int() or amount.length() > 4:
				return _result("Use whole hours or days, for example 6h or 3d (maximum 365d).")
			var minutes := amount.to_int() * (60 if value.ends_with("h") else SimulationClock.DAY_MINUTES)
			var error: String = main.advance_calendar(minutes)
			if error != "":
				return _result(error)
			data = {"advanced_minutes": minutes, "calendar": world.clock.label(), "total_minutes": world.clock.total_minutes}
		_:
			return _result("Unknown command.")
	return {"ok": true, "data": data}

func npc_list() -> Dictionary:
	var manager := _manager()
	if manager == null:
		return {"ok": false, "error": "no game session is running.", "villagers": []}
	var entries: Array = []
	for villager: Villager in manager.npcs:
		if not is_instance_valid(villager):
			continue
		entries.append({
			"id": villager.npc_id,
			"name": villager.display_name,
			"state": villager.get_state_name(),
			"controller": NpcManualControl._controller_name(villager.controller),
			"manual": manual.is_controlled(villager.npc_id),
			"position": _vec(villager.get_world_position()),
			"busy": not villager.tasks.current.is_empty(),
			"action": String(villager.tasks.current.get("request", {}).get("action", "")),
		})
	return {"ok": true, "error": "", "villagers": entries}

func settlement_list() -> Dictionary:
	if main == null or not main.is_playing():
		return _result("No active world.")
	return {"ok": true, "error": "", "settlements": main.world.settlements.get_all()}

func settlement_assign(villager_id: String, settlement_id: String) -> Dictionary:
	if main == null or not main.is_playing():
		return _result("No active world.")
	var manager := _manager()
	if manager == null or manager.get_by_id(villager_id) == null:
		return _result("Unknown villager. Use npc_list to list IDs.")
	var error: String = main.world.assign_villager_home(villager_id, settlement_id)
	return _result(error) if error != "" else {"ok": true, "error": "", "villager_id": villager_id, "settlement_id": settlement_id}

func settlement_name(settlement_id: String, display_name: String) -> Dictionary:
	if main == null or not main.is_playing():
		return _result("No active world.")
	var error: String = main.world.settlements.rename(settlement_id, display_name)
	return _result(error) if error != "" else {"ok": true, "error": "", "settlement_id": settlement_id, "name": display_name.strip_edges()}

func npc_status(target_id: String) -> Dictionary:
	var manager := _manager()
	if manager == null:
		return {"ok": false, "error": "no game session is running."}
	var villager: Villager = manager.get_by_id(target_id)
	if villager == null:
		return {"ok": false, "error": "unknown villager \"%s\". Use npc_list to list IDs." % target_id}
	var info: Dictionary = villager.get_debug_info()
	var control := manual.status(villager)
	var task: Dictionary = villager.tasks.current
	return {
		"ok": true,
		"error": "",
		"npc": {
			"id": villager.npc_id,
			"name": villager.display_name,
			"state": String(info["state"]),
			"controller": String(info["controller"]),
			"manual": bool(control["manual"]),
			"previous_controller": String(control["previous_controller"]),
			"position": _vec(villager.get_world_position()),
			"destination": _vec(Vector3(info["destination"])),
			"path_remaining": int(info["path_length"]) - int(info["path_index"]),
			"path_valid": bool(info["path_valid"]),
			"replans": int(info["replans"]),
			"last_failure": String(info["last_failure"]),
			"swimming": bool(info["swimming"]),
			"swim_depth": int(info["swim_depth"]),
			"movement": String(info["movement"]),
			"busy": not task.is_empty(),
			"task_status": String(task.get("status", "")),
			"action": String(task.get("request", {}).get("action", "")),
			"request": task.get("request", {}),
			"collected": int(task.get("collected", 0)),
			"remaining_seconds": float(task.get("remaining", 0.0)),
			"last_result": villager.tasks.last_result.duplicate(true),
			"needs": villager.survival.needs.duplicate(true),
		},
	}

func npc_actions() -> Dictionary:
	var actions: Array = []
	for entry: Dictionary in ACTIONS:
		actions.append(entry.duplicate(true))
	return {"ok": true, "error": "", "actions": actions}

## Validates and dispatches one action through the villager's real executor.
func npc_action(target_id: String, action_name: String, args: PackedStringArray) -> Dictionary:
	var manager := _manager()
	if manager == null:
		return _result("no game session is running.")
	var villager: Villager = manager.get_by_id(target_id)
	if villager == null:
		return _result("unknown villager \"%s\". Use npc_list to list IDs." % target_id)
	var built := build_request(action_name, args)
	if not bool(built["ok"]):
		return _result(String(built["error"]))
	var request: Dictionary = built["request"]
	var response: Dictionary = villager.request_task(request)
	var status := String(response.get("status", "failed"))
	return {
		"ok": status == "pending",
		"error": String(response.get("reason", "")),
		"status": status,
		"request": request,
		"npc_id": villager.npc_id,
		"manual": manual.is_controlled(villager.npc_id),
	}

## Builds a validated request dictionary without touching a villager.
func build_request(action_name: String, args: PackedStringArray) -> Dictionary:
	var action := action_name.to_lower()
	var request: Dictionary = {"action": action}
	match action:
		"move", "till", "plant", "water", "harvest":
			if action == "plant" and not args.is_empty():
				request.crop = args[0].to_lower()
				args = args.slice(1)
			if args.size() != 3:
				return {"ok": false, "error": "usage: npc_action ID %s %sX Y Z" % [action, "CROP " if action == "plant" else ""]}
			var destination: Array = []
			for value: String in args:
				if not value.is_valid_int():
					return {"ok": false, "error": "\"%s\" is not a whole number." % value}
				destination.append(value.to_int())
			request["destination" if action == "move" else "soil"] = destination
		"gather":
			if args.size() < 1 or args.size() > 2:
				return {"ok": false, "error": "usage: npc_action ID gather RESOURCE [quantity]"}
			var resource := String(args[0]).to_lower()
			if not VillagerTasks.RESOURCES.has(resource):
				return {"ok": false, "error": "unknown gatherable resource \"%s\"." % resource}
			request["resource"] = resource
			if args.size() == 2:
				if not String(args[1]).is_valid_int():
					return {"ok": false, "error": "quantity must be a whole number."}
				request["quantity"] = String(args[1]).to_int()
		"craft":
			if args.size() < 1 or args.size() > 2:
				return {"ok": false, "error": "usage: npc_action ID craft RECIPE [quantity]"}
			var recipe := String(args[0]).to_lower()
			if not Recipes.DEFINITIONS.has(recipe):
				return {"ok": false, "error": "unknown recipe \"%s\"." % recipe}
			request["recipe"] = recipe
			if args.size() == 2:
				if not String(args[1]).is_valid_int():
					return {"ok": false, "error": "quantity must be a whole number."}
				request["quantity"] = String(args[1]).to_int()
		"eat", "drink", "rest", "fill_bucket", "tend_furnace":
			if not args.is_empty():
				return {"ok": false, "error": "%s takes no arguments." % action}
		_:
			return {"ok": false, "error": "unknown action \"%s\". Use npc_actions to list them." % action_name}
	# The executor owns the authoritative validation; reuse it instead of
	# duplicating range and argument rules here.
	var error := VillagerTasks.validate_request(request)
	if error != "":
		return {"ok": false, "error": error}
	return {"ok": true, "error": "", "request": request}

func npc_cancel(target_id: String) -> Dictionary:
	var manager := _manager()
	if manager == null:
		return _result("no game session is running.")
	var villager: Villager = manager.get_by_id(target_id)
	if villager == null:
		return _result("unknown villager \"%s\". Use npc_list to list IDs." % target_id)
	var result: Dictionary = villager.cancel_task()
	return {
		"ok": bool(result.get("status", "") != "failed"),
		"error": String(result.get("reason", "")),
		"status": String(result.get("status", "")),
		"npc_id": villager.npc_id,
		"result": result,
	}

## on/off manual control.
func npc_control(target_id: String, enabled: bool) -> Dictionary:
	var manager := _manager()
	if manager == null:
		return _result("no game session is running.")
	var villager: Villager = manager.get_by_id(target_id)
	if villager == null:
		return _result("unknown villager \"%s\". Use npc_list to list IDs." % target_id)
	var outcome: Dictionary = manual.enable(villager) if enabled else manual.disable(villager)
	outcome["npc_id"] = villager.npc_id
	outcome["manual"] = manual.is_controlled(villager.npc_id)
	outcome["controller"] = NpcManualControl._controller_name(villager.controller)
	return outcome

# ---------------------------------------------------------------------------
# Spectator camera
# ---------------------------------------------------------------------------

func spectate(target_id: String, seconds := 18.0) -> Dictionary:
	var spectator: NpcSpectator = _spectator()
	if spectator == null:
		return _result("no game session is running.")
	var outcome: Dictionary
	var key := target_id.strip_edges().to_lower()
	if key in ["", "off", "none", "stop"]:
		outcome = spectator.stop()
	elif key == "shuffle":
		outcome = spectator.start_shuffle(seconds)
	else:
		outcome = spectator.spectate(target_id)
	outcome["camera"] = spectator.status()
	return outcome

func spectate_orbit(yaw: float, pitch: float, distance := NAN) -> Dictionary:
	var spectator: NpcSpectator = _spectator()
	if spectator == null:
		return _result("no game session is running.")
	var outcome: Dictionary = spectator.orbit(yaw, pitch, distance)
	outcome["camera"] = spectator.status()
	return outcome

# ---------------------------------------------------------------------------
# Screenshots
# ---------------------------------------------------------------------------

## Captures the active camera. The path is restricted to the ignored screenshot
## directory so an external caller can never write into the repository tree.
func screenshot(requested := "") -> Dictionary:
	if main == null or not main.has_method("capture_screenshot"):
		return _result("no game session is running.")
	var error := validate_screenshot_path(requested)
	if error != "":
		return _result(error)
	return main.capture_screenshot(requested)

static func validate_screenshot_path(requested: String) -> String:
	if requested.strip_edges() == "":
		return ""
	var absolute := ProjectSettings.globalize_path(requested)
	var allowed := ProjectSettings.globalize_path(SCREENSHOT_DIR).simplify_path()
	var candidate := absolute.simplify_path()
	if not (candidate.begins_with(allowed + "/") or candidate.begins_with(allowed + "\\")):
		return "Screenshots must be written inside %s." % SCREENSHOT_DIR
	if not candidate.to_lower().ends_with(".png"):
		return "Screenshot path must end in .png."
	return ""

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

func _result(error: String) -> Dictionary:
	return {"ok": false, "error": error}

func _console() -> DevConsole:
	if main == null:
		return null
	var console: DevConsole = main.dev_console
	if console == null or not is_instance_valid(console):
		return null
	return console

func _manager() -> NpcManager:
	if main == null:
		return null
	var manager: NpcManager = main.npc_manager
	if manager == null or not is_instance_valid(manager):
		return null
	return manager

func _spectator() -> NpcSpectator:
	if main == null:
		return null
	var spectator: NpcSpectator = main.npc_spectator
	if spectator == null or not is_instance_valid(spectator):
		return null
	return spectator

static func _vec(value: Vector3) -> Array:
	return [value.x, value.y, value.z]
