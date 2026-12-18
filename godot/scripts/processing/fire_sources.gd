class_name FireSources
extends RefCounted
## Authoritative registry of campfire simulation and chunk-resident visuals.
## State advances independently of whether a CampfireModel exists.

signal changed(cell: Vector3i)

const LIMIT := 64
const CAMPFIRE_ITEM := "campfire"
const NO_CELL := Vector3i(-1, -1, -1)

var entries := {} # cell -> {state: FireState, id: String, facing: int}
var footprint := {} # cell -> true
var _by_chunk := {}
var _visuals := {}
var _next_id := 1

func get_state(cell: Vector3i) -> FireState:
	var entry: Dictionary = entries.get(cell, {})
	return entry.get("state")

func is_burning(cell: Vector3i) -> bool:
	var state := get_state(cell)
	return state != null and state.is_burning()

func kind_at(cell: Vector3i) -> String:
	return String(entries.get(cell, {}).get("kind", ""))

func nearest(origin: Vector3, radius: float, kind := "campfire") -> Vector3i:
	var best := NO_CELL
	var best_distance := radius * radius
	for cell: Vector3i in entries:
		if kind_at(cell) != kind:
			continue
		var distance := Vector3(cell).distance_squared_to(origin)
		if distance <= best_distance:
			best = cell
			best_distance = distance
	return best

func interaction_cells(world: VoxelWorld, cell: Vector3i) -> Array[Vector3i]:
	var result: Array[Vector3i] = []
	for dir: Vector2i in [Vector2i(0, 1), Vector2i(1, 0), Vector2i(0, -1), Vector2i(-1, 0)]:
		for dy: int in [0, 1, -1]:
			var candidate := cell + Vector3i(dir.x, dy, dir.y)
			if world.is_walkable(candidate) and not result.has(candidate):
				result.append(candidate)
	return result

func can_place(world: VoxelWorld, cell: Vector3i) -> Dictionary:
	if entries.size() >= LIMIT:
		return {"ok": false, "error": "No room for another campfire."}
	if not world.is_inside(cell) or not world.is_inside(cell + Vector3i.UP):
		return {"ok": false, "error": "The campfire does not fit here."}
	if (footprint.has(cell) or footprint.has(cell + Vector3i.UP) or footprint.has(cell + Vector3i.DOWN)
		or world.stations.footprint.has(cell) or world.stations.footprint.has(cell + Vector3i.UP) or world.stations.footprint.has(cell + Vector3i.DOWN)
		or world.beds.footprint.has(cell) or world.beds.footprint.has(cell + Vector3i.UP)
		or world.drops.has(cell) or world.drops.has(cell + Vector3i.UP)):
		return {"ok": false, "error": "That spot is occupied."}
	for other: Vector3i in entries:
		if other == cell or other + Vector3i.UP == cell or other == cell + Vector3i.UP:
			return {"ok": false, "error": "That spot is occupied."}
	if world.get_block(cell) != Blocks.AIR or world.get_block(cell + Vector3i.UP) != Blocks.AIR:
		return {"ok": false, "error": "A campfire needs clear space above the ground."}
	var support := world.get_block(cell + Vector3i.DOWN)
	if not Blocks.is_solid(support) or Blocks.is_water(support):
		return {"ok": false, "error": "A campfire needs solid, dry ground."}
	return {"ok": true, "error": ""}

func place(world: VoxelWorld, cell: Vector3i, facing := 0, initial_fuel := 0.0, kind := "campfire") -> bool:
	var check := can_place(world, cell)
	if not check.ok:
		return false
	var state := FireState.new()
	state.setup(capacity_for_kind(kind), initial_fuel, false, kind == "campfire")
	var id := "%s_%d" % [kind, _next_id]
	_next_id += 1
	_register(cell, {"id": id, "kind": kind, "facing": posmod(facing, 4), "state": state})
	_sync_visual(world, cell)
	changed.emit(cell)
	return true

