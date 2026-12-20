class_name VillagerTasks
extends RefCounted
## Data-only intentions, one active job and at most one suspended job. Movement,
## resource ownership and action timing are always checked locally.

signal started(task: Dictionary)
signal finished(result: Dictionary)
## Presentation event raised at the moments a villager visibly works. The
## session audio director is the only consumer; task state is untouched.
signal work_sound(key: String, position: Vector3, gain: float)

const RESOURCES := {"wood": Blocks.WOOD, "stone": Blocks.STONE, "food": Blocks.BERRY_BUSH,
	"wheat_seed": Blocks.TALL_GRASS, "carrot": Blocks.WILD_CARROT,
	"potato": Blocks.WILD_POTATO, "tomato": Blocks.WILD_TOMATO,
	"apple": Blocks.NATURAL_FERN, "melon": Blocks.MELON, "coconut": Blocks.NATURAL_PALM,
	"melon_slice": Blocks.MELON, "melon_seeds": Blocks.MELON,
	"carrot_seeds": Blocks.WILD_CARROT, "potato_seeds": Blocks.WILD_POTATO,
	"tomato_seeds": Blocks.WILD_TOMATO, "tomato_seed": Blocks.WILD_TOMATO}
const TIMEOUT := 90.0
const ROUTE_TIMEOUT_MARGIN := 30.0
const ROUTE_TIMEOUT_PER_CELL := 1.5
const MAX_ROUTE_TIMEOUT := 360.0
const MAX_RETRIES := 2
## A villager only walks to a furnace it can actually see in its local world.
const STATION_SEARCH_RADIUS := 24.0
const NEED_COOLDOWN := 30.0
## Bounded remembered-candidate attempts before an ordinary discovery search.
const MAX_MEMORY_ATTEMPTS := 4
const NEED_SEARCH_AREA_SIZE := 96
const FOOD_NO_SOURCE_BACKOFF_MINUTES := 720.0
const FOOD_SEARCH_TIMEOUT_BACKOFF_MINUTES := 120.0
## Ordered wild-food discovery used by an empty-handed maintenance eat task.
const FOOD_FALLBACK_BLOCKS := [
	Blocks.BUSH, Blocks.NATURAL_PALM, Blocks.MELON, Blocks.NATURAL_FERN,
	Blocks.WILD_CARROT, Blocks.WILD_POTATO, Blocks.WILD_TOMATO,
]
const WATER_SEARCH_BACKOFF_MINUTES := 480.0
const WATER_APPROACH_TIMEOUT_BACKOFF_MINUTES := 120.0
const NPC_TRADE_RANGE := 2.6
## Preventive thresholds are provisional until Phase 3 balancing. They only
## start an action that is already possible (carried food or a known/empty
## flask); no nutrition, drain or duration value changes.
const PREVENTIVE_SATIETY := 45.0
const PREVENTIVE_HYDRATION := 60.0
var low_threshold := 35.0
var critical_threshold := SurvivalState.CRITICAL_RESERVE
var recovered_threshold := 65.0
var preventive_threshold := PREVENTIVE_SATIETY
var current: Dictionary = {}
var suspended: Dictionary = {}
## True while a developer drives this villager manually. Autonomous need
## interruptions are suspended so they cannot replace the requested action;
## every explicitly requested action still runs through this same executor.
var manual_control := false
var last_result: Dictionary = {}
var last_need_result: Dictionary = {}
var last_rest_result: Dictionary = {}
var rest := VillagerRest.new()
var farming := VillagerFarming.new()

var _phase := ""
var _station_rejected := {}
var _station_goal := Vector3i.ZERO
var _trade_target_cell := Vector3i(-1, -1, -1)
var _search: ResourceSearch
var _work := HarvestAction.new()
var _craft := CraftAction.new()
var _target := Vector3i.ZERO
var _skip := {}
var _station_cell := ProcessingStations.NO_CELL
var _station_phase := ""
var _diagnostics := {}
var _need_latched := {}
var _cooldowns := {}
var _social_suspended := false
var _memory_candidates: Array[Dictionary] = []
var _memory_index := 0
var _memory_attempted := 0
var _memory_active := false
var _memory_exhausted := false
var _memory_last := Vector3i.ZERO
var _target_stand := Vector3i.ZERO
var _task_origin := Vector3i.ZERO
var _task_resource := ""
var _task_sequence := 0
## Session-only high-level need/work intention retained across prerequisite tasks.
var active_objective := {"kind": "none", "phase": "resolve_prereq", "target_pos": Vector3i.ZERO,
	"target_id": "", "started_at": 0.0, "attempt_sig": "", "failure_count": 0}
## A failed need can be temporarily displaced by the other survival need. Keep
## its unchanged-state suppression signature until that need's context changes.
var _need_suppressed_signatures := {}
## Area-scoped discovery backoff for conclusive food absence and inconclusive
## water searches. Knowledge, crop maturity, relocation or expiry reopens it.
var _area_need_suppressions := {}
## A valid water source can still be a poor approach from one actor's current
## position. Skip that source briefly after an approach deadline, then retry.
var _timed_out_water_sources := {}
var _food_fallback_index := 0
var _food_search_timeout_backoffs: Dictionary = {}
## Lightweight counters consumed by benchmark-only instrumentation. These do
## not alter task selection or execution and remain bounded scalar values.
var memory_metrics := {
	"eligible_requests": 0,
	"personal_attempts": 0,
	"settlement_attempts": 0,
	"candidates_evaluated": 0,
	"candidates_rejected": 0,
	"stale_rejected": 0,
	"stale_removed": 0,
	"stale_changed": 0,
	"stale_placed": 0,
	"inaccessible": 0,
	"remembered_routes": 0,
	"remembered_route_resolutions": 0,
	"remembered_interactions": 0,
	"ordinary_fallbacks": 0,
	"discovery_avoided": 0,
}

func phase3_metrics() -> Dictionary:
	return memory_metrics.duplicate(true)

func work_position() -> Vector3:
	return Vector3(farming.soil + Vector3i.UP if farming.working else _target) + Vector3.ONE * 0.5

func visual_activity() -> String:
	if current.is_empty() or current.status != "running" or _social_suspended:
		return ""
	if farming.working:
		return current.request.action
	if _work.active and _phase == "working":
		if current.request.action == "fill_bucket":
			return "water"
		return current.request.get("resource", "food")
	if current.request.action in ["eat", "drink"]:
		return current.request.action
	if current.request.action == "rest" and rest.phase == "grounded":
		return "rest"
	return ""

func energy_surcharge(npc: Villager) -> float:
	if _work.active or farming.working:
		return SurvivalState.WORKING_ENERGY_PER_HOUR
	var motion := npc.get_real_velocity()
	return SurvivalState.MOVING_ENERGY_PER_HOUR if Vector2(motion.x, motion.z).length_squared() > 0.01 else 0.0

func rest_context(npc: Villager) -> Dictionary:
	var places := []
	var origin := npc.get_cell()
	for cell: Vector3i in npc.world.beds.entries:
		if (cell - origin).length_squared() <= VillagerRest.SEARCH_RADIUS * VillagerRest.SEARCH_RADIUS:
			places.append({"position": VillagerRest.coordinates(cell), "available": npc.world.beds.owner(cell) == null})
	var energy: float = npc.survival.needs.energy
	var routine := DailyRoutine.phase(npc.world.clock, npc.npc_id)
	var request: Dictionary = current.get("request", {})
	var eligible: bool = request.get("action", "") == "rest" or energy <= low_threshold or (current.is_empty() and DailyRoutine.prefers_sleep(routine, energy))
	return {
		"energy": energy,
		"energy_threshold": low_threshold,
		"rest_eligible": eligible,
		"discovery_state": "not_needed" if not eligible and rest.phase == "" else ("not_searched" if rest.phase == "" else rest.phase),
		"search_radius": VillagerRest.SEARCH_RADIUS,
		"search_origin": VillagerRest.coordinates(rest.search_origin if rest.search_origin != BedSites.NONE else origin),
		"routine_phase": routine,
		"need_priority": current.request.action if current.get("maintenance", false) else "",
		"rest_phase": rest.phase,
		"recovery_per_hour": rest.recovery_rate(npc),
		"slept_hours": rest.slept_minutes / 60.0,
		"preferred_bed": VillagerRest.coordinates(rest.preferred),
		"reserved_bed": VillagerRest.coordinates(rest.reserved),
		"known_beds": places,
		"bed_rejection": rest.rejection,
		"last_rest_result": last_rest_result.duplicate(true),
		"interrupted_job": suspended.duplicate(true),
	}

