class_name Vegetation
extends RefCounted
## Low-cost decorative vegetation (grass tufts, flowers, bushes).
##
## Decorations are stored as block ids in chunk data, so they generate
## deterministically and save/load with the world. They are non-solid, excluded
## from the chunk mesh, and rendered as one MultiMesh per chunk and plant type:
## a few crossed, tapered quads with baked color gradients. There are no
## per-plant nodes, no collision bodies and no textures, and removing the
## supporting block removes the plant.
##
## Per-instance colors (MultiMesh.use_colors) add a small deterministic hue and
## brightness variation so a meadow does not look like one repeated sprite.

const SHAPES := {
	Blocks.TALL_GRASS: {
		"height": 0.78, "width": 0.74,
		"base": Color(0.24, 0.47, 0.20), "tip": Color(0.48, 0.74, 0.33),
	},
	Blocks.FLOWER_RED: {
		"height": 0.46, "width": 0.34,
		"base": Color(0.30, 0.52, 0.24), "tip": Color(0.86, 0.30, 0.33),
		"petal": Color(0.86, 0.30, 0.33),
	},
	Blocks.FLOWER_YELLOW: {
		"height": 0.44, "width": 0.34,
		"base": Color(0.31, 0.54, 0.24), "tip": Color(0.94, 0.82, 0.34),
		"petal": Color(0.94, 0.82, 0.34),
	},
	Blocks.FLOWER_BLUE: {
		"height": 0.46, "width": 0.34,
		"base": Color(0.30, 0.52, 0.24), "tip": Color(0.48, 0.60, 0.90),
		"petal": Color(0.48, 0.60, 0.90),
	},
	Blocks.BUSH: {
		"height": 0.92, "width": 1.02,
		"base": Color(0.17, 0.37, 0.19), "tip": Color(0.34, 0.56, 0.28),
	},
}

const PETAL_CENTER := Color(0.96, 0.90, 0.58)
const BLADE_ANGLES := [0.0, 0.8, 1.7, 2.6, 3.5]

static var _meshes := {}
static var _materials := {}

## Returns {block_id: MultiMesh} for every decoration in the chunk, in
## world-space instance transforms and with per-instance colors.
static func build_chunk_vegetation(chunks: Dictionary, chunk_pos: Vector2i) -> Dictionary:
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
				if block_id < Blocks.TALL_GRASS or not Blocks.is_decoration(block_id):
					continue
				var cell := Vector3i(origin.x + x, y, origin.z + z)
				var angle := _hash01(cell.x, cell.y * 31 + cell.z, 7) * TAU
				var scale_value := 0.82 + _hash01(cell.z, cell.x, 11) * 0.36
				if block_id == Blocks.BUSH:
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
				var tint := Color(0.88 + hue * 0.20, 0.90 + shade * 0.16, 0.86 + hue * 0.18)
				if block_id == Blocks.BUSH:
					tint = Color(0.84 + hue * 0.18, 0.88 + shade * 0.20, 0.84 + hue * 0.16)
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

## Shared mesh for one plant type (built once per process).
static func mesh_for(block_id: int) -> ArrayMesh:
	if _meshes.has(block_id):
		return _meshes[block_id]
	var mesh: ArrayMesh
	match block_id:
		Blocks.TALL_GRASS:
			mesh = _build_grass()
		Blocks.BUSH:
			mesh = _build_bush()
		_:
			mesh = _build_flower(block_id)
	_meshes[block_id] = mesh
	return mesh

## A tuft of five tapered blades at different heights and angles.
static func _build_grass() -> ArrayMesh:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var shape: Dictionary = SHAPES[Blocks.TALL_GRASS]
	var base: Color = shape["base"]
	var tip: Color = shape["tip"]
	var heights := [0.98, 0.76, 0.88, 0.62, 0.70]
	for index in range(BLADE_ANGLES.size()):
		_add_blade(
			surface,
			BLADE_ANGLES[index],
			float(shape["height"]) * float(heights[index]),
			float(shape["width"]) * (0.15 if index > 1 else 0.20),
			0.05 + 0.06 * float(index % 3),
			base, tip
		)
	return surface.commit()

