class_name Trees
extends RefCounted
## Shared low-poly tree geometry. Natural trees remain authoritative block
## markers, but their bulky cube foliage is replaced by one cached mesh per
## species/height variant and narrow chunk-batched trunk collision.
##
## The meshes are faceted and vertex-coloured, so every species shares a single
## material and every tree is still one MultiMesh draw call per variant.

static var _meshes := {}
static var _material: StandardMaterial3D
## id-indexed tree flag, so the marker scan does not repeat dictionary lookups
## for every cell of a chunk column.
static var _tree_lookup := PackedByteArray()

## Unit cube corners and the outward-facing quad winding of a trunk collision
## box. Shared so `collision_faces_from()` can write vertices in place instead
## of allocating eight corners and six arrays per tree.
const BOX_CORNERS: Array[Vector3] = [
	Vector3(-0.5, -0.5, -0.5), Vector3(0.5, -0.5, -0.5), Vector3(0.5, 0.5, -0.5), Vector3(-0.5, 0.5, -0.5),
	Vector3(-0.5, -0.5, 0.5), Vector3(0.5, -0.5, 0.5), Vector3(0.5, 0.5, 0.5), Vector3(-0.5, 0.5, 0.5),
]
const BOX_QUADS: Array[Array] = [
	[0, 2, 1, 0, 3, 2], [5, 6, 4, 4, 6, 7], [1, 6, 5, 1, 2, 6],
	[4, 7, 0, 0, 7, 3], [3, 7, 2, 2, 7, 6], [4, 0, 5, 5, 0, 1],
]

## Everything one voxel-column pass discovers about a chunk's trees: the
## grouped visual transforms and the world-space centres that need trunk
## collision. Visual construction and collision construction both consume this
## list, so a chunk build never scans its column twice.
class Markers extends RefCounted:
	var groups: Dictionary = {}
	var collision_cells := PackedVector3Array()

## One scan of the chunk's tree markers. Safe to call on its own for a chunk
## that only needs collision.
static func scan(chunks: Dictionary, chunk_pos: Vector2i) -> Markers:
	var markers := Markers.new()
	var chunk: Chunk = chunks.get(chunk_pos)
	if chunk == null:
		return markers
	_ensure_lookup()
	var lookup := _tree_lookup
	var data := chunk.blocks
	var size := WorldConfig.CHUNK_SIZE
	var layer_stride := size * size
	var max_y := chunk.get_max_non_air_y()
	var origin := WorldConfig.chunk_origin(chunk_pos)
	for y in range(max_y + 1):
		var layer := y * layer_stride
		for z in range(size):
			var row := layer + z * size
			for x in range(size):
				var id := int(data[row + x])
				if lookup[id] != 1:
					continue
				# Non-solid markers (reeds, ferns) stay walk-through and need no
				# trunk collision boxes.
				if Blocks.is_solid(id):
					markers.collision_cells.append(
						Vector3(origin.x + x + 0.5, y + 0.5, origin.z + z + 0.5))
				# A trunk cell is part of the root's mesh, never a root itself.
				if id == Blocks.NATURAL_TRUNK:
					continue
				var height := 1
				var above := row + x + layer_stride
				while y + height < WorldConfig.WORLD_HEIGHT and above < data.size() \
						and int(data[above]) == Blocks.NATURAL_TRUNK:
					height += 1
					above += layer_stride
				var variant := clampi(height, 4, 8)
				if id == Blocks.NATURAL_CACTUS:
					variant = clampi(height, 1, 8)
				var cell := Vector3i(origin.x + x, y, origin.z + z)
				var shape := posmod(cell.x * 5 + cell.z * 11, 3)
				var key := "%d:%d:%d" % [id, variant, shape]
				var list: Array = markers.groups.get(key, [])
				var angle := Vegetation._hash01(cell.x, cell.z, 401) * TAU
				# Separate crown width, depth and height make neighboring cached
				# silhouettes less alike without new meshes or MultiMesh groups.
				var width := 0.88 + Vegetation._hash01(cell.x, cell.z, 409) * 0.24
				var depth := 0.88 + Vegetation._hash01(cell.x, cell.z, 419) * 0.24
				var height_scale := 0.93 + Vegetation._hash01(cell.x, cell.z, 421) * 0.14
				var basis := Basis(Vector3.UP, angle).scaled(Vector3(width, height_scale, depth))
				list.append(Transform3D(basis, Vector3(cell) + Vector3(0.5, 0.0, 0.5)))
				markers.groups[key] = list
	return markers