static func validate_request(raw: Variant) -> String:
	if not raw is Dictionary or not raw.get("action") is String:
		return "Invalid task."
	var allowed := ["action"]
	match raw.action:
		"gather":
			allowed.append_array(["resource", "quantity"])
			if not RESOURCES.has(raw.get("resource")) or not Items.whole(raw.get("quantity", 1), 1, 32):
				return "Invalid resource or quantity."
		"craft":
			allowed.append_array(["recipe", "quantity"])
			if not Recipes.DEFINITIONS.has(raw.get("recipe")) or not Items.whole(raw.get("quantity", 1), 1, Recipes.MAX_BATCH):
				return "Invalid recipe or batch count."
		"move", "till", "plant", "water", "harvest":
			var key := "destination" if raw.action == "move" else "soil"
			allowed.append(key)
			var coords: Variant = raw.get(key)
			if not coords is Array or coords.size() != 3:
				return "Expected three coordinates for " + key + "."
			for axis: Variant in coords:
				if not Items.whole(axis, 0, 65535):
					return "Invalid coordinate."
			if raw.action == "plant":
				allowed.append("crop")
				if not Crops.TYPES.has(raw.get("crop")):
					return "Unknown crop."
		"place_campfire":
			allowed.append("cell")
			var coords: Variant = raw.get("cell")
			if not coords is Array or coords.size() != 3:
				return "Expected three coordinates for campfire cell."
			for axis: Variant in coords:
				if not Items.whole(axis, 0, 65535):
					return "Invalid campfire coordinate."
		"tend_furnace":
			allowed.append_array(["station", "recipe"])
			if raw.has("station"):
				var coords: Variant = raw.station
				if not coords is Array or coords.size() != 3:
					return "Expected three coordinates for station."
				for axis: Variant in coords:
					if not Items.whole(axis, 0, 65535):
						return "Invalid station coordinate."
			if raw.has("recipe") and (not raw.recipe is String or not ProcessingRecipes.supports_station(String(raw.recipe), ProcessingRecipes.STATION_FURNACE)):
				return "Unknown furnace recipe."
		"tend_campfire":
			allowed.append_array(["fire", "recipe"])
			if raw.has("fire"):
				var coords: Variant = raw.fire
				if not coords is Array or coords.size() != 3:
					return "Expected three coordinates for fire."
				for axis: Variant in coords:
					if not Items.whole(axis, 0, 65535):
						return "Invalid fire coordinate."
			if raw.has("recipe") and (not raw.recipe is String or not ProcessingRecipes.supports_station(String(raw.recipe), ProcessingRecipes.STATION_CAMPFIRE)):
				return "Unknown campfire recipe."
		"return_home":
			pass
		"tend_hearth":
			allowed.append("fire")
			if raw.has("fire"):
				var coords: Variant = raw.fire
				if not coords is Array or coords.size() != 3:
					return "Expected three coordinates for fire."
				for axis: Variant in coords:
					if not Items.whole(axis, 0, 65535):
						return "Invalid fire coordinate."
		"drop_item":
			allowed.append_array(["item_id", "count", "reason"])
			if not Items.DEFINITIONS.has(raw.get("item_id", "")) or not Items.whole(raw.get("count", 1), 1, 32768):
				return "Choose a known item and positive whole count."
			if not raw.get("reason", "") is String or String(raw.get("reason", "")).length() > 160 or WorldEvent._has_control(String(raw.get("reason", ""))):
				return "The drop reason must be short plain text."
		"give_item":
			allowed.append_array(["target_villager", "item_id", "count", "requested_item", "trade_reason"])
			var target_id := String(raw.get("target_villager", "")).strip_edges()
			var item_id := String(raw.get("item_id", "")).strip_edges()
			var amount: Variant = raw.get("count", 1)
			var requested_item := String(raw.get("requested_item", "")).strip_edges()
			var trade_reason := String(raw.get("trade_reason", ""))
			if target_id == "" or target_id.length() > 32 or WorldEvent._has_control(target_id):
				return "Choose a nearby villager by ID."
			if not Items.DEFINITIONS.has(item_id) or not Items.whole(amount, 1, 32):
				return "Choose a known item and a count from 1 to 32."
			if requested_item != "" and (not Items.DEFINITIONS.has(requested_item) or requested_item == item_id):
				return "The requested trade item is invalid."
			if trade_reason.length() > 160 or WorldEvent._has_control(trade_reason):
				return "The trade reason must be short plain text."
		"assign_home":
			allowed.append("settlement")
			if raw.has("settlement"):
				if not raw.settlement is String or String(raw.settlement).strip_edges() == "":
					return "Invalid settlement id."
		"name_settlement":
			allowed.append_array(["settlement", "name"])
			if not raw.has("settlement") or not raw.has("name"):
				return "name_settlement needs a settlement id and a name."
			if not raw.settlement is String or String(raw.settlement).strip_edges() == "":
				return "Invalid settlement id."
			if not raw.name is String or String(raw.name).strip_edges() == "":
				return "Invalid settlement name."
		"eat", "drink", "rest", "fill_bucket":
			if raw.action == "fill_bucket" and raw.has("soil"):
				allowed.append("soil")
				var soil_coords: Variant = raw.soil
				if not soil_coords is Array or soil_coords.size() != 3:
					return "Expected three coordinates for soil."
				for axis: Variant in soil_coords:
					if not Items.whole(axis, 0, 65535):
						return "Invalid soil coordinate."
		_:
			return "Unknown task."
	for key: Variant in raw:
		if not allowed.has(key):
			return "Unknown task argument."
	return ""

static func failure_resource(request: Dictionary) -> String:
	var action := String(request.get("action", ""))
	match action:
		"drink", "fill_bucket":
			return "water"
		"eat":
			return "food"
		"gather":
			return String(request.get("resource", ""))
	return ""

func submit(npc: Villager, request: Variant) -> Dictionary:
	var error := validate_request(request)
	if error != "":
		return {"status": "failed", "reason": error}
	if request.action == "drop_item" and not npc.controller is LlmVillagerController:
		return {"status": "failed", "reason": "Item dropping must be directed by an LLM decision."}
	if request.action == "give_item":
		if not npc.controller is LlmVillagerController:
			return {"status": "failed", "reason": "NPC-to-NPC giving must be directed by an LLM decision."}
		var manager := npc.world.get_node_or_null("NpcManager") as NpcManager if npc.world != null else null
		var target: Villager = manager.get_by_id(String(request.target_villager)) if manager != null else null
		if target == null or target.is_dead or target == npc or target.world != npc.world:
			return {"status": "failed", "reason": "Choose another villager in this world."}
	if not current.is_empty():
		return {"status": "failed", "reason": "Villager is busy."}
	if FarmActions.ACTIONS.has(request.action):
		error = VillagerFarming.check(npc, request)
		if error != "":
			return {"status": "failed", "reason": error}
	_start(npc, request, false)
	if FarmActions.ACTIONS.has(request.action):
		farming.claim(npc, request)
	return {"status": "pending", "action": request.action}

func _start(npc: Villager, request: Dictionary, maintenance: bool) -> void:
	if request.action in FarmActions.ACTIONS and not maintenance:
		active_objective = {"kind": "farm", "phase": "acquire", "target_pos": VillagerFarming.soil_of(request),
			"target_id": "", "started_at": npc.world.clock.total_minutes, "attempt_sig": "", "failure_count": 0}
	elif request.action == "fill_bucket" and request.has("soil"):
		active_objective = {"kind": "farm", "phase": "resolve_prereq", "target_pos": VillagerFarming.soil_of(request),
			"target_id": "", "started_at": npc.world.clock.total_minutes, "attempt_sig": "", "failure_count": 0}
	npc.stop_moving()
	rest.reset(npc)
	_reset_execution()
	_task_sequence += 1
	_social_suspended = false
	current = {
		"request": request.duplicate(true), "status": "pending", "collected": 0,
		"remaining": TIMEOUT, "retries": 0, "maintenance": maintenance,
		"route_timeout_applied": false,
		"task_id": "%s:%d" % [npc.npc_id, _task_sequence],
	}
	if request.get("action", "") == "drink":
		_prime_timed_out_water_skips(npc)
	_task_origin = npc.get_cell()
	_task_resource = String(request.get("resource", request.get("action", "")))
	if request.get("action", "") == "drink":
		_task_resource = "water"
	started.emit(current.duplicate(true))

func cancel(npc: Villager) -> Dictionary:
	if current.is_empty():
		return {"status": "failed", "reason": "No active task."}
	if not suspended.is_empty():
		current = suspended
	suspended = {}
	_social_suspended = false
	return _finish(npc, "cancelled", "Cancelled by request.")

## Death ends both the active need task and any ordinary task it interrupted.
## Emit one terminal outcome for every started task before the actor is cleared.
func cancel_all(npc: Villager, reason := "Cancelled because the villager died.") -> Array[Dictionary]:
	var active := current.duplicate(true)
	var interrupted := suspended.duplicate(true)
	var results: Array[Dictionary] = []
	_social_suspended = false
	suspended = {}
	if not active.is_empty():
		current = active
		results.append(_finish(npc, "cancelled", reason))
	if not interrupted.is_empty():
		current = interrupted
		suspended = {}
		results.append(_finish(npc, "cancelled", reason))
	current = {}
	suspended = {}
	return results

func _emit_work_sound(key: String, npc: Villager, gain := 0.7) -> void:
	work_sound.emit(key, npc.get_world_position(), gain)

## Farming strokes map onto the same small effect vocabulary as player work:
## a soil/water thud, or a produce pickup tick.
static func farming_work_sound(action: String) -> String:
	match action:
		"harvest", "plant":
			return "pickup"
	return "impact"

func cancel_navigation() -> void:
	if _search != null:
		_search.cancel()
		_search = null

func _reset_execution() -> void:
	farming.release()
	_phase = ""
	_station_phase = ""
	_station_rejected.clear()
	_station_cell = ProcessingStations.NO_CELL
	_trade_target_cell = Vector3i(-1, -1, -1)
	_work.active = false
	_craft.active = false
	cancel_navigation()
	_skip.clear()
	_diagnostics.clear()
	_memory_candidates.clear()
	_memory_index = 0
	_memory_attempted = 0
	_memory_active = false
	_memory_exhausted = false
	_memory_last = Vector3i.ZERO
	_target_stand = Vector3i.ZERO
	_food_fallback_index = 0

func _finish(npc: Villager, status: String, reason := "") -> Dictionary:
	if status == "failed" and reason == "Task timed out." and current.get("request", {}).get("action", "") == "drink":
		_backoff_water_source(npc)
	if status == "failed" and reason == "Task timed out." and bool(current.get("maintenance", false)) \
		and current.get("request", {}).get("action", "") == "eat" and _search != null \
		and _search.status == "searching" and _food_fallback_index < FOOD_FALLBACK_BLOCKS.size():
		# A search deadline is not proof that a food source is absent. Temporarily
		# move this candidate behind the other food classes so each new eat task
		# does not restart the same truncated search from the beginning.
		var timed_out_block: int = FOOD_FALLBACK_BLOCKS[_food_fallback_index]
		_food_search_timeout_backoffs[timed_out_block] = npc.world.clock.total_minutes \
			+ FOOD_SEARCH_TIMEOUT_BACKOFF_MINUTES
	var failed_need_kind := String(active_objective.get("kind", "")) \
		if status == "failed" and active_objective.get("kind", "") in ["food", "water"] else ""
	var result: Dictionary = current.request.duplicate(true)
	result.status = status
	result.task_id = String(current.get("task_id", ""))
	if not _diagnostics.is_empty():
		result.diagnostics = _diagnostics.duplicate(true)
	if result.action == "gather":
		result.collected = current.collected
	if reason != "":
		result.reason = reason
	if result.action == "rest":
		last_rest_result = result.duplicate(true)
		if status == "completed":
			_need_latched.erase("energy")
	if active_objective.kind in ["food", "water"]:
		if status == "completed" and ((active_objective.kind == "food" and result.action == "eat") or (active_objective.kind == "water" and result.action == "drink")):
			_clear_objective()
		elif (active_objective.kind == "food" and npc.survival.meal_slot() >= 0) or (active_objective.kind == "water" and npc.survival.inventory.count("water") > 0):
			active_objective.phase = "execute"
		elif status == "failed":
			active_objective.failure_count += 1
			active_objective.attempt_sig = _objective_signature(npc, String(active_objective.kind))
			if active_objective.failure_count >= MAX_RETRIES + 1:
				_clear_objective()
	elif active_objective.kind == "farm" and result.action in FarmActions.ACTIONS:
		if status == "completed" or status == "failed":
			_clear_objective()
	if current.maintenance:
		last_need_result = result
		if status != "completed":
			_cooldowns[result.action] = NEED_COOLDOWN
		_record_area_need_suppression(npc, result)
	else:
		last_result = result
	_record_outcome(npc, result, status)
	if failed_need_kind != "":
		if status == "failed" and reason == "Task timed out.":
			# A route deadline is not evidence that the remembered source is bad.
			# Let the normal need cooldown retry other sources after the timed-out
			# coordinate's short backoff expires.
			_need_suppressed_signatures.erase(failed_need_kind)
			if active_objective.kind == failed_need_kind:
				active_objective.failure_count = 0
				active_objective.attempt_sig = ""
		else:
			var failure_signature := _objective_signature(npc, failed_need_kind)
			_need_suppressed_signatures[failed_need_kind] = failure_signature
			if active_objective.kind == failed_need_kind and active_objective.failure_count > 0:
				active_objective.attempt_sig = failure_signature
	npc.stop_moving()
	rest.reset(npc)
	_reset_execution()
	_social_suspended = false
	current = suspended
	suspended = {}
	if not current.is_empty():
		current.status = "pending"
	finished.emit(result.duplicate(true))
	return result

