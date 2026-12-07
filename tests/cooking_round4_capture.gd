extends SceneTree
## Windowed Round 4 walkthrough and bounded Compatibility timing sample.
## Run: godot --path . --resolution 1280x720 --windowed --script res://tests/cooking_round4_capture.gd

const OUT_DIR := "res://.godot/round4/shots"
const SETTINGS_PATH := "user://round4_capture_settings.cfg"
const WARMUP_FRAMES := 120
const SAMPLE_FRAMES := 180

var main
var _shots: Array[String] = []

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	if DisplayServer.get_name() == "headless":
		_fail("This capture requires a windowed Compatibility renderer.")
		return
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))
	main = preload("res://scenes/main.tscn").instantiate()
	main.settings_path = SETTINGS_PATH
	root.add_child(main)
	await process_frame
	main.start_new_game(2026, false, "small")
	for _frame in range(30):
		await process_frame
	var world: VoxelWorld = main.world
	var player: Player = main.player
	if world == null or player == null:
		_fail("The game session did not start.")
		return
	world.simulation_paused = true
	var bag: Inventory = player.survival.inventory
	bag.add("plank", 2)
	main.inventory_ui.open(player, world)
	main.inventory_ui.select_recipe("wooden_bowl")
	main.inventory_ui._craft()
	await _frames(2)
	await _capture("01_bowl_crafting.png")
	var bowl_result: Dictionary = main.inventory_ui.advance_craft(2.0)
	if String(bowl_result.status) != "completed" or bag.count("wooden_bowl") != 2:
		_fail("The inventory crafting path did not produce two bowls.")
		return
	main.inventory_ui.close()

	var furnace_cell: Vector3i = _free_cell(world, player, [])
	if furnace_cell == Vector3i(-1, -1, -1) or not world.place_furnace(furnace_cell, 0):
		_fail("Could not place a furnace for the walkthrough.")
		return
	player.camera.look_at(Vector3(furnace_cell) + Vector3(0.5, 0.45, 0.5))
	bag.add("potato", 1)
	bag.add("charcoal", 1)
	main._open_furnace(furnace_cell)
	await _frames(2)
	var furnace_ui: FurnacePanel = main.furnace_ui
	var furnace: ProcessingStation = world.stations.get_station(furnace_cell)
	furnace_ui.select_recipe("baked_potato")
	_insert(furnace_ui, bag, "potato")
	_insert(furnace_ui, bag, "charcoal")
	if furnace.input.count("potato") != 1 or furnace.fuel.count("charcoal") != 1:
		print("FURNACE_TRANSFER_DIAG input=%d fuel=%d potato_bag=%d charcoal_bag=%d feedback=%s" % [furnace.input.count("potato"), furnace.fuel.count("charcoal"), bag.count("potato"), bag.count("charcoal"), furnace_ui._feedback.text])
		_fail("Furnace UI transfers did not reach the station.")
		return
	furnace.advance(4.0)
	furnace_ui._refresh()
	await _frames(2)
	await _capture("02_furnace_recipe_and_progress.png")
	furnace_ui.close()
	await _frames(2)
	main._open_furnace(furnace_cell)
	await _frames(2)
	await _capture("03_furnace_reopened.png")
	furnace.advance(6.0)
	furnace_ui._refresh()
	await _frames(2)
	if furnace.output.count("baked_potato") != 1:
		_fail("The furnace did not complete the baked potato.")
		return
	await _capture("04_furnace_meal_ready.png")
	furnace_ui.select_station_stack(ProcessingStation.SLOT_OUTPUT, 0)
	furnace_ui.take_selected(1)
	furnace_ui.close()

	var used: Array[Vector3i] = [furnace_cell]
	var campfire_cell: Vector3i = _free_cell(world, player, used)
	if campfire_cell == Vector3i(-1, -1, -1) or not world.place_campfire(campfire_cell):
		_fail("Could not place a campfire for the walkthrough.")
		return
	used.append(campfire_cell)
	player.camera.look_at(Vector3(campfire_cell) + Vector3(0.5, 0.4, 0.5))
	bag.add("carrot", 1)
	bag.add("tomato", 1)
	bag.add("bucket_water", 1)
	bag.add("torch", 1)
	var camp_station: ProcessingStation = world.campfire_station(campfire_cell)
	main._open_campfire_cooking(campfire_cell)
	await _frames(2)
	var camp_ui: FurnacePanel = main.campfire_ui
	camp_ui.select_recipe("vegetable_soup")
	for item: String in ["carrot", "tomato", "bucket_water", "wooden_bowl"]:
		_insert(camp_ui, bag, item)
	if camp_station.input.count("carrot") != 1 or camp_station.input.count("bucket_water") != 1:
		_fail("Campfire UI did not accept multiple soup ingredients.")
		return
	await _capture("05_campfire_recipe_unlit.png")
	if not world.fire_sources.ignite(campfire_cell):
		_fail("The campfire could not be lit.")
		return
	world.campfire_cooking.advance(5.0, world.fire_sources)
	if not world.fire_sources.extinguish(campfire_cell):
		_fail("The campfire could not be extinguished mid-cook.")
		return
	camp_ui._refresh()
	await _frames(2)
	await _capture("06_campfire_interrupted.png")
	if not world.fire_sources.ignite(campfire_cell):
		_fail("The campfire could not be relit.")
		return
	camp_ui.close()
	await _frames(2)
	world.campfire_cooking.advance(15.0, world.fire_sources)
	main._open_campfire_cooking(campfire_cell)
	await _frames(2)
	camp_ui._refresh()
	if camp_station.output.count("vegetable_soup") != 1 or camp_station.output.count("bucket_empty") != 1:
		_fail("Campfire soup or the returned bucket is missing.")
		return
	await _capture("07_soup_ready_after_closed_cook.png")
	camp_ui.close()
	await _frames(2)
	main._open_campfire_cooking(campfire_cell)
	await _frames(2)
	await _capture("08_campfire_reopened.png")
	for item: String in ["vegetable_soup", "bucket_empty"]:
		var output_index := _find_station_slot(camp_station.output, item)
		if output_index < 0:
			_fail("Missing %s in campfire output." % item)
			return
		camp_ui.select_station_stack(ProcessingStation.SLOT_OUTPUT, output_index)
		camp_ui.take_selected(1)
		if bag.count(item) < 1:
			_fail("Missing %s after campfire output transfer." % item)
			return
	camp_ui.close()
	bag.add("baked_potato", 1)
	main.inventory_ui.open(player, world)
	var soup_slot := _find_inventory_slot(bag, "vegetable_soup")
	main.inventory_ui._inspect_slot(soup_slot)
	await _frames(2)
	await _capture("09_prepared_food_inventory.png")
	player.survival.needs.satiety = 10.0
	player.survival.needs.hydration = 10.0
	main.inventory_ui._use_selected()
	if bag.count("wooden_bowl") != 2 or player.survival.pending_gain("satiety") <= 0.0:
		_fail("Eating soup did not return the bowl and queue restoration.")
		return
	main.inventory_ui.close()
	player.survival.tick_restoration(3.0)
	main.hud.refresh_stats()
	await _frames(2)
	await _capture("10_gradual_restoration.png")
	player.survival.tick_restoration(20.0)
	main.hud.refresh_stats()
	await _frames(2)
	await _capture("11_restoration_complete.png")
	world.fire_sources.extinguish(campfire_cell)
	var torch_cell: Vector3i = _free_cell(world, player, used)
	if torch_cell != Vector3i(-1, -1, -1) and world.fire_sources.place_torch(world, torch_cell, 0, true, FireBalance.TORCH_BURN_SECONDS):
		player.camera.look_at(Vector3(torch_cell) + Vector3(0.5, 0.48, 0.5))
		await _capture("12_placed_torch_flame.png")
		world.fire_sources.extinguish(torch_cell)

	# Matched static-camera samples. Each stage uses the same seed, resolution,
	# preset, camera and uncapped renderer after a fixed warmup.
	await _sample("no_active_fires")
	world.fire_sources.ignite(campfire_cell)
	await _sample("one_active_campfire")
	world.fire_sources.extinguish(campfire_cell)
	var torch_slot := _find_inventory_slot(bag, "torch")
	if torch_slot >= 0:
		bag.select_hotbar(torch_slot)
		bag.ignite_torch(torch_slot)
	await _sample("one_held_torch")
	var extra_cells: Array[Vector3i] = []
	for index in range(3):
		var extra: Vector3i = _free_cell(world, player, used + extra_cells)
		if extra == Vector3i(-1, -1, -1) or not world.place_campfire(extra):
			break
		extra_cells.append(extra)
		world.fire_sources.ignite(extra)
	await _sample("multiple_nearby_fire_sources")
	for index in range(extra_cells.size()):
		var cooking: ProcessingStation = world.campfire_station(extra_cells[index])
		cooking.input.add("potato", 1)
		cooking.select_recipe("baked_potato")
	world.campfire_cooking.advance(1.0, world.fire_sources)
	await _sample("several_active_cooking_stations")
	print("CAPTURE_ADAPTER %s" % RenderingServer.get_video_adapter_name())
	print("CAPTURE_SEED 2026 PRESET small RESOLUTION 1280x720")
	print("CAPTURE_SHOTS %s" % ",".join(_shots))
	if FileAccess.file_exists(SETTINGS_PATH):
		DirAccess.remove_absolute(SETTINGS_PATH)
	quit(0)

