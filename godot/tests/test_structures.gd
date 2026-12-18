extends RefCounted
## Structure templates: placement, validation, rotation and later editing.

func run(tf: TestFramework) -> void:
	tf.begin_suite("Structure library")
	tf.check(StructureLibrary.has_template("shelter"), "shelter template is registered")
	tf.equal(StructureLibrary.display_name("shelter"), "Wooden Shelter", "template has a display name")
	tf.check(not StructureLibrary.get_blocks("missing", 0).size() > 0, "unknown template returns no blocks")
	tf.equal(StructureLibrary.rotate_offset(Vector3i(2, 0, 0), 1), Vector3i(0, 0, -2), "90 degree rotation maps offsets")
	tf.equal(StructureLibrary.rotate_offset(Vector3i(2, 0, 0), 4), Vector3i(2, 0, 0), "four rotations are a full turn")

	tf.begin_suite("Structure placement")
	var world := VoxelWorld.new()
	world.generate(11, 4, 4)
	var origin := Vector3i(32, 42, 32)

	var result := world.place_structure("shelter", origin)
	tf.check(result["ok"], "shelter placed (error: %s)" % String(result["error"]))
	tf.equal(world.get_block(origin + Vector3i(0, 0, 0)), Blocks.PLANKS, "floor plank placed")
	tf.equal(world.get_block(origin + Vector3i(-2, 1, -2)), Blocks.WOOD, "corner post placed")
	tf.equal(world.get_block(origin + Vector3i(0, 4, 0)), Blocks.PLANKS, "roof placed")
	tf.equal(world.get_block(origin + Vector3i(0, 1, 2)), Blocks.AIR, "doorway stays open")

	tf.check(not world.place_structure("shelter", Vector3i(0, 42, 32))["ok"], "structure outside world rejected")
	tf.check(not world.place_structure("missing", origin)["ok"], "unknown template rejected")

	var blocked_origin := origin + Vector3i(0, 0, 10)
	var player_box := AABB(Vector3(blocked_origin) + Vector3(0.0, 0.5, 0.0), Vector3(0.6, 1.8, 0.6))
	var overlap := world.place_structure("shelter", blocked_origin, 0, player_box)
	tf.check(not overlap["ok"], "structure overlapping the player rejected")
	tf.equal(world.get_block(blocked_origin + Vector3i(2, 4, 2)), Blocks.AIR, "rejected overlap writes nothing")

	tf.begin_suite("Structure rotation and editing")
	var rotated := world.place_structure("shelter", Vector3i(40, 42, 24), 1)
	tf.check(rotated["ok"], "rotated shelter placed (error: %s)" % String(rotated["error"]))
	tf.equal(world.get_block(Vector3i(40, 42, 24) + Vector3i(0, 0, 0)), Blocks.PLANKS, "rotated floor exists")

	var edit_pos := Vector3i(32, 43, 32)
	tf.check(world.set_block(edit_pos, Blocks.COBBLESTONE), "placed structure remains editable")
	tf.equal(world.get_block(edit_pos), Blocks.COBBLESTONE, "edited structure block changed")

	var chunk_modified := false
	for chunk_pos: Vector2i in world.chunks.keys():
		if world.chunks[chunk_pos].modified:
			chunk_modified = true
			break
	tf.check(chunk_modified, "structure chunks are marked for saving")

	tf.begin_suite("Structure player safety")
	var safe_world := VoxelWorld.new()
	safe_world.generate(31, 4, 4)
	var hut_origin := Vector3i(32, 40, 32)
	tf.check(bool(safe_world.can_place_structure("shelter", hut_origin, 0, AABB())["ok"]), "placement without a player is valid")
	tf.equal(
		safe_world.structure_bounds("shelter", hut_origin),
		AABB(Vector3(30, 40, 30), Vector3(5, 5, 5)),
		"structure bounds cover the whole footprint"
	)

	# The shelter is hollow: this body is in the empty interior and touches no
	# block cell, but building around it would trap the player.
	var inside_box := AABB(Vector3(32.15, 41.0, 32.15), Vector3(0.7, 1.7, 0.7))
	var enclosed := safe_world.place_structure("shelter", hut_origin, 0, inside_box)
	tf.check(not bool(enclosed["ok"]), "structure cannot be built around the player")
	tf.equal(safe_world.get_block(hut_origin), Blocks.AIR, "rejected enclosure writes nothing")

	var beside := AABB(Vector3(36.0, 40.0, 32.0), Vector3(0.7, 1.7, 0.7))
	tf.check(bool(safe_world.place_structure("shelter", hut_origin, 0, beside)["ok"]), "structure can be placed beside the player")

	var cross := safe_world.place_structure("shelter", Vector3i(15, 40, 8), 0)
	tf.check(bool(cross["ok"]), "structure spanning a chunk border is placed")
	tf.equal(safe_world.get_block(Vector3i(17, 40, 8)), Blocks.PLANKS, "cross-chunk structure block written")

	safe_world.free()
	world.free()
