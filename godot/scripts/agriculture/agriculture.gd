class_name Agriculture
extends RefCounted
## Voxel IDs own soil and plant occupancy. This sparse index owns calendar
## progress. A change of moisture or crop settles the old interval first.

const IRRIGATION_RADIUS := 3
const MOIST_MINUTES := 36.0 * 60.0
const UPDATE_MINUTES := 15.0
## Gentle rain restoration per existing farm update tick. It more than offsets
## the same tick's drying so non-irrigated soil slowly refills while it rains.
const RAIN_MOISTURE_PER_TICK := 30.0
## At 16x a 15-minute bucket can elapse every rendered frame. Settle a rotating
## slice per bucket instead of scanning every plot; per-plot queries settle on
## demand, so growth stays correct without a full-list pass per frame.
const PLOTS_PER_UPDATE := 64

class Plot:
	var cell: Vector3i
	var crop := ""
	var growth := 0.0
	var moisture := 0.0
	var irrigated := false
	var updated := 0.0

	func stage() -> int:
		if crop == "":
			return -1
		var rule: Dictionary = Crops.TYPES[crop]
		return floori((rule.stages - 1) * growth / float(rule.minutes) + 1e-9)

	func mature() -> bool:
		return crop != "" and growth >= float(Crops.TYPES[crop].minutes)

var world: VoxelWorld
var plots: Dictionary[Vector3i, Plot] = {}
var by_chunk := {}
var dirty_chunks := {}
var elapsed := 0.0
var _next_update := UPDATE_MINUTES
var _settle_cursor := 0
var reservations := {}

func _init(owner: VoxelWorld) -> void:
	world = owner

func advance(minutes: float) -> void:
	if minutes <= 0.0 or not is_finite(minutes):
		return
	elapsed += minutes
	if elapsed < _next_update:
		return
	_next_update = elapsed + UPDATE_MINUTES
	var started := Time.get_ticks_usec() if world.profiler.enabled else 0
	var keys := plots.keys()
	var count := mini(PLOTS_PER_UPDATE, keys.size())
	var raining: bool = world.is_raining
	for i in range(count):
		var plot: Plot = plots[keys[_settle_cursor % keys.size()]]
		_settle_cursor = (_settle_cursor + 1) % keys.size()
		settle(plot)
		if raining and not plot.irrigated and plot.moisture < MOIST_MINUTES:
			plot.moisture = minf(MOIST_MINUTES, plot.moisture + RAIN_MOISTURE_PER_TICK)
			_dirty(plot.cell)
	if world.profiler.enabled:
		world.profiler.record("farm_growth", Time.get_ticks_usec() - started)
		world.profiler.set_gauge("farm_plots", plots.size())
		world.profiler.add_count("farm_plots_settled", count)

## A developer calendar jump applies every plot's elapsed time exactly once.
func settle_all() -> void:
	for plot: Plot in plots.values():
		settle(plot)

func settle(plot: Plot) -> void:
	var minutes := elapsed - plot.updated
	if minutes <= 0.0:
		return
	var was_wet := plot.moisture > 0
	var stage := plot.stage()
	if plot.crop != "":
		var rule: Dictionary = Crops.TYPES[plot.crop]
		var wet := minutes if plot.irrigated else minf(minutes, maxf(0.0, plot.moisture - rule.min_moisture))
		plot.growth = minf(rule.minutes, plot.growth + wet)
	if not plot.irrigated:
		plot.moisture = maxf(0.0, plot.moisture - minutes)
	plot.updated = elapsed
	if was_wet != (plot.moisture > 0) or stage != plot.stage():
		_dirty(plot.cell)

func _dirty(cell: Vector3i) -> void:
	dirty_chunks[WorldConfig.world_to_chunk(cell)] = true