func _insert(panel: FurnacePanel, bag: Inventory, item: String) -> void:
	var index := _find_inventory_slot(bag, item)
	if index < 0:
		return
	panel.select_player_slot(index)
	panel.insert_selected(1)

func _find_inventory_slot(bag: Inventory, item: String) -> int:
	for index in range(bag.capacity):
		if String(bag.slot_at(index).get("item", "")) == item:
			return index
	return -1

func _find_station_slot(inventory: Inventory, item: String) -> int:
	for index in range(inventory.capacity):
		if String(inventory.slot_at(index).get("item", "")) == item:
			return index
	return -1

func _free_cell(world: VoxelWorld, player: Player, excluded: Array[Vector3i]) -> Vector3i:
	var origin := Vector3i(player.global_position.floor())
	for distance in range(4, 12):
		for dx in range(-5, 6):
			for dy in range(-1, 2):
				var cell := origin + Vector3i(dx, dy, -distance)
				if excluded.has(cell) or world.get_block(cell) != Blocks.AIR or world.get_block(cell + Vector3i.UP) != Blocks.AIR:
					continue
				if not Blocks.is_solid(world.get_block(cell + Vector3i.DOWN)):
					continue
				if world.stations.footprint.has(cell) or world.fire_sources.footprint.has(cell) or world.beds.footprint.has(cell) or world.drops.has(cell):
					continue
				return cell
	return Vector3i(-1, -1, -1)

