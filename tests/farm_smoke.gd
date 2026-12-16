extends Node
## Villager agriculture integration. Uses the real validated executor, navigation
## and inventory rather than calling FarmActions directly.

var tree: SceneTree

func run(tf: TestFramework, main) -> void:
	tree = main.get_tree()
	var world: VoxelWorld = main.world
	var console = main.dev_console
	var manager = main.npc_manager
	var villager: Villager = manager.get_by_id("vlg_1")
	if villager == null:
		tf.check(false, "a villager is available for farming")
		return
	console.execute("npc_control %s on" % villager.npc_id)
	var rest := villager.global_position
	var other_rest: Vector3 = manager.get_by_id("vlg_5").global_position if manager.get_by_id("vlg_5") != null else Vector3.ZERO
	var soil := _find_grass(world, villager.get_cell())
	tf.check(soil.x >= 0, "a clear grass cell is available near the villager")
	if soil.x < 0:
		villager.stop_moving()
		villager.global_position = rest
		console.execute("npc_control %s off" % villager.npc_id)
		return
	var bag: Inventory = villager.survival.inventory
	bag.add("stone_hoe")
	bag.add("carrot_seeds", 2)
	bag.add("bucket_water")

	tf.begin_suite("NPC farming through the executor")
	var issued: String = console.execute("npc_action %s till %d %d %d" % [
		villager.npc_id, soil.x, soil.y, soil.z,
	])
	tf.check(not issued.begins_with("Error"), "till is accepted by the shared action validator")
	tf.check(await _wait_for_block(world, soil, Blocks.FARMLAND, 900),
		"the villager physically prepares farmland")
	issued = console.execute("npc_action %s plant carrot %d %d %d" % [
		villager.npc_id, soil.x, soil.y, soil.z,
	])
	tf.check(not issued.begins_with("Error"), "plant is accepted")
	tf.check(await _wait_for_block(world, soil + Vector3i.UP, Blocks.CARROT, 900),
		"the villager plants a carrot")
	var plot: Agriculture.Plot = world.farm.plots.get(soil)
	tf.check(plot != null and plot.crop == "carrot", "the planted crop is indexed")
	if plot != null:
		plot.growth = float(Crops.TYPES["carrot"]["minutes"])
		plot.moisture = Agriculture.MOIST_MINUTES
	issued = console.execute("npc_action %s water %d %d %d" % [
		villager.npc_id, soil.x, soil.y, soil.z,
	])
	# The plot is already full, so watering is correctly rejected; use a second
	# plot to verify the action reaches FarmActions with a water bucket.
	var second := _find_grass(world, soil + Vector3i(2, 0, 0))
	if second.x >= 0:
		world.set_block(second, Blocks.FARMLAND)
		bag.add("bucket_water")
		# Start the watering order from the plot itself, so the check measures
		# the shared watering stroke rather than where earlier suites left him.
		var stands := VillagerFarming.work_stands(world, second, FarmActions.target(world, second), second)
		if not stands.is_empty():
			villager.global_position = VoxelNavigation.center_of(stands[0])
		var watered: String = console.execute("npc_action %s water %d %d %d" % [
			villager.npc_id, second.x, second.y, second.z,
		])
		tf.check(not watered.begins_with("Error"), "watering is accepted through the executor")
		tf.check(await _wait_for_moisture(world, second, 900), "the villager waters the second plot (%s)" % JSON.stringify(villager.tasks.last_result))

	issued = console.execute("npc_action %s harvest %d %d %d" % [
		villager.npc_id, soil.x, soil.y, soil.z,
	])
	tf.check(not issued.begins_with("Error"), "harvest is accepted")
	tf.check(await _wait_for_block(world, soil + Vector3i.UP, Blocks.AIR, 900),
		"the villager harvests the mature crop")
	tf.check(bag.count("carrot") >= 3, "harvested carrots reach the villager inventory")

	# A second villager must not be able to claim the same soil while the first
	# owns it. Reservation is released only when the task finishes or is cancelled.
	var other: Villager = manager.get_by_id("vlg_5")
	if other != null and villager.tasks.current.get("soil", soil) == soil:
		console.execute("npc_control %s on" % other.npc_id)
		var conflict: String = console.execute("npc_action %s till %d %d %d" % [
			other.npc_id, soil.x, soil.y, soil.z,
		])
		tf.check(conflict.begins_with("Error") or other.tasks.current.is_empty(),
			"a competing villager cannot claim the same plot")
		other.stop_moving()
		other.global_position = other_rest
		console.execute("npc_control %s off" % other.npc_id)
	villager.stop_moving()
	villager.global_position = rest
	console.execute("npc_control %s off" % villager.npc_id)

func _wait_for_block(world: VoxelWorld, cell: Vector3i, id: int, limit: int) -> bool:
	for _i in range(limit):
		await tree.physics_frame
		if world.get_block(cell) == id:
			return true
	return false

func _wait_for_moisture(world: VoxelWorld, cell: Vector3i, limit: int) -> bool:
	for _i in range(limit):
		await tree.physics_frame
		var plot: Agriculture.Plot = world.farm.plots.get(cell)
		if plot != null and plot.moisture > 0:
			return true
	return false

func _find_grass(world: VoxelWorld, origin: Vector3i) -> Vector3i:
	for radius in range(1, 6):
		for dx in range(-radius, radius + 1):
			for dz in range(-radius, radius + 1):
				var cell := origin + Vector3i(dx, 0, dz)
				if world.get_block(cell - Vector3i.UP) == Blocks.GRASS and world.get_block(cell) == Blocks.AIR:
					return cell - Vector3i.UP
	return Vector3i(-1, -1, -1)
