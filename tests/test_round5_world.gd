extends RefCounted
## Focused checks for the Round 4 completion items and Round 5 presentation
## boundaries. Intentionally small: the full regression suite runs after the
## natural-world overhaul is finished.

const GenSettings := preload("res://scripts/world/generation_settings.gd")
const ToolModelScript := preload("res://scripts/player/tool_model.gd")

func run(tf: TestFramework) -> void:
	_generation_boundary(tf)
	_tree_edit_rules(tf)
	_coconut_icon_and_consumption(tf)
	_harvest_persistence(tf)
	_npc_felling(tf)

func _small_world() -> VoxelWorld:
	var world := VoxelWorld.new()
	world.chunks_x = 1
	world.chunks_z = 1
	var chunk := Chunk.new(Vector2i.ZERO)
	world.chunks[Vector2i.ZERO] = chunk
	for x in range(16):
		for z in range(16):
			chunk.set_block(Vector3i(x, 10, z), Blocks.GRASS)
	world.spawn_position = Vector3(8.5, 11.0, 8.5)
	return world

func _chunks_4x4() -> Dictionary:
	var chunks := {}
	for z in range(4):
		for x in range(4):
			chunks[Vector2i(x, z)] = Chunk.new(Vector2i(x, z))
	return chunks

func _count(chunks: Dictionary, ids: Array) -> int:
	var total := 0
	for chunk: Chunk in chunks.values():
		for index in range(chunk.blocks.size()):
			if int(chunk.blocks[index]) in ids:
				total += 1
	return total

func _generation_boundary(tf: TestFramework) -> void:
	tf.begin_suite("Generation boundary: version 9 stays round 3")
	var settings := GenSettings.normalized(GenSettings.PRESETS["tropical"])
	var old_chunks := _chunks_4x4()
	WorldGenerator.generate(old_chunks, 4242, 4, 4, WorldGenerator.V9_NATURAL_VERSION, settings)
	var new_markers := [Blocks.SHORT_GRASS, Blocks.DECOR_SHRUB, Blocks.BERRY_BUSH,
		Blocks.WILD_CARROT, Blocks.WILD_POTATO, Blocks.WILD_TOMATO,
		Blocks.NATURAL_OAK, Blocks.NATURAL_CONIFER, Blocks.NATURAL_PALM, Blocks.NATURAL_TRUNK]
	tf.equal(_count(old_chunks, new_markers), 0, "version 9 generates no Round 4 markers")
	tf.check(_count(old_chunks, [Blocks.TALL_GRASS, Blocks.FLOWER_RED, Blocks.FLOWER_YELLOW, Blocks.FLOWER_BLUE]) > 0,
		"version 9 keeps the original plant vocabulary")
	var new_chunks := _chunks_4x4()
	WorldGenerator.generate(new_chunks, 4242, 4, 4, WorldGenerator.NATURAL_VERSION, settings)
	tf.check(_count(new_chunks, new_markers) > 0, "version 10 generates Round 4 trees and plants")
	tf.check(WorldGenerator.is_natural_version(WorldGenerator.V9_NATURAL_VERSION)
		and WorldGenerator.is_natural_version(WorldGenerator.NATURAL_VERSION),
		"both island versions use the finite-world pipeline")
	tf.check(WorldGenerator.uses_round4_markers(WorldGenerator.NATURAL_VERSION)
		and not WorldGenerator.uses_round4_markers(WorldGenerator.V9_NATURAL_VERSION),
		"only version 10 opts into the new markers")

