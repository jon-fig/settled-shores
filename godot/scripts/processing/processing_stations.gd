class_name ProcessingStations
extends RefCounted
## Authoritative registry of placed processing stations.
##
## The registry owns station data and simulation. A station is simulated here
## whether or not its chunk is rendered: the visible [FurnaceModel] is created
## and destroyed purely from residency, and never holds state. Removed visuals
## therefore cannot lose processing progress.
##
## Station cells are reserved like bed footprints, so a block edit, structure
## placement or bed placement cannot overwrite one.

signal placed(cell: Vector3i, station: ProcessingStation)
signal removed(cell: Vector3i)

const LIMIT := 64
const NO_CELL := Vector3i(-1, -1, -1)
const FURNACE_ITEM := "furnace"

var entries := {}
## cell -> true. Checked by block edits, structures, beds and navigation.
var footprint := {}
var revision := 0

var _by_chunk := {}
var _visuals := {}
var _next_id := 1

# ---------------------------------------------------------------------------
# Queries
# ---------------------------------------------------------------------------

func count() -> int:
	return entries.size()

func rendered_count() -> int:
	return _visuals.size()

func get_station(cell: Vector3i) -> ProcessingStation:
	return entries.get(cell, null)

func has_station(cell: Vector3i) -> bool:
	return footprint.has(cell)

## Nearest station of [param station_type] whose cell is within [param radius]
## blocks (Chebyshev) of [param origin].
func nearest(origin: Vector3, radius: float, station_type := ProcessingRecipes.STATION_FURNACE) -> ProcessingStation:
	var best: ProcessingStation = null
	var best_distance := radius * radius
	for cell: Vector3i in entries:
		var station: ProcessingStation = entries[cell]
		if station.station_type != station_type:
			continue
		var distance := Vector3(cell).distance_squared_to(origin)
		if distance <= best_distance:
			best_distance = distance
			best = station
	return best

## Interaction positions around a station, nearest first. Used by NPC work.
func interaction_cells(world: VoxelWorld, cell: Vector3i) -> Array[Vector3i]:
	var result: Array[Vector3i] = []
	for dir: Vector2i in [Vector2i(0, 1), Vector2i(1, 0), Vector2i(0, -1), Vector2i(-1, 0)]:
		for dy: int in [0, 1, -1]:
			var candidate := cell + Vector3i(dir.x, dy, dir.y)
			if world.is_walkable(candidate) and not result.has(candidate):
				result.append(candidate)
	return result

# ---------------------------------------------------------------------------
# Placement and removal
# ---------------------------------------------------------------------------

## Validates a single-cell furnace placement without changing anything.
func can_place(world: VoxelWorld, cell: Vector3i, facing: int) -> Dictionary:
	if facing < 0 or facing > 3:
		return {"ok": false, "error": "Invalid station orientation."}
	if entries.size() >= LIMIT:
		return {"ok": false, "error": "No room for another processing station."}
	if not world.is_inside(cell) or not world.is_inside(cell + Vector3i.UP):
		return {"ok": false, "error": "The furnace does not fit inside the world here."}
	if footprint.has(cell) or world.beds.footprint.has(cell) or world.drops.has(cell):
		return {"ok": false, "error": "That cell is already occupied."}
	if world.fire_sources.footprint.has(cell) or world.fire_sources.footprint.has(cell + Vector3i.UP) or world.fire_sources.footprint.has(cell - Vector3i.UP):
		return {"ok": false, "error": "A fire source occupies that space."}
	if world.get_block(cell) != Blocks.AIR or world.get_block(cell + Vector3i.UP) != Blocks.AIR:
		return {"ok": false, "error": "A furnace needs two clear cells."}
	if not Blocks.is_solid(world.get_block(cell + Vector3i.DOWN)) or Blocks.is_water(world.get_block(cell + Vector3i.DOWN)):
		return {"ok": false, "error": "A furnace needs solid, dry ground."}
	return {"ok": true, "error": ""}

## Places a furnace after validating the cell. The returned station is the new
## authoritative record.
func place(world: VoxelWorld, cell: Vector3i, facing: int) -> ProcessingStation:
	var validation_started := Time.get_ticks_usec() if world.profiler.enabled else 0
	var check := can_place(world, cell, facing)
	if world.profiler.enabled:
		world.profiler.record("placement_validate", Time.get_ticks_usec() - validation_started)
	if not bool(check.ok):
		return null
	var station := ProcessingStation.new()
	var registry_started := Time.get_ticks_usec() if world.profiler.enabled else 0
	station.setup(_allocate_id(), ProcessingRecipes.STATION_FURNACE, cell, facing)
	_register(station)
	if world.profiler.enabled:
		world.profiler.record("placement_registry", Time.get_ticks_usec() - registry_started)
	var visual_started := Time.get_ticks_usec() if world.profiler.enabled else 0
	_sync_visual(world, station)
	if world.profiler.enabled:
		world.profiler.record("placement_visual", Time.get_ticks_usec() - visual_started)
	revision += 1
	placed.emit(cell, station)
	return station