func _sync_soil(cell: Vector3i) -> void:
	var coord := WorldConfig.world_to_chunk(cell)
	var plot: Plot = plots.get(cell)
	if world.get_block(cell) != Blocks.FARMLAND:
		if plot != null:
			plots.erase(cell)
			by_chunk[coord].erase(cell)
			if by_chunk[coord].is_empty():
				by_chunk.erase(coord)
			_dirty(cell)
		return
	if plot == null:
		plot = Plot.new()
		plot.cell = cell
		plot.updated = elapsed
		plots[cell] = plot
		if not by_chunk.has(coord):
			by_chunk[coord] = {}
		by_chunk[coord][cell] = plot
		_refresh_irrigation(plot)
	var crop := Crops.from_block(world.get_block(cell + Vector3i.UP))
	if plot.crop != crop:
		settle(plot)
		plot.crop = crop
		plot.growth = 0.0
	_dirty(cell)

func blocks_changed(changes: Array[Dictionary]) -> void:
	var irrigation := {}
	for change: Dictionary in changes:
		var cell: Vector3i = change.position
		if change.previous == Blocks.FARMLAND or change.block == Blocks.FARMLAND:
			_sync_soil(cell)
		if Blocks.is_crop(change.previous) or Blocks.is_crop(change.block):
			_sync_soil(cell + Vector3i.DOWN)
		if not plots.is_empty() and Blocks.is_water(change.previous) != Blocks.is_water(change.block):
			for plot: Plot in nearby(cell, IRRIGATION_RADIUS, 1):
				irrigation[plot.cell] = plot
	for plot: Plot in irrigation.values():
		_refresh_irrigation(plot)

## Chunk buckets bound water invalidation and local controller observations.
func nearby(cell: Vector3i, radius: int, vertical: int) -> Array[Plot]:
	var result: Array[Plot] = []
	var offset := Vector3i(radius, 0, radius)
	var low := WorldConfig.world_to_chunk(cell - offset)
	var high := WorldConfig.world_to_chunk(cell + offset)
	for x in range(low.x, high.x + 1):
		for z in range(low.y, high.y + 1):
			var bucket: Dictionary = by_chunk.get(Vector2i(x, z), {})
			for pos: Vector3i in bucket:
				var delta := pos - cell
				if absi(delta.y) <= vertical and delta.x * delta.x + delta.z * delta.z <= radius * radius:
					result.append(bucket[pos])
	return result

func has_water(cell: Vector3i) -> bool:
	for z in range(-IRRIGATION_RADIUS, IRRIGATION_RADIUS + 1):
		for x in range(-IRRIGATION_RADIUS, IRRIGATION_RADIUS + 1):
			if x*x + z*z > IRRIGATION_RADIUS * IRRIGATION_RADIUS:
				continue
			for y in range(-1, 2):
				if Blocks.is_water(world.get_block(cell + Vector3i(x, y, z))):
					return true
	return false

func _refresh_irrigation(plot: Plot) -> void:
	settle(plot)
	plot.irrigated = has_water(plot.cell)
	if plot.irrigated:
		if plot.moisture == 0.0:
			_dirty(plot.cell)
		plot.moisture = MOIST_MINUTES

func water_plot(plot: Plot) -> bool:
	settle(plot)
	if plot.moisture >= MOIST_MINUTES:
		return false
	plot.moisture = MOIST_MINUTES
	_dirty(plot.cell)
	return true

func harvest(plot: Plot) -> bool:
	settle(plot)
	if not plot.mature():
		return false
	var rule: Dictionary = Crops.TYPES[plot.crop]
	if rule.regrow_stage < 0:
		return world.remove_block(plot.cell + Vector3i.UP)
	plot.growth = float(rule.minutes) * rule.regrow_stage / (rule.stages - 1)
	_dirty(plot.cell)
	return true

func info(cell: Vector3i) -> Dictionary:
	var plot: Plot = plots.get(cell)
	if plot == null:
		return {}
	settle(plot)
	var left := 0.0
	var eta: Variant = null
	if plot.crop != "":
		var rule: Dictionary = Crops.TYPES[plot.crop]
		left = rule.minutes - plot.growth
		if plot.irrigated or left <= maxf(0.0, plot.moisture - rule.min_moisture):
			eta = left
	return {"soil": [cell.x, cell.y, cell.z], "crop": plot.crop, "stage": plot.stage(),
		"growth_minutes": plot.growth, "moisture_minutes": plot.moisture, "irrigated": plot.irrigated,
		"mature": plot.mature(), "wet_minutes_needed": left, "minutes_until_mature": eta}

