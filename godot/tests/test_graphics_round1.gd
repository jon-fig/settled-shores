extends RefCounted
## Round 1 graphical foundation: tiered terrain atlas, UV compatibility,
## terrain shading, graphics presets and texture-quality settings.

const TIER := TerrainAtlas.Tier

func run(tf: TestFramework) -> void:
	_layout(tf)
	_uv(tf)
	_artwork(tf)
	_padding(tf)
	_tier_switch(tf)
	_presets(tf)
	_settings(tf)
	_material(tf)
	_shading(tf)

func _layout(tf: TestFramework) -> void:
	tf.begin_suite("Terrain atlas tiers")
	tf.equal(TerrainAtlas.TILE_COUNT, Blocks.Tile.size(), "the atlas defines one tile for every terrain face id")
	tf.equal(TerrainAtlas.tile_px(TIER.DETAILED), 64, "the detailed tier paints 64 px terrain tiles")
	tf.equal(TerrainAtlas.padding_px(TIER.DETAILED), 32, "a detailed tile carries half a tile of mip padding")
	tf.equal(TerrainAtlas.cell_px(TIER.DETAILED), 128, "a padded detailed cell is 128 px")
	tf.equal(TerrainAtlas.atlas_px(TIER.DETAILED), 512, "four detailed cells span a 512 px sheet")
	tf.equal(TerrainAtlas.tile_px(TIER.LEGACY), 16, "the legacy tier keeps its 16 px tiles")
	tf.equal(TerrainAtlas.atlas_px(TIER.LEGACY), 128, "the legacy tier keeps its 128 px sheet")
	tf.check(TerrainAtlas.estimated_bytes(TIER.DETAILED) < 2 * 1024 * 1024, "the detailed sheet and its mips stay under 2 MiB")
	tf.check(not TerrainAtlas.has_texture(99), "unknown tiers are rejected instead of guessed")

func _uv(tf: TestFramework) -> void:
	tf.begin_suite("Atlas UV compatibility")
	for tier: int in [TIER.LEGACY, TIER.DETAILED]:
		var atlas_width := float(TerrainAtlas.atlas_width_px(tier))
		var atlas_height := float(TerrainAtlas.atlas_height_px(tier))
		var inside := true
		var sized := true
		for index in range(TerrainAtlas.TILE_COUNT):
			var rect := TerrainAtlas.uv_rect(index, tier)
			inside = inside and rect.position.x >= 0.0 and rect.position.y >= 0.0 and rect.end.x <= 1.0 and rect.end.y <= 1.0
			sized = sized and is_equal_approx(rect.size.x * atlas_width, float(TerrainAtlas.tile_px(tier))) \
				and is_equal_approx(rect.size.y * atlas_height, float(TerrainAtlas.tile_px(tier)))
		tf.check(inside, "tier %d tiles stay inside the unit square" % tier)
		tf.check(sized, "tier %d tiles keep their pixel size in UVs" % tier)
		var horizontal_gap := float(TerrainAtlas.padding_px(tier) * 2) / atlas_width
		var vertical_gap := float(TerrainAtlas.padding_px(tier) * 2) / atlas_height
		var first := TerrainAtlas.uv_rect(0, tier)
		var right := TerrainAtlas.uv_rect(1, tier)
		var below := TerrainAtlas.uv_rect(TerrainAtlas.TILE_COLUMNS, tier)
		tf.check(is_equal_approx(right.position.x - first.end.x, horizontal_gap), "horizontal neighbours keep both padding bands at tier %d" % tier)
		tf.check(is_equal_approx(below.position.y - first.end.y, vertical_gap), "vertical neighbours keep both padding bands at tier %d" % tier)
	# The legacy layout must stay exactly where the previous mesher put it.
	tf.equal(
		TerrainAtlas.uv_rect(TerrainAtlas.STONE, TIER.LEGACY),
		Rect2(Vector2(104.0 / 128.0, 8.0 / 160.0), Vector2(16.0 / 128.0, 16.0 / 160.0)),
		"legacy stone UVs match the previous atlas layout"
	)
	# Padding scales with the tile, so a tile covers the same fraction of the
	# atlas at every tier: a preset swap rebinds one texture and re-meshes none.
	var invariant := true
	for index in range(TerrainAtlas.TILE_COUNT):
		invariant = invariant and TerrainAtlas.uv_rect(index, TIER.LEGACY).is_equal_approx(TerrainAtlas.uv_rect(index, TIER.DETAILED))
	tf.check(invariant, "normalised UVs are identical at every texture tier")

