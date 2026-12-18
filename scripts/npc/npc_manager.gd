class_name NpcManager
extends Node3D
## Owns villagers: spawning, stable identifiers, the active registry, debugging,
## safe removal and persistence.
##
## The manager is independent of rendering: villagers exist and navigate from
## authoritative [VoxelWorld] data even if a chunk's mesh were not visible, which
## keeps the door open for future chunk streaming. It never touches the
## developer console.

signal npc_spawned(npc_id: String)
signal npc_removed(npc_id: String)
signal npc_state_changed(npc_id: String, state: int)
signal villager_died(villager: Villager, details: Dictionary)

const VILLAGER_SCENE := preload("res://scenes/villager.tscn")
const NPC_BODY_SIZE := Villager.BODY_SIZE
const DEFAULT_MAX_NPCS := 8
const SPAWN_RADIUS := 6
const SPAWN_VERTICAL := 6
const MIN_NPC_SEPARATION := 1.1
const DEBUG_INTERVAL := 0.25

var world: VoxelWorld = null
var player: Player = null
var npcs: Array[Villager] = []
## Structured session event stream and deterministic speech/perception layer.
var events := WorldEventBus.new()
var social := SocialPipeline.new()
## Optional external-AI decision layer. Every villager starts deterministic.
var llm: LlmVillagerService = null
var debug_enabled := false
var max_npcs := DEFAULT_MAX_NPCS

var _next_id := 1
var _debug_mesh: MeshInstance3D = null
var _debug_timer := 0.0

func setup(p_world: VoxelWorld, p_player: Player = null) -> void:
	world = p_world
	player = p_player
	if world == null:
		return
	events.setup(world.clock)
	social.setup(self, events, world.clock)
	if llm == null:
		llm = LlmVillagerService.new()
		llm.name = "LlmService"
		add_child(llm)
	llm.setup(self)
	if world.block_changed.is_connected(_on_block_changed):
		world.block_changed.disconnect(_on_block_changed)
	world.block_changed.connect(_on_block_changed)

func _on_block_changed(world_pos: Vector3i, _block_id: int) -> void:
	for villager: Villager in npcs:
		if is_instance_valid(villager) and not villager.is_dead:
			villager.notify_block_changed(world_pos)

# ---------------------------------------------------------------------------
# Spawning
# ---------------------------------------------------------------------------

## Spawns Ada, Milo and Tess around the world spawn.
func spawn_default_villagers() -> void:
	var offsets := [Vector3(2.6, 0.0, 1.6), Vector3(-2.4, 0.0, 2.2), Vector3(0.8, 0.0, -2.8)]
	var entries := NpcDefinition.default_entries()
	for index in range(entries.size()):
		if npcs.size() >= max_npcs:
			break
		var near: Vector3 = world.spawn_position + offsets[index] if world != null else Vector3.ZERO
		_spawn_entry(entries[index], near)

## Adds one villager from a definition-like dictionary near [param near_position].
## Returns the new Villager or null (limit reached / no safe ground).
func spawn_villager(entry: Dictionary, near_position: Vector3) -> Villager:
	return _spawn_entry(entry, near_position)

## Console-friendly spawn fills the first vacant extra identity.
## Returns {ok, villager, error}.
func spawn_extra(near_position: Vector3) -> Dictionary:
	if world == null:
		return {"ok": false, "villager": null, "error": "no world is loaded"}
	if npcs.size() >= max_npcs:
		return {
			"ok": false, "villager": null,
			"error": "villager limit reached (%d)" % max_npcs,
		}
	var index := 4
	while index <= 8 and get_by_id("vlg_%d" % index) != null:
		index += 1
	if index > 8:
		return {"ok": false, "villager": null, "error": "all five extra identities are present"}
	var entry := {
		"id": "vlg_%d" % index,
		"name": NpcDefinition.extra_name(index - 1),
		"appearance": NpcDefinition.random_appearance(index * 37 + world.world_seed),
		"greeting": "Hello. I just arrived; the paths here take some getting used to.",
		"responses": ["Lovely place, isn't it?"],
	}
	var villager := _spawn_entry(entry, near_position)
	if villager == null:
		return {"ok": false, "villager": null, "error": "no safe ground was found nearby"}
	return {"ok": true, "villager": villager, "error": ""}

