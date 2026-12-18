extends RefCounted
## Water surface geometry coverage: falling columns, shared corner heights and
## the absence of internal faces between water cells. These are mesh-level
## checks, so they run headless without a rendered frame.

const EPS := 0.0001

func run(tf: TestFramework) -> void:
	_falling_column(tf)
	_shared_corners(tf)
	_cascade_slope(tf)
	_deep_drop_stays_a_waterfall(tf)
	_flat_lake(tf)
	_stacked_full_water_keeps_surface(tf)
	_natural_edge_hides_outer_faces(tf)
	_no_internal_faces(tf)
	_chunk_border_corners(tf)
	_tapered_weak_flow(tf)
	_spring_edge_stays_flat(tf)
	_shared_tapered_corner(tf)
	_sloped_face_has_real_normal(tf)
	_spring_keeps_corner_beside_weak_tip(tf)

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

func _chunk_with(blocks: Dictionary) -> Dictionary:
	var chunks := {}
	chunks[Vector2i(0, 0)] = Chunk.new(Vector2i(0, 0))
	for cell: Vector3i in blocks.keys():
		chunks[Vector2i(0, 0)].set_block(cell, int(blocks[cell]))
	return chunks

func _vertices(mesh: ArrayMesh, normal_filter := Vector3.ZERO) -> PackedVector3Array:
	var arrays: Array = mesh.surface_get_arrays(0)
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var result := PackedVector3Array()
	for i in vertices.size():
		var normal: Vector3 = normals[i]
		# Water now stores the true quad normal, so classify by dominant axis
		# instead of requiring an exactly axis-aligned normal.
		if normal_filter == Vector3.ZERO or normal.dot(normal_filter) > 0.5:
			result.append(vertices[i])
	return result

func _has_vertex(vertices: PackedVector3Array, point: Vector3) -> bool:
	for vertex: Vector3 in vertices:
		if (vertex - point).length() < EPS:
			return true
	return false

func _near(a: float, b: float) -> bool:
	return absf(a - b) < EPS

# ---------------------------------------------------------------------------
# Falling water
# ---------------------------------------------------------------------------

func _falling_column(tf: TestFramework) -> void:
	tf.begin_suite("Water surface: falling column")
	var level := Blocks.FLOW_FIRST + 6 - 1
	var chunks := _chunk_with({
		Vector3i(8, 20, 8): level,
		Vector3i(8, 19, 8): level,
		Vector3i(8, 18, 8): level,
	})
	var mesh := WaterMesh.build(chunks, Vector2i(0, 0))
	tf.check(mesh != null, "the falling column produces a water mesh")
	if mesh == null:
		return
	var side := _vertices(mesh, Vector3.RIGHT)
	# Every cell with water above draws a full-height face, so the curtain meets
	# the cell above instead of leaving a half-block shelf of daylight.
	tf.check(_has_vertex(side, Vector3(9.0, 19.0, 8.0)) and _has_vertex(side, Vector3(9.0, 19.0, 9.0)),
		"the lowest falling cell reaches the block above (no 18.75 shelf)")
	tf.check(_has_vertex(side, Vector3(9.0, 20.0, 8.0)) and _has_vertex(side, Vector3(9.0, 20.0, 9.0)),
		"the middle falling cell reaches the block above (no 19.75 shelf)")
	tf.check(not _has_vertex(side, Vector3(9.0, 18.75, 8.0)) and not _has_vertex(side, Vector3(9.0, 19.75, 8.0)),
		"no half-block shelf remains in the falling face")
	# The top cell has no water above: its flow level still controls its height.
	tf.check(_has_vertex(side, Vector3(9.0, 20.75, 8.0)),
		"the lip cell keeps its own flow level (0.75)")

# ---------------------------------------------------------------------------
# Shared corner heights
# ---------------------------------------------------------------------------

func _shared_corners(tf: TestFramework) -> void:
	tf.begin_suite("Water surface: shared corner heights")
	var flow_four := Blocks.FLOW_FIRST + 4 - 1
	var chunks := _chunk_with({
		Vector3i(4, 10, 4): Blocks.SPRING,
		Vector3i(5, 10, 4): flow_four,
	})
	var mesh := WaterMesh.build(chunks, Vector2i(0, 0))
	tf.check(mesh != null, "the two-cell stream produces a water mesh")
	if mesh == null:
		return
	var top := _vertices(mesh, Vector3.UP)
	tf.equal(top.size(), 12, "two top faces are emitted")
	var seam := 0
	var seam_height := 0.0
	var far_high := false
	var far_low := false
	for vertex: Vector3 in top:
		if _near(vertex.x, 4.0):
			far_high = far_high or _near(vertex.y, 11.0)
		elif _near(vertex.x, 6.0):
			far_low = far_low or _near(vertex.y, 10.5)
		elif _near(vertex.x, 5.0):
			seam += 1
			if seam == 1:
				seam_height = vertex.y
			else:
				tf.check(_near(vertex.y, seam_height),
					"all corners at the shared edge use one height (expected %.3f, got %.3f)" % [seam_height, vertex.y])
	# QUAD_ORDER emits six vertices per quad (two corners are shared by both
	# triangles), so each of the two tiles contributes three at the seam.
	tf.check(seam == 6, "both tiles emit the shared edge corners (expected 6, got %d)" % seam)
	tf.check(_near(seam_height, 10.75),
		"the shared edge sits between the two flow levels (expected 10.75, got %.3f)" % seam_height)
	tf.check(far_high, "the source cell stays at full height away from the seam")
	tf.check(far_low, "the shallow cell stays at its flow level away from the seam")