func _backoff_water_source(npc: Villager) -> void:
	if _target == Vector3i.ZERO or not Blocks.is_water(npc.world.get_block(_target)):
		return
	var now := npc.world.clock.total_minutes
	_timed_out_water_sources[_target] = now + WATER_APPROACH_TIMEOUT_BACKOFF_MINUTES
	npc.memory.mark_failure(_target, now)
	var settlement_id := npc.world.settlement_knowledge.directory_id(npc.npc_id, npc.world.settlements)
	if settlement_id != "":
		npc.world.settlement_knowledge.mark_failure(settlement_id, _target, now)

func _prime_timed_out_water_skips(npc: Villager) -> void:
	var now := npc.world.clock.total_minutes
	for cell_value: Variant in _timed_out_water_sources.keys():
		var cell: Vector3i = cell_value
		if now >= float(_timed_out_water_sources[cell]):
			_timed_out_water_sources.erase(cell)
		else:
			_skip[cell] = true

func _water_source_timed_out(cell: Vector3i, now: float) -> bool:
	if not _timed_out_water_sources.has(cell):
		return false
	if now >= float(_timed_out_water_sources[cell]):
		_timed_out_water_sources.erase(cell)
		return false
	return true

## Failure/success feedback is scoped to the task's start area and resource.
## Cancellation is not a resource problem and never records a penalty.
func _record_outcome(npc: Villager, result: Dictionary, status: String) -> void:
	var action := String(result.get("action", ""))
	if not action in ["gather", "eat", "drink", "fill_bucket"]:
		return
	if status == "cancelled":
		return
	var resource := _task_resource if _task_resource != "" else action
	if status == "completed":
		npc.failures.record_success(action, resource, _task_origin)
		return
	var diagnostics: Dictionary = result.get("diagnostics", {})
	var code := String(diagnostics.get("code", ""))
	if code == "":
		var reason := String(result.get("reason", ""))
		match reason:
			"Route blocked.": code = "PATH_BLOCKED"
			"Target unavailable.": code = "RESOURCE_NOT_FOUND"
			"Target is out of reach.": code = "RESOURCE_UNREACHABLE"
			"A pickaxe is required.": code = "MISSING_REQUIRED_TOOL"
			"Inventory is full.": code = "INVENTORY_FULL"
			"Task timed out.": code = "INVALIDATED"
			_: code = "TASK_FAILED" if reason != "" else ""
	npc.failures.record_failure(action, resource, _task_origin, code, npc.world.clock.total_minutes)

## Called only after an authoritative interaction succeeds. A harvest or water
## pickup is stronger evidence than a mere discovery.
func _remember_interaction_success(npc: Villager, block: int) -> void:
	var category := ResourceKinds.category_for_block(block)
	if category == "" or _target == Vector3i.ZERO:
		return
	var now := npc.world.clock.total_minutes
	npc.memory.mark_success(_target, _target_stand, block, now)
	if _memory_active:
		memory_metrics.remembered_interactions += 1
		memory_metrics.discovery_avoided += 1
	var settlement_id: String = npc.world.settlement_knowledge.directory_id(npc.npc_id, npc.world.settlements)
	if settlement_id != "":
		npc.world.settlement_knowledge.mark_success(settlement_id, _target, _target_stand, block, now)

func pause_for_dialogue(npc: Villager) -> void:
	if not current.is_empty():
		rest.reset(npc)
		_reset_execution()
		current.status = "pending"

## Explicit social suspension keeps the existing job in place, pauses movement
## and stops ticking until resume_social() is called. A saved pending job is
## valid and resumes normally after a reload.
func suspend_for_social(npc: Villager) -> Dictionary:
	if current.is_empty():
		return {"ok": false, "error": "No active task.", "action": "suspend"}
	if _social_suspended:
		return {"ok": true, "error": "", "action": "suspend", "task_changed": false}
	_social_suspended = true
	rest.reset(npc)
	_reset_execution()
	current.status = "pending"
	npc.stop_moving()
	return {"ok": true, "error": "", "action": "suspend", "task_changed": true}

func resume_social() -> Dictionary:
	if not _social_suspended:
		return {"ok": false, "error": "No socially suspended task.", "action": "resume"}
	_social_suspended = false
	if not current.is_empty():
		_reset_execution()
		current.status = "pending"
	return {"ok": true, "error": "", "action": "resume", "task_changed": true}

func is_socially_suspended() -> bool:
	return _social_suspended

func _retry(npc: Villager, reason: String) -> void:
	_diagnostics.code = "PATH_BLOCKED" if reason == "Route blocked." else "TARGET_INVALIDATED"
	if current.get("request", {}).get("action", "") == "drink" and _target != Vector3i.ZERO \
		and Blocks.is_water(npc.world.get_block(_target)):
		# A water block that fails its approach is skipped briefly as well as
		# retired from memory; discovery can rediscover the same cell immediately.
		_backoff_water_source(npc)
		npc.forget_resource(_target, "water")
		_memory_active = false
	if active_objective.kind in ["food", "water"] and _diagnostics.code in ["PATH_BLOCKED", "TARGET_INVALIDATED"]:
		active_objective.phase = "resolve_prereq"
		active_objective.target_pos = Vector3i.ZERO
		active_objective.target_id = ""
	current.retries += 1
	current["route_timeout_applied"] = false
	if current.retries > MAX_RETRIES:
		_finish(npc, "failed", reason)
		return
	_skip[_target] = true
	npc.stop_moving()
	cancel_navigation()
	_work.active = false
	_phase = ""

func _check_needs(npc: Villager, delta: float) -> void:
	if manual_control:
		return
	var candidate := ""
	var lowest := INF
	for key: String in SurvivalState.NEED_ACTIONS:
		var action: String = SurvivalState.NEED_ACTIONS[key]
		var reserve: float = npc.survival.needs[key]
		var pending: float = npc.survival.pending_gain(key)
		_cooldowns[action] = maxf(0.0, float(_cooldowns.get(action, 0.0)) - delta)
		# Nutrition restores gradually, so the reserve plus its pending share is
		# what ends a latched need. One real meal then stops the hunt instead of
		# making the villager eat its whole bag in a single sitting. The entry
		# threshold is preventive when a viable action already exists and falls
		# back to the original urgent threshold otherwise; the exit threshold
		# stays higher, which provides the hysteresis.
		var threshold := _need_threshold(npc, key)
		if reserve <= threshold:
			_need_latched[key] = true
		elif reserve + pending > recovered_threshold:
			_need_latched.erase(key)
		# A reserve that is already restoring needs no second action.
		if not _need_latched.has(key) or pending > 0.0:
			continue
		var objective_kind := "food" if action == "eat" else ("water" if action == "drink" else "")
		if objective_kind != "" and _area_need_search_suppressed(npc, objective_kind):
			continue
		if objective_kind != "" and _need_suppressed_signatures.has(objective_kind):
			if _need_suppressed_signatures[objective_kind] == _objective_signature(npc, objective_kind):
				continue
			_need_suppressed_signatures.erase(objective_kind)
			_cooldowns[action] = 0.0
		if objective_kind != "" and active_objective.kind == objective_kind and active_objective.failure_count > 0:
			if active_objective.attempt_sig == _objective_signature(npc, objective_kind):
				continue
			active_objective.failure_count = 0
			active_objective.attempt_sig = ""
			_cooldowns[action] = 0.0
		if _cooldowns[action] > 0.0:
			continue
		# Do not hammer a locally failed resource. Urgent survival may try once
		# per need cooldown, but routine prevention waits for the cooldown or a
		# different area / new knowledge.
		var need_resource := failure_resource({"action": action})
		if need_resource != "" and reserve > critical_threshold and npc.failures.is_blocked(action, need_resource, npc.get_cell(), npc.world.clock.total_minutes):
			continue
		if not current.is_empty():
			var active_request: Dictionary = current.get("request", {})
			if _task_acquires_need(active_request, action):
				var acquiring_kind := "food" if action == "eat" else ("water" if action == "drink" else "")
				if acquiring_kind != "" and active_objective.kind != acquiring_kind:
					active_objective = {"kind": acquiring_kind, "phase": "acquire", "target_pos": _target,
						"target_id": str(active_request.get("resource", active_request.get("action", ""))),
						"started_at": npc.world.clock.total_minutes, "attempt_sig": "", "failure_count": 0}
				if acquiring_kind == "food" and npc.survival.meal_slot() >= 0:
					active_objective.phase = "execute"
				elif acquiring_kind == "water" and npc.survival.inventory.count("water") > 0:
					active_objective.phase = "execute"
				continue
			if active_request.get("action", "") == action:
				continue
			if reserve > critical_threshold or active_request.get("action", "") in ["eat", "drink"]:
				continue
		if reserve < lowest:
			lowest = reserve
			candidate = action
	# Hydrating food is an emergency bridge when a water approach keeps failing.
	# Use a carried meal only at the critical threshold, and only when no
	# hydration restoration is already queued; ordinary food prioritization and
	# explicit villager orders remain unchanged.
	var meal_slot := npc.survival.meal_slot()
	var has_hydrating_meal := meal_slot >= 0 and float(SurvivalBalance.nutrition(
		String(npc.survival.inventory.slot_at(meal_slot).get("item", ""))).get("hydration", 0.0)) > 0.0
	if has_hydrating_meal and float(npc.survival.needs.hydration) \
		+ npc.survival.pending_gain("hydration") <= critical_threshold:
		var active_action := String(current.get("request", {}).get("action", ""))
		if active_action == "eat":
			return
		if current.is_empty() or (bool(current.get("maintenance", false)) and active_action == "drink"):
			if active_action == "drink":
				if _phase == "approaching":
					# The next water task must not immediately select the same
					# long-running source/stand after this survival interruption.
					_backoff_water_source(npc)
				_finish(npc, "cancelled", "Using carried hydrating food before retrying water.")
			candidate = "eat"
	if candidate in ["eat", "drink"]:
		if candidate == "eat" and float(npc.survival.needs.satiety) > critical_threshold \
			and npc.controller is VillageController:
			var cooking_request := (npc.controller as VillageController).food_work_request(npc)
			if not cooking_request.is_empty():
				return
		var kind := "food" if candidate == "eat" else "water"
		if active_objective.kind != kind:
			_clear_objective()
			active_objective = {"kind": kind, "phase": "resolve_prereq", "target_pos": Vector3i.ZERO,
				"target_id": "", "started_at": npc.world.clock.total_minutes, "attempt_sig": "", "failure_count": 0}
		if candidate == "eat" and npc.survival.meal_slot() == -1:
			var crop_job := VillagerFarming.mature_food_job(npc)
			if not crop_job.is_empty():
				active_objective.phase = "acquire"
				active_objective.target_pos = VillagerFarming.soil_of(crop_job)
				_start(npc, crop_job, true)
				return
			var remembered_food := _remembered_food_request(npc)
			if not remembered_food.is_empty():
				active_objective.phase = "acquire"
				active_objective.target_id = String(remembered_food.get("resource", ""))
				_start(npc, remembered_food, true)
				return
	if candidate == "" and current.is_empty() and _cooldowns.rest == 0.0:
		var phase_name := DailyRoutine.phase(npc.world.clock, npc.npc_id)
		if DailyRoutine.prefers_sleep(phase_name, npc.survival.needs.energy):
			candidate = "rest"
	if candidate == "":
		return
	if not current.is_empty():
		var active_request: Dictionary = current.get("request", {})
		if active_request.get("action", "") == "rest":
			var rest_interruption := {"action": "rest", "status": "interrupted", "reason": "Critical need: " + candidate}
			last_rest_result = rest_interruption
			_cooldowns.rest = NEED_COOLDOWN
			if bool(current.get("maintenance", false)):
				# Maintenance work has no suspended task to resume. Finish the
				# interrupted rest explicitly so every started task has an outcome.
				_finish(npc, "cancelled", "Interrupted by critical need: " + candidate)
				last_rest_result = rest_interruption
		if not current.is_empty() and not bool(current.get("maintenance", false)):
			current.status = "suspended"
			suspended = current
	_start(npc, {"action": candidate}, true)