func _spawn_entry(entry: Dictionary, near_position: Vector3) -> Villager:
	if world == null or npcs.size() >= max_npcs:
		return null
	var spot := _find_spawn_spot(near_position)
	if not is_finite(spot.x):
		return null

	var preferred := NpcDefinition.canonical_id(String(entry.get("id", "")).strip_edges())
	var npc_id := _unique_id(preferred if preferred != "" else _allocate_id())
	var name_value := String(entry.get("name", "Villager")).strip_edges()
	if npc_id == "vlg_8" and name_value == "Fern":
		name_value = "Leo"
	if name_value.is_empty():
		name_value = "Villager"
	var appearance := NpcDefinition.sanitize_appearance(entry.get("appearance", {}))
	var seed_value := absi(hash(NpcDefinition.seed_id(npc_id))) ^ int(world.world_seed)
	if llm != null:
		llm.forget_actor(npc_id)

	var villager: Villager = VILLAGER_SCENE.instantiate()
	villager.name = "Villager_" + npc_id
	villager.position = spot
	add_child(villager)
	villager.setup(world, npc_id, name_value, appearance, seed_value, VoxelNavigation.cell_of(spot))
	villager.set_controller(VillageController.new())

	var lines: Array = []
	var greeting := String(entry.get("greeting", "")).strip_edges()
	if greeting == "":
		greeting = "Hello, I'm %s." % name_value
	lines.append(greeting)
	var responses: Variant = entry.get("responses", [])
	if typeof(responses) == TYPE_ARRAY:
		for line: Variant in responses:
			lines.append(String(line))
	if lines.size() == 1:
		lines.append("Good weather for a walk.")
	villager.set_dialogue_lines(lines)

	villager.state_changed.connect(_on_villager_state_changed)
	villager.path_failed.connect(_on_villager_path_failed)
	villager.tasks.started.connect(_on_villager_task_started.bind(villager))
	villager.tasks.finished.connect(_on_villager_task_finished.bind(villager))
	villager.tasks.rest.sleeping_changed.connect(_on_villager_sleeping_changed.bind(villager))
	npcs.append(villager)
	villager.set_debug_visible(debug_enabled)
	npc_spawned.emit(npc_id)
	return villager

func _find_spawn_spot(near_position: Vector3) -> Vector3:
	if world == null:
		return Vector3.INF
	# Try the requested spot, then a ring of nearby offsets, skipping positions
	# that would place villagers inside each other.
	var offsets := [
		Vector3.ZERO, Vector3(1.4, 0.0, 0.0), Vector3(-1.4, 0.0, 0.0),
		Vector3(0.0, 0.0, 1.4), Vector3(0.0, 0.0, -1.4),
		Vector3(2.4, 0.0, 2.4), Vector3(-2.4, 0.0, -2.4),
		Vector3(2.4, 0.0, -2.4), Vector3(-2.4, 0.0, 2.4),
	]
	for offset: Vector3 in offsets:
		var candidate := near_position + offset
		var result := PlayerSafety.find_safe_position(
			world, candidate, NPC_BODY_SIZE, SPAWN_RADIUS, SPAWN_VERTICAL
		)
		if not bool(result["ok"]):
			continue
		var spot: Vector3 = result["position"]
		if _is_clear_of_npcs(spot):
			return spot
	return Vector3.INF

func _is_clear_of_npcs(spot: Vector3) -> bool:
	for villager: Villager in npcs:
		if not is_instance_valid(villager) or villager.is_dead:
			continue
		if Vector2(villager.position.x - spot.x, villager.position.z - spot.z).length() < MIN_NPC_SEPARATION:
			return false
	return true

func _allocate_id() -> String:
	var npc_id := "vlg_%d" % _next_id
	_next_id += 1
	return npc_id

func _unique_id(preferred: String) -> String:
	if preferred in ["", SocialPipeline.PLAYER_ID] or get_by_id(preferred) != null:
		return _allocate_id()
	var parts := preferred.split("_")
	if parts.size() == 2 and parts[0] == "vlg" and parts[1].is_valid_int():
		_next_id = maxi(_next_id, int(parts[1]) + 1)
	return preferred

# ---------------------------------------------------------------------------
# Registry
# ---------------------------------------------------------------------------

func get_by_id(npc_id: String) -> Villager:
	npc_id = NpcDefinition.canonical_id(npc_id)
	for villager: Villager in npcs:
		if is_instance_valid(villager) and villager.npc_id == npc_id:
			return villager
	return null

func find_nearest(position: Vector3, max_distance: float) -> Villager:
	var best: Villager = null
	var best_distance := max_distance
	for villager: Villager in npcs:
		if not is_instance_valid(villager) or villager.is_dead:
			continue
		var distance := villager.get_world_position().distance_to(position)
		if distance <= best_distance:
			best_distance = distance
			best = villager
	return best

