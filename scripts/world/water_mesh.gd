class_name WaterMesh
extends RefCounted
## Builds a chunk's water surface mesh.
##
## Geometry construction reads a snapshot, not live chunk bytes, so it can run on
## a worker thread while the world keeps editing voxels. `make_snapshot()` copies
## the centre chunk and the eight neighbours used for shared edges, with the
## revisions they were read at. `build_geometry()` is the CPU-only phase;
## `mesh_from_geometry()` creates the GPU resource and must run on the main thread.
## `build()` is the synchronous convenience path used by generation and tests.
##
## A cell's flow level stays the authoritative value in voxel data. The mesh
## gives a cell an effective height for drawing: water with water directly above
## it reads as a full block, so a falling column draws one continuous face from
## lip to floor instead of one short shelf per level.
##
## Surface corners are shared two ways. Within a layer they take one height
## averaged from the water cells touching that corner. When the neighbouring
## column's surface sits one block higher or lower, the corner also considers
## that column, so a stream cascading down terrain steps reads as a slope instead
## of a staircase. Flat lakes stay flat, and adjacent tiles share the exact same
## corner. Cells with water above keep layer-only corners so the falling curtain
## never gets pulled down by a lower neighbour.
##
## A weak flow that stops on supported dry ground tapers its leading corners to
## the terrain instead of ending in a square lip. The taper uses only neighbour
## voxels, so both sides of a chunk seam compute the same corner. Springs, flat
## lakes, upstream edges and falling columns are untouched.
##
## Faces are emitted only where they can be seen: against non-water, non-solid
## space. Water-to-water seams need no face because the shared corner heights
## already form a continuous surface. A face never extends below its own cell.

const QUAD_ORDER := ChunkMesher.QUAD_ORDER
const TIP_LEVELS := 2
const TIP_HEIGHT := 0.08

static var _tables_ready := false
static var _normals: Array[Vector3i] = []
static var _corners: Array[PackedVector3Array] = []

## Flow level as a fraction of a block. Gameplay queries (swimming, boats, the
## water-cell console command) use this; it deliberately ignores what is above
## the cell so a query about one cell never needs its neighbours.
static func height(id: int) -> float:
	return float(Blocks.water_level(id)) / 8.0

## One worker unit of work. The task owns its snapshot and its result, so a
## completed result is safe to poll from the main thread and a stale result can
## simply be dropped after the world or a chunk revision changes.
class Job extends RefCounted:
	var snapshot: Snapshot
	var geometry: Dictionary = {}
	var elapsed_us := 0

	func build() -> void:
		# The tables are warmed on the main thread before dispatch; this only
		# guards direct use of a job outside that path.
		WaterMesh.warm_up()
		var started := Time.get_ticks_usec()
		geometry = WaterMesh.build_geometry(snapshot)
		elapsed_us = Time.get_ticks_usec() - started

## Consistent copy of one chunk and the eight neighbours whose blocks can affect
## its shared corners. Revisions are recorded with the bytes so a completed job
## can be checked against the world before its geometry is applied.
class Snapshot extends RefCounted:
	var coord: Vector2i
	var center: PackedByteArray
	var right: PackedByteArray
	var left: PackedByteArray
	var front: PackedByteArray
	var back: PackedByteArray
	var right_front: PackedByteArray
	var right_back: PackedByteArray
	var left_front: PackedByteArray
	var left_back: PackedByteArray
	var size: int
	var stride: int
	var max_y: int
	var has_water: bool
	var hide_exterior_faces := false
	var world_generation := 0
	var checked_coords: Array[Vector2i] = []
	var checked_revisions: Array[int] = []

	func matches(revisions: Dictionary, generation: int) -> bool:
		if generation != world_generation:
			return false
		for i in checked_coords.size():
			if int(revisions.get(checked_coords[i], 0)) != checked_revisions[i]:
				return false
		return true

	func _array(dx: int, dz: int) -> PackedByteArray:
		if dx == 0 and dz == 0:
			return center
		if dx == 1 and dz == 0:
			return right
		if dx == -1 and dz == 0:
			return left
		if dx == 0 and dz == 1:
			return front
		if dx == 0 and dz == -1:
			return back
		if dx == 1 and dz == 1:
			return right_front
		if dx == 1 and dz == -1:
			return right_back
		if dx == -1 and dz == 1:
			return left_front
		return left_back

	func block(x: int, y: int, z: int) -> int:
		# The overwhelming majority of reads are inside this chunk; those go
		# straight to the byte buffer instead of mapping a neighbour chunk.
		if x >= 0 and x < size and z >= 0 and z < size:
			var local_index: int = y * stride + z * size + x
			if local_index >= 0 and local_index < center.size():
				return int(center[local_index])
			return Blocks.AIR
		var dx := 0
		var dz := 0
		var lx := x
		var lz := z
		if lx < 0:
			dx = -1
			lx += size
		elif lx >= size:
			dx = 1
			lx -= size
		if lz < 0:
			dz = -1
			lz += size
		elif lz >= size:
			dz = 1
			lz -= size
		var source := _array(dx, dz)
		var index := y * stride + lz * size + lx
		if index < 0 or index >= source.size():
			return Blocks.AIR
		return int(source[index])