func _task_acquires_need(request: Dictionary, need: String) -> bool:
	if need in ["eat", "satiety"]:
		return request.get("action", "") == "eat" or (request.get("action", "") == "harvest") or (request.get("action", "") == "gather" and request.get("resource", "") in ["food", "carrot", "potato", "tomato", "apple", "melon", "melon_slice"])
	if need in ["drink", "hydration"]:
		return request.get("action", "") == "drink"
	return false

func _objective_signature(npc: Villager, need_kind := "") -> String:
	var origin := npc.get_cell()
	var area := FailureMemory.area_of(origin)
	var food_knowledge := _stable_food_knowledge(npc, origin)
	var water_knowledge := _stable_knowledge(npc, "water", origin)
	var kind := String(need_kind) if need_kind != "" else String(active_objective.get("kind", ""))
	var inventory_signature := _need_inventory_signature(npc, kind)
	var mature_food := VillagerFarming.mature_food_job(npc) if kind == "food" else {}
	return "%s:%d:%d:%s:%s:%s:%s" % [inventory_signature, area.x, area.z,
		str(food_knowledge), str(water_knowledge), str(mature_food), kind]

func _record_area_need_suppression(npc: Villager, result: Dictionary) -> void:
	if String(result.get("status", "")) != "failed":
		return
	var action := String(result.get("action", ""))
	var kind := "food" if action == "eat" else ("water" if action == "drink" else "")
	if kind == "" or not bool(current.get("maintenance", false)):
		return
	var diagnostics: Dictionary = result.get("diagnostics", {})
	var code := String(diagnostics.get("code", ""))
	if kind == "food" and code != "RESOURCE_NOT_FOUND":
		return
	if kind == "water" and code != "SEARCH_BUDGET_EXHAUSTED":
		return
	var origin := npc.get_cell()
	var search_origin: Variant = diagnostics.get("search_origin", [])
	if search_origin is Array and search_origin.size() == 3:
		origin = Vector3i(int(search_origin[0]), int(search_origin[1]), int(search_origin[2]))
	var now := npc.world.clock.total_minutes
	var entry := {
		"area": _need_search_area(origin),
		"knowledge": _need_knowledge_signature(npc, kind, origin),
		"mature_food": str(VillagerFarming.mature_food_job(npc)) if kind == "food" else "",
		"resource": int(diagnostics.get("resource", Blocks.BUSH if kind == "food" else Blocks.SPRING)),
		"until": now + (FOOD_NO_SOURCE_BACKOFF_MINUTES if kind == "food" else WATER_SEARCH_BACKOFF_MINUTES),
	}
	_area_need_suppressions[kind] = entry

func _area_need_search_suppressed(npc: Villager, kind: String) -> bool:
	if not _area_need_suppressions.has(kind):
		return false
	var entry: Dictionary = _area_need_suppressions[kind]
	var now := npc.world.clock.total_minutes
	if now >= float(entry.get("until", 0.0)):
		_area_need_suppressions.erase(kind)
		_reset_need_failure_signature(kind)
		return false
	var origin := npc.get_cell()
	if entry.get("area") != _need_search_area(origin):
		_area_need_suppressions.erase(kind)
		_reset_need_failure_signature(kind)
		return false
	if String(entry.get("knowledge", "")) != _need_knowledge_signature(npc, kind, origin):
		_area_need_suppressions.erase(kind)
		_reset_need_failure_signature(kind)
		return false
	if kind == "food" and String(entry.get("mature_food", "")) != str(VillagerFarming.mature_food_job(npc)):
		_area_need_suppressions.erase(kind)
		_reset_need_failure_signature(kind)
		return false
	return true

func _reset_need_failure_signature(kind: String) -> void:
	_need_suppressed_signatures.erase(kind)
	_cooldowns["eat" if kind == "food" else "drink"] = 0.0
	if active_objective.kind == kind:
		active_objective.failure_count = 0
		active_objective.attempt_sig = ""

func _has_known_need_source(npc: Villager, kind: String) -> bool:
	var origin := npc.get_cell()
	if kind == "food":
		return npc.survival.meal_slot() >= 0 or not VillagerFarming.mature_food_job(npc).is_empty() \
			or not _remembered_food_request(npc).is_empty()
	if kind == "water":
		if npc.survival.inventory.count("water") > 0:
			return true
		for entry: Dictionary in npc.resource_candidates("water", origin, 48.0, ResourceMemory.MAX_ENTRIES):
			if bool(entry.get("available", false)):
				return true
	return false

func _need_knowledge_signature(npc: Villager, kind: String, origin: Vector3i) -> String:
	var signature_origin := _need_search_area_center(origin)
	if kind == "food":
		var food: Array[Dictionary] = []
		for category: String in ResourceKinds.FOOD_CATEGORIES:
			food.append_array(_stable_knowledge_radius(npc, category, signature_origin, NEED_SEARCH_AREA_SIZE))
		food.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			return ResourceMemory.key_of(ResourceMemory.cell_of(a)) < ResourceMemory.key_of(ResourceMemory.cell_of(b)))
		return str(food) + ":" + _need_inventory_signature(npc, kind)
	return str(_stable_knowledge_radius(npc, "water", signature_origin, NEED_SEARCH_AREA_SIZE)) + ":" + _need_inventory_signature(npc, kind)

static func _need_search_area(cell: Vector3i) -> Vector2i:
	return Vector2i(floori(float(cell.x) / NEED_SEARCH_AREA_SIZE), floori(float(cell.z) / NEED_SEARCH_AREA_SIZE))

static func _need_search_area_center(cell: Vector3i) -> Vector3i:
	var area := _need_search_area(cell)
	var midpoint := NEED_SEARCH_AREA_SIZE / 2
	return Vector3i(area.x * NEED_SEARCH_AREA_SIZE + midpoint, cell.y, area.y * NEED_SEARCH_AREA_SIZE + midpoint)

func _need_inventory_signature(npc: Villager, kind: String) -> String:
	var bag := npc.survival.inventory
	var relevant := {}
	if kind == "food":
		var food_ids: Array[String] = []
		for item: String in Items.DEFINITIONS:
			if String(Items.DEFINITIONS[item].get("category", "")) == "food":
				food_ids.append(item)
		food_ids.sort()
		for item: String in food_ids:
			relevant[item] = {"count": bag.count(item), "can_add": bag.can_exchange({}, {item: 1}) == ""}
	elif kind == "water":
		for item: String in ["water", "empty_flask"]:
			relevant[item] = bag.count(item)
	return str(relevant)

func _stable_knowledge(npc: Villager, category: String, origin: Vector3i) -> Array[Dictionary]:
	return _stable_knowledge_radius(npc, category, origin, 48.0)

func _stable_knowledge_radius(npc: Villager, category: String, origin: Vector3i, radius: float) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for entry: Dictionary in npc.resource_candidates(category, origin, radius, ResourceMemory.MAX_ENTRIES):
		# Access attempts refresh recency and failure counts. Those are outcomes
		# of the same search, not new resource knowledge, so they must not reopen
		# a suppressed objective on the next tick.
		for volatile_key: String in ["distance", "seen", "failures", "success", "inconclusive"]:
			entry.erase(volatile_key)
		result.append(entry)
	result.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return ResourceMemory.key_of(ResourceMemory.cell_of(a)) < ResourceMemory.key_of(ResourceMemory.cell_of(b)))
	return result

func _stable_food_knowledge(npc: Villager, origin: Vector3i) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for category: String in ResourceKinds.FOOD_CATEGORIES:
		result.append_array(_stable_knowledge(npc, category, origin))
	result.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return ResourceMemory.key_of(ResourceMemory.cell_of(a)) < ResourceMemory.key_of(ResourceMemory.cell_of(b)))
	return result

## Prefer a previously discovered edible wild plant over repeating a berry
## discovery search. The task executor still revalidates the live block and
## route before collecting anything.
func _remembered_food_request(npc: Villager) -> Dictionary:
	var sources: Array[Array] = [["berry", "food"], ["melon", "melon"], ["apple", "apple"], ["carrot", "carrot"], ["potato", "potato"], ["tomato", "tomato"]]
	var origin := npc.get_cell()
	var best_resource := ""
	var best_distance := INF
	for source: Array in sources:
		var category := String(source[0])
		for entry: Dictionary in npc.resource_candidates(category, origin, 48.0, ResourceMemory.MAX_ENTRIES):
			if not bool(entry.get("available", false)):
				continue
			var distance := Vector3(ResourceMemory.cell_of(entry)).distance_to(Vector3(origin))
			if distance < best_distance:
				best_distance = distance
				best_resource = String(source[1])
	return {"action": "gather", "resource": best_resource} if best_resource != "" else {}

func _clear_objective() -> void:
	active_objective = {"kind": "none", "phase": "resolve_prereq", "target_pos": Vector3i.ZERO,
		"target_id": "", "started_at": 0.0, "attempt_sig": "", "failure_count": 0}

## Preventive hydration applies only when the villager already carries water or
## an empty flask and knows a water source. Food discovery starts early enough
## for an empty-handed villager to search and reach a wild source before reserves
## become critical.
func _need_threshold(npc: Villager, key: String) -> float:
	var bag := npc.survival.inventory
	if key == "hydration":
		if bag.count("water") > 0:
			return PREVENTIVE_HYDRATION
		if bag.count("empty_flask") > 0 and npc.knows_category("water"):
			return PREVENTIVE_HYDRATION
		return low_threshold
	if key == "satiety":
		if npc.survival.meal_slot() != -1:
			return preventive_threshold
		return PREVENTIVE_SATIETY
	return low_threshold