## Removes a station and recovers the furnace plus every stored item as ground
## items. Refuses (and changes nothing) when the ground has no room, so no
## stack can be lost or duplicated.
func remove(world: VoxelWorld, cell: Vector3i) -> Dictionary:
	var station: ProcessingStation = entries.get(cell, null)
	if station == null:
		return {"ok": false, "error": "There is no furnace here."}
	var recover: Array[Dictionary] = []
	for slot_name: String in ProcessingStation.SLOT_NAMES:
		var inventory: Inventory = station.slot(slot_name)
		for stack: Dictionary in inventory.stacks():
			recover.append({"item": String(stack.item), "count": int(stack.count)})
	recover.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return String(a.item) < String(b.item))
	recover.append({"item": FURNACE_ITEM, "count": 1})
	var landings: Array[Vector3i] = []
	var planned := {}
	for entry: Dictionary in recover:
		var landing := _landing_for(world, cell, planned)
		planned[landing] = true
		landings.append(landing)
	var new_cells := 0
	for landing: Vector3i in planned:
		if not world.drops.has(landing):
			new_cells += 1
	if world.drops.size() + new_cells > world.DROP_LIMIT:
		return {"ok": false, "error": "Collect ground items before removing the furnace."}
	_unregister(cell)
	for index in range(recover.size()):
		world.spawn_drop(landings[index], String(recover[index].item), int(recover[index].count))
	revision += 1
	removed.emit(cell)
	return {"ok": true, "error": "", "recovered": recover}

## First free landing cell above the station for a distinct stack. Keeping a
## different item out of an existing pile avoids the merge-by-cell rule.
func _landing_for(world: VoxelWorld, cell: Vector3i, planned: Dictionary) -> Vector3i:
	for step in range(0, 12):
		var probe := cell + Vector3i(0, step, 0)
		if not world.is_inside(probe):
			break
		if world.drops.has(probe) or planned.has(probe):
			continue
		return probe
	# Every cell above is occupied; fall back to the station cell itself.
	return cell

func _allocate_id() -> String:
	while _id_in_use("furnace_%d" % _next_id):
		_next_id += 1
	var id := "furnace_%d" % _next_id
	_next_id += 1
	return id

func _id_in_use(id: String) -> bool:
	for station: ProcessingStation in entries.values():
		if station.station_id == id:
			return true
	return false

# ---------------------------------------------------------------------------
# Simulation
# ---------------------------------------------------------------------------

## Advances every station by real seconds. Only stations whose lit state changed
## touch their visual, so a village with many idle furnaces costs a loop over
## the registry and nothing else.
func advance(seconds: float) -> void:
	if entries.is_empty() or seconds <= 0.0:
		return
	for cell: Vector3i in entries:
		var station: ProcessingStation = entries[cell]
		if station.advance(seconds):
			var visual: FurnaceModel = _visuals.get(cell, null)
			if visual != null and is_instance_valid(visual):
				visual.set_active(station.is_active())

## Drops one unit of visual work for tests: replaces advance() with a bounded
## real-time step. Kept as a named entry point so callers read intent.
func step(seconds: float) -> void:
	advance(seconds)

# ---------------------------------------------------------------------------
# Chunk streaming: visuals follow residency, state never does
# ---------------------------------------------------------------------------

func on_chunk_resident(world: VoxelWorld, chunk_pos: Vector2i) -> void:
	var cells: Array = _by_chunk.get(chunk_pos, [])
	for cell: Vector3i in cells:
		_sync_visual(world, entries[cell])

func on_chunk_released(chunk_pos: Vector2i) -> void:
	var cells: Array = _by_chunk.get(chunk_pos, [])
	for cell: Vector3i in cells:
		_free_visual(cell)

func owns_visual(cell: Vector3i) -> bool:
	return _visuals.has(cell)

func visual_for(cell: Vector3i) -> FurnaceModel:
	return _visuals.get(cell, null)

## Recreates any missing visuals for stations whose chunk is currently drawn.
## Used after a world-level rebuild completes.
func sync_visuals(world: VoxelWorld) -> void:
	for cell: Vector3i in entries:
		_sync_visual(world, entries[cell])

func _should_render(world: VoxelWorld, cell: Vector3i) -> bool:
	if not world.streaming_enabled:
		return true
	return world.is_chunk_resident(WorldConfig.world_to_chunk(cell))

func _sync_visual(world: VoxelWorld, station: ProcessingStation) -> void:
	if station == null or not _should_render(world, station.cell):
		return
	var existing: FurnaceModel = _visuals.get(station.cell, null)
	if existing != null and is_instance_valid(existing):
		existing.set_active(station.is_active())
		return
	var model := FurnaceModel.new()
	var model_started := Time.get_ticks_usec() if world.profiler.enabled else 0
	model.setup(station.facing)
	if world.profiler.enabled:
		world.profiler.record("structure_model_init", Time.get_ticks_usec() - model_started)
	model.position = Vector3(station.cell)
	model.set_active(station.is_active())
	var attach_started := Time.get_ticks_usec() if world.profiler.enabled else 0
	world.add_child(model)
	if world.profiler.enabled:
		world.profiler.record("structure_visual_attach", Time.get_ticks_usec() - attach_started)
	_visuals[station.cell] = model