func _cascade_slope(tf: TestFramework) -> void:
	tf.begin_suite("Water surface: cascade slope")
	# Two columns one block apart in Y: the seam corner must sit between their
	# surfaces so the step reads as a short slope instead of a flat-topped stair.
	var chunks := _chunk_with({
		Vector3i(4, 5, 8): Blocks.STONE,
		Vector3i(5, 4, 8): Blocks.STONE,
		Vector3i(4, 6, 8): Blocks.SPRING,
		Vector3i(5, 5, 8): Blocks.SPRING,
	})
	var mesh := WaterMesh.build(chunks, Vector2i(0, 0))
	tf.check(mesh != null, "the cascade produces a water mesh")
	if mesh == null:
		return
	var top := _vertices(mesh, Vector3.UP)
	var seam := 0
	var seam_height := 0.0
	for vertex: Vector3 in top:
		if _near(vertex.x, 4.0):
			tf.check(_near(vertex.y, 7.0), "the high column keeps its own surface")
		elif _near(vertex.x, 6.0):
			tf.check(_near(vertex.y, 6.0), "the low column keeps its own surface")
		elif _near(vertex.x, 5.0):
			seam += 1
			if seam == 1:
				seam_height = vertex.y
			else:
				tf.check(_near(vertex.y, seam_height), "both columns share the seam corner")
	tf.check(seam == 6, "both tiles emit the seam corner")
	tf.check(_near(seam_height, 6.5),
		"the seam averages the two column surfaces (expected 6.5, got %.3f)" % seam_height)
	# The exposed side of the high cell stops at the sloped surface, so it does
	# not leave a one-block riser hanging over the lower tile.
	var side := _vertices(mesh, Vector3.RIGHT)
	tf.check(not _has_vertex(side, Vector3(5.0, 7.0, 8.0)),
		"the high column has no full-block riser at the seam")

func _deep_drop_stays_a_waterfall(tf: TestFramework) -> void:
	tf.begin_suite("Water surface: deep drop")
	# A column more than one block lower is a waterfall, not a cascade step. Its
	# neighbour must keep a full-height surface instead of being pulled down.
	var chunks := _chunk_with({
		Vector3i(4, 8, 8): Blocks.SPRING,
		Vector3i(5, 5, 8): Blocks.SPRING,
	})
	var mesh := WaterMesh.build(chunks, Vector2i(0, 0))
	tf.check(mesh != null, "the deep drop produces a water mesh")
	if mesh == null:
		return
	for vertex: Vector3 in _vertices(mesh, Vector3.UP):
		if _near(vertex.x, 4.0):
			tf.check(_near(vertex.y, 9.0), "a deep drop does not flatten the higher surface")

func _flat_lake(tf: TestFramework) -> void:
	tf.begin_suite("Water surface: flat lake")
	var chunks := _chunk_with({
		Vector3i(4, 12, 4): Blocks.SPRING,
		Vector3i(5, 12, 4): Blocks.SPRING,
		Vector3i(4, 12, 5): Blocks.SPRING,
		Vector3i(5, 12, 5): Blocks.SPRING,
	})
	var mesh := WaterMesh.build(chunks, Vector2i(0, 0))
	tf.check(mesh != null, "the lake patch produces a water mesh")
	if mesh == null:
		return
	for vertex: Vector3 in _vertices(mesh, Vector3.UP):
		tf.check(_near(vertex.y, 13.0), "all sixteen lake top corners stay flat")

func _stacked_full_water_keeps_surface(tf: TestFramework) -> void:
	tf.begin_suite("Water surface: stacked full columns")
	var chunks := _chunk_with({
		Vector3i(4, 11, 4): Blocks.SPRING,
		Vector3i(4, 12, 4): Blocks.SPRING,
	})
	var mesh := WaterMesh.build(chunks, Vector2i.ZERO)
	tf.check(mesh != null, "the stacked water column produces a mesh")
	if mesh == null:
		return
	for vertex: Vector3 in _vertices(mesh, Vector3.UP):
		tf.check(_near(vertex.y, 13.0), "the top face remains at the current full-water level")