static func neighbor_coords(coord: Vector2i) -> Array[Vector2i]:
	return [
		coord,
		coord + Vector2i.RIGHT,
		coord + Vector2i.LEFT,
		coord + Vector2i.DOWN,
		coord + Vector2i.UP,
		coord + Vector2i(1, 1),
		coord + Vector2i(1, -1),
		coord + Vector2i(-1, 1),
		coord + Vector2i(-1, -1),
	]

## Captures the bytes a water build will read. `revisions` maps chunk positions
## to the world's current per-chunk revision; `world_generation` changes whenever
## the whole world is replaced. Both are stored on the snapshot for later checks.
static func make_snapshot(chunks: Dictionary, coord: Vector2i,
		revisions: Dictionary = {}, world_generation := 0,
		hide_exterior_faces := false) -> Snapshot:
	var chunk: Chunk = chunks.get(coord)
	if chunk == null:
		return null
	var snapshot := Snapshot.new()
	snapshot.coord = coord
	snapshot.size = WorldConfig.CHUNK_SIZE
	snapshot.stride = snapshot.size * snapshot.size
	# Shared corners must see the same layers on both sides of a seam, so the
	# scan height comes from the centre and all eight neighbours.
	snapshot.max_y = -1
	for checked: Vector2i in neighbor_coords(coord):
		var neighbor: Chunk = chunks.get(checked)
		if neighbor != null:
			snapshot.max_y = maxi(snapshot.max_y, neighbor.get_max_non_air_y())
	snapshot.has_water = chunk.has_water()
	snapshot.hide_exterior_faces = hide_exterior_faces
	snapshot.world_generation = world_generation
	snapshot.center = chunk.blocks.duplicate()
	snapshot.right = _copy_blocks(chunks, coord + Vector2i.RIGHT)
	snapshot.left = _copy_blocks(chunks, coord + Vector2i.LEFT)
	snapshot.front = _copy_blocks(chunks, coord + Vector2i.DOWN)
	snapshot.back = _copy_blocks(chunks, coord + Vector2i.UP)
	snapshot.right_front = _copy_blocks(chunks, coord + Vector2i(1, 1))
	snapshot.right_back = _copy_blocks(chunks, coord + Vector2i(1, -1))
	snapshot.left_front = _copy_blocks(chunks, coord + Vector2i(-1, 1))
	snapshot.left_back = _copy_blocks(chunks, coord + Vector2i(-1, -1))
	for checked: Vector2i in neighbor_coords(coord):
		snapshot.checked_coords.append(checked)
		snapshot.checked_revisions.append(int(revisions.get(checked, 0)))
	return snapshot

