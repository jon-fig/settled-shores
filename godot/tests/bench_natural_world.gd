extends SceneTree
## Headless CPU benchmark for default version 9 natural-world generation.
##
## Run with:
##   godot --headless --path godot --script res://tests/bench_natural_world.gd
##
## These are data-generation and mesh/collision preparation timings on the local
## machine, not rendered frame times.

const GenSettings = preload("res://scripts/world/generation_settings.gd")
const CASES := [
	{"name": "temperate-small", "seed": 4242, "size": 4, "settings": {}},
	{"name": "temperate-medium", "seed": 2026, "size": 6, "settings": {}},
	{"name": "temperate-large", "seed": 777, "size": 8, "settings": {}},
	{"name": "rugged-medium", "seed": 2026, "size": 6, "settings": {
		"relief": 0.65, "mountains": 0.35, "forest": 0.55, "water": "mixed",
	}},
]

func _initialize() -> void:
	print("=== Version 9 natural-world benchmark ===")
	for entry: Dictionary in CASES:
		var size := int(entry["size"])
		var chunks := _chunks(size)
		var started := Time.get_ticks_usec()
		var spawn := WorldGenerator.generate(
			chunks, int(entry["seed"]), size, size, WorldGenerator.NATURAL_VERSION, GenSettings.normalized(entry["settings"])
		)
		var data_us := Time.get_ticks_usec() - started
		var env := WorldGenerator.last_environment
		print("%s: data %.1f ms, trees %d, land %.2f, water columns %d, spawn %s" % [
			String(entry["name"]), float(data_us) / 1000.0, int(env.get("tree_count", 0)),
			float(env.get("land_ratio", 0.0)), env["water"].size(), str(spawn),
		])

	# One full initial preparation including chunk nodes, meshes and collision.
	var world := VoxelWorld.new()
	world.generation_version = WorldGenerator.NATURAL_VERSION
	world.generation_settings = GenSettings.defaults()
	var prepare_started := Time.get_ticks_usec()
	world.generate(4242, 4, 4, true)
	var prepare_us := Time.get_ticks_usec() - prepare_started
	print("temperate-small initial mesh+collision: %.1f ms" % (float(prepare_us) / 1000.0))
	world.free()
	quit()

func _chunks(size: int) -> Dictionary:
	var chunks := {}
	for z in range(size):
		for x in range(size):
			chunks[Vector2i(x, z)] = Chunk.new(Vector2i(x, z))
	return chunks