func _natural_edge_hides_outer_faces(tf: TestFramework) -> void:
	tf.begin_suite("Water surface: natural world border")
	var chunks := _chunk_with({Vector3i(0, 12, 4): Blocks.SPRING})
	var ordinary := WaterMesh.build(chunks, Vector2i.ZERO)
	var coastal := WaterMesh.build(chunks, Vector2i.ZERO, true)
	tf.check(ordinary != null and coastal != null, "both edge mesh modes produce water")
	if ordinary == null or coastal == null:
		return
	tf.check(_vertices(ordinary, Vector3.LEFT).size() > 0,
		"ordinary water keeps its exposed border face")
	tf.equal(_vertices(coastal, Vector3.LEFT).size(), 0,
		"natural coastal water omits the exterior vertical face")
	tf.check(_vertices(coastal, Vector3.UP).size() > 0,
		"coastal water still has a visible surface from above")

func _no_internal_faces(tf: TestFramework) -> void:
	tf.begin_suite("Water surface: no internal faces")
	var flow_four := Blocks.FLOW_FIRST + 4 - 1
	var chunks := _chunk_with({
		Vector3i(4, 10, 4): Blocks.SPRING,
		Vector3i(5, 10, 4): flow_four,
	})
	var mesh := WaterMesh.build(chunks, Vector2i(0, 0))
	tf.check(mesh != null, "the two-cell mesh is built")
	if mesh == null:
		return
	var vertices := _vertices(mesh)
	tf.equal(vertices.size() / 3, 20,
		"no face is drawn between the two water cells (expected 20 triangles, got %d)" % (vertices.size() / 3))

func _chunk_border_corners(tf: TestFramework) -> void:
	tf.begin_suite("Water surface: chunk border corners")
	var chunks := _chunk_with({Vector3i(0, 6, 0): Blocks.SPRING})
	chunks[Vector2i.LEFT] = Chunk.new(Vector2i(-1, 0))
	chunks[Vector2i.DOWN] = Chunk.new(Vector2i(0, -1))
	chunks[Vector2i(-1, -1)] = Chunk.new(Vector2i(-1, -1))
	chunks[Vector2i.LEFT].set_block(Vector3i(15, 6, 0), Blocks.SPRING)
	chunks[Vector2i.DOWN].set_block(Vector3i(0, 6, 15), Blocks.SPRING)
	chunks[Vector2i(-1, -1)].set_block(Vector3i(15, 6, 15), Blocks.SPRING)
	var mesh := WaterMesh.build(chunks, Vector2i(0, 0))
	tf.check(mesh != null, "the corner chunk produces a water mesh")
	if mesh == null:
		return
	# The four springs meet diagonally at the chunk corner. Their shared corner
	# must stay full height like the rest of the lake, not fall back to air.
	var full_corners := 0
	for vertex: Vector3 in _vertices(mesh, Vector3.UP):
		if absf(vertex.x) < EPS and absf(vertex.z) < EPS and _near(vertex.y, 7.0):
			full_corners += 1
	tf.check(full_corners >= 1, "the diagonal chunk corner keeps a full-height corner")

# ---------------------------------------------------------------------------
# Tapered leading edges
# ---------------------------------------------------------------------------

func _tapered_weak_flow(tf: TestFramework) -> void:
	tf.begin_suite("Water surface: tapered weak flow")
	var flow_two := Blocks.FLOW_FIRST + 2 - 1
	var chunks := _chunk_with({
		Vector3i(4, 9, 8): Blocks.STONE,
		Vector3i(5, 9, 8): Blocks.STONE,
		Vector3i(6, 9, 8): Blocks.STONE,
		Vector3i(4, 10, 8): flow_two,
		Vector3i(5, 10, 8): flow_two,
	})
	var mesh := WaterMesh.build(chunks, Vector2i.ZERO)
	tf.check(mesh != null, "the weak stream produces a water mesh")
	if mesh == null:
		return
	var top := _vertices(mesh, Vector3.UP)
	var tapered := false
	var square_lip := false
	var upstream_joined := false
	for vertex: Vector3 in top:
		if _near(vertex.x, 6.0):
			if _near(vertex.y, 10.0 + WaterMesh.TIP_HEIGHT):
				tapered = true
			elif _near(vertex.y, 10.25):
				square_lip = true
		if _near(vertex.x, 4.0) and _near(vertex.y, 10.25):
			upstream_joined = true
	tf.check(tapered, "the leading corner tapers down to the supported dry ground")
	tf.check(not square_lip, "the tip keeps no square, full-height lip")
	tf.check(upstream_joined, "the upstream edge stays joined at its own height")