func _should_pause_task_timeout(npc: Villager) -> bool:
	if String(current.get("request", {}).get("action", "")) != "rest":
		return false
	return rest.phase == "sleeping" or (rest.phase == "grounded" and npc.is_on_floor())

func tick(npc: Villager, delta: float) -> void:
	if _social_suspended:
		return
	_check_needs(npc, delta)
	if current.is_empty():
		return
	# Travel and search have a deadline. A character making progress at rest
	# may need hours of world time, including on very slow worlds.
	# Search and route requests are bounded work, so they must consume the active
	# task budget too. Pausing the clock while navigation was pending let a stale
	# water route hold a villager indefinitely and suppress every other need.
	if not _should_pause_task_timeout(npc):
		_apply_route_timeout(npc)
		current.remaining -= delta
	if current.remaining <= 0.0:
		_finish(npc, "failed", "Task timed out.")
		return
	current.status = "running"
	var request: Dictionary = current.request
	var bag := npc.survival.inventory
	var error := ""
	match request.action:
		"move":
			var p: Array = request.destination
			var goal := Vector3i(int(p[0]), int(p[1]), int(p[2]))
			if _phase == "":
				if not npc.world.is_walkable(goal) or not npc.move_to_cell(goal):
					_finish(npc, "failed", "Unreachable destination.")
					return
				_phase = "walking"
			if npc.is_walking():
				return
			if npc.get_cell() != goal:
				_retry(npc, "Route blocked.")
				return
		"place_campfire":
			_place_campfire(npc, request)
			return
		"till", "plant", "water", "harvest":
			var was_working := farming.working
			var outcome: Variant = farming.tick(npc, request, delta)
			if not was_working and farming.working:
				_emit_work_sound("swing", npc, 0.5)
			if outcome == null:
				return
			if String(outcome) == "":
				_emit_work_sound(farming_work_sound(request.action), npc, 0.65)
			error = String(outcome)
		"fill_bucket":
			if bag.count("bucket_empty") > 0:
				_work_at_resource(npc, Blocks.SPRING, delta)
				return
			error = "An empty bucket is required."
		"craft":
			# Crafting is sustained like gathering: the villager stays engaged
			# until the recipe timer completes, then the shared transaction runs.
			if _craft.active:
				var crafted := _craft.advance(bag, delta, Recipes.Access.NPC_FIELD)
				if crafted.status == "running":
					return
				if crafted.status == "completed":
					_emit_work_sound("impact", npc, 0.5)
					error = ""
				else:
					error = String(crafted.reason)
			else:
				error = _craft.begin(bag, request.recipe, int(request.get("quantity", 1)), Recipes.Access.NPC_FIELD)
				if error == "":
					_emit_work_sound("swing", npc, 0.5)
					return
		"rest":
			var outcome := rest.tick(npc, delta)
			if outcome.is_empty():
				return
			error = outcome.error
			outcome.erase("error")
			_diagnostics = outcome
		"eat":
			if npc.survival.meal_slot() == -1 and current.maintenance:
				_work_at_resource(npc, _food_fallback_block(npc), delta)
				return
			error = npc.survival.recover("eat")
			if error == "":
				_emit_work_sound("eat", npc, 0.75)
		"drink":
			if bag.count("water") == 0 and bag.count("empty_flask") > 0:
				_work_at_resource(npc, Blocks.SPRING, delta)
				return
			error = npc.survival.recover("drink")
			if error == "":
				_emit_work_sound("drink", npc, 0.75)
		"gather":
			_work_at_resource(npc, RESOURCES[request.resource], delta)
			return
		"tend_furnace":
			_tend_furnace(npc, request, delta)
			return
		"tend_campfire":
			_tend_campfire(npc, request)
			return
		"drop_item":
			_drop_item(npc, request)
			return
		"give_item":
			_give_item(npc, request)
			return
		"return_home":
			var home := npc.world.home_settlement(npc.npc_id)
			if home.is_empty():
				error = "No home settlement is assigned."
			else:
				var home_goal := SettlementRegistry.home_target_cell(npc.world, home, npc.npc_id)
				if home_goal == Vector3i.ZERO:
					error = "No reachable home position is available."
				elif _phase == "":
					if npc.get_cell().distance_to(home_goal) <= SettlementRegistry.HOME_ARRIVAL_DISTANCE:
						error = ""
					elif not npc.move_to_cell(home_goal):
						error = "Home position is unreachable."
					else:
						_phase = "walking_home"
						return
				elif npc.is_walking():
					return
				elif npc.get_cell().distance_to(home_goal) > SettlementRegistry.HOME_ARRIVAL_DISTANCE:
					# A terrain edit can change the deterministic stand selected
					# around the hearth while the villager is travelling. Replan to
					# the current valid stand within the existing task timeout.
					if npc.move_to_cell(home_goal):
						_phase = "walking_home"
						return
					error = "Home position became unreachable."
		"assign_home":
			var assign_settlement := String(request.get("settlement", ""))
			if not npc.world.settlements.has(assign_settlement):
				_finish(npc, "failed", "Unknown settlement.")
				return
			var assign_error := npc.world.assign_villager_home(npc.npc_id, assign_settlement)
			if assign_error != "":
				_finish(npc, "failed", assign_error)
				return
		"name_settlement":
			var rename_id := String(request.get("settlement", ""))
			if not npc.world.settlements.has(rename_id):
				_finish(npc, "failed", "Unknown settlement.")
				return
			var rename_error := npc.world.settlements.rename(rename_id, String(request.get("name", "")))
			if rename_error != "":
				_finish(npc, "failed", rename_error)
				return
		"tend_hearth":
			_tend_hearth(npc, request)
			return
	_finish(npc, "completed" if error == "" else "failed", error)

## Keep the normal 90-second task deadline for work, but account for real path
## length once a validated approach route is available. Navigation budgets stay
## unchanged; every extra second is bounded and counts simulated active time.
func _apply_route_timeout(npc: Villager) -> void:
	if bool(current.get("route_timeout_applied", false)):
		return
	if _phase not in ["approaching", "walking", "walking_home"] or npc.navigation_pending():
		return
	var action := String(current.get("request", {}).get("action", ""))
	if action not in ["gather", "eat", "drink", "fill_bucket", "move", "return_home"]:
		return
	var remaining_path := npc.get_remaining_path()
	current["route_timeout_applied"] = true
	if remaining_path.size() <= 1:
		return
	current["remaining"] = maxf(float(current.get("remaining", TIMEOUT)),
		route_timeout_for_steps(remaining_path.size()))

static func route_timeout_for_steps(path_steps: int) -> float:
	var route_seconds := ROUTE_TIMEOUT_MARGIN + float(maxi(path_steps - 1, 0)) * ROUTE_TIMEOUT_PER_CELL
	return clampf(maxf(TIMEOUT, route_seconds), TIMEOUT, MAX_ROUTE_TIMEOUT)

## Tending a settlement hearth: add carried fuel first, then ignite or relight
## the hearth when fuel is available.
func _tend_hearth(npc: Villager, request: Dictionary) -> void:
	var world := npc.world
	var home := world.home_settlement(npc.npc_id)
	if home.is_empty():
		_finish(npc, "failed", "This villager has no home hearth.")
		return
	var home_coords: Array = home.get("cell", [])
	if home_coords.size() != 3:
		_finish(npc, "failed", "The home hearth record is invalid.")
		return
	var cell := Vector3i(int(home_coords[0]), int(home_coords[1]), int(home_coords[2]))
	if request.has("fire"):
		var coords: Array = request.fire
		var requested_cell := Vector3i(int(coords[0]), int(coords[1]), int(coords[2]))
		if requested_cell != cell:
			_finish(npc, "failed", "Villagers only tend their assigned home hearth.")
			return
	if world.fire_sources.kind_at(cell) != "hearth":
		_finish(npc, "failed", "The home hearth is missing.")
		return
	var bag := npc.survival.inventory
	var state: FireState = world.fire_sources.get_state(cell)
	var fuel_left := state.stored_fuel + state.burn_remaining
	if fuel_left <= SurvivalBalance.HEARTH_REFUEL_AT_SECONDS:
		var minimum_reserve := {"stick": 2, "plank": 4, "log": 3, "charcoal": 1}
		for item: String in ["stick", "plank", "log", "charcoal"]:
			if bag.count(item) <= int(minimum_reserve[item]):
				continue
			var slot := -1
			for candidate in range(bag.capacity):
				if String(bag.slot_at(candidate).get("item", "")) == item:
					slot = candidate
					break
			if slot < 0:
				continue
			var refuel_error := world.fire_sources.refuel_with_inventory(cell, bag, slot)
			if refuel_error == "":
				break
	if not world.fire_sources.is_burning(cell):
		if not world.fire_sources.ignite(cell):
			_finish(npc, "failed", "The hearth has no fuel to ignite.")
			return
	_finish(npc, "completed", "")

## Dropping remains an explicit LLM intention, never a deterministic fallback.
func _drop_item(npc: Villager, request: Dictionary) -> void:
	if not npc.controller is LlmVillagerController or npc.is_dead:
		_finish(npc, "failed", "Only a living LLM-directed villager can drop items.")
		return
	var bag := npc.survival.inventory
	var item := String(request.item_id)
	var amount := int(request.get("count", 1))
	# A request drops one explicit stack, preserving per-instance torch state.
	var index := -1
	for slot in range(bag.capacity):
		var stack := bag.slot_at(slot)
		if stack.get("item") == item and int(stack.get("count", 0)) >= amount:
			index = slot
			break
	if index < 0:
		_finish(npc, "failed", "No carried stack has that item count.")
		return
	var error := npc.world.drop_inventory_slot(bag, index, amount, npc.get_world_position(), -npc.transform.basis.z)
	if error != "":
		_finish(npc, "failed", error)
		return
	var manager := npc.world.get_node_or_null("NpcManager") as NpcManager
	if manager != null and manager.events != null:
		manager.events.publish(WorldEvent.TYPE_WORLD, npc.npc_id, "", "%s dropped %d × %s." % [npc.display_name, amount, Items.label(item)], 0.4,
			{"activity_event_type": "drop", "speaker_name": npc.display_name, "item_id": item, "count": amount,
			"reason": String(request.get("reason", "")), "position": VillagerRest.coordinates(npc.get_cell())})
	_finish(npc, "completed")

