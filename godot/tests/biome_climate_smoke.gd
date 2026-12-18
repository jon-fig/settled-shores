extends SceneTree
const Climate = preload("res://scripts/world/biome_climate.gd")
func _initialize() -> void:
	var first := Climate.new(4242)
	var repeated := Climate.new(4242)
	var other := Climate.new(99)
	var counts := {}
	var differs := false
	for z in range(64):
		for x in range(64):
			var value := first.sample(x, z)
			assert(value == repeated.sample(x, z), "seed determinism")
			differs = differs or value != other.sample(x, z)
			var biome := Climate.classify(value)
			counts[biome] = int(counts.get(biome, 0)) + 1
			assert(value.distance_to(first.sample(x + 1, z)) < 0.2, "continuous climate across all columns, including seams")
	assert(differs, "different seeds vary")
	assert(counts.size() >= 3, "small world climate diversity")
	var expected_biome := 0
	for value in [Vector3(0.5, 0.5, 0.8), Vector3(0.8, 0.2, 0.4), Vector3(0.5, 0.8, 0.3), Vector3(0.5, 0.7, 0.5), Vector3(0.5, 0.4, 0.5)]:
		assert(Climate.classify(value) == expected_biome)
		expected_biome += 1
	print("Climate checks passed; distribution: ", counts)
	var chunks := {}
	for z in range(4):
		for x in range(4):
			chunks[Vector2i(x, z)] = Chunk.new(Vector2i(x, z))
	var spawn := WorldGenerator.generate(chunks, 4242, 4, 4)
	assert(spawn == Vector3(32.5, 19.0, 32.5))
	var snow := 0
	var mud := 0
	for chunk: Chunk in chunks.values():
		snow += chunk.blocks.count(Blocks.SNOW)
		mud += chunk.blocks.count(Blocks.MUD)
	assert(snow > 0 and mud > 0, "new biome surfaces generated")
	print("Generation check passed; snow=", snow, " mud=", mud)
	var biome_svg := OS.get_temp_dir().path_join("good-blocks-biomes.svg")
	assert(preload("res://scripts/world/biome_map.gd").export_svg(WorldGenerator.last_environment, spawn, biome_svg) == OK)
	for seed_value in [99, 2026, 777]:
		var region_counts := {}
		var field := Climate.new(seed_value)
		for z in range(64):
			for x in range(64):
				region_counts[Climate.classify(field.sample(x, z))] = true
		assert(region_counts.size() >= 3)
		print("Seed ", seed_value, " biome count: ", region_counts.size())
	var repeat := {}
	for cell: Vector2i in chunks:
		repeat[cell] = Chunk.new(cell)
	WorldGenerator.generate(repeat, 4242, 4, 4)
	for cell: Vector2i in chunks:
		assert(chunks[cell].blocks == repeat[cell].blocks, "complete voxel determinism")
	var data := WorldGenerator.last_environment
	for z in range(1, 64):
		for x in range(1, 64):
			var height: int = data.heights[z * 64 + x]
			assert(absi(height - int(data.heights[z * 64 + x - 1])) <= 3)
			assert(absi(height - int(data.heights[(z - 1) * 64 + x])) <= 3)
	assert(not data.water.is_empty())
	for cell: Vector2i in data.water:
		assert(int(data.water[cell]) == WorldGenerator.WATER_LEVEL)
	print("Voxel, map, water, transition and multi-seed checks passed")
	quit()