func _spring_edge_stays_flat(tf: TestFramework) -> void:
	tf.begin_suite("Water surface: spring edge stays flat")
	var chunks := _chunk_with({
		Vector3i(5, 9, 8): Blocks.STONE,
		Vector3i(6, 9, 8): Blocks.STONE,
		Vector3i(5, 10, 8): Blocks.SPRING,
	})
	var mesh := WaterMesh.build(chunks, Vector2i.ZERO)
	tf.check(mesh != null, "the spring produces a water mesh")
	if mesh == null:
		return
	for vertex: Vector3 in _vertices(mesh, Vector3.UP):
		if _near(vertex.x, 6.0):
			tf.check(_near(vertex.y, 11.0), "a full spring is never tapered at a dry neighbour")

func _shared_tapered_corner(tf: TestFramework) -> void:
	tf.begin_suite("Water surface: shared tapered corner")
	# Two weak streams on either side of a chunk seam both meet the same dry
	# supported cell at the seam. Each chunk must derive the same tapered corner
	# from its own snapshot plus the neighbouring bytes.
	var flow_two := Blocks.FLOW_FIRST + 2 - 1
	var left := Chunk.new(Vector2i(0, 0))
	left.set_block(Vector3i(15, 9, 8), Blocks.STONE)
	left.set_block(Vector3i(15, 10, 8), flow_two)
	var right := Chunk.new(Vector2i(1, 0))
	right.set_block(Vector3i(0, 9, 7), Blocks.STONE)
	right.set_block(Vector3i(0, 10, 7), flow_two)
	right.set_block(Vector3i(0, 9, 8), Blocks.STONE)
	var chunks := {Vector2i(0, 0): left, Vector2i(1, 0): right}
	var left_mesh := WaterMesh.build(chunks, Vector2i.ZERO)
	var right_mesh := WaterMesh.build(chunks, Vector2i.RIGHT)
	tf.check(left_mesh != null and right_mesh != null, "both sides of the seam build water meshes")
	if left_mesh == null or right_mesh == null:
		return
	var seam := Vector3(float(WorldConfig.CHUNK_SIZE), 10.0 + WaterMesh.TIP_HEIGHT, 8.0)
	tf.check(_has_vertex(_vertices(left_mesh, Vector3.UP), seam),
		"the left chunk tapers the shared corner")
	tf.check(_has_vertex(_vertices(right_mesh, Vector3.UP), seam),
		"the right chunk tapers the same shared corner")

func _sloped_face_has_real_normal(tf: TestFramework) -> void:
	tf.begin_suite("Water surface: sloped face normal")
	# The shader derives flow direction from the normal. A staircase smoothed
	# into a slope must therefore expose a tilted normal, not a fixed UP.
	var chunks := _chunk_with({
		Vector3i(4, 5, 8): Blocks.STONE,
		Vector3i(5, 4, 8): Blocks.STONE,
		Vector3i(4, 6, 8): Blocks.SPRING,
		Vector3i(5, 5, 8): Blocks.SPRING,
	})
	var mesh := WaterMesh.build(chunks, Vector2i.ZERO)
	tf.check(mesh != null, "the cascade builds a mesh")
	if mesh == null:
		return
	var arrays: Array = mesh.surface_get_arrays(0)
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var tilted := 0
	for normal: Vector3 in normals:
		if normal.y > 0.5 and absf(normal.x) > 0.05:
			tilted += 1
	tf.check(tilted > 0, "at least one top face carries the real downhill normal")

func _spring_keeps_corner_beside_weak_tip(tf: TestFramework) -> void:
	tf.begin_suite("Water surface: spring beside a weak tip")
	# A weak tip must not drag a neighbouring full spring down to the taper
	# height; the shared corner belongs to both cells.
	var flow_two := Blocks.FLOW_FIRST + 2 - 1
	var chunks := _chunk_with({
		Vector3i(5, 9, 8): Blocks.STONE,
		Vector3i(6, 9, 8): Blocks.STONE,
		Vector3i(7, 9, 8): Blocks.STONE,
		Vector3i(5, 10, 8): Blocks.SPRING,
		Vector3i(6, 10, 8): flow_two,
	})
	var mesh := WaterMesh.build(chunks, Vector2i.ZERO)
	tf.check(mesh != null, "the spring and tip produce a mesh")
	if mesh == null:
		return
	var lowered := false
	for vertex: Vector3 in _vertices(mesh, Vector3.UP):
		if _near(vertex.x, 6.0) and _near(vertex.y, 10.0 + WaterMesh.TIP_HEIGHT):
			lowered = true
	tf.check(not lowered, "a spring sharing a tapered corner keeps its own height")