func _artwork(tf: TestFramework) -> void:
	tf.begin_suite("Terrain artwork detail")
	var image := TerrainAtlas.build(TIER.DETAILED).get_image()
	tf.equal(image.get_width(), TerrainAtlas.atlas_px(TIER.DETAILED), "the detailed sheet has the expected width")
	var distinct := {}
	for index in range(TerrainAtlas.TILE_COUNT):
		var origin := TerrainAtlas.cell_origin(index, TIER.DETAILED)
		var lowest := 1.0
		var highest := 0.0
		for y in range(0, TerrainAtlas.tile_px(TIER.DETAILED), 2):
			for x in range(0, TerrainAtlas.tile_px(TIER.DETAILED), 2):
				var value := image.get_pixel(origin.x + x, origin.y + y).get_luminance()
				lowest = minf(lowest, value)
				highest = maxf(highest, value)
		tf.check(highest - lowest > 0.06, "tile %d has deliberate light and dark detail" % index)
		distinct[hash(image.get_region(Rect2i(origin, Vector2i.ONE * TerrainAtlas.tile_px(TIER.DETAILED))).get_data())] = true
	tf.equal(distinct.size(), TerrainAtlas.TILE_COUNT, "every material has its own artwork")
	var grass := _average(image, TerrainAtlas.GRASS_TOP)
	tf.check(grass.g > grass.r and grass.g > grass.b, "grass tops stay green rather than a yellow carpet")
	var stone := _average(image, TerrainAtlas.STONE)
	tf.check(absf(stone.r - stone.b) < 0.10, "stone stays warm grey rather than cold blue")
	var again := TerrainAtlas.build(TIER.DETAILED).get_image()
	tf.equal(hash(again.get_data()), hash(image.get_data()), "generated terrain art is deterministic")

func _padding(tf: TestFramework) -> void:
	tf.begin_suite("Atlas padding")
	var sheet := TerrainAtlas.build(TIER.DETAILED).get_image()
	var tile := TerrainAtlas.tile_px(TIER.DETAILED)
	var origin := TerrainAtlas.cell_origin(TerrainAtlas.STONE, TIER.DETAILED)
	var replicated := true
	for offset in range(tile):
		replicated = replicated and sheet.get_pixel(origin.x + offset, origin.y - 1) == sheet.get_pixel(origin.x + offset, origin.y)
		replicated = replicated and sheet.get_pixel(origin.x - 1, origin.y + offset) == sheet.get_pixel(origin.x, origin.y + offset)
		replicated = replicated and sheet.get_pixel(origin.x + offset, origin.y + tile) == sheet.get_pixel(origin.x + offset, origin.y + tile - 1)
	tf.check(replicated, "padding replicates tile edges so mips cannot bleed")

func _tier_switch(tf: TestFramework) -> void:
	tf.begin_suite("Atlas tier switching")
	tf.equal(Blocks.TEXTURE_TIER, TIER.DETAILED, "Medium and High start on the detailed tier")
	tf.equal(Blocks.TERRAIN_ATLAS.get_width(), 512, "the default atlas is the detailed sheet")
	tf.check(Blocks.set_texture_tier(TIER.LEGACY), "switching to the legacy tier rebuilds the sheet")
	tf.equal(Blocks.TERRAIN_ATLAS.get_width(), 128, "the legacy tier uses the 128 px sheet")
	tf.equal(
		Blocks.face_uv_rect(Blocks.STONE, Vector3i.UP),
		TerrainAtlas.uv_rect(TerrainAtlas.STONE, TIER.LEGACY),
		"block UVs follow the legacy tier"
	)
	tf.check(not Blocks.set_texture_tier(TIER.LEGACY), "re-selecting the active tier changes nothing")
	# The cached face UV tables stay valid across a tier change because the
	# normalised rects do not move.
	var legacy_mesh := ChunkMesher.build_chunk_mesh({Vector2i.ZERO: _grass_chunk()}, Vector2i.ZERO)
	tf.check(_has_corners(legacy_mesh, TerrainAtlas.uv_rect(TerrainAtlas.GRASS_SIDE, TIER.LEGACY)), "legacy mesh UVs sample the legacy grass side")
	tf.check(Blocks.set_texture_tier(TIER.DETAILED), "the detailed tier can be restored")
	var detailed_mesh := ChunkMesher.build_chunk_mesh({Vector2i.ZERO: _grass_chunk()}, Vector2i.ZERO)
	tf.check(_has_corners(detailed_mesh, TerrainAtlas.uv_rect(TerrainAtlas.GRASS_SIDE, TIER.DETAILED)), "detailed mesh UVs sample the detailed grass side")
	tf.check(Blocks.TERRAIN_ATLAS.get_width() == 512, "the atlas is back on the detailed sheet")

