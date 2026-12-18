class_name NpcStateLogger
extends RefCounted
## Opt-in compact JSONL snapshots for live NPC state inspection.

const SNAPSHOT_INTERVAL_MINUTES := 30.0
var _file: FileAccess = null
var _last_snapshot_minutes := -INF
var _last_actor_signatures: Dictionary = {}

func start(output_path: String) -> String:
	var path := output_path.strip_edges()
	if path == "":
		return "Choose an NPC state log path."
	var slash := path.rfind("/")
	var scheme := path.find("://")
	if slash > 0 and (scheme < 0 or slash > scheme + 2):
		var error := DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(path.substr(0, slash)))
		if error != OK and error != ERR_ALREADY_EXISTS:
			return "Could not create NPC state log directory (%d)." % error
	_file = FileAccess.open(path, FileAccess.WRITE)
	return "" if _file != null else "Could not open NPC state log (%d)." % FileAccess.get_open_error()

func tick(manager: NpcManager, force := false) -> void:
	if _file == null or manager == null or manager.world == null:
		return
	var now := manager.world.clock.total_minutes
	var due := force or now - _last_snapshot_minutes >= SNAPSHOT_INTERVAL_MINUTES
	for npc: Villager in manager.npcs:
		if not is_instance_valid(npc):
			continue
		var task := _task_summary(npc)
		var inventory_signature := JSON.stringify(npc.survival.inventory.stacks())
		var satiety := float(npc.survival.needs.satiety)
		var hydration := float(npc.survival.needs.hydration)
		var severity := [satiety <= 20.0, hydration <= 20.0, satiety <= 0.0, hydration <= 0.0]
		var signature := str([npc.is_dead, task, inventory_signature, severity])
		if due or signature != String(_last_actor_signatures.get(npc.npc_id, "")):
			record_snapshot(npc, manager.world.clock, "death" if npc.is_dead and not bool(_last_actor_signatures.get(npc.npc_id + ":dead", false)) else "snapshot")
		_last_actor_signatures[npc.npc_id] = signature
		_last_actor_signatures[npc.npc_id + ":dead"] = npc.is_dead
	if due:
		_last_snapshot_minutes = now

func record_snapshot(npc: Villager, clock: SimulationClock, event_type := "snapshot") -> void:
	if _file == null or npc == null:
		return
	var total_minutes := npc.death_started_minutes if event_type == "death" and npc.death_started_minutes >= 0.0 \
		else (clock.total_minutes if clock != null else 0.0)
	var inventory := {}
	for stack: Dictionary in npc.survival.inventory.stacks():
		var id := String(stack.get("item", ""))
		inventory[id] = int(inventory.get(id, 0)) + int(stack.get("count", 0))
	var controller_mode := npc.death_controller_mode if event_type == "death" else (
		"llm" if npc.controller is LlmVillagerController else "deterministic")
	var record := {
		"event_type": event_type,
		"sim_day": floori(total_minutes / SimulationClock.DAY_MINUTES) + 1,
		"sim_minute": posmod(floori(total_minutes), SimulationClock.DAY_MINUTES),
		"actor_id": npc.npc_id,
		"actor_name": npc.display_name,
		"controller_mode": controller_mode,
		"alive": not npc.is_dead,
		"satiety": float(npc.survival.needs.satiety),
		"hydration": float(npc.survival.needs.hydration),
		"energy": float(npc.survival.needs.energy),
		"dehydration_accelerated": float(npc.survival.needs.satiety) <= 0.0,
		"position": [npc.get_world_position().x, npc.get_world_position().y, npc.get_world_position().z],
		"current_task": _task_summary(npc),
		"inventory": inventory,
	}
	if event_type == "death":
		record["cause"] = npc.death_cause
		record["death_sim_minute_exact"] = npc.death_started_minutes
		record["death_expires_sim_minute"] = npc.death_expires_minutes
	_file.store_line(JSON.stringify(record))
	_file.flush()

func close() -> void:
	if _file != null:
		_file.flush()
		_file.close()
		_file = null

static func _task_summary(npc: Villager) -> Dictionary:
	var task: Dictionary = npc.tasks.current
	if task.is_empty():
		return {"action": "", "target": "", "status": "idle" if not npc.is_dead else "dead"}
	var request: Dictionary = task.get("request", {})
	var target: Variant = request.get("target", request.get("target_villager", request.get("station", request.get("destination", []))))
	return {"action": String(request.get("action", "")), "target": target, "status": String(task.get("status", ""))}
