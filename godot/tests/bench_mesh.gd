extends SceneTree
## Manual meshing benchmark (not a pass/fail suite):
##   godot --headless --path godot --script res://tests/bench_mesh.gd
##
## Builds every chunk of a 4x4 medium-detail world, records visible quads,
## triangles, mesh/collision cost and a memory estimate, then runs the same
## exposed faces through a 2D greedy rectangle counter. Two counters are shown:
## one ignoring per-block tint (best case) and one quantising the existing
## deterministic tint into four buckets (what a merging mesher would have to do
## to avoid visibly changing the art direction).

const SEED := 2026
const CHUNKS := 4
const GRID_WIDTH := 16
const GRID_HEIGHT := 64

var _tint_grids := {}
var _plain_grids := {}

func _initialize() -> void:
	_run()

func _run() -> void:
	var world = load("res://scenes/world.tscn").instantiate()
	root.add_child(world)
	var generate_started := Time.get_ticks_usec()
	world.generate(SEED, CHUNKS, CHUNKS, false)
	var generate_ms := float(Time.get_ticks_usec() - generate_started) / 1000.0

	var mesh_started := Time.get_ticks_usec()
	var geometries := {}
	var total_faces := 0
	for chunk_pos: Vector2i in world.chunks.keys():
		var geometry: Dictionary = ChunkMesher.build_chunk_geometry(world.chunks, chunk_pos)
		geometries[chunk_pos] = geometry
		total_faces += int(geometry["face_count"])
	var mesh_ms := float(Time.get_ticks_usec() - mesh_started) / 1000.0

	var collision_started := Time.get_ticks_usec()
	for chunk_pos: Vector2i in geometries.keys():
		var faces: PackedVector3Array = geometries[chunk_pos]["faces"]
		if faces.size() >= 3:
			var shape := ConcavePolygonShape3D.new()
			shape.set_faces(faces)
	var collision_ms := float(Time.get_ticks_usec() - collision_started) / 1000.0

	# Count exposed faces and build one 16x16 slice per face orientation/slice.
	var analysis_started := Time.get_ticks_usec()
	var exposed := _collect_exposed_faces(world)
	var material_quads := _count_greedy(_plain_grids, false)
	var tint_quads := _count_greedy(_tint_grids, true)
	var analysis_ms := float(Time.get_ticks_usec() - analysis_started) / 1000.0

	# Measure the actual bounded queue against real chunk nodes after the same
	# warm-up the loading screen performs.
	ChunkMesher.warm_up()
	Vegetation.warm_up()
	var prep_started := Time.get_ticks_usec()
	world.begin_preparation()
	var steps := 0
	var longest_step := 0.0
	var step_times := PackedFloat32Array()
	while world.is_preparing():
		var step_started := Time.get_ticks_usec()
		world.step_preparation(5.0)
		var step_ms := float(Time.get_ticks_usec() - step_started) / 1000.0
		longest_step = maxf(longest_step, step_ms)
		step_times.append(step_ms)
		steps += 1
	var prep_ms := float(Time.get_ticks_usec() - prep_started) / 1000.0

	var vertices := total_faces * 6
	var triangles := total_faces * 2
	var mesh_bytes := vertices * (12 + 12 + 16)
	var collision_bytes := vertices * 12
	print("=== Good Blocks meshing benchmark (headless debug, %dx%d chunks, seed %d) ===" % [CHUNKS, CHUNKS, SEED])
	print("generation (data only): %.1f ms | %d blocks" % [generate_ms, int(world.get_world_state()["non_air_blocks"])])
	print("current mesher: %.2f ms total, %.2f ms/chunk" % [mesh_ms, mesh_ms / float(world.chunks.size())])
	print("visible geometry: %d quads, %d triangles, %d vertices" % [total_faces, triangles, vertices])
	print("collision set_faces: %.2f ms total" % collision_ms)
	print("memory estimate: mesh %.2f MB + collision %.2f MB = %.2f MB" % [
		float(mesh_bytes) / 1048576.0,
		float(collision_bytes) / 1048576.0,
		float(mesh_bytes + collision_bytes) / 1048576.0,
	])
	print("exposed faces counted: %d (mesher quads %d)" % [exposed, total_faces])
	print("greedy analysis time: %.2f ms" % analysis_ms)
	print("greedy, material only: %d quads (%.1f%% fewer)" % [
		material_quads, 100.0 * (1.0 - float(material_quads) / float(maxi(1, total_faces))),
	])
	print("greedy, 4 tint buckets: %d quads (%.1f%% fewer)" % [
		tint_quads, 100.0 * (1.0 - float(tint_quads) / float(maxi(1, total_faces))),
	])
	step_times.sort()
	print("incremental preparation: %.1f ms wall, %d steps, longest step %.2f ms, median %.2f ms, p95 %.2f ms" % [
		prep_ms, steps, longest_step,
		step_times[step_times.size() / 2] if not step_times.is_empty() else 0.0,
		step_times[floori(step_times.size() * 0.95)] if not step_times.is_empty() else 0.0,
	])
	world.free()
	quit()

