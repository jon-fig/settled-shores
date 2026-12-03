class_name GrassCover
extends RefCounted
## Decorative 3D grass-blade cover rendered via chunk-local MultiMeshes.
##
## Purely visual: never modifies chunk voxel data, collision, NPC navigation,
## or collectible resources. Positions and densities are deterministic from world
## coordinates, biome data, and quality level, with nested slots so higher
## quality tiers strictly retain lower-tier grass positions and add detail.

const QUALITY_OFF := "off"
const QUALITY_LOW := "low"
const QUALITY_MEDIUM := "medium"
const QUALITY_HIGH := "high"
const QUALITY_ULTRA := "ultra"
const QUALITIES := ["auto", QUALITY_OFF, QUALITY_LOW, QUALITY_MEDIUM, QUALITY_HIGH, QUALITY_ULTRA]

const MAX_SLOTS := 6
## Threshold separating core tufts (visible out to max_distance) from detail
## tufts (fading out closer and culled beyond mid-distance).
const CORE_PRIORITY_LIMIT := 0.40

const QUALITY_CONFIG := {
	QUALITY_OFF: {"density": 0.0, "distance": 0.0},
	QUALITY_LOW: {"density": 0.30, "distance": 28.0},
	QUALITY_MEDIUM: {"density": 0.56, "distance": 44.0},
	QUALITY_HIGH: {"density": 0.88, "distance": 62.0},
	QUALITY_ULTRA: {"density": 1.10, "distance": 82.0},
}

const BIOME_PROFILES := {
	TerrainMacro.BIOME_SNOWY: {
		"density": 0.26, "height": 0.68, "mud_density": 0.0,
		"tint": Color(0.84, 0.94, 0.84), "dry_chance": 0.16,
	},
	TerrainMacro.BIOME_DESERT: {
		"density": 0.20, "height": 0.72, "mud_density": 0.0,
		"tint": Color(1.06, 0.95, 0.66), "dry_chance": 0.42,
	},
	TerrainMacro.BIOME_WETLANDS: {
		"density": 1.20, "height": 1.18, "mud_density": 0.65,
		"tint": Color(0.84, 0.96, 0.78), "dry_chance": 0.08,
	},
	TerrainMacro.BIOME_FOREST: {
		"density": 0.88, "height": 0.94, "mud_density": 0.0,
		"tint": Color(0.89, 0.96, 0.86), "dry_chance": 0.12,
	},
	TerrainMacro.BIOME_PLAINS: {
		"density": 1.05, "height": 1.04, "mud_density": 0.0,
		"tint": Color(0.98, 1.02, 0.92), "dry_chance": 0.16,
	},
}

## Blade albedo in the same olive family as the darkened grass atlas. Blades are
## unshaded and receive only part of the sun, so these values are higher than
## the painted terrain palette: the rendered result sits just above the ground
## instead of reading as a separate, black-green layer of tufts.
const BLADE_BASE := Color(0.43, 0.63, 0.20)
const BLADE_FRESH := Color(0.48, 0.69, 0.22)
const BLADE_DEEP := Color(0.37, 0.55, 0.19)
const BLADE_DRY := Color(0.58, 0.60, 0.23)

const SLOT_THRESHOLDS := [0.10, 0.25, 0.42, 0.58, 0.74, 0.90]
const SMALL_PLANTS := [
	Blocks.SHORT_GRASS, Blocks.TALL_GRASS,
	Blocks.FLOWER_RED, Blocks.FLOWER_YELLOW, Blocks.FLOWER_BLUE,
]

static var _tuft_mesh: ArrayMesh

static func warm_up() -> void:
	tuft_mesh()

static func effective_quality(quality_pref: String, preset: String) -> String:
	if quality_pref != "auto" and QUALITY_CONFIG.has(quality_pref):
		return quality_pref
	match preset:
		"minimum":
			return QUALITY_OFF
		"low":
			return QUALITY_LOW
		"high":
			return QUALITY_HIGH
		"ultra":
			return QUALITY_ULTRA
		_:
			return QUALITY_MEDIUM

static func visibility_distance(quality: String) -> float:
	return float(QUALITY_CONFIG.get(quality, QUALITY_CONFIG[QUALITY_MEDIUM])["distance"])