## LLM-directed giving and item-for-item barter. The task executor revalidates
## both inventories at the moment of transfer and approaches a live recipient.
func _give_item(npc: Villager, request: Dictionary) -> void:
	var manager := npc.world.get_node_or_null("NpcManager") as NpcManager
	var target: Villager = manager.get_by_id(String(request.get("target_villager", ""))) if manager != null else null
	if target == null or target == npc or target.world != npc.world:
		_finish(npc, "failed", "The target villager is no longer available.")
		return
	var target_cell := target.get_cell()
	if target_cell != _trade_target_cell:
		npc.stop_moving()
		_trade_target_cell = target_cell
		_station_phase = "approach"
		_station_rejected.clear()
	if npc.get_world_position().distance_to(target.get_world_position()) <= NPC_TRADE_RANGE:
		_complete_give_item(npc, target, request)
		return
	if _station_phase == "walking":
		if npc.is_walking():
			return
		_station_rejected[_station_goal] = true
		_station_phase = "approach"
	var offsets: Array[Vector3i] = [
		Vector3i(1, 0, 0), Vector3i(0, 0, 1), Vector3i(-1, 0, 0), Vector3i(0, 0, -1),
		Vector3i(1, 1, 0), Vector3i(0, 1, 1), Vector3i(-1, 1, 0), Vector3i(0, 1, -1),
	]
	var stands: Array[Vector3i] = []
	for offset: Vector3i in offsets:
		var stand := target_cell + offset
		if npc.world.is_walkable(stand) and not _trade_stand_occupied(npc, stand) and not _station_rejected.has(stand):
			stands.append(stand)
	stands.sort_custom(func(a: Vector3i, b: Vector3i) -> bool:
		return a.distance_squared_to(npc.get_cell()) < b.distance_squared_to(npc.get_cell()))
	for stand: Vector3i in stands:
		if npc.move_to_cell(stand, NavigationPolicy.STANDARD_NODES, NavigationPolicy.PRIORITY_WORK):
			_station_goal = stand
			_station_phase = "walking"
			return
	_diagnostics = {"code": "TRADE_NO_ROUTE", "target_villager": target.npc_id, "target_cell": VillagerRest.coordinates(target_cell)}
	_finish(npc, "failed", "There is no reachable approach to that villager.")

func _trade_stand_occupied(npc: Villager, cell: Vector3i) -> bool:
	var manager := npc.world.get_node_or_null("NpcManager") as NpcManager
	if manager == null:
		return false
	for actor: Villager in manager.npcs:
		if actor != npc and is_instance_valid(actor) and actor.get_cell() == cell:
			return true
	return manager.player != null and manager.player.get_cell() == cell

func _complete_give_item(npc: Villager, target: Villager, request: Dictionary) -> void:
	var item_id := String(request.get("item_id", ""))
	var count := int(request.get("count", 1))
	var requested_item := String(request.get("requested_item", ""))
	var source := npc.survival.inventory
	var destination := target.survival.inventory
	var error := source.trade(destination, item_id, requested_item, count) if requested_item != "" \
		else source.transfer(destination, item_id, count)
	if error != "":
		_diagnostics = {"code": "TRADE_REJECTED", "target_villager": target.npc_id, "item_id": item_id}
		_finish(npc, "failed", error)
		return
	var message := "%s gave %s %d × %s." % [npc.display_name, target.display_name, count, Items.label(item_id)]
	if requested_item != "":
		message = "%s traded %d × %s with %s for %d × %s." % [
			npc.display_name, count, Items.label(item_id), target.display_name, count, Items.label(requested_item),
		]
	var manager := npc.world.get_node_or_null("NpcManager") as NpcManager
	if manager != null and manager.events != null:
		manager.events.publish(WorldEvent.TYPE_WORLD, npc.npc_id, target.npc_id, message, 0.6, {
			"activity_event_type": "trade",
			"speaker_name": npc.display_name,
			"target_name": target.display_name,
			"target_villager": target.npc_id,
			"item_id": item_id,
			"count": count,
			"requested_item": requested_item,
			"trade_reason": String(request.get("trade_reason", "")),
		})
	_finish(npc, "completed")

## Foundational station work: walk to a reachable side of a furnace, then use
## the same validated deposit/collect paths the player interface uses. This is
## one intention, not autonomous technology planning.
func _tend_furnace(npc: Villager, request: Dictionary, _delta: float) -> void:
	var bag := npc.survival.inventory
	if _station_phase == "":
		var cell := ProcessingStations.NO_CELL
		if request.has("station"):
			var coords: Array = request.station
			cell = Vector3i(int(coords[0]), int(coords[1]), int(coords[2]))
			if not npc.world.stations.has_station(cell):
				_diagnostics = {"code": "STATION_NOT_FOUND"}
				_finish(npc, "failed", "There is no furnace at that position.")
				return
		else:
			var nearest := npc.world.stations.nearest(npc.get_world_position(), STATION_SEARCH_RADIUS)
			if nearest == null:
				_diagnostics = {"code": "STATION_NOT_FOUND", "radius": STATION_SEARCH_RADIUS}
				_finish(npc, "failed", "No furnace nearby.")
				return
			cell = nearest.cell
		_station_cell = cell
		_station_phase = "approach"
	var station := npc.world.stations.get_station(_station_cell)
	if station == null:
		_diagnostics = {"code": "STATION_REMOVED"}
		_finish(npc, "failed", "The furnace is gone.")
		return
	if _station_phase == "approach":
		var stands := npc.world.stations.interaction_cells(npc.world, _station_cell)
		if stands.is_empty():
			_diagnostics = {"code": "NO_INTERACTION_POSITION", "station": _station_cell}
			_finish(npc, "failed", "There is no clear space beside the furnace.")
			return
		if stands.has(npc.get_cell()):
			_station_phase = "working"
		else:
			var walking := false
			for stand: Vector3i in stands:
				if _station_rejected.has(stand):
					continue
				_station_goal = stand
				if npc.move_to_cell(stand):
					walking = true
					break
			if not walking:
				_diagnostics = {"code": "NO_ROUTE", "station": _station_cell, "stands": stands}
				_finish(npc, "failed", "No way to reach the furnace.")
				return
			_station_phase = "walking"
			return
	if _station_phase == "walking":
		if npc.is_walking():
			return
		var stands := npc.world.stations.interaction_cells(npc.world, _station_cell)
		if not stands.has(npc.get_cell()):
			_station_rejected[_station_goal] = true
			# The route stopped short; ask again from the new position rather
			# than treating a dodged obstacle as a failed job.
			_station_phase = "approach"
			return
		_station_phase = "working"
	var recipe := String(request.get("recipe", ""))
	if recipe != "" and _station_phase == "cooking" and station.output.count(recipe) <= 0:
		return
	var serviced := station.auto_service(bag, recipe)
	_diagnostics = {"station": _station_cell, "recipe": recipe, "actions": serviced.actions.duplicate(true)}
	if bool(serviced.ok):
		if recipe != "" and station.output.count(recipe) <= 0 and ProcessingRecipes.has_ingredients(recipe, station.input):
			_station_phase = "cooking"
			return
		_emit_work_sound("impact", npc, 0.55)
		_finish(npc, "completed")
	else:
		_finish(npc, "failed", String(serviced.message))

## One bounded placement intention. It approaches a checked interaction cell,
## then consumes the campfire only as the world places and lights it.
func _place_campfire(npc: Villager, request: Dictionary) -> void:
	var coords: Array = request.cell
	var cell := Vector3i(int(coords[0]), int(coords[1]), int(coords[2]))
	if bag_count_campfire(npc) <= 0:
		_finish(npc, "failed", "A campfire is required.")
		return
	if not npc.world.is_walkable(cell) or not bool(npc.world.fire_sources.can_place(npc.world, cell).ok):
		_finish(npc, "failed", "The campfire site is no longer available.")
		return
	var stands := npc.world.fire_sources.interaction_cells(npc.world, cell)
	stands.erase(cell)
	if _station_phase == "walking":
		if npc.is_walking():
			return
		if stands.has(npc.get_cell()):
			_station_phase = "working"
		else:
			_station_rejected[_station_goal] = true
			_station_phase = "approach"
	if _station_phase in ["", "approach"]:
		if stands.has(npc.get_cell()):
			_station_phase = "working"
		else:
			var walking := false
			stands.sort_custom(func(a: Vector3i, b: Vector3i) -> bool:
				return a.distance_squared_to(npc.get_cell()) < b.distance_squared_to(npc.get_cell()))
			for stand: Vector3i in stands:
				if _station_rejected.has(stand):
					continue
				_station_goal = stand
				if npc.move_to_cell(stand, NavigationPolicy.FARM_NODES):
					walking = true
					break
			if not walking:
				_finish(npc, "failed", "No reachable place beside the campfire site.")
				return
			_station_phase = "walking"
			return
	var world := npc.world
	var edit := func() -> bool:
		if not world.place_campfire(cell, 0, 0.0):
			return false
		if world.fire_sources.ignite(cell):
			return true
		world.fire_sources.remove(world, cell, [], false)
		return false
	var error := npc.survival.inventory.exchange_with_edit({"campfire": 1}, {}, edit)
	if error != "":
		_finish(npc, "failed", error)
		return
	npc.remember_resource(cell, "campfire", Blocks.AIR, npc.get_cell(), world.clock.total_minutes, "constructed")
	_emit_work_sound("impact", npc, 0.55)
	_finish(npc, "completed")

func bag_count_campfire(npc: Villager) -> int:
	return npc.survival.inventory.count("campfire")