func _tree_edit_rules(tf: TestFramework) -> void:
	tf.begin_suite("Tree edits: support and placement")
	var world := _small_world()
	var support := Vector3i(9, 10, 9)
	var root := support + Vector3i.UP
	var trunk := root + Vector3i.UP
	world.set_block(root, Blocks.NATURAL_OAK)
	world.set_block(trunk, Blocks.NATURAL_TRUNK)
	tf.check(not world.set_blocks([{"position": trunk, "block": Blocks.STONE}]),
		"a trunk cell rejects ordinary block placement")
	world.set_block(support, Blocks.AIR)
	tf.equal(world.get_block(root), Blocks.AIR, "digging under a root collapses its marker")
	tf.equal(world.get_block(trunk), Blocks.AIR, "the whole tree column collapses with it")

	var hut := _small_world()
	var tree_support := Vector3i(8, 10, 8)
	hut.set_block(tree_support + Vector3i.UP, Blocks.NATURAL_OAK)
	hut.set_block(tree_support + Vector3i.UP * 2, Blocks.NATURAL_TRUNK)
	var check := hut.can_place_structure("shelter", Vector3i(8, 10, 8))
	tf.check(not bool(check.get("ok", true)) and String(check.get("error", "")).contains("tree"),
		"structures refuse to intersect a tree trunk")

func _coconut_icon_and_consumption(tf: TestFramework) -> void:
	tf.begin_suite("Coconut: original icon and consumption")
	var icon := ToolModelScript.icon("coconut")
	var berries := ToolModelScript.icon("food")
	tf.check(icon != null, "coconut has its own atlas cell")
	if icon != null and berries != null:
		tf.check(icon.get_image().save_png_to_buffer() != berries.get_image().save_png_to_buffer(),
			"the coconut icon is not the generic berries artwork")
	var state := SurvivalState.new()
	tf.equal(state.inventory.add("coconut", 2), "", "coconuts enter the inventory")
	var slot := -1
	for index in range(state.inventory.capacity):
		if state.inventory.slot_at(index).get("item", "") == "coconut":
			slot = index
			break
	state.needs.satiety = 50.0
	state.needs.hydration = 50.0
	tf.equal(state.recover("eat", slot), "", "a coconut can be eaten")
	tf.equal(state.inventory.count("coconut"), 1, "eating consumes one coconut")
	state.tick_restoration(SurvivalBalance.NUTRITION["coconut"]["seconds"] + 1.0)
	tf.check(state.needs.satiety > 50.0 and state.needs.hydration > 50.0,
		"coconut restores both satiety and hydration")

func _harvest_persistence(tf: TestFramework) -> void:
	tf.begin_suite("Harvested trees persist across a save")
	var world := _small_world()
	var root := Vector3i(9, 11, 9)
	world.set_block(root, Blocks.NATURAL_PALM)
	for level in range(1, 6):
		world.set_block(root + Vector3i.UP * level, Blocks.NATURAL_TRUNK)
	tf.check(world.fell_tree(root), "palm fells through the shared action path")
	var saved: Dictionary = world.to_save_data(world.spawn_position, Vector2.ZERO)
	var loaded := VoxelWorld.new()
	tf.equal(loaded.apply_save_data(saved), "", "the felled world loads")
	tf.equal(loaded.get_block(root), Blocks.AIR, "the removed root stays removed after load")
	tf.equal(loaded.get_block(root + Vector3i.UP), Blocks.AIR, "the removed trunk stays removed after load")

func _npc_felling(tf: TestFramework) -> void:
	tf.begin_suite("NPC tree felling")
	var world := _small_world()
	var npc: Villager = preload("res://scenes/villager.tscn").instantiate()
	npc.world = world
	npc.position = world.spawn_position
	var root := Vector3i(9, 11, 9)
	world.set_block(root, Blocks.NATURAL_OAK)
	world.set_block(root + Vector3i.UP, Blocks.NATURAL_TRUNK)
	npc.request_task({"action": "gather", "resource": "wood", "quantity": 1})
	for tick in range(60):
		npc.tasks.tick(npc, 0.2)
		if npc.tasks.last_result.get("status") == "completed":
			break
	tf.equal(npc.tasks.last_result.get("status"), "completed", "an NPC completes a natural-tree gather")
	tf.equal(world.get_block(root), Blocks.AIR, "the NPC's shared harvest fells the whole tree")
	tf.check(npc.survival.inventory.count("log") >= 5, "the NPC receives the whole-tree yield")
	npc.free()
	world.free()