func _presets(tf: TestFramework) -> void:
	tf.begin_suite("Graphics preset texture foundation")
	tf.equal(GraphicsConfig.texture_tier(GraphicsConfig.TEXTURE_QUALITY_AUTO, "minimum"), TIER.LEGACY, "Minimum keeps the lightweight 16 px atlas")
	tf.equal(GraphicsConfig.texture_tier(GraphicsConfig.TEXTURE_QUALITY_AUTO, "low"), TIER.DETAILED, "Low renders the 64 px detailed atlas")
	tf.equal(GraphicsConfig.texture_tier(GraphicsConfig.TEXTURE_QUALITY_AUTO, "medium"), TIER.DETAILED, "Medium renders the detailed atlas")
	tf.equal(GraphicsConfig.texture_tier(GraphicsConfig.TEXTURE_QUALITY_AUTO, "high"), TIER.HIGH, "High renders the 128 px high atlas")
	tf.equal(GraphicsConfig.texture_tier(GraphicsConfig.TEXTURE_QUALITY_AUTO, "ultra"), TIER.ULTRA, "Ultra renders the 256 px ultra atlas")
	tf.equal(GraphicsConfig.texture_tier(GraphicsConfig.TEXTURE_QUALITY_LEGACY, "high"), TIER.LEGACY, "an explicit legacy preference overrides High")
	tf.equal(GraphicsConfig.texture_tier(GraphicsConfig.TEXTURE_QUALITY_STANDARD, "minimum"), TIER.DETAILED, "an explicit standard preference overrides Minimum")
	tf.equal(GraphicsConfig.texture_tier("bogus", "medium"), TIER.DETAILED, "an unknown quality falls back to the preset")
	tf.equal(GameSettings.GRAPHICS_PRESETS, ["minimum", "low", "medium", "high", "ultra"], "the expanded graphics preset list is exposed")
	tf.equal(GameSettings.TEXTURE_QUALITIES, ["auto", "legacy", "standard", "high", "ultra"], "texture-quality options cover all tiers")

func _settings(tf: TestFramework) -> void:
	tf.begin_suite("Texture quality persistence")
	var path := "user://test_graphics_%d.cfg" % OS.get_process_id()
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
	var settings := GameSettings.new(path)
	tf.equal(settings.load_settings(), "", "missing graphics settings use defaults")
	tf.equal(settings.texture_quality, "auto", "texture quality follows the preset by default")
	tf.equal(settings.set_texture_quality("legacy"), "", "texture quality saves")
	var reloaded := GameSettings.new(path)
	tf.equal(reloaded.load_settings(), "", "saved graphics settings reload")
	tf.equal(reloaded.texture_quality, "legacy", "texture quality round-trips")
	tf.check(reloaded.set_texture_quality("2160p") != "", "unknown texture quality is rejected")
	tf.equal(reloaded.texture_quality, "legacy", "a rejected quality keeps the prior value")
	var older := ConfigFile.new()
	older.set_value("settings", "display_mode", "borderless")
	older.save(path)
	var upgraded := GameSettings.new(path)
	tf.equal(upgraded.load_settings(), "", "settings files without the new key stay readable")
	tf.equal(upgraded.texture_quality, "auto", "older settings files follow the preset")
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)