## A bounded campfire service action uses the same navigation and inventory
## transaction path as furnace tending. A permanent fire is lit when needed.
func _tend_campfire(npc: Villager, request: Dictionary) -> void:
	var bag := npc.survival.inventory
	if _station_phase == "":
		var cell := FireSources.NO_CELL
		if request.has("fire"):
			var coords: Array = request.fire
			cell = Vector3i(int(coords[0]), int(coords[1]), int(coords[2]))
			if npc.world.fire_sources.kind_at(cell) != "campfire":
				_diagnostics = {"code": "FIRE_NOT_FOUND"}
				_finish(npc, "failed", "There is no campfire at that position.")
				return
		else:
			cell = npc.world.fire_sources.nearest(npc.get_world_position(), STATION_SEARCH_RADIUS)
			if cell == FireSources.NO_CELL:
				_diagnostics = {"code": "FIRE_NOT_FOUND", "radius": STATION_SEARCH_RADIUS}
				_finish(npc, "failed", "No campfire nearby.")
				return
		_station_cell = cell
		_station_phase = "approach"
	if npc.world.fire_sources.kind_at(_station_cell) != "campfire":
		_diagnostics = {"code": "FIRE_REMOVED"}
		_finish(npc, "failed", "The campfire is gone.")
		return
	if _station_phase == "approach":
		var stands := npc.world.fire_sources.interaction_cells(npc.world, _station_cell)
		if stands.is_empty():
			_diagnostics = {"code": "NO_INTERACTION_POSITION", "fire": _station_cell}
			_finish(npc, "failed", "There is no clear space beside the campfire.")
			return
		if stands.has(npc.get_cell()):
			_station_phase = "working"
		else:
			var walking := false
			for stand: Vector3i in stands:
				if _station_rejected.has(stand):
					continue
				_station_goal = stand
				if npc.move_to_cell(stand):
					walking = true
					break
			if not walking:
				_diagnostics = {"code": "NO_ROUTE", "fire": _station_cell}
				_finish(npc, "failed", "No way to reach the campfire.")
				return
			_station_phase = "walking"
			return
	if _station_phase == "walking":
		if npc.is_walking():
			return
		var stands := npc.world.fire_sources.interaction_cells(npc.world, _station_cell)
		if not stands.has(npc.get_cell()):
			_station_rejected[_station_goal] = true
			_station_phase = "approach"
			return
		_station_phase = "working"
	# A requested recipe turns this same navigation job into a cooking service:
	# deposit available ingredients, select the recipe and collect products and
	# returned containers. Heat itself still belongs to the persistent fire.
	var recipe := String(request.get("recipe", ""))
	if recipe != "":
		var cooking: ProcessingStation = npc.world.campfire_station(_station_cell)
		if cooking == null:
			_diagnostics = {"code": "FIRE_REMOVED"}
			_finish(npc, "failed", "The campfire is gone.")
			return
		if not npc.world.fire_sources.is_burning(_station_cell):
			if not npc.world.fire_sources.ignite(_station_cell):
				_finish(npc, "failed", "The campfire could not be lit.")
				return
		if _station_phase == "cooking" and cooking.output.count(recipe) <= 0:
			return
		var serviced := cooking.auto_service(bag, recipe)
		_diagnostics = {
			"fire": _station_cell,
			"recipe": recipe,
			"actions": serviced.actions.duplicate(true),
			"heat": cooking.has_heat(),
			"state": String(cooking.status().state),
		}
		if bool(serviced.ok):
			# Keep the bounded station task alive while the recipe cooks. The
			# world advances the station independently; a later task tick collects
			# its output through the same inventory transaction.
			if cooking.output.count(recipe) <= 0 and ProcessingRecipes.has_ingredients(recipe, cooking.input):
				_station_phase = "cooking"
				return
			_emit_work_sound("impact", npc, 0.55)
			_finish(npc, "completed", String(serviced.message))
		else:
			_finish(npc, "failed", String(serviced.message))
		return
	var state: FireState = npc.world.fire_sources.get_state(_station_cell)
	if state == null:
		_finish(npc, "failed", "The campfire is gone.")
		return
	if state.is_burning():
		_finish(npc, "completed", "The campfire is already lit.")
		return
	if not npc.world.fire_sources.ignite(_station_cell):
		_finish(npc, "failed", "The campfire could not be lit.")
		return
	_diagnostics = {"fire": _station_cell, "burning": state.is_burning(), "permanent": state.permanent}
	_emit_work_sound("impact", npc, 0.5)
	_finish(npc, "completed")

## Scheduler class for resource discovery. Urgent needs jump ahead, preventive
## survival is next, and ordinary gathering stays in the work class.
func _search_priority(npc: Villager) -> int:
	var action := String(current.request.get("action", ""))
	if action in ["drink", "eat"]:
		var key := "hydration" if action == "drink" else "satiety"
		if float(npc.survival.needs.get(key, 100.0)) <= critical_threshold:
			return NavigationPolicy.PRIORITY_URGENT
		return NavigationPolicy.PRIORITY_PREVENTIVE
	if action == "fill_bucket" or bool(current.get("maintenance", false)):
		return NavigationPolicy.PRIORITY_PREVENTIVE
	return NavigationPolicy.PRIORITY_WORK

## Tries one remembered candidate. Returns true when a queued route started.
## Candidate count and work are bounded; exhausted memory simply falls through to
## ordinary adaptive discovery on the next tick.
func _try_memory_candidate(npc: Villager, block: int) -> bool:
	if _memory_exhausted or _memory_attempted >= MAX_MEMORY_ATTEMPTS:
		_memory_exhausted = true
		return false
	var category := ResourceKinds.category_for_block(block)
	if category == "":
		return false
	var full_source := String(current.request.get("action", "")) == "fill_bucket"
	if _memory_candidates.is_empty() and _memory_attempted == 0:
		_memory_candidates = npc.resource_candidates(category, npc.get_cell(), 48.0, MAX_MEMORY_ATTEMPTS)
		_memory_index = 0
	var now := npc.world.clock.total_minutes
	while _memory_index < _memory_candidates.size() and _memory_attempted < MAX_MEMORY_ATTEMPTS:
		var entry: Dictionary = _memory_candidates[_memory_index]
		_memory_index += 1
		var cell := ResourceMemory.cell_of(entry)
		if category == "water" and _water_source_timed_out(cell, now):
			continue
		_memory_attempted += 1
		memory_metrics.candidates_evaluated += 1
		if String(entry.get("provenance", "personal")) == "settlement":
			memory_metrics.settlement_attempts += 1
		else:
			memory_metrics.personal_attempts += 1
		var live := npc.world.get_block(cell)
		var placed := npc.world.placed_resources.has(cell)
		if _is_excluded_farmed_melon(npc, block, cell):
			continue
		var matches := ResourceKinds.matches_block(category, live, full_source)
		if not matches or placed:
			# The world has changed since the entry was recorded. Retain the
			# location for possible regrowth but stop treating it as a target.
			npc.memory.mark_unavailable(cell, now)
			memory_metrics.candidates_rejected += 1
			memory_metrics.stale_rejected += 1
			if placed:
				memory_metrics.stale_placed += 1
			elif live == Blocks.AIR:
				memory_metrics.stale_removed += 1
			else:
				memory_metrics.stale_changed += 1
			var gone_id: String = npc.world.settlement_knowledge.directory_id(npc.npc_id, npc.world.settlements)
			if gone_id != "":
				npc.world.settlement_knowledge.mark_unavailable(gone_id, cell, now)
			continue
		var stand := _remembered_stand(npc, cell, block, entry)
		if stand == Vector3i.ZERO:
			npc.memory.mark_failure(cell, now)
			memory_metrics.candidates_rejected += 1
			memory_metrics.inaccessible += 1
			continue
		if not npc.move_to_cell(stand, VoxelNavigation.DEFAULT_MAX_NODES, _search_priority(npc)):
			npc.memory.mark_failure(cell, now)
			memory_metrics.candidates_rejected += 1
			memory_metrics.inaccessible += 1
			continue
		_target = cell
		_target_stand = stand
		_memory_active = true
		_memory_last = cell
		npc.memory.hits += 1
		memory_metrics.remembered_routes += 1
		_diagnostics = {
			"memory_assisted": true,
			"memory_source": String(entry.get("provenance", "personal")),
			"memory_cell": [cell.x, cell.y, cell.z],
		}
		_phase = "approaching"
		return true
	_memory_exhausted = true
	return false

## A stored interaction position is only a hint. Use it when it is still a
## walkable, reachable stand; otherwise derive a fresh bounded stand next to the
## live block with the normal interaction rules.
func _remembered_stand(npc: Villager, cell: Vector3i, block: int, entry: Dictionary) -> Vector3i:
	var eye := npc.get_world_position() + Vector3.UP * 1.35
	var saved: Array = entry.get("stand", [])
	if saved.size() == 3:
		var stand := Vector3i(int(saved[0]), int(saved[1]), int(saved[2]))
		if npc.world.is_walkable(stand) and HarvestAction.can_reach(npc.world, eye, cell):
			return stand
	var best := Vector3i.ZERO
	var best_distance := INF
	for dir: Vector2i in ResourceSearch._interaction_directions(block):
		for dy: int in [1, 0, -1, 2]:
			var stand := cell + Vector3i(dir.x, dy, dir.y)
			if not npc.world.is_walkable(stand):
				continue
			if not HarvestAction.can_reach(npc.world, VoxelNavigation.center_of(stand) + Vector3.UP * 1.35, cell):
				continue
			var distance := stand.distance_squared_to(npc.get_cell())
			if distance < best_distance:
				best_distance = distance
				best = stand
	return best

func _fall_back_to_search() -> void:
	_memory_active = false
	_memory_candidates.clear()
	_memory_index = 0
	_memory_attempted = 0
	_phase = ""