func get_count() -> int:
	var count := 0
	for villager: Villager in npcs:
		if is_instance_valid(villager) and not villager.is_dead:
			count += 1
	return count

func kill_villager(villager: Villager, cause := "dehydration") -> bool:
	if villager == null or not is_instance_valid(villager) or villager.is_dead:
		return false
	villager.is_dead = true
	villager.death_cause = cause
	var controller_mode := "llm" if llm != null and llm.is_llm_controlled(villager.npc_id) else "deterministic"
	villager.death_controller_mode = controller_mode
	villager.death_started_minutes = world.clock.total_minutes
	villager.death_expires_minutes = villager.death_started_minutes + 360.0
	villager.velocity = Vector3.ZERO
	villager.stop_moving()
	villager.tasks.cancel_all(villager)
	villager.tasks._reset_execution()
	villager.tasks.rest.reset(villager)
	if villager.model != null:
		villager.model.set_dead()
	if llm != null:
		llm.forget_actor(villager.npc_id)
	social.forget_actor(villager.npc_id)
	villager.controller = null
	if world != null:
		world.settlements.unassign(villager.npc_id)
		_drop_inventory(villager)
	var position := villager.get_world_position()
	var details := {
		"cause": cause,
		"controller_mode": controller_mode,
		"position": [position.x, position.y, position.z],
		"sim_day": floori(world.clock.total_minutes / SimulationClock.DAY_MINUTES) + 1,
		"sim_minute": posmod(floori(world.clock.total_minutes), SimulationClock.DAY_MINUTES),
		"sim_minute_exact": world.clock.total_minutes,
	}
	villager_died.emit(villager, details)
	return true

func advance_dead_bodies() -> void:
	if world == null:
		return
	var expired: Array[String] = []
	for villager: Villager in npcs:
		if is_instance_valid(villager) and villager.is_dead and world.clock.total_minutes >= villager.death_expires_minutes:
			expired.append(villager.npc_id)
	for npc_id: String in expired:
		remove_npc(npc_id)

func _drop_inventory(villager: Villager) -> void:
	if world == null:
		return
	var entries := villager.survival.inventory.stacks()
	var origin := VoxelNavigation.cell_of(villager.get_world_position()) + Vector3i.UP
	for stack: Dictionary in entries:
		var item := String(stack.get("item", ""))
		var count := int(stack.get("count", 0))
		if item == "" or count <= 0:
			continue
		var placed := false
		for y_offset in range(0, 3):
			for x_offset in range(-2, 3):
				for z_offset in range(-2, 3):
					var candidate := origin + Vector3i(x_offset, y_offset, z_offset)
					if not world.is_inside(candidate) or (world.get_block(candidate) != Blocks.AIR and not Blocks.is_water(world.get_block(candidate))):
						continue
					var landing := world.drop_landing(candidate, item)
					if world.drops.has(landing):
						continue
					if item in ["lit_torch", "used_torch", "spent_torch"] and stack.has("burn_remaining"):
						placed = world.spawn_torch_drop(landing, item, float(stack.burn_remaining))
					else:
						world.spawn_drop(landing, item, count)
						placed = true
					break
				if placed:
					break
			if placed:
				break
		if not placed:
			push_warning("Could not place death loot for %s (%s × %d)." % [villager.npc_id, item, count])
	var empty: Array[Dictionary] = []
	for _index in range(villager.survival.inventory.capacity):
		empty.append({})
	villager.survival.inventory.restore_snapshot(empty)

func remove_npc(npc_id: String) -> bool:
	npc_id = NpcDefinition.canonical_id(npc_id)
	var villager := get_by_id(npc_id)
	if villager == null:
		return false
	if llm != null:
		llm.forget_actor(npc_id)
	if world != null:
		world.settlements.unassign(npc_id)
	social.forget_actor(npc_id)
	npcs.erase(villager)
	if villager.is_inside_tree():
		villager.queue_free()
	else:
		villager.free()
	npc_removed.emit(npc_id)
	return true

func clear_npcs() -> void:
	# A save load replaces VoxelWorld.clock; rebind before clearing history so
	# later speech and needs use the restored timeline.
	if world != null:
		events.clock = world.clock
		social.clock = world.clock
	events.clear()
	social.reset()
	if llm != null:
		llm.reset_session()
	for villager: Villager in npcs:
		if not is_instance_valid(villager):
			continue
		if villager.is_inside_tree():
			villager.queue_free()
		else:
			villager.free()
	npcs.clear()

