class_name LlmObservationBuilder
extends RefCounted
## Builds a compact, bounded semantic observation for one villager.
##
## Restrictions are intentional:
##   - only the actor's own inventory and equipment;
##   - nearby villagers by distance, never their inventories;
##   - only surface-visible resources within a small radius;
##   - only speech this actor actually received in its perception inbox;
##   - remembered locations are the actor's own bounded memory.
## No raw chunks, navigation graphs or hidden underground resources are exposed.

const SIGHT_RADIUS := 10.0
const RESOURCE_RADIUS := 8
const BED_RADIUS := 10.0
const MAX_NEARBY_VILLAGERS := 5
const MAX_SPEECH := 4
const MAX_OTHER_EVENTS := 2
const MAX_RESOURCES := 4
const MAX_MEMORY := 8
const MAX_TEXT_CHARS := 3800

var manager: NpcManager = null
var npc: Villager = null
var memory: Array = []
var history: Array = []

func _init(p_manager: NpcManager, p_npc: Villager, p_memory: Array = [], p_history: Array = []) -> void:
	manager = p_manager
	npc = p_npc
	memory = p_memory
	history = p_history

func build() -> Dictionary:
	if npc == null or npc.world == null or manager == null:
		return {}
	var world := npc.world
	var now_seconds := manager.social.now_seconds()
	var current := _task_summary()
	var satiety := float(npc.survival.needs.satiety)
	var hydration := float(npc.survival.needs.hydration)
	var survival_warnings: Array[String] = []
	if satiety <= 20.0:
		survival_warnings.append("EXTREME HUNGER: eat now; at zero satiety hydration drains 1.5x faster.")
	if hydration <= 20.0:
		survival_warnings.append("EXTREME DEHYDRATION: drink water now; hydration at zero is fatal.")
	var observation := {
		"time": world.clock.label(),
		"day_phase": DailyRoutine.phase(world.clock, npc.npc_id),
		"position": _coords(npc.get_cell()),
		"needs": {
			"satiety": roundi(float(npc.survival.needs.satiety)),
			"hydration": roundi(float(npc.survival.needs.hydration)),
			"energy": roundi(float(npc.survival.needs.energy)),
		},
		"survival_warning": " ".join(survival_warnings),
		"survival_warnings": survival_warnings,
		"pending_nutrition": {
			"satiety": roundi(npc.survival.pending_gain("satiety")),
			"hydration": roundi(npc.survival.pending_gain("hydration")),
		},
		"activity": current,
		"inventory": _inventory(),
		"equipped": npc.survival.inventory.equipped,
		"nearby_villagers": _nearby_villagers(),
		"nearby_resources": _scan_resources(),
		"remembered_resources": _remembered_resources(),
		"features": _features(),
		"farm": _farm(),
		"settlement": _settlement_info(),
		"speech": _speech(now_seconds),
		"recent_events": _other_events(now_seconds),
		"recent_outcomes": _recent_outcomes(),
		"objectives": "Survive, maintain needs, and help the village.",
		"memory_note": "Bounded session memory; no global map knowledge.",
	}
	return observation

## Stable compact JSON. Optional sections are dropped before the payload can
## exceed the input budget; the core identity, needs, activity and inventory stay.
func render(observation: Dictionary) -> String:
	if observation.is_empty():
		return "{}"
	var text := JSON.stringify(observation)
	if text.length() <= MAX_TEXT_CHARS:
		return text
	var trimmed: Dictionary = observation.duplicate(true)
	for key: String in ["remembered_resources", "recent_events", "nearby_villagers", "nearby_resources"]:
		trimmed.erase(key)
		text = JSON.stringify(trimmed)
		if text.length() <= MAX_TEXT_CHARS:
			return text
	return JSON.stringify(trimmed)

func estimate_text_tokens(text: String) -> int:
	return LlmConfig.estimate_tokens(text)