static func create_material() -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = preload("res://scripts/world/grass_cover.gdshader")
	material.set_shader_parameter("max_distance", visibility_distance(QUALITY_MEDIUM))
	material.set_shader_parameter("wind_strength", GraphicsConfig.WIND_GRASS)
	material.set_shader_parameter("root_shade", GraphicsConfig.GRASS_ROOT_SHADE)
	material.set_shader_parameter("facing_floor", GraphicsConfig.GRASS_FACING_FLOOR)
	material.set_shader_parameter("saturation", GraphicsConfig.GRASS_SATURATION)
	material.set_shader_parameter("brightness", GraphicsConfig.GRASS_BRIGHTNESS)
	return material

## Shared opaque tuft mesh (24 triangles, zero alpha-scissor overdraw).
## Each blade tapers across two vertical segments with varied height, width,
## lean and curve. UV.y stores normalized blade height [0..1].
static func tuft_mesh() -> ArrayMesh:
	if _tuft_mesh != null:
		return _tuft_mesh
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var blades := [
		{"root": Vector3(0.00, 0.0, 0.00), "tip": Vector3(0.07, 0.45, 0.03), "mid": Vector3(0.02, 0.24, 0.01), "w": 0.062, "yaw": 0.20},
		{"root": Vector3(-0.04, 0.0, 0.02), "tip": Vector3(-0.12, 0.35, 0.07), "mid": Vector3(-0.04, 0.19, 0.02), "w": 0.056, "yaw": 1.45},
		{"root": Vector3(0.03, 0.0, -0.04), "tip": Vector3(0.09, 0.31, -0.11), "mid": Vector3(0.03, 0.17, -0.04), "w": 0.054, "yaw": 2.65},
		{"root": Vector3(-0.02, 0.0, -0.03), "tip": Vector3(-0.08, 0.22, -0.08), "mid": Vector3(-0.03, 0.12, -0.03), "w": 0.050, "yaw": 3.90},
		{"root": Vector3(0.04, 0.0, 0.03), "tip": Vector3(0.13, 0.49, 0.10), "mid": Vector3(0.04, 0.26, 0.03), "w": 0.046, "yaw": 5.10},
		# Short, broad blades fill the ground between the readable taller stems.
		{"root": Vector3(-0.12, 0.0, -0.08), "tip": Vector3(-0.24, 0.15, -0.10), "mid": Vector3(-0.17, 0.09, -0.08), "w": 0.085, "yaw": 0.85},
		{"root": Vector3(0.13, 0.0, -0.05), "tip": Vector3(0.23, 0.19, -0.12), "mid": Vector3(0.18, 0.11, -0.07), "w": 0.073, "yaw": 2.20},
		{"root": Vector3(-0.06, 0.0, 0.12), "tip": Vector3(-0.10, 0.13, 0.24), "mid": Vector3(-0.07, 0.08, 0.18), "w": 0.079, "yaw": 4.25},
	]
	for blade: Dictionary in blades:
		_add_blade(surface, blade["root"], blade["mid"], blade["tip"], float(blade["w"]), float(blade["yaw"]))
	_tuft_mesh = surface.commit()
	return _tuft_mesh

static func _add_blade(surface: SurfaceTool, root: Vector3, mid: Vector3, tip: Vector3, width: float, yaw: float) -> void:
	var side := Vector3(cos(yaw), 0.0, sin(yaw))
	var half_base := side * (width * 0.5)
	var half_mid := side * (width * 0.31)
	var r0 := root - half_base
	var r1 := root + half_base
	var m0 := mid - half_mid
	var m1 := mid + half_mid
	# Horizontal blade normal, perpendicular to the blade plane. Grass is drawn
	# unshaded, so the normal is free to carry the blade's facing: the shader
	# lights blades turned toward the sun and leaves edge-on blades in the fill.
	var normal := Vector3(-sin(yaw), 0.0, cos(yaw))
	# Lower quad (2 triangles)
	_vertex(surface, r0, normal, 0.0)
	_vertex(surface, r1, normal, 0.0)
	_vertex(surface, m1, normal, 0.55)
	_vertex(surface, r0, normal, 0.0)
	_vertex(surface, m1, normal, 0.55)
	_vertex(surface, m0, normal, 0.55)
	# Upper tapered tip (1 triangle)
	_vertex(surface, m0, normal, 0.55)
	_vertex(surface, m1, normal, 0.55)
	_vertex(surface, tip, normal, 1.0)