func _work_at_resource(npc: Villager, block: int, delta: float) -> void:
	var bag := npc.survival.inventory
	if block == Blocks.STONE and bag.best_tool("pickaxe") == "":
		block = Blocks.LOOSE_STONE
	var eye := npc.get_world_position() + Vector3.UP * 1.35
	if _phase == "":
		if _search == null and not _memory_active:
			memory_metrics.eligible_requests += 1
		if block != Blocks.SPRING:
			var rule: Dictionary = Items.HARVEST[block]
			var tool := bag.best_tool(rule.get("tool", ""))
			if rule.get("required", false) and tool == "":
				_diagnostics = {"code": "MISSING_REQUIRED_TOOL", "required_tool": rule.tool}
				_finish(npc, "failed", "A pickaxe is required.")
				return
			bag.equip(tool)
		# Remembered locations are tried first, through the shared scheduler.
		# The total attempt budget is small and every candidate is revalidated
		# against live voxel data before it becomes a destination.
		var memory_target_set := false
		if _search == null and not _memory_active:
			if _try_memory_candidate(npc, block):
				memory_target_set = true
		if not memory_target_set:
			if _memory_exhausted and _search == null:
				memory_metrics.ordinary_fallbacks += 1
			if _search == null:
				_search = ResourceSearch.new(npc.get_cell(), current.request.action == "fill_bucket")
			elif not _search.matches_origin(npc.get_cell()):
				cancel_navigation()
				_search = ResourceSearch.new(npc.get_cell(), current.request.action == "fill_bucket")
			if npc.is_inside_tree() and npc.world.is_inside_tree():
				_search.schedule_with(npc.world.navigation, npc, _search_priority(npc))
			var found := _search.step(npc.world, block, _skip)
			if found.status == "searching":
				return
			if found.status == "failed":
				_diagnostics = found.duplicate()
				_diagnostics.equipped = bag.equipped
				_diagnostics.path_found = false
				if _advance_food_fallback(npc, block, found):
					return
				_finish(npc, "failed", found.reason)
				return
			if _is_excluded_farmed_melon(npc, block, found.cell):
				_skip[found.cell] = true
				return
			_diagnostics = _search.diagnostics()
			_diagnostics.merge({
				"target": found.cell, "stand": found.stand, "equipped": bag.equipped,
				"path_found": true, "resource": block,
			}, true)
			_target = found.cell
			_target_stand = found.stand
			if active_objective.kind in ["food", "water"]:
				active_objective.phase = "acquire"
				active_objective.target_pos = found.cell
				active_objective.target_id = str(block)
			var category := ResourceKinds.category_for_block(block)
			if category != "":
				npc.remember_resource(found.cell, category, block, found.stand, npc.world.clock.total_minutes, "search")
			cancel_navigation()
			if not HarvestAction.can_reach(npc.world, eye, _target):
				if not npc.accept_route({"ok": true, "start": found.start, "goal": found.stand, "path": found.path, "epoch": found.epoch, "revision": found.revision}):
					_retry(npc, "Route blocked.")
					return
			_phase = "approaching"
	var target_block := npc.world.get_block(_target)
	var target_matches := Items.yields_logs(target_block) if block == Blocks.WOOD else target_block == block
	if not (Blocks.is_water(target_block) if block == Blocks.SPRING else target_matches):
		# The current target vanished (for example a block removed from the
		# world). Invalidate any memory entry for it, then count the
		# invalidation as one task retry before discovery runs again.
		if _memory_active:
			npc.memory.mark_unavailable(_target, npc.world.clock.total_minutes)
			var settlement_id: String = npc.world.settlement_knowledge.directory_id(npc.npc_id, npc.world.settlements)
			if settlement_id != "":
				npc.world.settlement_knowledge.mark_unavailable(settlement_id, _target, npc.world.clock.total_minutes)
		_retry(npc, "Target unavailable.")
		return
	if npc.world.placed_resources.has(_target):
		_retry(npc, "Target unavailable.")
		return
	if _phase == "approaching":
		if npc.is_walking():
			return
		if not HarvestAction.can_reach(npc.world, eye, _target):
			if block == Blocks.SPRING:
				if _move_to_alternate_water_stand(npc):
					return
			if _memory_active:
				npc.memory.mark_failure(_target, npc.world.clock.total_minutes)
				if _try_memory_candidate(npc, block):
					return
				_fall_back_to_search()
				return
			_retry(npc, "Target is out of reach.")
			return
		if _memory_active:
			memory_metrics.remembered_route_resolutions += 1
			if active_objective.kind in ["food", "water"]:
				active_objective.phase = "acquire"
				active_objective.target_pos = _target
				active_objective.target_id = str(block)
		if block == Blocks.SPRING:
			if not _valid_water_stand(npc, eye, _target):
				if not _move_to_alternate_water_stand(npc):
					_retry(npc, "No reachable stand beside water.")
					return
				_phase = "approaching"
				return
			if current.request.action == "fill_bucket":
				var fill_error := WaterActions.fill_bucket(npc.world, bag, eye, _target)
				if fill_error == "":
					_emit_work_sound("pickup", npc, 0.65)
					_remember_interaction_success(npc, Blocks.SPRING)
				_finish(npc, "completed" if fill_error == "" else "failed", fill_error)
				return
			var error := HarvestAction.refill(npc.world, bag, eye)
			if error == "":
				error = npc.survival.recover("drink")
			if error == "":
				_emit_work_sound("drink", npc, 0.75)
				_remember_interaction_success(npc, Blocks.SPRING)
			_finish(npc, "completed" if error == "" else "failed", error)
			return
		var error := _work.begin(npc.world, bag, eye, _target, true)
		if error != "":
			_retry(npc, error)
			return
		_emit_work_sound("swing", npc, 0.55)
		_phase = "working"
	var result := _work.advance(npc.world, bag, eye, delta)
	if result.status == "failed":
		if result.reason == "Inventory is full.":
			_finish(npc, "failed", result.reason)
		else:
			_retry(npc, result.reason)
	elif result.status == "completed":
		current.collected += result.collected
		_emit_work_sound("impact", npc, 0.65)
		_remember_interaction_success(npc, block)
		if current.request.action == "eat":
			var error := npc.survival.recover("eat")
			if error == "":
				_emit_work_sound("eat", npc, 0.75)
			_finish(npc, "completed" if error == "" else "failed", error)
		elif current.collected >= int(current.request.get("quantity", 1)):
			_finish(npc, "completed")
		else:
			_phase = ""

func _is_excluded_farmed_melon(npc: Villager, block: int, cell: Vector3i) -> bool:
	if block != Blocks.MELON or current.is_empty():
		return false
	var request: Dictionary = current.get("request", {})
	var wild_melon_search := String(request.get("resource", "")) in ["melon", "melon_slice", "melon_seeds"]
	return (wild_melon_search or (request.get("action", "") == "eat" and bool(current.get("maintenance", false)))) \
		and npc.world.get_block(cell + Vector3i.DOWN) == Blocks.FARMLAND

func _advance_food_fallback(npc: Villager, block: int, result: Dictionary) -> bool:
	if current.is_empty() or not bool(current.get("maintenance", false)) \
		or current.get("request", {}).get("action", "") != "eat" \
		or String(result.get("code", "")) != "RESOURCE_NOT_FOUND" \
		or _food_fallback_index >= FOOD_FALLBACK_BLOCKS.size() - 1:
		return false
	if FOOD_FALLBACK_BLOCKS[_food_fallback_index] != block:
		return false
	var category := ResourceKinds.category_for_block(block)
	if category != "":
		npc.failures.record_failure("eat", category, _task_origin, "RESOURCE_NOT_FOUND", npc.world.clock.total_minutes)
	_food_fallback_index += 1
	# Each candidate gets its own bounded ResourceSearch pass and skip set; the
	# maintenance eat task remains active until all food classes are checked.
	cancel_navigation()
	_search = null
	_phase = ""
	_target = Vector3i.ZERO
	_target_stand = Vector3i.ZERO
	_skip.clear()
	_memory_candidates.clear()
	_memory_index = 0
	_memory_attempted = 0
	_memory_active = false
	_memory_exhausted = false
	return true

func _food_fallback_block(npc: Villager) -> int:
	var now := npc.world.clock.total_minutes
	while _food_fallback_index < FOOD_FALLBACK_BLOCKS.size() - 1:
		var block: int = FOOD_FALLBACK_BLOCKS[_food_fallback_index]
		var backoff_until := float(_food_search_timeout_backoffs.get(block, 0.0))
		if backoff_until <= now:
			_food_search_timeout_backoffs.erase(block)
			break
		_food_fallback_index += 1
	return FOOD_FALLBACK_BLOCKS[min(_food_fallback_index, FOOD_FALLBACK_BLOCKS.size() - 1)]

func _valid_water_stand(npc: Villager, eye: Vector3, water: Vector3i) -> bool:
	if not npc.world.is_walkable(npc.get_cell()) or npc.get_cell() != _target_stand:
		return false
	if not _refill_search_contains(eye, water):
		return false
	return HarvestAction.can_reach(npc.world, eye, Vector3(water) + Vector3.ONE * 0.5)

func _water_refill_stand(npc: Villager, water: Vector3i, excluded_stand := Vector3i.ZERO) -> Vector3i:
	var stands: Array[Vector3i] = []
	# Steep banks and shoreline blocks can make every directly adjacent cell
	# unusable even though the water remains interactable from nearby ground.
	# Search only within the existing refill interaction radius.
	for dx in range(-3, 4):
		for dz in range(-3, 4):
			if dx == 0 and dz == 0:
				continue
			for dy: int in [1, 0, 2, -1]:
				var stand := water + Vector3i(dx, dy, dz)
				if stand == npc.get_cell() or stand == excluded_stand:
					continue
				if not npc.world.is_walkable(stand):
					continue
				stands.append(stand)
	stands.sort_custom(func(a: Vector3i, b: Vector3i) -> bool:
		return a.distance_squared_to(npc.get_cell()) < b.distance_squared_to(npc.get_cell()))
	for stand: Vector3i in stands:
		var stand_eye := VoxelNavigation.center_of(stand) + Vector3.UP * 1.35
		if not _refill_search_contains(stand_eye, water):
			continue
		if HarvestAction.can_reach(npc.world, stand_eye, Vector3(water) + Vector3.ONE * 0.5):
			return stand
	return Vector3i.ZERO

func _move_to_alternate_water_stand(npc: Villager) -> bool:
	var alternate_stand := _water_refill_stand(npc, _target, _target_stand)
	if alternate_stand == Vector3i.ZERO or alternate_stand == npc.get_cell():
		return false
	if not npc.move_to_cell(alternate_stand, NavigationPolicy.FARM_NODES):
		return false
	_target_stand = alternate_stand
	current["route_timeout_applied"] = false
	return true

static func _refill_search_contains(eye: Vector3, water: Vector3i) -> bool:
	var source := Vector3i(roundi(eye.x), roundi(eye.y), roundi(eye.z))
	return absi(water.x - source.x) <= 3 and absi(water.z - source.z) <= 3 \
		and water.y >= maxi(0, source.y - HarvestAction.WATER_VERTICAL_SCAN) \
		and water.y <= mini(WorldConfig.WORLD_HEIGHT - 1, source.y + HarvestAction.WATER_VERTICAL_SCAN)

## Only committed units, budgets and intentions cross a save boundary. A load
## must find the target and perform any unfinished swing again.
func save_data() -> Dictionary:
	return {"current": current.duplicate(true), "suspended": suspended.duplicate(true), "preferred_bed": VillagerRest.coordinates(rest.preferred)}

static func validate_checkpoint(raw: Variant) -> String:
	if not raw is Dictionary:
		return "Invalid task checkpoint."
	var preferred: Variant = raw.get("preferred_bed", [])
	if not preferred is Array or preferred.size() not in [0, 3]:
		return "Invalid preferred bed."
	for axis: Variant in preferred:
		if not Items.whole(axis, 0, 65535):
			return "Invalid preferred bed coordinate."
	for key: String in ["current", "suspended"]:
		var job: Variant = raw.get(key)
		if not job is Dictionary:
			return "Invalid saved task."
		if job.is_empty():
			continue
		if validate_request(job.get("request")) != "":
			return "Invalid saved intention."
		var count_limit: int = int(job.request.get("quantity", 1)) - 1 if job.request.action == "gather" else 0
		if not Items.whole(job.get("collected"), 0, count_limit) or not Items.whole(job.get("retries"), 0, MAX_RETRIES):
			return "Invalid task progress."
		var budget: Variant = job.get("remaining")
		if not (budget is float or budget is int) or not is_finite(float(budget)) or budget <= 0 or budget > MAX_ROUTE_TIMEOUT:
			return "Invalid task timeout."
		var route_timeout_applied: Variant = job.get("route_timeout_applied", false)
		if not route_timeout_applied is bool:
			return "Invalid route timeout marker."
		if not job.get("maintenance") is bool or (job.maintenance and not SurvivalState.NEED_ACTIONS.values().has(job.request.action)):
			return "Invalid need interruption."
		if key == "suspended" and (job.get("status") != "suspended" or job.maintenance):
			return "Invalid suspended task."
		if key == "current" and job.get("status") not in ["pending", "running"]:
			return "Invalid task state."
	if not raw.suspended.is_empty() and not raw.current.get("maintenance", false):
		return "Suspended task has no active interruption."
	return ""

func restore(raw: Variant) -> String:
	var error := validate_checkpoint(raw)
	if error != "":
		return error
	_reset_execution()
	_social_suspended = false
	current = raw.current.duplicate(true)
	suspended = raw.suspended.duplicate(true)
	var saved_bed: Array = raw.get("preferred_bed", [])
	rest.preferred = BedSites.NONE if saved_bed.is_empty() else Vector3i(saved_bed[0], saved_bed[1], saved_bed[2])
	if not current.is_empty():
		current.status = "pending"
	return ""