## CPU phase: raw geometry only. Safe to call from a worker thread.
static func build_geometry(snapshot: Snapshot) -> Dictionary:
	if snapshot == null or not snapshot.has_water or snapshot.max_y < 0:
		return {}
	_ensure_tables()

	var size := snapshot.size
	var stride := snapshot.stride
	var max_y := snapshot.max_y
	var origin_vector := Vector3(WorldConfig.chunk_origin(snapshot.coord))
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()

	# Padded -1..size grids, with one layer held either side of every water
	# layer so a corner can compare neighbouring columns one block up or down.
	var padded := size + 3
	var layer_cells := padded * padded
	var layer_count := max_y + 2
	var flags := PackedByteArray()
	flags.resize(layer_cells * layer_count)
	var effective := PackedFloat32Array()
	effective.resize(layer_cells * layer_count)
	var layer_has_water := PackedByteArray()
	layer_has_water.resize(layer_count)
	var needed := PackedByteArray()
	needed.resize(layer_count)
	_find_water_layers(snapshot, max_y, size, stride, layer_has_water, needed)
	# The padded fill already visits every neighbour byte used for shared corners,
	# so it can report weak-flow tips without a second, centre-only scan.
	var may_taper := _fill_layers(snapshot, needed, padded, layer_cells, flags, effective)

	var side := size + 1
	var smooth_corners := PackedFloat32Array()
	smooth_corners.resize(side * side)

	for y in range(max_y + 1):
		# Only layers with water in this chunk emit faces; neighbouring layers
		# are still read by the corner pass but need no corners of their own.
		if layer_has_water[y] != 1:
			continue
		var base := y * layer_cells
		_fill_smooth_corners(y, max_y, layer_cells, padded, side, flags, effective, smooth_corners)
		if may_taper:
			_taper_corners(snapshot, y, padded, layer_cells, side, smooth_corners)

		for z in range(size):
			for x in range(size):
				var center_index := y * stride + z * size + x
				if not Blocks.is_water(snapshot.center[center_index]):
					continue
				var slot: int = base + (z + 1) * padded + (x + 1)
				var has_above := flags[slot + layer_cells] == 1
				var cell := origin_vector + Vector3(float(x), float(y), float(z))
				for face_index in range(6):
					var normal: Vector3i = _normals[face_index]
					if snapshot.hide_exterior_faces and _is_exterior_side(snapshot, x, z, normal):
						continue
					var neighbor := snapshot.block(x + normal.x, y + normal.y, z + normal.z)
					if Blocks.is_solid(neighbor) or Blocks.is_water(neighbor):
						continue
					var face_corners: PackedVector3Array = _corners[face_index]
					var quad_vertices := PackedVector3Array()
					var quad_uvs := PackedVector2Array()
					for corner_index: int in QUAD_ORDER:
						var corner := face_corners[corner_index]
						if corner.y > 0.0:
							var gx := x + int(corner.x)
							var gz := z + int(corner.z)
							var corner_slot := gz * side + gx
							if has_above:
								# A falling cell meets the one above at a full
								# block, whatever the lower columns are doing.
								corner.y = 1.0
							else:
								# Smoothed corners are absolute world heights;
								# turn them back into an offset from this cell.
								corner.y = maxf(smooth_corners[corner_slot] - float(y), 0.0)
						else:
							corner.y = 0.0
						quad_vertices.append(cell + corner)
						# UV.x marks a falling curtain so foam stays off dry
						# tapered tongues; UV.y is the corner height in its cell.
						quad_uvs.append(Vector2(1.0 if has_above and normal.y == 0 else 0.0, corner.y))
					# Axis-aligned face normals made every sloped top look flat to
					# the shader, so its directional animation never ran. Derive
					# the real quad normal once from the emitted corner heights.
					var face_normal := Vector3(normal)
					if quad_vertices.size() >= 3:
						var cross := (quad_vertices[1] - quad_vertices[0]).cross(
							quad_vertices[2] - quad_vertices[0])
						if cross.length_squared() > 0.000001:
							cross = cross.normalized()
							if cross.dot(Vector3(normal)) < 0.0:
								cross = -cross
							face_normal = cross
					for vertex_index in quad_vertices.size():
						vertices.append(quad_vertices[vertex_index])
						normals.append(face_normal)
						uvs.append(quad_uvs[vertex_index])

	if vertices.is_empty():
		return {}
	return {"vertices": vertices, "normals": normals, "uvs": uvs}