func _on_villager_state_changed(npc_id: String, state: int) -> void:
	npc_state_changed.emit(npc_id, state)
	if debug_enabled:
		_update_debug_mesh()

func _on_villager_path_failed(npc_id: String, _reason: String) -> void:
	if debug_enabled:
		_update_debug_mesh()
	npc_state_changed.emit(npc_id, Villager.STATE_BLOCKED)

# ---------------------------------------------------------------------------
# Speech and social integration
# ---------------------------------------------------------------------------

func speech_actor(actor_id: String) -> Node3D:
	if actor_id == SocialPipeline.PLAYER_ID:
		return player if is_instance_valid(player) else null
	var villager := get_by_id(actor_id)
	return villager if villager != null and not villager.is_dead else null

## Validated public speech API. Returns {ok, error, event, heard_by}. Speech is
## data only and never changes the speaker's task or movement.
func speak(actor_id: String, text: Variant, target_id := "") -> Dictionary:
	actor_id = NpcDefinition.canonical_id(actor_id)
	target_id = NpcDefinition.canonical_id(target_id)
	var speaker := get_by_id(actor_id)
	if speaker != null and speaker.is_dead:
		return {"ok": false, "error": "A dead villager cannot speak."}
	var target := get_by_id(target_id)
	if target != null and target.is_dead:
		return {"ok": false, "error": "That villager is dead."}
	return social.speak(actor_id, text, target_id)

## The only path through which a planner may respond, suspend or resume.
func request_social_action(actor_id: String, action: String, event_id := "") -> Dictionary:
	return social.request_action(actor_id, action, event_id)

func get_social_context(actor_id: String) -> Dictionary:
	return social.get_context(actor_id)

func _on_villager_task_started(task: Dictionary, villager: Villager) -> void:
	if villager == null or villager.is_dead:
		return
	social.publish_task_started(villager, task)
	if llm != null:
		llm.on_task_started(villager, task)

func _on_villager_task_finished(result: Dictionary, villager: Villager) -> void:
	if villager == null or villager.is_dead:
		return
	social.publish_task_finished(villager, result)
	if llm != null:
		llm.on_task_finished(villager, result)

## Exposed to the console and the pause-menu AI page.
func set_controller_mode(npc_id: String, mode: String) -> Dictionary:
	var villager := get_by_id(npc_id)
	if villager == null:
		return {"ok": false, "error": "Unknown villager ID. Use npcs to list IDs."}
	if villager.is_dead:
		return {"ok": false, "error": "Dead villagers cannot be assigned a controller."}
	if llm == null:
		return {"ok": false, "error": "The LLM service is unavailable."}
	return llm.set_controller_mode(villager, mode)

func apply_ai_settings(settings: GameSettings) -> void:
	if llm != null:
		llm.apply_settings(settings)

func _on_villager_sleeping_changed(sleeping: bool, villager: Villager) -> void:
	if villager == null or not is_instance_valid(villager) or villager.is_dead:
		return
	var activity := "sleeping" if sleeping else "awake"
	var message := "%s went to sleep." % villager.display_name if sleeping else "%s woke up." % villager.display_name
	events.publish(WorldEvent.TYPE_STATUS, villager.npc_id, "", message, 0.5, {"status": activity})

# ---------------------------------------------------------------------------
# Persistence
# ---------------------------------------------------------------------------

func to_save_array() -> Array:
	var entries: Array = []
	for villager: Villager in npcs:
		if is_instance_valid(villager):
			entries.append(villager.to_save_entry())
	return entries

