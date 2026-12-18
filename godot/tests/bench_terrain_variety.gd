extends SceneTree
## Reproducible Milestone 4.2 seed comparison.
## Run with: godot --headless --path godot --script res://tests/bench_terrain_variety.gd

const CASES := [
	{"seed": 1111, "preset": "small"},
	{"seed": 7777, "preset": "small"},
	{"seed": 31337, "preset": "medium"},
	{"seed": 9001, "preset": "medium"},
	{"seed": 2026, "preset": "large"},
]

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	for item: Dictionary in CASES:
		var dims := WorldConfig.preset_chunks(String(item.preset))
		var started := Time.get_ticks_msec()
		var chunks := {}
		for x in range(dims.x):
			for z in range(dims.y):
				var pos := Vector2i(x, z)
				chunks[pos] = Chunk.new(pos)
		WorldGenerator.generate(chunks, int(item.seed), dims.x, dims.y, 3)
		var elapsed := Time.get_ticks_msec() - started
		var low := WorldConfig.WORLD_HEIGHT
		var high := 0
		var water := 0
		var sand := 0
		var gravel := 0
		var exposed_stone := 0
		var vegetation := 0
		for z in range(dims.y * WorldConfig.CHUNK_SIZE):
			for x in range(dims.x * WorldConfig.CHUNK_SIZE):
				var top := -1
				for y in range(WorldConfig.WORLD_HEIGHT - 1, -1, -1):
					var block := _block_at(chunks, x, y, z)
					water += int(block == Blocks.SPRING)
					sand += int(block == Blocks.SAND)
					gravel += int(block == Blocks.GRAVEL)
					vegetation += int(Blocks.is_decoration(block))
					if top < 0 and Blocks.is_solid(block):
						top = y
						if block == Blocks.STONE:
							exposed_stone += 1
				if top >= 0:
					low = mini(low, top)
					high = maxi(high, top)
		print("seed=%d preset=%s generation_ms=%d elevation=%d..%d range=%d water=%d sand=%d gravel=%d exposed_stone=%d vegetation=%d" % [
			int(item.seed), String(item.preset), elapsed, low, high, high - low,
			water, sand, gravel, exposed_stone, vegetation,
		])
	quit()

func _block_at(chunks: Dictionary, x: int, y: int, z: int) -> int:
	var chunk: Chunk = chunks[Vector2i(x / WorldConfig.CHUNK_SIZE, z / WorldConfig.CHUNK_SIZE)]
	return chunk.get_block(Vector3i(x % WorldConfig.CHUNK_SIZE, y, z % WorldConfig.CHUNK_SIZE))