static func _is_exterior_side(snapshot: Snapshot, x: int, z: int, normal: Vector3i) -> bool:
	return (x == 0 and normal.x < 0 and snapshot.left.is_empty()) \
		or (x == snapshot.size - 1 and normal.x > 0 and snapshot.right.is_empty()) \
		or (z == 0 and normal.z < 0 and snapshot.back.is_empty()) \
		or (z == snapshot.size - 1 and normal.z > 0 and snapshot.front.is_empty())

## GPU phase: ArrayMesh creation stays on the main thread.
static func mesh_from_geometry(geometry: Dictionary) -> ArrayMesh:
	var vertices: PackedVector3Array = geometry.get("vertices", PackedVector3Array())
	if vertices.is_empty():
		return null
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = geometry["normals"]
	arrays[Mesh.ARRAY_TEX_UV] = geometry["uvs"]
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh

## Synchronous path for generation, save loading and tests.
static func build(chunks: Dictionary, coord: Vector2i, hide_exterior_faces := false) -> ArrayMesh:
	return mesh_from_geometry(build_geometry(make_snapshot(chunks, coord, {}, 0, hide_exterior_faces)))

## Effective height of one cell: a full block when water sits above it, else the
## cell's own flow level. Reading the cell above is what connects a falling
## stream; the flow level itself is untouched so reach on landing is unchanged.
static func _effective_height(source: Snapshot, x: int, y: int, z: int, id: int) -> float:
	if Blocks.is_water(source.block(x, y + 1, z)):
		return 1.0
	return height(id)

## Marks the layers that actually hold water and the one above and below them.
## Only those layers need padded data; scanning the chunk's own bytes is much
## cheaper than mapping every padded cell of an empty layer.
static func _find_water_layers(source: Snapshot, max_y: int, size: int, stride: int,
		layer_has_water: PackedByteArray, needed: PackedByteArray) -> void:
	var data := source.center
	for y in range(max_y + 1):
		var base := y * stride
		var found := false
		for z in range(size):
			var row := base + z * size
			for x in range(size):
				if Blocks.is_water(data[row + x]):
					found = true
					break
			if found:
				break
		if found:
			layer_has_water[y] = 1
			needed[y] = 1
			if y > 0:
				needed[y - 1] = 1
			if y + 1 < needed.size():
				needed[y + 1] = 1

static func _fill_layers(source: Snapshot, needed: PackedByteArray, padded: int,
		layer_cells: int, flags: PackedByteArray, effective: PackedFloat32Array) -> bool:
	var size := source.size
	var weak_flow := false
	for y in range(needed.size()):
		if needed[y] != 1:
			continue
		var base := y * layer_cells
		for z in range(-1, size + 1):
			for x in range(-1, size + 1):
				var slot: int = base + (z + 1) * padded + (x + 1)
				var id := source.block(x, y, z)
				if Blocks.is_water(id):
					flags[slot] = 1
					effective[slot] = _effective_height(source, x, y, z, id)
					if Blocks.is_flowing_water(id) and Blocks.water_level(id) <= TIP_LEVELS:
						weak_flow = true
	return weak_flow

## Surface corners for level tiles. Each of the four columns around a corner
## contributes the surface height of its nearest water cell, looking one layer
## up and one layer down. Averaging those heights turns a one-block cascade into
## a slope shared by both tiles. Comparing against the mid-block height keeps
## the current layer's own surface when a deeper column is far below it.
static func _fill_smooth_corners(y: int, max_y: int, layer_cells: int, padded: int,
		side: int, flags: PackedByteArray, effective: PackedFloat32Array,
		out: PackedFloat32Array) -> void:
	var target := float(y) + 0.5
	for gz in range(side):
		for gx in range(side):
			var sum := 0.0
			var count := 0
			for dz: int in [-1, 0]:
				for dx: int in [-1, 0]:
					var local: int = (gz + dz + 1) * padded + (gx + dx + 1)
					var best := -1.0
					var best_distance := INF
					for dy: int in [-1, 0, 1]:
						var layer := y + dy
						if layer < 0 or layer > max_y + 1:
							continue
						var slot: int = layer * layer_cells + local
						if flags[slot] != 1:
							continue
						var surface := float(layer) + effective[slot]
						var distance := absf(surface - target)
						# Full stacked columns put the lower and current
						# surfaces exactly 0.5 m from target. Prefer the
						# higher surface on that tie so sea water at y=12
						# draws at y=13 instead of a false shelf at y=12.
						if distance < best_distance - 0.00001 \
								or (absf(distance - best_distance) <= 0.00001 and surface > best):
							best_distance = distance
							best = surface
					if best >= 0.0:
						sum += best
						count += 1
			out[gz * side + gx] = sum / float(count) if count > 0 else 0.0

