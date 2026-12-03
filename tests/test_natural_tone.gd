extends RefCounted
## Regression checks for the natural-world colour tone pass.
##
## The palette is authored as direct albedo values, so these checks guard the
## rendered relationships that matter: olive grass, dark earth, warm grey stone,
## blades in the same hue family as the ground and non-neon tree canopies.

const TIER := TerrainAtlas.Tier

func run(tf: TestFramework) -> void:
	_atlas_tones(tf)
	_blade_tones(tf)
	_tree_tones(tf)

func _atlas_tones(tf: TestFramework) -> void:
	tf.begin_suite("Natural-world terrain tones")
	var image := TerrainAtlas.build(TIER.DETAILED, false).get_image()
	var grass := _average(image, TerrainAtlas.GRASS_TOP)
	var dirt := _average(image, TerrainAtlas.DIRT)
	var stone := _average(image, TerrainAtlas.STONE)
	var leaves := _average(image, TerrainAtlas.LEAVES)
	tf.check(grass.g > grass.r and grass.r > grass.b, "grass tops stay olive rather than acid green")
	tf.check(grass.g < 0.50, "grass tops stay inside the muted green range")
	tf.check(dirt.r > dirt.b and dirt.g < 0.30, "soil stays a dark warm brown")
	tf.check(absf(stone.r - stone.b) < 0.10 and stone.r < 0.55, "stone stays warm grey instead of chalk bright")
	tf.check(leaves.g > leaves.r and leaves.g < 0.45, "leaf tiles stay deep green")

func _blade_tones(tf: TestFramework) -> void:
	tf.begin_suite("Natural-world grass blades")
	var terrain := TerrainAtlas.GRASS_BASE
	var blade := GrassCover.BLADE_BASE
	var terrain_ratio := terrain.g / terrain.r
	var blade_ratio := blade.g / blade.r
	tf.check(blade.g > blade.r and blade.r > blade.b, "blades stay in the same green-over-olive family")
	tf.check(absf(blade_ratio - terrain_ratio) < 0.20, "blade hue follows the grass atlas hue")
	tf.check(blade.g > terrain.g, "blades sit a little above the darker ground albedo")
	tf.check(GraphicsConfig.GRASS_FACING_FLOOR >= 0.55, "edge-on blades keep some sun instead of going black")
	tf.check(GraphicsConfig.GRASS_ROOT_SHADE >= 0.70, "blade roots keep contact shade without turning dark green")

func _tree_tones(tf: TestFramework) -> void:
	tf.begin_suite("Natural-world tree tones")
	for species: int in [Blocks.NATURAL_OAK, Blocks.NATURAL_CONIFER, Blocks.NATURAL_BIRCH, Blocks.NATURAL_WILLOW]:
		var mesh: ArrayMesh = Trees.mesh_for(species, 5, 0)
		var colors: PackedColorArray = mesh.surface_get_arrays(0)[Mesh.ARRAY_COLOR]
		var brightest := 0.0
		for color: Color in colors:
			brightest = maxf(brightest, color.g)
		tf.check(brightest < 0.78, "tree %d canopy keeps foliage below neon brightness" % species)
	tf.check(TerrainAtlas.LEAF_BASE.g < 0.40, "voxel leaves match the muted tree canopy")

static func _average(image: Image, tile: int) -> Color:
	var origin := TerrainAtlas.cell_origin(tile, TIER.DETAILED)
	var total := Color(0.0, 0.0, 0.0, 0.0)
	var count := 0
	for y in range(0, TerrainAtlas.tile_px(TIER.DETAILED), 2):
		for x in range(0, TerrainAtlas.tile_px(TIER.DETAILED), 2):
			total += image.get_pixel(origin.x + x, origin.y + y)
			count += 1
	return total / float(count)