func _collect_exposed_faces(world: VoxelWorld) -> int:
	var count := 0
	var face_dirs := [
		Vector3i(1, 0, 0), Vector3i(-1, 0, 0),
		Vector3i(0, 1, 0), Vector3i(0, -1, 0),
		Vector3i(0, 0, 1), Vector3i(0, 0, -1),
	]
	for chunk_pos: Vector2i in world.chunks.keys():
		var chunk: Chunk = world.chunks[chunk_pos]
		var origin := WorldConfig.chunk_origin(chunk_pos)
		var max_y := chunk.get_max_non_air_y()
		for y in range(max_y + 1):
			for z in range(WorldConfig.CHUNK_SIZE):
				for x in range(WorldConfig.CHUNK_SIZE):
					var block := chunk.get_block(Vector3i(x, y, z))
					if block == Blocks.AIR or Blocks.is_decoration(block):
						continue
					var world_pos := origin + Vector3i(x, y, z)
					for face_index in range(6):
						if Blocks.is_opaque(world.get_block(world_pos + face_dirs[face_index])):
							continue
						count += 1
						_add_face_cell(chunk_pos, face_index, x, y, z, block, world_pos)
	return count

func _add_face_cell(
	chunk_pos: Vector2i,
	face_index: int,
	x: int,
	y: int,
	z: int,
	block: int,
	world_pos: Vector3i
) -> void:
	var slice := 0
	var u := 0
	var v := 0
	match face_index:
		0, 1:
			slice = x
			u = z
			v = y
		2, 3:
			slice = y
			u = x
			v = z
		_:
			slice = z
			u = x
			v = y
	var key := (chunk_pos.x * 16 + chunk_pos.y) * 96 + face_index * 16 + slice
	var index := v * GRID_WIDTH + u
	_plain_grid(_key_grid(_plain_grids, key))[index] = block
	_tint_grid(_key_grid(_tint_grids, key))[index] = block | (_tint_bucket(block, world_pos) << 8)

func _plain_grid(grid: Array) -> Array:
	return grid[0]

func _tint_grid(grid: Array) -> Array:
	return grid[1]

## Returns [plain, tint] for one face slice.
func _key_grid(grids: Dictionary, key: int) -> Array:
	if not grids.has(key):
		var plain := []
		plain.resize(GRID_WIDTH * GRID_HEIGHT)
		plain.fill(0)
		var tint := []
		tint.resize(GRID_WIDTH * GRID_HEIGHT)
		tint.fill(0)
		grids[key] = [plain, tint]
	return grids[key]

func _tint_bucket(block: int, world_pos: Vector3i) -> int:
	var tint := 0.94 + _variation(world_pos) * 0.12
	if block == Blocks.LEAVES:
		tint = 0.88 + _variation(world_pos + Vector3i(7, 3, 11)) * 0.22
	return clampi(int((tint - 0.88) / 0.06), 0, 3)

func _count_greedy(grids: Dictionary, tinted: bool) -> int:
	var total := 0
	for key: int in grids.keys():
		var grid: Array = grids[key][1 if tinted else 0]
		total += _count_grid(grid)
	return total

func _count_grid(grid: Array) -> int:
	if grid.is_empty():
		return 0
	var visited := []
	visited.resize(GRID_WIDTH * GRID_HEIGHT)
	visited.fill(false)
	var count := 0
	for v in range(GRID_HEIGHT):
		for u in range(GRID_WIDTH):
			var index := v * GRID_WIDTH + u
			var key := int(grid[index])
			if key == 0 or bool(visited[index]):
				continue
			var width := 1
			while u + width < GRID_WIDTH and int(grid[index + width]) == key and not bool(visited[index + width]):
				width += 1
			var height := 1
			var can_grow := true
			while v + height < GRID_HEIGHT and can_grow:
				for du in range(width):
					var next_index := (v + height) * GRID_WIDTH + u + du
					if int(grid[next_index]) != key or bool(visited[next_index]):
						can_grow = false
						break
				if can_grow:
					height += 1
			for dv in range(height):
				for du in range(width):
					visited[(v + dv) * GRID_WIDTH + u + du] = true
			count += 1
	return count

static func _variation(offset: Vector3) -> float:
	var h: int = int(offset.x) * 73856093 ^ int(offset.y) * 19349663 ^ int(offset.z) * 83492791
	h = (h ^ (h >> 13)) * 1274126177
	h = h ^ (h >> 16)
	return float(h & 0xFF) / 255.0