## Home settlement identity, home hearth state and nearby home beds.
func _settlement_info() -> Dictionary:
	var info := {"home_assigned": false, "nearby_settlements": []}
	if npc == null or npc.world == null:
		return info
	var nearby: Array[Dictionary] = []
	for candidate: Dictionary in npc.world.settlements.get_all():
		var candidate_cell := SettlementRegistry._cell_of(candidate)
		var distance := Vector3(npc.get_cell()).distance_to(Vector3(candidate_cell))
		if distance <= 24.0:
			var candidate_fire: FireState = npc.world.fire_sources.get_state(candidate_cell)
			nearby.append({"id": String(candidate.get("id", "")), "name": String(candidate.get("name", "")), "distance": snappedf(distance, 0.1), "hearth_burning": candidate_fire.is_burning() if candidate_fire != null else false, "hearth_fuel_seconds": roundi(candidate_fire.stored_fuel + candidate_fire.burn_remaining) if candidate_fire != null else 0})
	nearby.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a.distance) < float(b.distance))
	info.nearby_settlements = nearby.slice(0, 3)
	var home := npc.world.home_settlement(npc.npc_id)
	if home.is_empty():
		return info
	info.home_assigned = true
	info["home_settlement"] = {
		"id": String(home.get("id", "")),
		"name": String(home.get("name", "")),
		"radius": int(home.get("radius", 0)),
	}
	var cell_value: Variant = home.get("cell", [])
	if not (cell_value is Array) or cell_value.size() != 3:
		return info
	var hearth_cell := Vector3i(int(cell_value[0]), int(cell_value[1]), int(cell_value[2]))
	info["home_distance"] = snappedf(npc.get_world_position().distance_to(Vector3(hearth_cell) + Vector3.ONE * 0.5), 0.1)
	var state: FireState = npc.world.fire_sources.get_state(hearth_cell)
	if state != null:
		info["home_hearth"] = {
			"cell": _coords(hearth_cell),
			"burning": bool(state.is_burning()),
			"fuel_seconds": roundi(maxf(0.0, state.stored_fuel + state.burn_remaining)),
		}
	var beds := []
	var available_beds := 0
	for bed_cell: Vector3i in npc.world.beds.entries.keys():
		if absf(hearth_cell.distance_to(bed_cell)) <= int(home.get("radius", 0)):
			var available := npc.world.beds.owner(bed_cell) == null
			if beds.size() < 4:
				beds.append({"cell": _coords(bed_cell), "available": available})
			available_beds += int(available)
	info["home_beds"] = beds
	info["available_home_beds"] = available_beds
	return info

func _task_summary() -> Dictionary:
	var task: Dictionary = npc.tasks.current
	var request: Dictionary = task.get("request", {})
	var activity := {
		"state": npc.get_state_name(),
		"task": String(request.get("action", "")) if not request.is_empty() else "",
		"status": String(task.get("status", "")) if not task.is_empty() else "",
		"resource": String(request.get("resource", "")),
		"recipe": String(request.get("recipe", "")),
		"collected": int(task.get("collected", 0)),
		"quantity": int(request.get("quantity", 1)),
		"remaining_seconds": roundf(float(task.get("remaining", 0.0)) * 10.0) / 10.0,
		"maintenance": bool(task.get("maintenance", false)),
		"rest_phase": npc.tasks.rest.phase,
	}
	return activity

func _inventory() -> Array:
	var result: Array = []
	for stack: Dictionary in npc.survival.inventory.stacks():
		result.append({"item": String(stack.get("item", "")), "count": int(stack.get("count", 0))})
	return result

func _nearby_villagers() -> Array:
	var result: Array = []
	var origin := npc.get_world_position()
	for other: Villager in manager.npcs:
		if other == npc or not is_instance_valid(other):
			continue
		var distance := origin.distance_to(other.get_world_position())
		if distance > SIGHT_RADIUS:
			continue
		var task: Dictionary = other.tasks.current
		var request: Dictionary = task.get("request", {})
		result.append({
			"id": other.npc_id,
			"name": other.display_name,
			"distance": snappedf(distance, 0.1),
			"state": other.get_state_name(),
			"activity": String(request.get("action", "")),
			"directed": false,
		})
	result.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a.distance) < float(b.distance))
	return result.slice(0, MAX_NEARBY_VILLAGERS)