## Restores villagers from a save payload. An absent or empty list (legacy saves
## from before Milestone 2) spawns the three default villagers instead.
func apply_save_array(entries: Array, default_if_empty := true) -> String:
	var error := SaveManager.validate_npcs(entries)
	if error != "":
		return error
	max_npcs = maxi(max_npcs, entries.size())
	clear_npcs()
	_next_id = 1
	if entries.is_empty():
		if default_if_empty:
			spawn_default_villagers()
		return ""

	var spawned := 0
	for raw: Variant in entries:
		if npcs.size() >= max_npcs:
			break
		if typeof(raw) != TYPE_DICTIONARY:
			continue
		var entry: Dictionary = raw
		var position := _entry_position(entry)
		var name_value := String(entry.get("name", "Villager")).strip_edges()
		var data := {
			"id": String(entry.get("id", "")),
			"name": name_value if name_value != "" else "Villager",
			"appearance": entry.get("appearance", {}),
			"greeting": "Hello again. It is good to see a familiar face.",
			"responses": ["The village looks the same as when I left it."],
		}
		var villager := _spawn_entry(data, position)
		if villager == null:
			# The saved cell may have been buried or built over; fall back to the
			# world spawn rather than dropping the villager silently.
			villager = _spawn_entry(data, world.spawn_position)
		if villager != null:
			if entry.has("survival"):
				villager.survival.restore(entry.survival)
			if entry.has("tasks"):
				villager.tasks.restore(entry.tasks)
			if entry.has("resource_memory"):
				villager.memory.restore(entry.resource_memory)
			if bool(entry.get("is_dead", false)):
				_restore_dead_state(villager, entry)
			spawned += 1

	advance_dead_bodies()
	if spawned == 0:
		spawn_default_villagers()
	return ""

func _restore_dead_state(villager: Villager, entry: Dictionary) -> void:
	villager.is_dead = true
	villager.death_cause = String(entry.get("death_cause", "dehydration"))
	villager.death_controller_mode = String(entry.get("death_controller_mode", "deterministic"))
	villager.death_started_minutes = float(entry.get("death_started_minutes", world.clock.total_minutes))
	villager.death_expires_minutes = float(entry.get("death_expires_minutes", villager.death_started_minutes + 360.0))
	villager.stop_moving()
	villager.tasks.current = {}
	villager.tasks.suspended = {}
	villager.tasks._reset_execution()
	villager.tasks.rest.reset(villager)
	if villager.model != null:
		villager.model.set_dead()
	if llm != null:
		llm.forget_actor(villager.npc_id)
	villager.controller = null
	world.settlements.unassign(villager.npc_id)
	social.forget_actor(villager.npc_id)

func _entry_position(entry: Dictionary) -> Vector3:
	if world == null:
		return Vector3.ZERO
	var values: Variant = entry.get("position", null)
	if typeof(values) != TYPE_ARRAY or (values as Array).size() < 3:
		return world.spawn_position
	var array: Array = values
	for value: Variant in array:
		if typeof(value) != TYPE_FLOAT and typeof(value) != TYPE_INT:
			return world.spawn_position
	var position := Vector3(float(array[0]), float(array[1]), float(array[2]))
	if not (is_finite(position.x) and is_finite(position.y) and is_finite(position.z)):
		return world.spawn_position
	return position

# ---------------------------------------------------------------------------
# Debugging
# ---------------------------------------------------------------------------

func set_debug(enabled: bool) -> void:
	debug_enabled = enabled
	for villager: Villager in npcs:
		if is_instance_valid(villager):
			villager.set_debug_visible(enabled)
	if _debug_mesh != null:
		_debug_mesh.visible = enabled
	if enabled:
		_update_debug_mesh()

func list_report() -> String:
	if npcs.is_empty():
		return "No villagers are active."
	var lines: Array[String] = ["Villagers (%d/%d):" % [npcs.size(), max_npcs]]
	for villager: Villager in npcs:
		if not is_instance_valid(villager):
			continue
		var position := villager.position
		lines.append("  %-12s %-6s state=%-11s pos=(%.1f, %.1f, %.1f)" % [
			villager.npc_id, villager.display_name, "dead" if villager.is_dead else villager.get_state_name(),
			position.x, position.y, position.z,
		])
	return "\n".join(lines)

func info_report(npc_id: String) -> String:
	var villager := get_by_id(npc_id)
	if villager == null:
		return "Error: no villager with id \"%s\" (try npcs)" % npc_id
	var info := villager.get_debug_info()
	var destination: Vector3i = info["destination"]
	var position: Vector3 = info["position"]
	var search := search_diagnostics(villager)
	var knowledge := ""
	if villager.world != null:
		var settlement_id: String = villager.world.settlement_knowledge.directory_id(villager.npc_id, villager.world.settlements)
		knowledge = "\nSettlement knowledge: " + JSON.stringify(villager.world.settlement_knowledge.diagnostics(settlement_id))
	return (
		"ID: %s   Name: %s   State: %s   Controller: %s\n"
		+ "Position: %.2f, %.2f, %.2f   Destination: %d, %d, %d\n"
		+ "Path: %d remaining, valid=%s, replans=%d\n"
		+ "Last failure: %s\nTask: %s\nLast result: %s\nLast need: %s\nNeeds: %s\nBag: %s\nRest: %s\nResources: %s\nFailures: %s"
	) % [
		info["id"], info["name"], info["state"], info["controller"],
		position.x, position.y, position.z,
		destination.x, destination.y, destination.z,
		int(info["path_length"]) - int(info["path_index"]),
		str(info["path_valid"]), int(info["replans"]),
		String(info["last_failure"]) if String(info["last_failure"]) != "" else "(none)",
		JSON.stringify(villager.tasks.current), JSON.stringify(villager.tasks.last_result),
		JSON.stringify(villager.tasks.last_need_result),
		JSON.stringify(villager.survival.needs), JSON.stringify(villager.survival.inventory.stacks()),
		JSON.stringify(info.rest), JSON.stringify(info.resource_memory), JSON.stringify(info.failures),
	] + "\nNavigation: " + JSON.stringify(info.navigation) + search + knowledge

