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
				var key := "%d:%d" % [id, variant]
				var list: Array = markers.groups.get(key, [])
				var cell := Vector3i(origin.x + x, y, origin.z + z)
				var angle := Vegetation._hash01(cell.x, cell.z, 401) * TAU
				var scale := 0.92 + Vegetation._hash01(cell.x, cell.z, 409) * 0.16
				var basis := (Basis(Vector3.UP, angle) * Basis.IDENTITY).scaled(Vector3(scale, scale, scale))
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
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = mesh_for(int(parts[0]), int(parts[1]))
		mm.instance_count = transforms.size()
		for index in range(transforms.size()):
			mm.set_instance_transform(index, transforms[index])
		result[key] = mm
	return result

static func mesh_for(species: int, height: int) -> ArrayMesh:
	var key := "%d:%d" % [species, height]
	if _meshes.has(key):
		return _meshes[key]
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	if species == Blocks.NATURAL_PALM:
		_palm(surface, height)
	elif species == Blocks.NATURAL_CONIFER:
		_conifer(surface, height)
	else:
		_broadleaf(surface, height)
	var mesh := surface.commit()
	if _material == null:
		_material = _tree_material()
	mesh.surface_set_material(0, _material)
	_meshes[key] = mesh
	return mesh

## Slightly tapered trunk plus a few angled limbs. The limbs are cheap rings and
## make a crown look supported instead of floating above a plain pole.
static func _trunk(surface: SurfaceTool, height: int, palm := false) -> void:
	var wood := Color("#80552f")
	var bottom := 0.20 if palm else 0.25
	var top := 0.13 if palm else 0.17
	FacetedMesh.ring(surface, Vector3.ZERO, Vector3.UP * float(height), bottom, top, wood, 7)
	FacetedMesh.ring(surface, Vector3.ZERO, Vector3.ZERO, bottom, 0.0, wood.darkened(0.12), 7)

static func _branch(surface: SurfaceTool, base: Vector3, tip: Vector3, radius: float) -> void:
	var wood := Color("#76502e")
	FacetedMesh.ring(surface, base, tip, radius, radius * 0.35, wood, 5)

static func _blob(surface: SurfaceTool, center: Vector3, radius: float, height: float, ink: Color) -> void:
	FacetedMesh.fruit(surface, center, radius, height, ink)

static func _broadleaf(surface: SurfaceTool, height: int) -> void:
	_trunk(surface, height)
	var variant := height % 3
	var leaf := Color("#3f713b")
	var light_leaf := Color("#4e8444")
	var dark_leaf := Color("#315c37")
	var crown_y := float(height) + 0.05
	# Different silhouettes: tall/narrow, wide/low and an uneven two-lobed form.
	_blob(surface, Vector3(0.0, crown_y + 0.36, 0.0),
		1.00 + variant * 0.07, 2.05, light_leaf)
	_blob(surface, Vector3(-0.72 - variant * 0.07, crown_y - 0.02, 0.16),
		0.76 + variant * 0.04, 1.55, leaf)
	_blob(surface, Vector3(0.70 + variant * 0.05, crown_y + 0.10, -0.22),
		0.82 - variant * 0.03, 1.62, leaf)
	if variant != 1:
		_blob(surface, Vector3(0.12, crown_y + 0.80, 0.34), 0.72, 1.35, dark_leaf)
	_branch(surface, Vector3(0.0, float(height) - 1.20, 0.0), Vector3(-0.62, crown_y, 0.14), 0.11)
	_branch(surface, Vector3(0.0, float(height) - 0.95, 0.0), Vector3(0.60, crown_y + 0.08, -0.20), 0.10)

static func _conifer(surface: SurfaceTool, height: int) -> void:
	_trunk(surface, height)
	var dark := Color("#2f5941")
	var light := Color("#3d6c4b")
	var tiers := 4
	var base_radius := 1.42 + float(height % 3) * 0.06
	for layer in range(tiers):
		var y := float(height) - 0.45 + float(layer) * 0.66
		var radius := base_radius * (1.0 - float(layer) * 0.20)
		FacetedMesh.ring(surface, Vector3(0.0, y, 0.0), Vector3(0.0, y + 1.05, 0.0),
			radius, 0.0, dark if layer % 2 == 0 else light, 7)

static func _palm(surface: SurfaceTool, height: int) -> void:
	_trunk(surface, height, true)
	var crown_y := float(height) + 0.06
	var fronds := 7
	var frond_light := Color("#5c8b40")
	var frond_dark := Color("#406d34")
	for index in range(fronds):
		var angle := TAU * float(index) / float(fronds)
		var direction := Vector3(cos(angle), 0.0, sin(angle))
		var side := Vector3(-direction.z, 0.0, direction.x)
		var length_scale := 0.88 + float((height + index) % 3) * 0.09
		var points := [
			direction * 0.10 + Vector3.UP * crown_y,
			direction * 0.62 * length_scale + Vector3.UP * (crown_y + 0.12),
			direction * 1.28 * length_scale + Vector3.UP * (crown_y - 0.02),
			direction * 1.92 * length_scale + Vector3.UP * (crown_y - 0.31),
			direction * 2.20 * length_scale + Vector3.UP * (crown_y - 0.56),
		]
		var widths := [0.10, 0.20, 0.17, 0.10, 0.0]
		for segment in range(4):
			var tint := frond_light if (index + segment) % 2 == 0 else frond_dark
			_frond_segment(surface, points[segment], points[segment + 1],
				widths[segment], widths[segment + 1], side, tint)
	# Three recognisable coconuts tucked under the crown.
	var husk := Color("#7a5334")
	for index in range(3):
		var angle := TAU * float(index) / 3.0 + 0.4
		var at := Vector3(cos(angle) * 0.20, crown_y - 0.17, sin(angle) * 0.20)
		_blob(surface, at, 0.15, 0.29, husk)

static func _frond_segment(surface: SurfaceTool, a: Vector3, b: Vector3,
		wa: float, wb: float, side: Vector3, tint: Color) -> void:
	var left_a := a - side * wa
	var right_a := a + side * wa
	var left_b := b - side * wb
	var right_b := b + side * wb
	FacetedMesh.triangle(surface, left_a, right_a, left_b, tint)
	FacetedMesh.triangle(surface, right_a, right_b, left_b, tint.lightened(0.06))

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