## Capacity in seconds for a supported fire source kind.
static func capacity_for_kind(kind: String) -> float:
	if kind == "campfire":
		return FireBalance.CAMPFIRE_FUEL_CAPACITY
	if kind == "hearth":
		return FireBalance.HEARTH_FUEL_CAPACITY
	if kind == "torch":
		return FireBalance.TORCH_BURN_SECONDS
	return 0.0

## Supported fire source kinds.
static func kinds() -> Array[String]:
	return ["campfire", "hearth", "torch"]

func place_torch(world: VoxelWorld, cell: Vector3i, facing: int, lit: bool, remaining: float) -> bool:
	var check := can_place(world, cell)
	if not check.ok or not is_finite(remaining) or remaining <= FireState.EPSILON or remaining > FireBalance.TORCH_BURN_SECONDS:
		return false
	var state := FireState.new()
	state.setup(FireBalance.TORCH_BURN_SECONDS)
	if lit:
		state.ignited = true
		state.burn_remaining = remaining
	else:
		state.stored_fuel = remaining
	_register(cell, {"id": "torch_%d" % _next_id, "kind": "torch", "facing": posmod(facing, 4), "state": state})
	_next_id += 1
	_sync_visual(world, cell)
	changed.emit(cell)
	return true

func ignite(cell: Vector3i) -> bool:
	var state := get_state(cell)
	if state == null or not state.ignite():
		return false
	_update_visual(cell)
	changed.emit(cell)
	return true

func extinguish(cell: Vector3i) -> bool:
	var state := get_state(cell)
	if state == null or not state.extinguish():
		return false
	_update_visual(cell)
	changed.emit(cell)
	return true

## Water-bucket extinguishing is one inventory/world transaction. Campfires are
## the only fire sources this action accepts; hearth fuel rules stay separate.
func extinguish_with_bucket(cell: Vector3i, bag: Inventory, slot := -1) -> String:
	if kind_at(cell) != "campfire" or not is_burning(cell):
		return "Aim at a lit campfire to use a water bucket."
	if bag == null:
		return "No inventory."
	return bag.exchange_with_edit({"bucket_water": 1}, {"bucket_empty": 1}, extinguish.bind(cell), slot)

func ignite_placed_torch_from_inventory(cell: Vector3i, bag: Inventory, slot: int) -> String:
	if kind_at(cell) != "torch" or bag == null:
		return "Aim at an unlit placed torch."
	var carried := bag.slot_at(slot)
	if carried.get("item") != "lit_torch":
		return "Hold a lit torch to transfer its flame."
	var target: FireState = get_state(cell)
	var remaining := float(carried.get("burn_remaining", 0.0))
	if target == null or target.is_burning() or remaining <= FireState.EPSILON:
		return "That torch cannot be lit right now."
	if target.stored_fuel + remaining > target.fuel_capacity + FireState.EPSILON:
		return "The placed torch has no room for that much remaining fuel."
	var edit := _transfer_torch_fuel.bind(cell, remaining)
	return bag.consume_torch_with_edit(slot, edit)

func _transfer_torch_fuel(cell: Vector3i, seconds: float) -> bool:
	var target: FireState = get_state(cell)
	if target == null or target.is_burning() or target.stored_fuel + seconds > target.fuel_capacity + FireState.EPSILON:
		return false
	if not is_equal_approx(target.add_fuel(seconds), seconds) or not target.ignite():
		return false
	_update_visual(cell)
	changed.emit(cell)
	return true

func refuel(cell: Vector3i, item: String) -> bool:
	var state := get_state(cell)
	var seconds := FireBalance.fuel_seconds(item)
	if state == null or state.permanent or seconds <= 0.0:
		return false
	if state.add_fuel(seconds) <= 0.0:
		return false
	changed.emit(cell)
	return true

