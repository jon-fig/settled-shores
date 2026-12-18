extends SceneTree
## Focused terrain diagnostics for the natural-world generator.
##
##   godot --headless --path godot --script res://tests/terrain_report_v8.gd -- 7777 4
##
## Prints quantitative measurements (elevation range, adjacent-column height
## differences, largest connected flat area, biome mix, clutter) for one seed.

const GenSettings = preload("res://scripts/world/generation_settings.gd")
const CLIMATE = preload("res://scripts/world/biome_climate.gd")

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var seed_value := 7777
	var size := 4
	var settings := GenSettings.defaults()
	if args.size() > 0 and args[0].is_valid_int():
		seed_value = int(args[0])
	if args.size() > 1 and args[1].is_valid_int():
		size = clampi(int(args[1]), 4, 12)
	if args.size() > 2:
		var parsed: Variant = JSON.parse_string(args[2])
		if parsed is Dictionary:
			settings = GenSettings.normalized(parsed)
	var chunks := {}
	for z in range(size):
		for x in range(size):
			chunks[Vector2i(x, z)] = Chunk.new(Vector2i(x, z))
	var started := Time.get_ticks_usec()
	WorldGenerator.generate(chunks, seed_value, size, size, WorldGenerator.NATURAL_VERSION, settings)
	var elapsed := float(Time.get_ticks_usec() - started) / 1000.0
	var env: Dictionary = WorldGenerator.last_environment
	var heights: PackedInt32Array = env["heights"]
	var biomes: PackedByteArray = env["biomes"]
	var width := int(env["width"])
	var depth := int(env["depth"])
	var water: Dictionary = env["water"]

	var land_cells := 0
	var low := 999
	var high := -999
	var sum := 0
	var snow_biome := 0
	var biome_counts := {}
	for index in range(heights.size()):
		var h := heights[index]
		if water.has(Vector2i(index % width, index / width)):
			continue
		if h <= WorldGenerator.V8_SEA_LEVEL:
			continue
		land_cells += 1
		low = mini(low, h)
		high = maxi(high, h)
		sum += h
		var id := String(CLIMATE.DEFINITIONS[biomes[index]].id)
		biome_counts[id] = int(biome_counts.get(id, 0)) + 1
		if id == "snowy_highlands":
			snow_biome += 1

	var diffs: Array[int] = []
	var steep := 0
	var very_steep := 0
	for z in range(1, depth - 1):
		for x in range(1, width - 1):
			var index := z * width + x
			if water.has(Vector2i(x, z)):
				continue
			for dir: Vector2i in WorldGenerator.DIRS_4:
				var side := Vector2i(x + dir.x, z + dir.y)
				if water.has(side):
					continue
				var difference := absi(heights[index] - heights[side.y * width + side.x])
				diffs.append(difference)
				if difference >= 3:
					steep += 1
				if difference >= 5:
					very_steep += 1
	diffs.sort()
	var mean_diff := 0.0
	for value: int in diffs:
		mean_diff += float(value)
	mean_diff /= float(maxi(1, diffs.size()))

	var largest_flat := _largest_flat_area(heights, water, width, depth)
	var flat_12 := _has_flat_block(heights, water, width, depth, 12)
	var snow_blocks := _count(chunks, Blocks.SNOW)
	var wood := _count(chunks, Blocks.WOOD)
	var decor := (_count(chunks, Blocks.TALL_GRASS) + _count(chunks, Blocks.BUSH)
		+ _count(chunks, Blocks.FLOWER_RED) + _count(chunks, Blocks.FLOWER_YELLOW)
		+ _count(chunks, Blocks.FLOWER_BLUE))

	print("=== V8 terrain report seed=%d size=%dx%d ===" % [seed_value, size, size])
	print("generation: %.1f ms; palette=%s" % [elapsed, str(env["palette"])])
	print("land: %d cells, elevation %d..%d mean %.2f, land_ratio %.3f" % [
		land_cells, low, high, float(sum) / float(maxi(1, land_cells)), float(env["land_ratio"]),
	])
	print("biomes: %s" % str(biome_counts))
	print("adjacent diffs: mean %.2f, median %d, p95 %d, max %d, >=3: %d, >=5: %d" % [
		mean_diff, diffs[diffs.size() / 2], diffs[int(float(diffs.size()) * 0.95)],
		diffs[diffs.size() - 1], steep, very_steep,
	])
	print("largest connected flat area (<=1 step): %d; contains 12x12: %s" % [largest_flat, str(flat_12)])
	print("snow biome cells=%d snow blocks=%d; trees=%d; decorations=%d" % [
		snow_biome, snow_blocks, wood, decor,
	])
	print("water: %d columns, river=%d lake=%d" % [
		water.size(), int(env.get("river_cells", 0)), int(env.get("lake_cells", 0)),
	])
	quit()

func _largest_flat_area(heights: PackedInt32Array, water: Dictionary, width: int, depth: int) -> int:
	var visited := {}
	var best := 0
	for z in range(depth):
		for x in range(width):
			var start := Vector2i(x, z)
			if visited.has(start) or water.has(start):
				continue
			var queue: Array[Vector2i] = [start]
			visited[start] = true
			var head := 0
			var area := 0
			while head < queue.size():
				var cell: Vector2i = queue[head]
				head += 1
				area += 1
				for dir: Vector2i in WorldGenerator.DIRS_4:
					var side := cell + dir
					if side.x < 0 or side.y < 0 or side.x >= width or side.y >= depth:
						continue
					if visited.has(side) or water.has(side):
						continue
					if absi(heights[cell.y * width + cell.x] - heights[side.y * width + side.x]) > 1:
						continue
					visited[side] = true
					queue.append(side)
			best = maxi(best, area)
	return best

func _has_flat_block(heights: PackedInt32Array, water: Dictionary, width: int, depth: int, span: int) -> bool:
	for z in range(0, depth - span + 1):
		for x in range(0, width - span + 1):
			var low := 999
			var high := -999
			var ok := true
			for dz in range(span):
				for dx in range(span):
					var cell := Vector2i(x + dx, z + dz)
					if water.has(cell):
						ok = false
						break
					var h := heights[cell.y * width + cell.x]
					low = mini(low, h)
					high = maxi(high, h)
				if not ok:
					break
			if ok and high - low <= 2:
				return true
	return false

func _count(chunks: Dictionary, block_id: int) -> int:
	var total := 0
	for chunk: Chunk in chunks.values():
		total += chunk.blocks.count(block_id)
	return total
