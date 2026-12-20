class_name Vegetation
extends RefCounted
## Low-cost decorative vegetation (grass tufts, flowers, bushes).
##
## Decorations are stored as block ids in chunk data, so they generate
## deterministically and save/load with the world. They are non-solid, excluded
## from the chunk mesh, and rendered as one MultiMesh per chunk and plant type:
## crossed pixel-art cutouts. Flower crowns also read from directly above.
## Removing a supporting block removes the plant.
## Per-instance colors (MultiMesh.use_colors) add a small deterministic hue and
## brightness variation so a meadow does not look like one repeated sprite.

const PLANTS: Texture2D = preload("res://assets/blocks/plants.png")
## Card dimensions in blocks. Columns 5–7 hold the top views of the flowers.
const SHAPES := {
	Blocks.TALL_GRASS: {"column": 0, "size": Vector2(0.70, 0.60)},
	Blocks.SHORT_GRASS: {"column": 0, "size": Vector2(0.46, 0.30)},
	Blocks.FLOWER_RED: {"column": 1, "size": Vector2(0.54, 0.50)},
	Blocks.FLOWER_YELLOW: {"column": 2, "size": Vector2(0.49, 0.46)},
	Blocks.FLOWER_BLUE: {"column": 3, "size": Vector2(0.52, 0.49)},
	Blocks.BUSH: {"column": 4, "size": Vector2(1.04, 0.89)},
	Blocks.DECOR_SHRUB: {"column": 4, "size": Vector2(0.72, 0.55)},
	Blocks.BERRY_BUSH: {"column": 4, "size": Vector2(0.88, 0.72)},
	Blocks.WILD_CARROT: {"column": 0, "size": Vector2(0.38, 0.43)},
	Blocks.WILD_POTATO: {"column": 4, "size": Vector2(0.58, 0.42)},
	Blocks.WILD_TOMATO: {"column": 1, "size": Vector2(0.64, 0.70)},
	# Ferns also use the shared low-poly marker mesh in Trees; this card entry
	# keeps the plant vocabulary complete for shared vegetation tooling.
	Blocks.NATURAL_FERN: {"column": 0, "size": Vector2(0.62, 0.55)},
}

static var _stone_material := StandardMaterial3D.new()
static var _meshes := {}
static var _material: StandardMaterial3D

## Returns {block_id: MultiMesh} for every decoration in the chunk, in
## world-space instance transforms and with per-instance colors.
static func build_chunk_vegetation(
	chunks: Dictionary,
	chunk_pos: Vector2i,
	excluded_cells: Dictionary = {}
) -> Dictionary:
	var result := {}
	var chunk: Chunk = chunks.get(chunk_pos)
	if chunk == null:
		return result
	var max_y := chunk.get_max_non_air_y()
	if max_y < 0:
		return result

	var data := chunk.blocks
	var origin := WorldConfig.chunk_origin(chunk_pos)
	var size := WorldConfig.CHUNK_SIZE
	var transforms := {}
	var colors := {}

	for y in range(max_y + 1):
		var layer := y * size * size
		for z in range(size):
			var row := layer + z * size
			for x in range(size):
				var block_id := int(data[row + x])
				if block_id < Blocks.TALL_GRASS or not Blocks.is_decoration(block_id) or Blocks.is_crop(block_id):
					continue
				var cell := Vector3i(origin.x + x, y, origin.z + z)
				if excluded_cells.has(cell):
					continue
				var angle := _hash01(cell.x, cell.y * 31 + cell.z, 7) * TAU
				var scale_value := 0.82 + _hash01(cell.z, cell.x, 11) * 0.36
				if block_id in [Blocks.BUSH, Blocks.DECOR_SHRUB, Blocks.BERRY_BUSH]:
					scale_value = 0.9 + _hash01(cell.z, cell.x, 11) * 0.25
				# Plants lean away from the cell centre a little, so even a dense
				# patch reads as separate tufts rather than a flat carpet.
				var offset := Vector3(
					0.22 + _hash01(cell.x, cell.z, 3) * 0.56,
					0.0,
					0.22 + _hash01(cell.z, cell.x, 5) * 0.56
				)
				var basis := Basis(Vector3.UP, angle).scaled(Vector3(scale_value, scale_value, scale_value))
				var list: Array = transforms.get(block_id, [])
				list.append(Transform3D(basis, Vector3(cell) + offset))
				transforms[block_id] = list
				var shade := _hash01(cell.x + 13, cell.z + 29, 17)
				var hue := _hash01(cell.x + 31, cell.z + 7, 23)
				# Plant cards are unshaded and receive only part of the sun, so
				# their tints are lifted toward the olive grass palette. Without
				# this they read almost black against the darker terrain.
				var tint := Color(0.88 + hue * 0.18, 0.94 + shade * 0.14, 0.82 + hue * 0.14)
				if block_id in [Blocks.BUSH, Blocks.DECOR_SHRUB, Blocks.BERRY_BUSH]:
					tint = Color(0.80 + hue * 0.16, 0.86 + shade * 0.16, 0.80 + hue * 0.14)
				elif block_id == Blocks.SHORT_GRASS:
					var macro := TerrainMacro.grass_tint(float(cell.x) + 0.5, float(cell.z) + 0.5)
					tint = Color((0.74 + hue * 0.10) * macro.r, (1.02 + shade * 0.10) * macro.g, (0.64 + hue * 0.08) * macro.b)
				elif block_id == Blocks.TALL_GRASS:
					var macro := TerrainMacro.grass_tint(float(cell.x) + 0.5, float(cell.z) + 0.5)
					tint = Color((0.78 + hue * 0.10) * macro.r, (1.04 + shade * 0.10) * macro.g, (0.66 + hue * 0.08) * macro.b)
				elif block_id == Blocks.WILD_CARROT:
					tint = Color(0.72, 0.94 + shade * 0.08, 0.66)
				elif block_id == Blocks.WILD_POTATO:
					tint = Color(0.82, 0.90 + shade * 0.10, 0.73)
				elif block_id == Blocks.WILD_TOMATO:
					tint = Color(0.94 + hue * 0.06, 0.86 + shade * 0.08, 0.82)
				elif block_id == Blocks.NATURAL_FERN:
					tint = Color(0.68 + hue * 0.08, 0.86 + shade * 0.10, 0.60 + hue * 0.06)
				var color_list: Array = colors.get(block_id, [])
				color_list.append(tint)
				colors[block_id] = color_list

	for block_id: int in transforms.keys():
		result[block_id] = _build_multimesh(block_id, transforms[block_id], colors[block_id])
	return result