func refuel_with_inventory(cell: Vector3i, bag: Inventory, slot: int) -> String:
	if bag == null:
		return "No inventory."
	if kind_at(cell) == "campfire":
		return "Campfires burn permanently once lit; they do not use fuel."
	var stack := bag.slot_at(slot)
	var item := String(stack.get("item", ""))
	var seconds := FireBalance.fuel_seconds(item)
	var state := get_state(cell)
	if state == null or seconds <= 0.0:
		return "Choose a stick, plank, log or charcoal to refuel the campfire."
	if state.stored_fuel + state.burn_remaining >= state.fuel_capacity - FireState.EPSILON:
		return "The campfire is full of fuel."
	if state.fuel_capacity - state.stored_fuel - state.burn_remaining + FireState.EPSILON < seconds:
		return "There is not enough room for that fuel item."
	var error := bag.exchange_with_edit({item: 1}, {}, refuel.bind(cell, item), slot)
	return "Campfire refueled." if error == "" else error

## Removes a fire source. For campfires [param extra_recovery] carries cooking
## ingredients and products so dismantling never deletes stored items. Every
## stack gets its own landing cell and the whole recovery is planned before any
## state changes, so a full ground fails without losing the campfire either.
func remove(world: VoxelWorld, cell: Vector3i, extra_recovery: Array = [], as_spent := true) -> bool:
	if not entries.has(cell):
		return false
	var entry: Dictionary = entries[cell]
	if entry.kind == "campfire" and entry.state.is_burning():
		return false
	if entry.kind == "torch":
		if world.drops.size() >= world.DROP_LIMIT:
			return false
		var state: FireState = entry.state
		var item := "spent_torch" if not state.is_burning() and state.stored_fuel <= FireState.EPSILON else ("lit_torch" if state.is_burning() else "used_torch")
		var remaining := state.burn_remaining if state.is_burning() else state.stored_fuel
		if not world.spawn_torch_drop(cell, item, remaining):
			return false
		_unregister(cell)
		changed.emit(cell)
		return true
	var recovery: Array[Dictionary] = []
	for stack: Variant in extra_recovery:
		if stack is Dictionary and Items.DEFINITIONS.has(stack.get("item")) and Items.whole(stack.get("count"), 1, Items.DEFINITIONS[stack.item].stack):
			recovery.append({"item": String(stack.item), "count": int(stack.count)})
	if as_spent:
		recovery.append({"item": "spent_campfire", "count": 1})
	recovery.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return String(a.item) < String(b.item))
	var landings: Array[Vector3i] = []
	var planned := {}
	for _entry: Dictionary in recovery:
		var landing := _recovery_landing(world, cell, planned)
		if landing == FireSources.NO_CELL:
			return false
		planned[landing] = true
		landings.append(landing)
	var new_cells := 0
	for landing: Vector3i in planned:
		if not world.drops.has(landing):
			new_cells += 1
	if world.drops.size() + new_cells > world.DROP_LIMIT:
		return false
	_unregister(cell)
	for index in range(recovery.size()):
		world.spawn_drop(landings[index], String(recovery[index].item), int(recovery[index].count))
	changed.emit(cell)
	return true

func _recovery_landing(world: VoxelWorld, cell: Vector3i, planned: Dictionary) -> Vector3i:
	for step in range(0, 12):
		var probe := cell + Vector3i(0, step, 0)
		if not world.is_inside(probe):
			break
		if world.drops.has(probe) or planned.has(probe):
			continue
		return probe
	return FireSources.NO_CELL

func advance(seconds: float) -> void:
	if seconds <= 0.0:
		return
	for cell: Vector3i in entries:
		var state: FireState = entries[cell].state
		if state.advance(seconds):
			_update_visual(cell)
			changed.emit(cell)

func save_data() -> Array:
	var result: Array = []
	for cell: Vector3i in entries:
		var entry: Dictionary = entries[cell]
		result.append({"id": entry.id, "kind": entry.kind, "cell": [cell.x, cell.y, cell.z], "facing": entry.facing, "fire": entry.state.save_data()})
	return result