## Weak flow on supported ground tapers the corner where it meets dry, supported
## ground. Only corners touching such a tip are pulled down; the upstream side
## keeps its shared height, so the join is unbroken even across a chunk seam.
static func _taper_corners(source: Snapshot, y: int, padded: int, layer_cells: int,
		side: int, out: PackedFloat32Array) -> void:
	# Mark candidate cells once per layer, then touch only the corners around
	# them. A full lake or a falling curtain never enters this path.
	var tips := PackedByteArray()
	tips.resize(layer_cells)
	for z in range(-1, source.size + 1):
		for x in range(-1, source.size + 1):
			if _is_tip_cell(source, x, y, z):
				tips[(z + 1) * padded + (x + 1)] = 1
	for gz in range(side):
		for gx in range(side):
			# A full spring or a curtain cell sharing this corner must keep its
			# height; lowering it would crack a flat lake or a falling sheet.
			var eligible := true
			for dz: int in [-1, 0]:
				for dx: int in [-1, 0]:
					var cx := gx + dx
					var cz := gz + dz
					if Blocks.is_water(source.block(cx, y, cz)) and tips[(cz + 1) * padded + (cx + 1)] != 1:
						eligible = false
			if not eligible:
				continue
			for dz: int in [-1, 0]:
				for dx: int in [-1, 0]:
					var cx := gx + dx
					var cz := gz + dz
					if tips[(cz + 1) * padded + (cx + 1)] != 1:
						continue
					var ox := 1 if gx > cx else -1
					var oz := 1 if gz > cz else -1
					if _dry_supported(source, cx + ox, y, cz) or _dry_supported(source, cx, y, cz + oz):
						var slot := gz * side + gx
						out[slot] = minf(out[slot], float(y) + TIP_HEIGHT)

static func _is_tip_cell(source: Snapshot, x: int, y: int, z: int) -> bool:
	var id := source.block(x, y, z)
	if not Blocks.is_flowing_water(id) or Blocks.water_level(id) > TIP_LEVELS:
		return false
	if Blocks.is_water(source.block(x, y + 1, z)):
		return false
	if not Blocks.is_solid(source.block(x, y - 1, z)):
		return false
	return _dry_supported(source, x + 1, y, z) or _dry_supported(source, x - 1, y, z) \
		or _dry_supported(source, x, y, z + 1) or _dry_supported(source, x, y, z - 1)

static func _dry_supported(source: Snapshot, x: int, y: int, z: int) -> bool:
	var id := source.block(x, y, z)
	if Blocks.is_water(id) or Blocks.is_solid(id):
		return false
	return Blocks.is_solid(source.block(x, y - 1, z))

static func _ensure_tables() -> void:
	if _tables_ready:
		return
	_tables_ready = true
	_normals.clear()
	_corners.clear()
	for face: Dictionary in ChunkMesher.FACES:
		_normals.append(face["normal"])
		var corners := PackedVector3Array()
		for corner: Vector3 in face["corners"]:
			corners.append(corner)
		_corners.append(corners)

## Builds the face tables ahead of the first chunk so the first water edit does
## not carry the one-time setup cost, and workers never race the static tables.
static func warm_up() -> void:
	_ensure_tables()

static func _copy_blocks(chunks: Dictionary, coord: Vector2i) -> PackedByteArray:
	var chunk: Chunk = chunks.get(coord)
	if chunk == null:
		return PackedByteArray()
	return chunk.blocks.duplicate()