func _material(tf: TestFramework) -> void:
	tf.begin_suite("Terrain material assignment")
	var world := VoxelWorld.new()
	world.generate(909, 2, 2)
	world._ensure_environment()
	var nodes: Array = world.chunk_nodes.values()
	tf.check(nodes.size() > 0, "a generated world has chunk nodes")
	if nodes.size() > 0:
		var node: ChunkNode = nodes[0]
		var material := node.mesh_instance.material_override as StandardMaterial3D
		tf.check(material != null, "terrain renders with the shared standard material")
		if material != null:
			tf.equal(material.albedo_texture, Blocks.TERRAIN_ATLAS, "the terrain material samples the active atlas")
			tf.equal(material.texture_filter, BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS, "terrain mip filtering stabilizes oblique ground views")
			tf.check(material.vertex_color_use_as_albedo, "vertex colours carry face shading and AO")
			var shared := true
			for other: ChunkNode in nodes:
				shared = shared and other.mesh_instance.material_override == material
			tf.check(shared, "every chunk shares one terrain material instance")
	world.free()

func _shading(tf: TestFramework) -> void:
	tf.begin_suite("Terrain face shading")
	var faces := _face_colors(Blocks.GRASS)
	tf.equal(faces.size(), 6, "a single block reports its six face colours")
	if faces.size() == 6:
		var top: Color = faces[Vector3i.UP]
		var bottom: Color = faces[Vector3i.DOWN]
		var east: Color = faces[Vector3i(1, 0, 0)]
		var west: Color = faces[Vector3i(-1, 0, 0)]
		var south: Color = faces[Vector3i(0, 0, 1)]
		var north: Color = faces[Vector3i(0, 0, -1)]
		tf.check(
			top.r > south.r and south.r > east.r and east.r > west.r and west.r > north.r and north.r > bottom.r,
			"face brightness keeps top, sunward and shaded depth"
		)
		tf.check(bottom.r / top.r > 0.6, "undersides stay above 60% of top brightness")
		tf.check(east.r > east.b and west.b > west.r, "sunward faces warm and shaded faces cool by a hair")
	tf.check(
		ChunkMesher.AO_DARKEN[1] < ChunkMesher.AO_DARKEN[2] and ChunkMesher.AO_DARKEN[2] < ChunkMesher.AO_DARKEN[3],
		"AO deepens with each enclosed corner"
	)
	tf.check(ChunkMesher.CONTACT_DARKEN > 0.0, "adjoining higher blocks still shade contact corners")

func _grass_chunk() -> Chunk:
	var chunk := Chunk.new(Vector2i.ZERO)
	chunk.set_block(Vector3i(3, 6, 3), Blocks.GRASS)
	return chunk

func _has_corners(mesh: ArrayMesh, rect: Rect2) -> bool:
	if mesh == null:
		return false
	var uvs: PackedVector2Array = mesh.surface_get_arrays(0)[Mesh.ARRAY_TEX_UV]
	var found := 0
	for corner: Vector2 in [
		rect.position,
		Vector2(rect.end.x, rect.position.y),
		rect.end,
		Vector2(rect.position.x, rect.end.y),
	]:
		for uv: Vector2 in uvs:
			if uv.is_equal_approx(corner):
				found += 1
				break
	return found == 4

func _face_colors(block_id: int) -> Dictionary:
	var chunk := Chunk.new(Vector2i.ZERO)
	chunk.set_block(Vector3i(4, 6, 4), block_id)
	var mesh := ChunkMesher.build_chunk_mesh({Vector2i.ZERO: chunk}, Vector2i.ZERO)
	if mesh == null:
		return {}
	var arrays := mesh.surface_get_arrays(0)
	var colors: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var result := {}
	for index in range(normals.size()):
		result[Vector3i(normals[index])] = colors[index]
	return result

func _average(image: Image, tile: int) -> Color:
	var origin := TerrainAtlas.cell_origin(tile, TIER.DETAILED)
	var total := Color(0.0, 0.0, 0.0, 0.0)
	var count := 0
	for y in range(0, TerrainAtlas.tile_px(TIER.DETAILED), 2):
		for x in range(0, TerrainAtlas.tile_px(TIER.DETAILED), 2):
			total += image.get_pixel(origin.x + x, origin.y + y)
			count += 1
	return total / float(count)