static func validate_saved(raw: Variant, chunks_x: int, chunks_z: int) -> String:
	if not raw is Array or raw.size() > LIMIT:
		return "invalid saved campfires"
	var seen := {}
	var seen_ids := {}
	for entry: Variant in raw:
		if not entry is Dictionary or not entry.get("id") is String or String(entry.id).strip_edges() == "":
			return "invalid saved campfire"
		var coords: Variant = entry.get("cell")
		if not coords is Array or coords.size() != 3:
			return "invalid saved campfire position"
		if not Items.whole(coords[0], 0, chunks_x * WorldConfig.CHUNK_SIZE - 1) or not Items.whole(coords[1], 1, WorldConfig.WORLD_HEIGHT - 2) or not Items.whole(coords[2], 0, chunks_z * WorldConfig.CHUNK_SIZE - 1):
			return "saved campfire outside world"
		var cell := Vector3i(int(coords[0]), int(coords[1]), int(coords[2]))
		if seen.has(cell):
			return "duplicate saved campfire"
		seen[cell] = true
		if seen_ids.has(String(entry.id)):
			return "duplicate saved fire source identity"
		seen_ids[String(entry.id)] = true
		if not Items.whole(entry.get("facing"), 0, 3):
			return "invalid saved campfire facing"
		var kind := String(entry.get("kind", "campfire"))
		if not FireSources.kinds().has(kind):
			return "invalid saved fire source type"
		var capacity := capacity_for_kind(kind)
		var error := FireState.validate(entry.get("fire"), capacity, kind == "campfire")
		if error != "":
			return error
	return ""

static func validate_saved_world(payload: Dictionary, chunks: Dictionary) -> String:
	var rows: Array = payload.get("campfires", [])
	var occupied := {}
	for station: Variant in payload.get("stations", []):
		var p: Array = station.cell
		var cell := Vector3i(p[0], p[1], p[2])
		occupied[cell] = true
		occupied[cell + Vector3i.UP] = true
	for bed: Variant in payload.get("beds", []):
		var p: Vector3i = Vector3i(bed[0], bed[1], bed[2])
		var facing := int(bed[3])
		occupied[p] = true
		occupied[p + BedSites.DIRECTIONS[facing]] = true
		occupied[p + Vector3i.UP] = true
		occupied[p + BedSites.DIRECTIONS[facing] + Vector3i.UP] = true
	for drop: Variant in payload.get("ground_items", []):
		if drop is Array and drop.size() >= 3:
			occupied[Vector3i(int(drop[0]), int(drop[1]), int(drop[2]))] = true
	for entry: Dictionary in rows:
		var p: Array = entry.cell
		var cell := Vector3i(int(p[0]), int(p[1]), int(p[2]))
		if occupied.has(cell) or occupied.has(cell + Vector3i.UP):
			return "Campfire overlaps another saved object."
		occupied[cell] = true
		occupied[cell + Vector3i.UP] = true
		var layer := WorldConfig.CHUNK_SIZE * WorldConfig.CHUNK_SIZE
		var here: PackedByteArray = chunks.get(WorldConfig.world_to_chunk(cell), PackedByteArray())
		if here.is_empty():
			return "Missing campfire terrain."
		var feet := WorldConfig.chunk_index(WorldConfig.local_from_world(cell))
		if here[feet] != Blocks.AIR or here[feet + layer] != Blocks.AIR:
			return "Campfire intersects terrain."
		var support: PackedByteArray = chunks.get(WorldConfig.world_to_chunk(cell + Vector3i.DOWN), PackedByteArray())
		if support.is_empty():
			return "Missing campfire support."
		var below := WorldConfig.chunk_index(WorldConfig.local_from_world(cell + Vector3i.DOWN))
		if not Blocks.is_solid(int(support[below])) or Blocks.is_water(int(support[below])):
			return "Campfire lacks solid support."
	return ""