func _speech(now_seconds: float) -> Array:
	var directed: Array = []
	var overheard: Array = []
	for event: Dictionary in npc.inbox.pending(now_seconds):
		if String(event.get("type", "")) != WorldEvent.TYPE_SPEECH:
			continue
		var metadata: Dictionary = event.get("metadata", {})
		var entry := {
			"id": String(event.get("id", "")),
			"source": String(event.get("source", "")),
			"from": String(metadata.get("speaker_name", event.get("source", ""))),
			"text": String(event.get("text", "")),
			"directed": bool(event.get("directed_at_me", false)),
		}
		if entry.directed:
			directed.append(entry)
		else:
			overheard.append(entry)
		if directed.size() + overheard.size() >= MAX_SPEECH:
			break
	var result: Array = directed + overheard
	return result.slice(0, MAX_SPEECH)

func _other_events(now_seconds: float) -> Array:
	var result: Array = []
	for event: Dictionary in npc.inbox.pending(now_seconds):
		var event_type := String(event.get("type", ""))
		if event_type == WorldEvent.TYPE_SPEECH:
			continue
		var text := String(event.get("text", ""))
		if text == "":
			text = String((event.get("metadata", {}) as Dictionary).get("status", event_type))
		result.append({"type": event_type, "text": text})
		if result.size() >= MAX_OTHER_EVENTS:
			break
	return result

func _recent_outcomes() -> Array:
	var result: Array = []
	for entry: Dictionary in history:
		if not entry.has("status"):
			continue
		var compact := {
			"action": String(entry.get("action", "")),
			"status": String(entry.get("status", "")),
			"reason": String(entry.get("reason", "")),
			"collected": int(entry.get("collected", 0)),
		}
		for key: String in ["code", "budget_exhausted", "area_complete", "memory_assisted", "memory_source", "resource"]:
			if entry.has(key):
				compact[key] = entry[key]
		result.append(compact)
		if result.size() >= 3:
			break
	return result

## Compact merged view of the authoritative personal resource memory and the
## villager's settlement directory. Entries are deduplicated by cell and capped;
## the full directory is never serialized. `memory` is retained for older
## callers/tests that supplied an explicit observation memory list.
func _remembered_resources() -> Array:
	var origin := npc.get_cell()
	var merged := {}
	for entry: Dictionary in npc.memory.entries.values():
		var key := ResourceMemory.key_of(ResourceMemory.cell_of(entry))
		var copy := entry.duplicate(true)
		copy["source"] = "personal"
		merged[key] = copy
	if npc.world != null:
		var settlement_id: String = npc.world.settlement_knowledge.directory_id(npc.npc_id, npc.world.settlements)
		var directory := npc.world.settlement_knowledge.directory(settlement_id, false)
		if directory != null:
			for entry: Dictionary in directory.entries.values():
				var key := ResourceMemory.key_of(ResourceMemory.cell_of(entry))
				if merged.has(key):
					continue
				var copy := entry.duplicate(true)
				copy["source"] = "settlement"
				merged[key] = copy
	var result: Array = []
	for entry: Dictionary in merged.values():
		var cell := ResourceMemory.cell_of(entry)
		var distance := Vector2i(cell.x - origin.x, cell.z - origin.z).length()
		if distance > 32.0:
			continue
		var status := "available" if bool(entry.get("available", false)) else "depleted_or_missing"
		if bool(entry.get("inconclusive", false)):
			status = "route_inconclusive"
		result.append({
			"resource": ResourceKinds.label(String(entry.get("category", ""))),
			"category": String(entry.get("category", "")),
			"position": [cell.x, cell.y, cell.z],
			"distance": snappedf(distance, 0.1),
			"source": String(entry.get("source", "personal")),
			"status": status,
		})
	result.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if String(a.status) != String(b.status):
			return String(a.status) == "available"
		return float(a.distance) < float(b.distance))
	# Legacy explicit observation memory entries are still honoured when they
	# carry a resource/position pair not already represented.
	for entry: Dictionary in memory:
		var pos: Array = entry.get("position", [])
		if pos.size() != 3:
			continue
		var cell := Vector3i(int(pos[0]), int(pos[1]), int(pos[2]))
		if merged.has(ResourceMemory.key_of(cell)):
			continue
		var distance := Vector2i(cell.x - origin.x, cell.z - origin.z).length()
		if distance > 32.0:
			continue
		result.append({"resource": String(entry.get("resource", "")), "position": pos.duplicate(), "distance": snappedf(distance, 0.1), "source": "personal", "status": "observed"})
	return result.slice(0, MAX_MEMORY)