static func build_chunk(chunks: Dictionary, chunk_pos: Vector2i) -> Dictionary:
	return build_chunk_from(scan(chunks, chunk_pos))

## MultiMesh batches for an already discovered marker list.
static func build_chunk_from(markers: Markers) -> Dictionary:
	var result := {}
	if markers == null:
		return result
	for key: String in markers.groups:
		var transforms: Array = markers.groups[key]
		var parts := key.split(":")
		var shape := int(parts[2]) if parts.size() >= 3 else 0
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.mesh = mesh_for(int(parts[0]), int(parts[1]), shape)
		mm.instance_count = transforms.size()
		for index in range(transforms.size()):
			var xform: Transform3D = transforms[index]
			mm.set_instance_transform(index, xform)
			var wx := int(floorf(xform.origin.x))
			var wz := int(floorf(xform.origin.z))
			var warmth := Vegetation._hash01(wx, wz, 431)
			var shade := Vegetation._hash01(wx, wz, 439)
			var tint := Color(0.90 + warmth * 0.10, 0.94 + shade * 0.08, 0.88 + (1.0 - warmth) * 0.10)
			mm.set_instance_color(index, tint)
		result[key] = mm
	return result

static func mesh_for(species: int, height: int, shape := 0) -> ArrayMesh:
	var key := "%d:%d:%d" % [species, height, shape]
	if _meshes.has(key):
		return _meshes[key]
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	if species == Blocks.NATURAL_PALM:
		_palm(surface, height, shape)
	elif species == Blocks.NATURAL_CONIFER:
		_conifer(surface, height, shape)
	elif species == Blocks.NATURAL_BIRCH:
		_birch(surface, height, shape)
	elif species == Blocks.NATURAL_WILLOW:
		_willow(surface, height, shape)
	elif species == Blocks.NATURAL_DEAD_TREE:
		_dead(surface, height, shape)
	elif species == Blocks.NATURAL_CACTUS:
		_cactus(surface, height, shape)
	elif species == Blocks.NATURAL_REED:
		_reed(surface, height, shape)
	elif species == Blocks.NATURAL_FERN:
		_fern(surface, height, shape)
	else:
		_broadleaf(surface, height, shape)
	var mesh := surface.commit()
	if _material == null:
		_material = _tree_material()
	mesh.surface_set_material(0, _material)
	_meshes[key] = mesh
	return mesh

## Flared root collar plus gently bent segmented trunk so trees feel rooted
## rather than standing like rigid poles.
static func _trunk(surface: SurfaceTool, height: int, shape := 0, palm := false) -> Vector3:
	var wood := Color("#664424")
	var root_wood := Color("#51351d")
	var upper_wood := Color("#71502e")
	var bottom := 0.21 if palm else 0.27
	var top := 0.12 if palm else 0.16
	var flare := bottom * 1.32
	var root_h := 0.55
	FacetedMesh.ring(surface, Vector3.ZERO, Vector3.ZERO, flare, 0.0, root_wood.darkened(0.14), 7)
	FacetedMesh.ring(surface, Vector3.ZERO, Vector3.UP * root_h, flare, bottom, root_wood, 7)
	var h := float(height)
	if palm:
		var arch := 0.28 + float(shape) * 0.12
		var dir := Vector3(0.85, 0.0, 0.52).normalized()
		var p1 := Vector3.UP * (h * 0.42) + dir * (arch * 0.28)
		var p2 := Vector3.UP * (h * 0.74) + dir * (arch * 0.68)
		var p3 := Vector3.UP * h + dir * arch
		var r1 := lerpf(bottom, top, 0.35)
		var r2 := lerpf(bottom, top, 0.70)
		FacetedMesh.ring(surface, Vector3.UP * root_h, p1, bottom, r1, wood, 7)
		FacetedMesh.ring(surface, p1, p2, r1, r2, wood.lerp(upper_wood, 0.5), 7)
		FacetedMesh.ring(surface, p2, p3, r2, top, upper_wood, 7)
		return p3
	var bend := Vector3((float(shape) - 1.0) * 0.08, 0.0, 0.05 if shape != 1 else -0.04)
	var mid_y := lerpf(root_h, h, 0.52)
	var mid := Vector3(bend.x, mid_y, bend.z)
	var r_mid := lerpf(bottom, top, 0.48)
	var crown_base := Vector3(bend.x * 0.5, h, bend.z * 0.5)
	FacetedMesh.ring(surface, Vector3.UP * root_h, mid, bottom, r_mid, wood, 7)
	FacetedMesh.ring(surface, mid, crown_base, r_mid, top, upper_wood, 7)
	return crown_base