func _free_visual(cell: Vector3i) -> void:
	var model: FurnaceModel = _visuals.get(cell, null)
	_visuals.erase(cell)
	if model == null or not is_instance_valid(model):
		return
	if model.is_inside_tree():
		model.queue_free()
	else:
		if model.get_parent() != null:
			model.get_parent().remove_child(model)
		model.free()

# ---------------------------------------------------------------------------
# Registration
# ---------------------------------------------------------------------------

func _register(station: ProcessingStation) -> void:
	entries[station.cell] = station
	footprint[station.cell] = true
	var chunk_pos := WorldConfig.world_to_chunk(station.cell)
	if not _by_chunk.has(chunk_pos):
		_by_chunk[chunk_pos] = []
	_by_chunk[chunk_pos].append(station.cell)

func _unregister(cell: Vector3i) -> void:
	var station: ProcessingStation = entries.get(cell, null)
	if station == null:
		return
	_free_visual(cell)
	entries.erase(cell)
	footprint.erase(cell)
	var chunk_pos := WorldConfig.world_to_chunk(cell)
	var cells: Array = _by_chunk.get(chunk_pos, [])
	cells.erase(cell)
	if cells.is_empty():
		_by_chunk.erase(chunk_pos)
	else:
		_by_chunk[chunk_pos] = cells

func clear() -> void:
	for cell: Vector3i in _visuals.keys():
		_free_visual(cell)
	entries.clear()
	footprint.clear()
	_by_chunk.clear()
	_visuals.clear()
	_next_id = 1
	revision += 1

# ---------------------------------------------------------------------------
# Persistence
# ---------------------------------------------------------------------------

## Deterministic array ordered by position. An empty array is still written so
## the save shape stays stable after the last furnace is removed.
func save_data() -> Array:
	var cells: Array = entries.keys()
	cells.sort_custom(func(a: Vector3i, b: Vector3i) -> bool:
		if a.x != b.x:
			return a.x < b.x
		if a.y != b.y:
			return a.y < b.y
		return a.z < b.z)
	var result: Array = []
	for cell: Vector3i in cells:
		result.append(entries[cell].save_data())
	return result

## Validates the optional saved station list against the saved terrain. Older
## saves without the key pass with an empty list.
static func validate_saved(payload: Dictionary, chunks: Dictionary) -> String:
	var rows: Variant = payload.get("stations", [])
	if not rows is Array or (rows as Array).size() > LIMIT:
		return "Invalid processing stations."
	var occupied := {}
	for row: Variant in rows:
		var error := ProcessingStation.validate_saved(row)
		if error != "":
			return error
		if String(row.type) != ProcessingRecipes.STATION_FURNACE:
			return "Only furnaces belong in the station list."
		var coords: Array = row.cell
		var cell := Vector3i(int(coords[0]), int(coords[1]), int(coords[2]))
		if cell.x >= int(payload.chunks_x) * WorldConfig.CHUNK_SIZE or cell.z >= int(payload.chunks_z) * WorldConfig.CHUNK_SIZE or cell.y >= WorldConfig.WORLD_HEIGHT - 1:
			return "Processing station outside the world."
		if occupied.has(cell):
			return "Overlapping processing stations."
		occupied[cell] = true
		# A station stands in two clear cells with solid ground. Including its
		# chunk bytes in the save lets this be checked before the session
		# world is replaced.
		var blocks: PackedByteArray = chunks.get(WorldConfig.world_to_chunk(cell), PackedByteArray())
		if blocks.is_empty():
			return "Missing processing station terrain."
		var layer := WorldConfig.CHUNK_SIZE * WorldConfig.CHUNK_SIZE
		var feet := WorldConfig.chunk_index(WorldConfig.local_from_world(cell))
		if blocks[feet] != Blocks.AIR or blocks[feet + layer] != Blocks.AIR:
			return "Processing station intersects terrain."
		var support: PackedByteArray = chunks.get(WorldConfig.world_to_chunk(cell + Vector3i.DOWN), PackedByteArray())
		if support.is_empty():
			return "Missing processing station support."
		var below := WorldConfig.chunk_index(WorldConfig.local_from_world(cell + Vector3i.DOWN))
		if not Blocks.is_solid(int(support[below])) or Blocks.is_water(int(support[below])):
			return "Processing station lacks solid support."
	return ""

## Restores validated saved stations. State is applied before any visual is
## created, so a load never depends on chunk residency.
func restore(world: VoxelWorld, rows: Variant) -> String:
	clear()
	if not rows is Array:
		return "Invalid processing stations."
	for raw: Variant in rows:
		var station := ProcessingStation.new()
		var error := station.restore(raw)
		if error != "":
			clear()
			return error
		if station.station_type != ProcessingRecipes.STATION_FURNACE:
			clear()
			return "Only furnaces belong in the station list."
		if entries.has(station.cell):
			clear()
			return "Overlapping processing stations."
		_register(station)
		_sync_visual(world, station)
	return ""