## Compact one-line summary of the most recent resource search, appended to
## npc_info. The full diagnostics (area completion, truncation flags, rejection)
## stay in Last result; this line makes the budget that was hit obvious.
func search_diagnostics(villager: Villager) -> String:
	if villager == null or villager.tasks == null:
		return ""
	var last: Dictionary = villager.tasks.last_result
	if villager.tasks._search != null:
		return "\nActive search: " + JSON.stringify(villager.tasks._search.diagnostics())
	var diagnostics: Dictionary = last.get("diagnostics", {})
	if diagnostics.is_empty() or not diagnostics.has("code"):
		return ""
	return "\nLast search: %s · resource=%s candidates=%d valid_stands=%d path_probes=%d/%d cells=%d area_complete=%s budget_exhausted=%s" % [
		String(diagnostics.get("code", "")), int(diagnostics.get("resource", 0)),
		int(diagnostics.get("candidates", 0)), int(diagnostics.get("valid_stands", 0)),
		int(diagnostics.get("path_probes", 0)), ResourceSearch.MAX_PATH_PROBES,
		int(diagnostics.get("cells", 0)),
		str(diagnostics.get("area_complete", false)), str(diagnostics.get("budget_exhausted", false)),
	]

func _process(delta: float) -> void:
	if not debug_enabled:
		return
	_debug_timer += delta
	if _debug_timer >= DEBUG_INTERVAL:
		_debug_timer = 0.0
		_update_debug_mesh()

func _update_debug_mesh() -> void:
	if not debug_enabled or not is_inside_tree():
		return
	if _debug_mesh == null or not is_instance_valid(_debug_mesh):
		_debug_mesh = MeshInstance3D.new()
		_debug_mesh.name = "NpcDebugLines"
		_debug_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var material := StandardMaterial3D.new()
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		material.vertex_color_use_as_albedo = true
		material.no_depth_test = true
		material.disable_receive_shadows = true
		_debug_mesh.material_override = material
		add_child(_debug_mesh)

	var immediate: ImmediateMesh
	for villager: Villager in npcs:
		if not is_instance_valid(villager) or villager.state != Villager.STATE_WANDERING:
			continue
		if immediate == null:
			immediate = ImmediateMesh.new()
			immediate.surface_begin(Mesh.PRIMITIVE_LINES)
		var info := villager.get_debug_info()
		var color := _state_color(int(info["state"]))
		var previous := villager.global_position + Vector3(0.0, 0.15, 0.0)
		for cell: Vector3i in villager.get_remaining_path():
			var point := VoxelNavigation.center_of(cell) + Vector3(0.0, 0.15, 0.0)
			immediate.surface_set_color(color)
			immediate.surface_add_vertex(previous)
			immediate.surface_add_vertex(point)
			previous = point
		var marker := VoxelNavigation.center_of(villager.destination) + Vector3(0.0, 0.2, 0.0)
		immediate.surface_set_color(color)
		for offset: Vector3 in [Vector3(0.4, 0, 0), Vector3(0, 0, 0.4)]:
			immediate.surface_add_vertex(marker - offset)
			immediate.surface_add_vertex(marker + offset)
	if immediate != null:
		immediate.surface_end()
	_debug_mesh.mesh = immediate
	_debug_mesh.visible = immediate != null

func _state_color(state: int) -> Color:
	match state:
		Villager.STATE_WANDERING:
			return Color(0.4, 1.0, 0.5)
		Villager.STATE_BLOCKED:
			return Color(1.0, 0.4, 0.3)
		Villager.STATE_INTERACTING:
			return Color(0.45, 0.75, 1.0)
		_:
			return Color(0.85, 0.85, 0.85)