static func _branch(surface: SurfaceTool, base: Vector3, tip: Vector3, radius: float) -> void:
	var wood := Color("#5f3f25")
	FacetedMesh.ring(surface, base, tip, radius, radius * 0.36, wood, 5)

static func _blob(surface: SurfaceTool, center: Vector3, radius: float, height: float, ink: Color) -> void:
	FacetedMesh.fruit(surface, center, radius, height, ink)

static func _broadleaf(surface: SurfaceTool, height: int, shape := 0) -> void:
	var top := _trunk(surface, height, shape)
	var leaf := Color("#335a32")
	var light_leaf := Color("#426f3b")
	var accent_leaf := Color("#4a7a3e")
	var dark_leaf := Color("#26492c")
	var spread := 1.0 + float(shape) * 0.08
	var crown_y := top.y + 0.05
	var cx := top.x
	var cz := top.z
	# Five to six overlapping foliage clusters create distinct broad, tall, or
	# twin-lobed silhouettes while keeping a low polygon budget.
	_blob(surface, Vector3(cx, crown_y + 0.48, cz), 1.04 * spread, 1.85, light_leaf)
	_blob(surface, Vector3(cx - 0.78 * spread, crown_y - 0.04, cz + 0.22), 0.78, 1.48, leaf)
	_blob(surface, Vector3(cx + 0.76 * spread, crown_y + 0.12, cz - 0.24), 0.84, 1.54, leaf)
	_blob(surface, Vector3(cx - 0.14, crown_y + 0.06, cz - 0.74 * spread), 0.74, 1.38, dark_leaf)
	_blob(surface, Vector3(cx + 0.18, crown_y + 0.14, cz + 0.72 * spread), 0.72, 1.36, leaf)
	if shape != 1:
		_blob(surface, Vector3(cx + 0.14, crown_y + 0.96, cz + 0.16), 0.72, 1.24, accent_leaf)
	else:
		_blob(surface, Vector3(cx - 0.36, crown_y + 0.88, cz - 0.10), 0.68, 1.18, accent_leaf)
	var limb_y := float(height) - 1.15
	_branch(surface, Vector3(cx, limb_y, cz), Vector3(cx - 0.68 * spread, crown_y, cz + 0.18), 0.11)
	_branch(surface, Vector3(cx, limb_y + 0.22, cz), Vector3(cx + 0.66 * spread, crown_y + 0.08, cz - 0.20), 0.10)
	_branch(surface, Vector3(cx, limb_y + 0.10, cz), Vector3(cx + 0.12, crown_y + 0.04, cz + 0.60 * spread), 0.09)

static func _conifer(surface: SurfaceTool, height: int, shape := 0) -> void:
	var top := _trunk(surface, height, shape)
	var dark := Color("#254236")
	var mid := Color("#2d503c")
	var light := Color("#375e45")
	var tiers := 5
	var base_radius := 1.38 + float(height % 3) * 0.07 + float(shape) * 0.05
	for layer in range(tiers):
		var y := top.y - 0.65 + float(layer) * 0.56
		var radius := base_radius * (1.0 - float(layer) * 0.17)
		var tint := dark if layer % 3 == 0 else (mid if layer % 3 == 1 else light)
		FacetedMesh.ring(surface, Vector3(top.x, y, top.z), Vector3(top.x, y + 0.98, top.z),
			radius, 0.0, tint, 7)