func _farm() -> Dictionary:
	var origin := npc.get_cell()
	var result := {"plots": [], "tillable": []}
	var nearby := npc.world.farm.nearby(origin, RESOURCE_RADIUS, 3)
	nearby.sort_custom(func(a: Agriculture.Plot, b: Agriculture.Plot) -> bool: return a.cell.distance_squared_to(origin) < b.cell.distance_squared_to(origin))
	for plot: Agriculture.Plot in nearby:
		if result.plots.size() >= 3:
			break
		var soil := plot.cell
		if _surface_y(soil) > soil.y + (1 if plot.crop != "" else 0):
			continue
		npc.world.farm.settle(plot)
		var remaining := 0
		if plot.crop != "":
			remaining = maxi(0, int(float(Crops.TYPES[plot.crop]["minutes"]) - plot.growth))
		result.plots.append({
			"soil": _coords(soil), "crop": plot.crop, "stage": plot.stage(),
			"ripe": plot.mature(), "wet": plot.moisture > 0,
			"moisture_minutes": int(plot.moisture), "irrigated": plot.irrigated,
			"minutes_left": remaining,
		})
	for dir: Vector2i in VoxelNavigation.DIRS_4:
		var soil := origin + Vector3i(dir.x, 0, dir.y)
		soil.y = _surface_y(soil)
		if npc.world.get_block(soil) in [Blocks.GRASS, Blocks.DIRT] and absi(soil.y - origin.y) <= 2 and FarmActions.clear_above(npc.world, soil):
			result.tillable.append(_coords(soil))
			if result.tillable.size() >= 3:
				break
	var materials := {}
	for id: String in ["wheat_seed", "carrot_seeds", "potato_seeds", "tomato_seeds", "melon_seeds", "carrot", "potato", "tomato_seed", "melon_slice"]:
		var count := npc.survival.inventory.count(id)
		if count > 0:
			materials[id] = count
	result["planting_materials"] = materials
	result["tools"] = {
		"stone_hoe": npc.survival.inventory.count("stone_hoe"),
		"bucket_water": npc.survival.inventory.count("bucket_water"),
	}
	return result

func _features() -> Dictionary:
	var beds: Array = []
	var furnaces: Array = []
	var fires: Array = []
	var origin := npc.get_world_position()
	for cell: Vector3i in npc.world.beds.entries:
		var center := VoxelNavigation.center_of(cell)
		var distance := origin.distance_to(center)
		if distance <= BED_RADIUS:
			beds.append({"position": _coords(cell), "distance": snappedf(distance, 0.1)})
	# Furnace status is enough to decide whether a walk is worthwhile; the
	# authoritative check still happens in the task executor.
	for cell: Vector3i in npc.world.stations.entries:
		var station: ProcessingStation = npc.world.stations.entries[cell]
		var distance := origin.distance_to(VoxelNavigation.center_of(cell))
		if distance > BED_RADIUS:
			continue
		furnaces.append({
			"position": _coords(cell),
			"distance": snappedf(distance, 0.1),
			"state": String(station.status().state),
			"recipe": String(station.recipe()),
			"progress_ratio": snappedf(float(station.status().ratio), 0.01),
			"logs": station.input.count("log"),
			"fuel": station.fuel.stacks(),
			"charcoal": station.output.count("charcoal"),
			"food_output": _prepared_output(station),
		})
	for cell: Vector3i in npc.world.fire_sources.entries:
		if npc.world.fire_sources.kind_at(cell) != "campfire":
			continue
		var state: FireState = npc.world.fire_sources.get_state(cell)
		var distance := origin.distance_to(VoxelNavigation.center_of(cell))
		if distance > BED_RADIUS:
			continue
		fires.append({
			"position": _coords(cell),
			"distance": snappedf(distance, 0.1),
			"burning": state.is_burning(),
			"burn_seconds": snappedf(state.burn_remaining, 0.1),
			"stored_fuel_seconds": snappedf(state.stored_fuel, 0.1),
			"cooking": _campfire_cooking(cell),
		})
	fires.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a.distance) < float(b.distance))
	return {"beds_nearby": beds.slice(0, 3), "furnaces_nearby": furnaces.slice(0, 2), "campfires_nearby": fires.slice(0, 2)}