## Stem plus four petals and a pale centre.
static func _build_flower(block_id: int) -> ArrayMesh:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var shape: Dictionary = SHAPES[block_id]
	var stem: Color = shape["base"]
	var petal: Color = shape["petal"]
	var height := float(shape["height"])

	_add_blade(surface, 0.4, height * 0.72, 0.035, 0.01, stem.darkened(0.15), stem)
	_add_blade(surface, 1.9, height * 0.72, 0.035, 0.01, stem.darkened(0.15), stem)

	# Four small petals fanning outward just below the top, each a flat quad
	# tilted down slightly so they catch different light-like tints.
	var top := height * 0.78
	for index in range(4):
		var angle := float(index) * TAU / 4.0 + 0.4
		_add_petal(surface, angle, top, 0.19, petal)
	_add_quad(
		surface,
		Vector3(-0.055, top + 0.015, -0.055), Vector3(0.055, top + 0.015, -0.055),
		Vector3(0.055, top + 0.015, 0.055), Vector3(-0.055, top + 0.015, 0.055),
		PETAL_CENTER, PETAL_CENTER, PETAL_CENTER.lightened(0.12), PETAL_CENTER.lightened(0.12)
	)
	return surface.commit()

## A broad, ragged bush: five wide blades plus two crossed top fans.
static func _build_bush() -> ArrayMesh:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var shape: Dictionary = SHAPES[Blocks.BUSH]
	var base: Color = shape["base"]
	var tip: Color = shape["tip"]
	for index in range(BLADE_ANGLES.size()):
		var angle: float = BLADE_ANGLES[index] + 0.35
		_add_blade(
			surface,
			angle,
			float(shape["height"]) * (0.86 + 0.12 * float(index % 2)),
			float(shape["width"]) * 0.30,
			0.16,
			base, tip
		)
	# A low, wider fan closes the silhouette near the ground without using boxes.
	for index in range(2):
		var angle := 0.0 if index == 0 else PI * 0.5
		_add_petal(surface, angle, float(shape["height"]) * 0.34, 0.46, tip.darkened(0.18))
	return surface.commit()

## Vertical tapered quad (one blade/petal wall).
static func _add_blade(
	surface: SurfaceTool,
	angle: float,
	height: float,
	half_width: float,
	lean: float,
	base: Color,
	tip: Color
) -> void:
	var across := Vector3(cos(angle), 0.0, sin(angle))
	var forward := Vector3(-sin(angle), 0.0, cos(angle))
	var bottom_a := -across * half_width
	var bottom_b := across * half_width
	var top_a := -across * half_width * 0.28 + forward * lean + Vector3.UP * height
	var top_b := across * half_width * 0.28 + forward * lean + Vector3.UP * height
	_add_quad_tapered(surface, bottom_a, bottom_b, top_b, top_a, base, tip)

## Small horizontal petal tilted around [param angle].
static func _add_petal(surface: SurfaceTool, angle: float, y: float, size: float, color: Color) -> void:
	var across := Vector3(cos(angle), 0.0, sin(angle))
	var forward := Vector3(-sin(angle), 0.0, cos(angle))
	var center := Vector3.UP * y
	_add_quad(
		surface,
		center - across * size * 0.5,
		center + across * size * 0.5,
		center + across * size * 0.5 + forward * size + Vector3.UP * size * 0.35,
		center - across * size * 0.5 + forward * size + Vector3.UP * size * 0.35,
		color.darkened(0.10), color.darkened(0.10), color, color
	)

static func _add_quad_tapered(
	surface: SurfaceTool,
	a: Vector3,
	b: Vector3,
	c: Vector3,
	d: Vector3,
	base: Color,
	tip: Color
) -> void:
	_add_quad(surface, a, b, c, d, base, base, tip, tip)

static func _add_quad(
	surface: SurfaceTool,
	a: Vector3,
	b: Vector3,
	c: Vector3,
	d: Vector3,
	color_a: Color,
	color_b: Color,
	color_c: Color,
	color_d: Color
) -> void:
	var points := [a, b, c, d]
	var tints := [color_a, color_b, color_c, color_d]
	for index: int in ChunkMesher.QUAD_ORDER:
		surface.set_color(tints[index])
		surface.add_vertex(points[index])

## Shared unshaded material for one plant type. Vertex colors carry the plant
## palette; MultiMesh instance colors modulate it.
static func material_for(_block_id: int) -> Material:
	if _materials.has(_block_id):
		return _materials[_block_id]
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.vertex_color_use_as_albedo = true
	material.albedo_color = Color.WHITE
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.disable_receive_shadows = true
	_materials[_block_id] = material
	return material

static func _hash01(x: int, z: int, salt: int) -> float:
	var h: int = x * 73856093 ^ z * 19349663 ^ salt * 83492791
	h = (h ^ (h >> 13)) * 1274126177
	h = h ^ (h >> 16)
	return float(h & 0x7FFFFFFF) / float(0x7FFFFFFF)