static func _palm(surface: SurfaceTool, height: int, shape := 0) -> void:
	var top := _trunk(surface, height, shape, true)
	var crown_y := top.y + 0.04
	var fronds := 8
	var frond_light := Color("#4d7440")
	var frond_dark := Color("#375d33")
	for index in range(fronds):
		var angle := TAU * float(index) / float(fronds) + float(shape) * 0.25
		var direction := Vector3(cos(angle), 0.0, sin(angle))
		var side := Vector3(-direction.z, 0.0, direction.x)
		var length_scale := 0.88 + float((height + index + shape) % 3) * 0.09
		var origin := Vector3(top.x, crown_y, top.z)
		var points := [
			origin + direction * 0.10,
			origin + direction * 0.62 * length_scale + Vector3.UP * 0.14,
			origin + direction * 1.28 * length_scale - Vector3.UP * 0.03,
			origin + direction * 1.92 * length_scale - Vector3.UP * 0.34,
			origin + direction * 2.22 * length_scale - Vector3.UP * 0.62,
		]
		var widths := [0.10, 0.21, 0.17, 0.10, 0.0]
		for segment in range(4):
			var tint := frond_light if (index + segment) % 2 == 0 else frond_dark
			_frond_segment(surface, points[segment], points[segment + 1],
				widths[segment], widths[segment + 1], side, tint)
	# Three recognisable coconuts tucked under the crown.
	var husk := Color("#67452c")
	for index in range(3):
		var angle := TAU * float(index) / 3.0 + 0.4
		var at := Vector3(top.x + cos(angle) * 0.20, crown_y - 0.17, top.z + sin(angle) * 0.20)
		_blob(surface, at, 0.15, 0.29, husk)

static func _frond_segment(surface: SurfaceTool, a: Vector3, b: Vector3,
		wa: float, wb: float, side: Vector3, tint: Color) -> void:
	var left_a := a - side * wa
	var right_a := a + side * wa
	var left_b := b - side * wb
	var right_b := b + side * wb
	FacetedMesh.triangle(surface, left_a, right_a, left_b, tint)
	FacetedMesh.triangle(surface, right_a, right_b, left_b, tint.lightened(0.06))

static func _birch(surface: SurfaceTool, height: int, shape := 0) -> void:
	var top := _trunk(surface, height, shape)
	var leaf := Color("#6b9a5c")
	var light_leaf := Color("#81ae6c")
	var dark_leaf := Color("#59884f")
	var spread := 0.92 + float(shape) * 0.06
	var crown_y := top.y + 0.05
	var cx := top.x
	var cz := top.z
	_blob(surface, Vector3(cx, crown_y + 0.35, cz), 0.95 * spread, 1.6, light_leaf)
	_blob(surface, Vector3(cx - 0.62 * spread, crown_y, cz + 0.20), 0.72, 1.32, leaf)
	_blob(surface, Vector3(cx + 0.62 * spread, crown_y + 0.10, cz - 0.20), 0.72, 1.32, leaf)
	_blob(surface, Vector3(cx, crown_y + 0.82, cz), 0.62, 1.12, dark_leaf)

static func _willow(surface: SurfaceTool, height: int, shape := 0) -> void:
	var top := _trunk(surface, height, shape)
	var leaf := Color("#5d8a4d")
	var dark_leaf := Color("#4b7440")
	var crown_y := top.y + 0.10
	var cx := top.x
	var cz := top.z
	_blob(surface, Vector3(cx, crown_y + 0.35, cz), 0.78, 1.2, leaf)
	for index in range(6):
		var angle := TAU * float(index) / 6.0 + float(shape) * 0.2
		var dir := Vector3(cos(angle), 0.0, sin(angle))
		var tip := Vector3(cx, crown_y - 0.85, cz) + dir * 1.35
		_branch(surface, Vector3(cx, crown_y, cz), tip, 0.07)
		_blob(surface, tip, 0.30, 0.62, dark_leaf)