func save_data() -> Array:
	var rows := []
	for plot: Plot in plots.values():
		settle(plot)
		rows.append([plot.cell.x, plot.cell.y, plot.cell.z, plot.crop, plot.growth, plot.moisture])
	return rows

## Cross-check the optional records with authoritative voxel bytes before
## replacing the playing session. Unknown or missing plants are a load error.
static func validate_saved(payload: Dictionary, chunks: Dictionary) -> String:
	var rows: Variant = payload.get("agriculture", [])
	if not rows is Array:
		return "Invalid agriculture data."
	var soils := 0
	var plants := 0
	var layer := WorldConfig.CHUNK_SIZE * WorldConfig.CHUNK_SIZE
	for raw: PackedByteArray in chunks.values():
		soils += raw.count(Blocks.FARMLAND)
		# Count only crop blocks directly above farmland. Natural melon clusters
		# share the melon crop block id but are not farm-plot plants.
		for index in range(layer, raw.size()):
			if raw[index - layer] != Blocks.FARMLAND:
				continue
			var above := int(raw[index])
			for rule: Dictionary in Crops.TYPES.values():
				if above == int(rule.block):
					plants += 1
					break
	if rows.size() != soils:
		return "Missing or extra farmland record."
	var seen := {}
	for row: Variant in rows:
		if not row is Array or row.size() != 6 or not row[3] is String:
			return "Invalid farmland record."
		if not Items.whole(row[0], 0, payload.chunks_x * WorldConfig.CHUNK_SIZE - 1) or not Items.whole(row[2], 0, payload.chunks_z * WorldConfig.CHUNK_SIZE - 1) or not Items.whole(row[1], 0, WorldConfig.WORLD_HEIGHT - 1):
			return "Farmland outside world."
		var cell := Vector3i(row[0], row[1], row[2])
		var bytes: PackedByteArray = chunks.get(WorldConfig.world_to_chunk(cell), PackedByteArray())
		var idx := WorldConfig.chunk_index(WorldConfig.local_from_world(cell))
		if seen.has(cell) or bytes.is_empty() or bytes[idx] != Blocks.FARMLAND:
			return "Farmland does not match saved terrain."
		seen[cell] = true
		var above := idx + WorldConfig.CHUNK_SIZE * WorldConfig.CHUNK_SIZE
		var crop := Crops.from_block(bytes[above]) if above < bytes.size() else ""
		if crop != row[3]:
			return "Crop does not match saved terrain."
		if crop != "":
			plants -= 1
		var duration := float(Crops.TYPES[crop].minutes) if crop != "" else 0.0
		if not _in_range(row[4], duration) or not _in_range(row[5], MOIST_MINUTES):
			return "Invalid crop growth or moisture."
	return "" if plants == 0 else "Saved crop lacks farmland."

static func _in_range(value: Variant, maximum: float) -> bool:
	return (value is int or value is float) and is_finite(float(value)) and value >= 0 and value <= maximum

func restore(rows: Array) -> void:
	for row: Array in rows:
		var cell := Vector3i(row[0], row[1], row[2])
		_sync_soil(cell)
		var plot := plots[cell]
		plot.growth = row[4]
		plot.moisture = MOIST_MINUTES if plot.irrigated else float(row[5])

## Coalesce repeated stage changes and upload only a few dirty chunks per frame.
func flush_visuals(limit := 2) -> void:
	var started := Time.get_ticks_usec() if world.profiler.enabled else 0
	var count := 0
	for coord: Vector2i in dirty_chunks.keys():
		var node: ChunkNode = world.chunk_nodes.get(coord)
		if node != null:
			node.set_farm_batches(FarmArt.batches(by_chunk.get(coord, {})))
		dirty_chunks.erase(coord)
		count += 1
		if count >= limit:
			break
	if count > 0 and world.profiler.enabled:
		world.profiler.record("farm_visuals", Time.get_ticks_usec() - started)