static func _build_multimesh(block_id: int, transforms: Array, colors: Array) -> MultiMesh:
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_colors = true
	multimesh.mesh = mesh_for(block_id)
	multimesh.instance_count = transforms.size()
	for index in range(transforms.size()):
		multimesh.set_instance_transform(index, transforms[index])
		multimesh.set_instance_color(index, colors[index])
	return multimesh

## Builds every shared plant mesh and material once, before incremental
## preparation starts, so no single loading step absorbs that first-use cost.
static func warm_up() -> void:
	for block_id: int in SHAPES.keys():
		mesh_for(block_id)
		material_for(block_id)

## Vertical crossed cards give a plant depth while the texture defines its outline.
static func mesh_for(block_id: int) -> ArrayMesh:
	if _meshes.has(block_id):
		return _meshes[block_id]
	if block_id == Blocks.LOOSE_STONE:
		var cluster := SurfaceTool.new()
		cluster.begin(Mesh.PRIMITIVE_TRIANGLES)
		var pebble := SphereMesh.new()
		pebble.radial_segments = 5
		pebble.rings = 1
		for offset: Vector3 in [Vector3(-0.13, 0.10, 0), Vector3(0.15, 0.07, 0.1), Vector3(0.06, 0.06, -0.14)]:
			pebble.radius = 0.14 + offset.y * 0.35
			pebble.height = offset.y * 2.3
			cluster.append_from(pebble, 0, Transform3D(Basis(Vector3.UP, offset.x * 4), offset))
		_meshes[block_id] = cluster.commit()
		return _meshes[block_id]
	var size: Vector2 = SHAPES[block_id]["size"]
	var column: int = SHAPES[block_id].column
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rise := Vector3.UP * size.y
	# A third diagonal card gives taller tufts and shrubs depth from oblique
	# angles without changing the authoritative scatter density.
	var cards := [Vector3.RIGHT, Vector3.BACK]
	if block_id in [Blocks.TALL_GRASS, Blocks.BUSH, Blocks.DECOR_SHRUB, Blocks.BERRY_BUSH,
			Blocks.WILD_POTATO, Blocks.WILD_TOMATO, Blocks.NATURAL_FERN]:
		cards.append(Vector3(0.707, 0.0, 0.707))
	for across: Vector3 in cards:
		var half_width := across * size.x * 0.5
		_card(surface, [-half_width + rise, half_width + rise, half_width, -half_width], column)
	if block_id in [Blocks.FLOWER_RED, Blocks.FLOWER_YELLOW, Blocks.FLOWER_BLUE]:
		var center := rise * 0.84
		var edge := size.x * 0.29
		_card(surface, [
			center + Vector3(-edge, 0, -edge), center + Vector3(edge, 0, -edge),
			center + Vector3(edge, 0, edge), center + Vector3(-edge, 0, edge),
		], column + 4)
	_meshes[block_id] = surface.commit()
	return _meshes[block_id]

static func _card(surface: SurfaceTool, points: PackedVector3Array, column: int) -> void:
	var uv := [Vector2.ZERO, Vector2.RIGHT, Vector2.ONE, Vector2.DOWN]
	for corner: int in ChunkMesher.QUAD_ORDER:
		surface.set_uv((Vector2(column, 0) + Vector2(uv[corner])) / Vector2(8, 1))
		surface.set_color(Color.WHITE)
		surface.add_vertex(points[corner])

static func material_for(block_id: int) -> Material:
	if block_id == Blocks.LOOSE_STONE:
		_stone_material.albedo_color = Color("#a39797")
		return _stone_material
	if _material == null:
		_material = StandardMaterial3D.new()
		_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_material.vertex_color_use_as_albedo = true
		_material.albedo_texture = PLANTS
		_material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST_WITH_MIPMAPS
		_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
		_material.alpha_scissor_threshold = 0.42
		_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	return _material

static func _hash01(x: int, z: int, salt: int) -> float:
	var h: int = x * 73856093 ^ z * 19349663 ^ salt * 83492791
	h = (h ^ (h >> 13)) * 1274126177
	h = h ^ (h >> 16)
	return float(h & 0x7FFFFFFF) / float(0x7FFFFFFF)