static func _vertex(surface: SurfaceTool, pos: Vector3, normal: Vector3, height_t: float) -> void:
	surface.set_normal(normal)
	surface.set_uv(Vector2(0.5, height_t))
	surface.set_color(Color.WHITE)
	surface.add_vertex(pos)

## Thread-safe chunk scan returning raw instance data ready to apply on the
## main thread. Returns {"core": Array, "detail": Array, "count": int, "core_count": int}.
## Each entry packs [Transform3D, Color] with priority encoded in Color.a.
static func build_chunk_data(
	chunks: Dictionary,
	chunk_pos: Vector2i,
	quality: String,
	biome_env: Dictionary = {},
	excluded_cells: Dictionary = {}
) -> Dictionary:
	var config: Dictionary = QUALITY_CONFIG.get(quality, QUALITY_CONFIG[QUALITY_OFF])
	var quality_mul := float(config["density"])
	if quality_mul <= 0.0:
		return {"transforms": [], "colors": PackedColorArray(), "count": 0, "core_count": 0}
	var chunk: Chunk = chunks.get(chunk_pos)
	if chunk == null:
		return {"transforms": [], "colors": PackedColorArray(), "count": 0, "core_count": 0}
	var max_y := chunk.get_max_non_air_y()
	if max_y < 0:
		return {"transforms": [], "colors": PackedColorArray(), "count": 0, "core_count": 0}

	var data := chunk.blocks
	var size := WorldConfig.CHUNK_SIZE
	var layer_stride := size * size
	var height := WorldConfig.WORLD_HEIGHT
	var origin := WorldConfig.chunk_origin(chunk_pos)

	var biomes: PackedByteArray = biome_env.get("biomes", PackedByteArray())
	var env_width := int(biome_env.get("width", 0))
	var env_depth := int(biome_env.get("depth", 0))
	var has_biomes := biomes.size() > 0 and env_width > 0 and env_depth > 0

	var core_transforms: Array[Transform3D] = []
	var core_colors := PackedColorArray()
	var detail_transforms: Array[Transform3D] = []
	var detail_colors := PackedColorArray()

	var upper_limit := mini(max_y, height - 2)
	for y in range(upper_limit + 1):
		var layer := y * layer_stride
		for z in range(size):
			var wz := origin.z + z
			var row := layer + z * size
			for x in range(size):
				var index := row + x
				var ground_id := int(data[index])
				if ground_id != Blocks.GRASS and ground_id != Blocks.MUD:
					continue
				var above_id := int(data[index + layer_stride])
				var peripheral_only := false
				if above_id != Blocks.AIR:
					if not (above_id in SMALL_PLANTS):
						continue
					peripheral_only = true

				var wx := origin.x + x
				if not excluded_cells.is_empty():
					if excluded_cells.has(Vector3i(wx, y + 1, wz)) or excluded_cells.has(Vector3i(wx, y, wz)):
						continue

				var biome_id := TerrainMacro.BIOME_PLAINS
				if has_biomes and wx >= 0 and wx < env_width and wz >= 0 and wz < env_depth:
					biome_id = int(biomes[wz * env_width + wx])
				var profile: Dictionary = BIOME_PROFILES.get(biome_id, BIOME_PROFILES[TerrainMacro.BIOME_PLAINS])
				var biome_density := float(profile["mud_density"]) if ground_id == Blocks.MUD else float(profile["density"])
				if biome_density <= 0.0:
					continue

				# Detect canopy/trunk directly above within 8 blocks to thin/shade undergrowth naturally.
				var shaded := false
				var check_top := mini(max_y, y + 9)
				var probe := index + layer_stride * 2
				for _cy in range(y + 2, check_top + 1):
					var bid := int(data[probe])
					if bid == Blocks.LEAVES or Blocks.is_tree(bid):
						shaded = true
						break
					probe += layer_stride

				var density_field := TerrainMacro.grass_density_field(float(wx), float(wz))
				var height_field := TerrainMacro.grass_height_field(float(wx), float(wz))
				var cell_density := clampf((0.18 + density_field * 0.92) * biome_density * (0.72 if shaded else 1.0), 0.04, 1.35)
				var active_limit := cell_density * quality_mul
				if peripheral_only:
					active_limit *= 0.45

				var macro_tint := TerrainMacro.grass_tint(float(wx) + 0.5, float(wz) + 0.5)
				var biome_tint: Color = profile["tint"]
				var dry_chance := float(profile["dry_chance"])
				var biome_height := float(profile["height"])

				for slot in range(MAX_SLOTS):
					var jitter := TerrainMacro.hash01(wx * 7 + slot * 19, wz * 11 + slot * 23, 0xA41)
					var threshold := float(SLOT_THRESHOLDS[slot]) + (jitter - 0.5) * 0.08
					if threshold >= active_limit:
						continue

					var ox := 0.10 + TerrainMacro.hash01(wx, wz, 101 + slot * 17) * 0.80
					var oz := 0.10 + TerrainMacro.hash01(wz, wx, 211 + slot * 19) * 0.80
					if peripheral_only and ox > 0.28 and ox < 0.72 and oz > 0.28 and oz < 0.72:
						# Push away from center of an existing flower/plant card.
						ox = 0.14 if ox < 0.5 else 0.86

					var angle := TerrainMacro.hash01(wx, wz, 307 + slot * 29) * TAU
					var h_rand := TerrainMacro.hash01(wx, wz, 409 + slot * 31)
					var w_rand := TerrainMacro.hash01(wx, wz, 503 + slot * 37)
					var scale_xz := 0.76 + w_rand * 0.48
					var scale_y := (0.62 + height_field * 0.62 + h_rand * 0.44) * biome_height * (0.85 if shaded else 1.0)
					var basis := Basis(Vector3.UP, angle).scaled(Vector3(scale_xz, scale_y, scale_xz))
					var xform := Transform3D(basis, Vector3(float(wx) + ox, float(y + 1), float(wz) + oz))

					var tone_roll := TerrainMacro.hash01(wx, wz, 613 + slot * 41)
					var base_col := BLADE_BASE
					if tone_roll < dry_chance:
						base_col = BLADE_DRY
					elif tone_roll > 0.68:
						base_col = BLADE_FRESH
					elif tone_roll < 0.34 or shaded:
						base_col = BLADE_DEEP

					var shade_var := 0.90 + TerrainMacro.hash01(wx, wz, 719 + slot * 43) * 0.18
					var color := Color(
						base_col.r * macro_tint.r * biome_tint.r * shade_var,
						base_col.g * macro_tint.g * biome_tint.g * shade_var,
						base_col.b * macro_tint.b * biome_tint.b * shade_var,
						0.0
					)
					var priority := clampf(float(slot) / float(MAX_SLOTS - 1), 0.0, 1.0)
					color.a = priority

					if priority <= CORE_PRIORITY_LIMIT:
						core_transforms.append(xform)
						core_colors.append(color)
					else:
						detail_transforms.append(xform)
						detail_colors.append(color)

	var core_count := core_transforms.size()
	var transforms: Array[Transform3D] = []
	transforms.append_array(core_transforms)
	transforms.append_array(detail_transforms)
	var colors := PackedColorArray()
	colors.append_array(core_colors)
	colors.append_array(detail_colors)
	return {
		"transforms": transforms,
		"colors": colors,
		"count": transforms.size(),
		"core_count": core_count,
	}

static func multimesh_from_data(data: Dictionary) -> MultiMesh:
	var count := int(data.get("count", 0))
	if count <= 0:
		return null
	var transforms: Array = data["transforms"]
	var colors: PackedColorArray = data["colors"]
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = tuft_mesh()
	mm.instance_count = count
	for i in range(count):
		mm.set_instance_transform(i, transforms[i])
		mm.set_instance_color(i, colors[i])
	return mm

static func build_chunk_grass(
	chunks: Dictionary,
	chunk_pos: Vector2i,
	quality: String,
	biome_env: Dictionary = {},
	excluded_cells: Dictionary = {}
) -> Dictionary:
	var data := build_chunk_data(chunks, chunk_pos, quality, biome_env, excluded_cells)
	var mm := multimesh_from_data(data)
	return {"multimesh": mm, "core_count": int(data["core_count"]), "count": int(data["count"])}
