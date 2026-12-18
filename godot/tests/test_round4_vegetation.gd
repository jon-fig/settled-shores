extends RefCounted
## Focused Round 4 lifecycle checks; intentionally small under the temporary
## overhaul policy.

func run(tf: TestFramework) -> void:
	tf.begin_suite("Round 4 natural vegetation and whole-tree felling")
	var world := VoxelWorld.new()
	world.generation_version = WorldGenerator.NATURAL_VERSION
	world.generation_settings = GenerationSettings.defaults()
	world.generate(4242, 4, 4, false)
	var root := _first_tree(world)
	tf.check(root.x >= 0, "representative island contains a dedicated natural tree")
	if root.x >= 0:
		var species := world.get_block(root)
		var bag := Inventory.new()
		bag.exchange({}, {"stone_axe": 1})
		bag.equip("stone_axe")
		var action := HarvestAction.new()
		var eye := Vector3(root) + Vector3(1.5, 1.35, 0.5)
		tf.equal(action.begin(world, bag, eye, root, true), "", "tree root begins through shared harvest action")
		var result := action.advance(world, bag, eye, action.duration)
		tf.equal(result.status, "completed", "one completed interaction fells the whole tree")
		tf.check(bag.count("log") >= 5, "whole-tree yield credits multiple logs")
		tf.equal(world.get_block(root), Blocks.AIR, "felled root is removed from authoritative voxel data")
		tf.check(not world.fell_tree(root), "felled tree cannot produce a second lifecycle")
		if species == Blocks.NATURAL_PALM:
			tf.check(bag.count("coconut") > 0, "palm felling also produces coconuts")

	var short_a := Items.harvest_yields(Blocks.SHORT_GRASS, Vector3i(3, 14, 7), 4242)
	var short_b := Items.harvest_yields(Blocks.SHORT_GRASS, Vector3i(3, 14, 7), 4242)
	tf.equal(short_a, short_b, "probabilistic grass yield is deterministic per world position")
	tf.check(not Items.HARVEST[Blocks.FLOWER_RED].has("item"), "decorative flowers no longer contain crop resources")
	world.free()

func _first_tree(world: VoxelWorld) -> Vector3i:
	for z in range(world.chunks_z * WorldConfig.CHUNK_SIZE):
		for x in range(world.chunks_x * WorldConfig.CHUNK_SIZE):
			for y in range(1, WorldConfig.WORLD_HEIGHT):
				var cell := Vector3i(x, y, z)
				if world.get_block(cell) in [Blocks.NATURAL_OAK, Blocks.NATURAL_CONIFER, Blocks.NATURAL_PALM]:
					return cell
	return Vector3i(-1, -1, -1)