static func _dead(surface: SurfaceTool, height: int, shape := 0) -> void:
	var top := _trunk(surface, height, shape)
	var cx := top.x
	var cz := top.z
	var limb_y := float(height) - 1.0
	if shape != 1:
		_branch(surface, Vector3(cx, limb_y, cz), Vector3(cx - 0.7, limb_y + 0.4, cz + 0.2), 0.09)
	if shape != 2:
		_branch(surface, Vector3(cx, limb_y + 0.3, cz), Vector3(cx + 0.6, limb_y + 0.8, cz - 0.25), 0.08)

static func _cactus(surface: SurfaceTool, height: int, shape := 0) -> void:
	var levels := clampi(height, 1, 3)
	var green := Color("#456b3e")
	var light := Color("#5a8750")
	for i in range(levels):
		FacetedMesh.ring(surface, Vector3(0, i, 0), Vector3(0, i + 1, 0), 0.22, 0.20, green if i % 2 == 0 else light, 6)
	if levels >= 2 and shape != 1:
		FacetedMesh.ring(surface, Vector3(0.22, 1.1, 0), Vector3(0.72, 1.7, 0), 0.15, 0.13, light, 5)
		FacetedMesh.ring(surface, Vector3(0.72, 1.7, 0), Vector3(0.72, 2.3, 0), 0.13, 0.0, green, 5)
	if levels >= 2 and shape == 2:
		FacetedMesh.ring(surface, Vector3(-0.22, 0.8, 0), Vector3(-0.62, 1.4, 0), 0.14, 0.12, light, 5)
		FacetedMesh.ring(surface, Vector3(-0.62, 1.4, 0), Vector3(-0.62, 2.0, 0), 0.12, 0.0, green, 5)

static func _reed(surface: SurfaceTool, height: int, shape := 0) -> void:
	var green := Color("#6a8850")
	var dark := Color("#566d3f")
	for index in range(3):
		var angle := TAU * float(index) / 3.0 + float(shape) * 0.4
		var offset := Vector3(cos(angle) * 0.12, 0.0, sin(angle) * 0.12)
		FacetedMesh.ring(surface, offset, offset + Vector3.UP * (1.3 + float(index) * 0.1), 0.025, 0.018, green if index % 2 == 0 else dark, 4)

static func _fern(surface: SurfaceTool, height: int, shape := 0) -> void:
	var green := Color("#456a3a")
	var light := Color("#5a8750")
	for index in range(7):
		var angle := TAU * float(index) / 7.0 + float(shape) * 0.3
		var dir := Vector3(cos(angle), 0.0, sin(angle))
		var a := Vector3.ZERO
		var b := dir * 0.82 + Vector3.UP * 0.58
		var mid := dir * 0.38 + Vector3.UP * 0.43
		var side := dir.cross(Vector3.UP) * 0.15
		FacetedMesh.triangle(surface, a, mid + side, b, green)
		FacetedMesh.triangle(surface, a, b, mid - side, light)

static func collision_faces(chunks: Dictionary, chunk_pos: Vector2i) -> PackedVector3Array:
	return collision_faces_from(scan(chunks, chunk_pos))

## Narrow trunk collision boxes for an already discovered marker list. Written
## into one pre-sized array: 36 vertices per tree marker cell.
static func collision_faces_from(markers: Markers) -> PackedVector3Array:
	var faces := PackedVector3Array()
	if markers == null or markers.collision_cells.is_empty():
		return faces
	faces.resize(markers.collision_cells.size() * 36)
	var size := Vector3(0.46, 1.0, 0.46)
	var offset := 0
	for center: Vector3 in markers.collision_cells:
		for quad: Array in BOX_QUADS:
			for corner: int in quad:
				faces[offset] = center + BOX_CORNERS[corner] * size
				offset += 1
	return faces

static func _ensure_lookup() -> void:
	if _tree_lookup.size() == 256:
		return
	_tree_lookup.resize(256)
	for key: int in Blocks.DEFINITIONS.keys():
		if bool(Blocks.DEFINITIONS[key].get("tree", false)):
			_tree_lookup[key] = 1

static func _tree_material() -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.vertex_color_use_as_albedo = true
	material.roughness = 0.94
	material.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	return material