func _capture(filename: String) -> void:
	for _frame in range(2):
		await process_frame
	var image := root.get_texture().get_image()
	var path := OUT_DIR.path_join(filename)
	var error := image.save_png(ProjectSettings.globalize_path(path))
	if error != OK:
		_fail("Could not save capture %s (error %d)." % [filename, error])
		return
	_shots.append(filename)
	print("CAPTURE_SHOT %s %dx%d" % [filename, image.get_width(), image.get_height()])

func _sample(label: String) -> void:
	var samples: Array[float] = []
	var draws: Array[float] = []
	for frame in range(WARMUP_FRAMES + SAMPLE_FRAMES):
		await process_frame
		if frame < WARMUP_FRAMES:
			continue
		samples.append(float(Performance.get_monitor(Performance.TIME_PROCESS)) * 1000.0)
		draws.append(float(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)))
	samples.sort()
	draws.sort()
	print("CAPTURE_PERF %s frames=%d median_ms=%.3f p95_ms=%.3f avg_draw_calls=%.1f active_lights=%d" % [
		label, samples.size(), samples[samples.size() / 2], samples[mini(samples.size() - 1, int(ceil(samples.size() * 0.95)))],
		_average(draws), main.world.get_node("FireLighting").active_count(),
	])

func _average(values: Array[float]) -> float:
	var total := 0.0
	for value: float in values:
		total += value
	return total / float(maxi(1, values.size()))

func _frames(count: int) -> void:
	for _frame in range(count):
		await process_frame

func _fail(message: String) -> void:
	printerr("COOKING_CAPTURE_FAIL: %s" % message)
	quit(1)