func restore(world: VoxelWorld, raw: Array) -> String:
	_next_id = 1
	for entry: Dictionary in raw:
		var coords: Array = entry.cell
		var cell := Vector3i(coords[0], coords[1], coords[2])
		var check := can_place(world, cell)
		if not check.ok:
			return "saved campfire placement is invalid"
		var kind := String(entry.get("kind", "campfire"))
		var capacity := capacity_for_kind(kind)
		var state := FireState.new()
		state.setup(capacity, 0.0, false, kind == "campfire")
		state.restore(entry.fire, kind == "campfire")
		_register(cell, {"id": entry.id, "kind": kind, "facing": int(entry.facing), "state": state})
		var suffix := String(entry.id).get_slice("_", 1)
		if suffix.is_valid_int():
			_next_id = maxi(_next_id, int(suffix) + 1)
		_sync_visual(world, cell)
	return ""

func on_chunk_resident(world: VoxelWorld, chunk_pos: Vector2i) -> void:
	for cell: Vector3i in _by_chunk.get(chunk_pos, []):
		_sync_visual(world, cell)

func on_chunk_released(chunk_pos: Vector2i) -> void:
	for cell: Vector3i in _by_chunk.get(chunk_pos, []):
		_free_visual(cell)

func visual_for(cell: Vector3i) -> Node3D:
	return _visuals.get(cell)

func clear() -> void:
	for cell: Vector3i in _visuals.keys():
		_free_visual(cell)
	entries.clear()
	footprint.clear()
	_by_chunk.clear()
	_next_id = 1

func _register(cell: Vector3i, entry: Dictionary) -> void:
	entries[cell] = entry
	footprint[cell] = true
	var chunk := WorldConfig.world_to_chunk(cell)
	if not _by_chunk.has(chunk):
		_by_chunk[chunk] = []
	_by_chunk[chunk].append(cell)

func _unregister(cell: Vector3i) -> void:
	_free_visual(cell)
	entries.erase(cell)
	footprint.erase(cell)
	var chunk := WorldConfig.world_to_chunk(cell)
	var cells: Array = _by_chunk.get(chunk, [])
	cells.erase(cell)
	if cells.is_empty():
		_by_chunk.erase(chunk)

func _sync_visual(world: VoxelWorld, cell: Vector3i) -> void:
	if world.streaming_enabled and not world.is_chunk_resident(WorldConfig.world_to_chunk(cell)):
		return
	if _visuals.has(cell) and is_instance_valid(_visuals[cell]):
		_update_visual(cell)
		return
	var model_started := Time.get_ticks_usec() if world.profiler.enabled else 0
	var model: Node3D
	if kind_at(cell) == "torch":
		model = TorchWorldModel.new()
		model.setup(is_burning(cell), int(entries[cell].facing))
	elif kind_at(cell) == "hearth":
		model = HearthModel.new()
		model.setup(is_burning(cell))
	else:
		model = CampfireModel.new()
		model.setup(is_burning(cell))
	if world.profiler.enabled:
		world.profiler.record("fire_model_init", Time.get_ticks_usec() - model_started)
	model.position = Vector3(cell)
	var attach_started := Time.get_ticks_usec() if world.profiler.enabled else 0
	world.add_child(model)
	if world.profiler.enabled:
		world.profiler.record("fire_visual_attach", Time.get_ticks_usec() - attach_started)
	_visuals[cell] = model

func _update_visual(cell: Vector3i) -> void:
	var visual: Node = _visuals.get(cell)
	if visual != null and is_instance_valid(visual):
		if visual is CampfireModel:
			(visual as CampfireModel).set_active(is_burning(cell))
		elif visual is HearthModel:
			(visual as HearthModel).set_active(is_burning(cell))
		elif visual is TorchWorldModel:
			(visual as TorchWorldModel).set_lit(is_burning(cell))

func _free_visual(cell: Vector3i) -> void:
	var visual: Node = _visuals.get(cell)
	_visuals.erase(cell)
	if visual == null or not is_instance_valid(visual):
		return
	if visual.is_inside_tree():
		visual.queue_free()
	else:
		visual.free()
