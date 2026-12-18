extends SceneTree
## Deterministic standard-preset balance report.
##
##   godot --headless --path godot --script res://tests/bench_world_balance.gd
##
## Prints one line per preset, size and seed with a voxel fingerprint plus the
## starting-resource facts Round 7 balances against: palm trunks, wood, stone,
## water, and whether the nearest one has a walkable route from spawn.
##
## The report is deliberately read-only: it never writes a save or touches the
## scene tree, so two runs on different builds are directly comparable.

const GenSettings = preload("res://scripts/world/generation_settings.gd")
const SEEDS := [4242, 2026, 777]
const SIZES := [4, 8]

func _initialize() -> void:
	print("preset,size,seed,land,hash,palms,wood,leaves,loose_stone,stone,springs,tree_dist,tree_ok,stone_dist,stone_ok,water_dist,water_ok")
	for preset: String in GenSettings.PRESET_ORDER:
		for size: int in SIZES:
			for seed_value: int in SEEDS:
				_report(preset, size, seed_value)
	quit()

func _report(preset: String, size: int, seed_value: int) -> void:
	var world := VoxelWorld.new()
	world.generation_version = WorldGenerator.NATURAL_VERSION
	world.generation_settings = GenSettings.preset(preset)
	world.generate(seed_value, size, size, false)
	var origin := Vector3i(world.spawn_position.floor())
	var palms := _count(world, Blocks.NATURAL_PALM)
	var tree := _nearest_tree_approach(world, origin)
	var stone := _nearest_block(world, origin, [Blocks.LOOSE_STONE])
	var spring := _nearest_block(world, origin, [Blocks.SPRING])
	print("%s,%d,%d,%.3f,%s,%d,%d,%d,%d,%d,%d,%d,%s,%d,%s,%d,%s" % [
		preset, size, seed_value,
		float(WorldGenerator.last_environment.get("land_ratio", 0.0)),
		_fingerprint(world),
		palms,
		_count(world, Blocks.WOOD),
		_count(world, Blocks.LEAVES),
		_count(world, Blocks.LOOSE_STONE),
		_count(world, Blocks.STONE),
		_count(world, Blocks.SPRING),
		tree.distance, str(tree.ok),
		stone.distance, str(stone.ok),
		spring.distance, str(spring.ok),
	])
	world.free()

func _fingerprint(world: VoxelWorld) -> String:
	var context := HashingContext.new()
	context.start(HashingContext.HASH_SHA256)
	var keys: Array = world.chunks.keys()
	keys.sort()
	for key: Vector2i in keys:
		context.update((world.chunks[key] as Chunk).blocks)
	return context.finish().hex_encode().substr(0, 12)

func _count(world: VoxelWorld, id: int) -> int:
	var total := 0
	for chunk: Chunk in world.chunks.values():
		total += chunk.blocks.count(id)
	return total

## Distance from spawn to the nearest tree trunk with a walkable neighbouring
## cell, matching what a villager needs to start harvesting.
func _nearest_tree_approach(world: VoxelWorld, origin: Vector3i) -> Dictionary:
	var best := 999999
	var reachable := false
	var width := world.chunks_x * WorldConfig.CHUNK_SIZE
	var depth := world.chunks_z * WorldConfig.CHUNK_SIZE
	for z in range(depth):
		for x in range(width):
			for y in range(1, 48):
				var cell := Vector3i(x, y, z)
				var id := world.get_block(cell)
				if id not in [Blocks.WOOD, Blocks.NATURAL_OAK, Blocks.NATURAL_CONIFER, Blocks.NATURAL_PALM]:
					continue
				if Blocks.is_tree(world.get_block(cell + Vector3i.DOWN)) or world.get_block(cell + Vector3i.DOWN) == Blocks.WOOD:
					continue
				for dir: Vector2i in WorldGenerator.DIRS_4:
					var side := cell + Vector3i(dir.x, 0, dir.y)
					if not world.is_walkable(side):
						continue
					var distance := absi(side.x - origin.x) + absi(side.z - origin.z)
					if distance >= best:
						continue
					best = distance
					reachable = VoxelNavigation.find_path(world, origin, side).ok
	return {"distance": best if best < 999999 else -1, "ok": reachable}

func _nearest_block(world: VoxelWorld, origin: Vector3i, ids: Array) -> Dictionary:
	var best := 999999
	var best_cell := Vector3i(-1, -1, -1)
	var width := world.chunks_x * WorldConfig.CHUNK_SIZE
	var depth := world.chunks_z * WorldConfig.CHUNK_SIZE
	for z in range(depth):
		for x in range(width):
			for y in range(1, 48):
				var cell := Vector3i(x, y, z)
				if not ids.has(world.get_block(cell)):
					continue
				var distance := absi(x - origin.x) + absi(z - origin.z)
				if distance < best:
					best = distance
					best_cell = cell
	if best_cell.x < 0:
		return {"distance": -1, "ok": false}
	var approach := best_cell
	if not world.is_walkable(approach):
		for dir: Vector2i in WorldGenerator.DIRS_4:
			var side := best_cell + Vector3i(dir.x, 0, dir.y)
			if world.is_walkable(side):
				approach = side
				break
	return {"distance": best, "ok": VoxelNavigation.find_path(world, origin, approach).ok}