## Bounded output summary for a cooking station. Only prepared food is reported;
## fuel, ingredients and returned containers stay out of the prompt budget.
func _prepared_output(station: ProcessingStation) -> Dictionary:
	var result := {}
	for item: String in ["baked_potato", "bread", "vegetable_soup", "hearty_vegetable_stew"]:
		var count := station.output.count(item)
		if count > 0:
			result[item] = count
	return result

func _campfire_cooking(cell: Vector3i) -> Dictionary:
	var station: ProcessingStation = npc.world.campfire_cooking.station_at(cell)
	if station == null:
		return {}
	return {
		"state": String(station.status().state),
		"recipe": String(station.recipe()),
		"progress_ratio": snappedf(float(station.status().ratio), 0.01),
		"output": _prepared_output(station),
	}

func _scan_resources() -> Array:
	var origin := npc.get_cell()
	var found := {}
	for dx in range(-RESOURCE_RADIUS, RESOURCE_RADIUS + 1):
		for dz in range(-RESOURCE_RADIUS, RESOURCE_RADIUS + 1):
			var column := Vector3i(origin.x + dx, 0, origin.z + dz)
			if not npc.world.is_inside(column):
				continue
			var top := _surface_y(column)
			if top < 0:
				continue
			for depth in range(0, 4):
				var y := top - depth
				if y < 0:
					continue
				var cell := Vector3i(column.x, y, column.z)
				var resource := _classify(npc.world.get_block(cell))
				if resource == "":
					continue
				var entry: Dictionary = found.get(resource, {
					"resource": resource, "count": 0, "nearest": [], "distance": INF,
				})
				entry.count = int(entry.count) + 1
				var distance := Vector2(cell.x - origin.x, cell.z - origin.z).length()
				if distance < float(entry.distance):
					entry.distance = distance
					entry.nearest = _coords(cell)
				found[resource] = entry
	var result: Array = []
	for entry: Dictionary in found.values():
		var distance := float(entry.distance)
		result.append({
			"resource": String(entry.resource),
			"count": int(entry.count),
			"nearest": entry.nearest,
			"distance": snappedf(distance, 0.1),
		})
	result.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a.distance) < float(b.distance))
	result = result.slice(0, MAX_RESOURCES)
	# A legitimately observed surface resource is a valid discovery source for
	# both personal and (when applicable) settlement knowledge. This stays
	# bounded to the same small scan and never reads hidden underground data.
	if npc != null and npc.world != null:
		var now := npc.world.clock.total_minutes
		for entry: Dictionary in result:
			var nearest: Array = entry.get("nearest", [])
			if nearest.size() != 3:
				continue
			var cell := Vector3i(int(nearest[0]), int(nearest[1]), int(nearest[2]))
			var block := npc.world.get_block(cell)
			var category := ResourceKinds.category_for_block(block)
			if category != "":
				npc.remember_resource(cell, category, block, Vector3i.ZERO, now, "observation")
	return result

func _surface_y(column: Vector3i) -> int:
	var chunk: Chunk = npc.world.chunks.get(WorldConfig.world_to_chunk(column))
	if chunk == null:
		return -1
	var local := WorldConfig.local_from_world(column)
	for y in range(chunk.get_max_non_air_y(), -1, -1):
		if chunk.get_block(Vector3i(local.x, y, local.z)) != Blocks.AIR:
			return y
	return -1

## Resource classification is shared with deterministic discovery and memory.
## A new gatherable block therefore appears here without a second hardcoded
## list. Observation is read-only: harvest eligibility still comes from the
## authoritative interaction rules.
func _classify(block: int) -> String:
	return ResourceKinds.observation_category(block)

func _coords(cell: Vector3i) -> Array:
	return [cell.x, cell.y, cell.z]
