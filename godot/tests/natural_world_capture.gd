extends SceneTree
## Windowed visual review for the current natural-world generation.
##
## Run with:
##   godot --path godot --resolution 1280x720 --windowed \
##     --script res://tests/natural_world_capture.gd
##
## Captures go to the ignored `.godot/natural_world/` cache. The first world is
## created through the real menu; later cases use the same Main entry point.

const OUTPUT_DIR := "res://.godot/natural_world"
# Built at load time because Custom cases call GenerationSettings.custom_from_base().
var CASES := [
	{"name": "balanced-7777", "seed": 7777, "settings": {}, "preset": "small"},
	{"name": "balanced-4242", "seed": 4242, "settings": {}, "preset": "small"},
	{"name": "balanced-2026", "seed": 2026, "settings": {}, "preset": "small"},
	{"name": "balanced-31337", "seed": 31337, "settings": {}, "preset": "small"},
	{"name": "highland", "seed": 7777, "settings": GenerationSettings.PRESETS["highland"], "preset": "small"},
	{"name": "tropical", "seed": 2026, "settings": GenerationSettings.PRESETS["tropical"], "preset": "small"},
	{"name": "arid", "seed": 4242, "settings": GenerationSettings.PRESETS["arid"], "preset": "small"},
	{"name": "open-plains", "seed": 2026, "settings": {
		"forest": 0.08, "relief": 0.12, "vegetation": 0.22, "water": "none",
		"allowed_biomes": ["plains", "temperate_forest"],
	}, "preset": "small"},
	{"name": "arid-medium", "seed": 4242, "settings": GenerationSettings.PRESETS["arid"], "preset": "medium"},
	{"name": "custom-low", "seed": 4242, "settings": GenerationSettings.custom_from_base("temperate").merged({
		"land_coverage": 0.45, "relief": 0.0, "mountains": 0.0,
	}, true), "preset": "small"},
	{"name": "custom-high", "seed": 4242, "settings": GenerationSettings.custom_from_base("temperate").merged({
		"relief": 0.70, "mountains": 0.55,
	}, true), "preset": "small"},
	{"name": "custom-sparse", "seed": 4242, "settings": GenerationSettings.custom_from_base("temperate").merged({
		"forest": 0.05, "vegetation": 0.05, "resources": 0.0,
	}, true), "preset": "small"},
	{"name": "custom-dense", "seed": 4242, "settings": GenerationSettings.custom_from_base("temperate").merged({
		"forest": 0.75, "vegetation": 1.0, "resources": 1.0,
	}, true), "preset": "small"},
	{"name": "custom-wide", "seed": 4242, "settings": GenerationSettings.custom_from_base("tropical").merged({
		"land_coverage": 0.85,
	}, true), "preset": "small"},
	{"name": "large-4242", "seed": 4242, "settings": {}, "preset": "large"},
]

func _initialize() -> void:
	call_deferred("_capture")

func _capture() -> void:
	var filter := ""
	var args := OS.get_cmdline_user_args()
	if not args.is_empty():
		filter = String(args[0])
	if DisplayServer.get_name() == "headless":
		print("Natural-world capture needs a windowed Godot run.")
		quit(1)
		return
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUTPUT_DIR))
	var main = load("res://scenes/main.tscn").instantiate()
	main.save_path = "user://saves/natural_world_capture.json"
	main.settings_path = "user://natural_world_capture_settings.cfg"
	root.add_child(main)
	await process_frame
	await process_frame
	# The capture uses a separate machine-settings file, which may retain an
	# earlier Low preset. Pin Medium for comparable lighting and shadow reviews.
	main.settings.graphics_preset = "medium"
	main.settings.shadows_enabled = true
	main.menu._save_available = false
	main.menu.set_continue_available(false)
	main.menu._seed_input.text = "7777"
	main.menu._size_option.select(0)
	main.menu._apply_preset("temperate")
	await process_frame
	await process_frame
	await RenderingServer.frame_post_draw
	_save_frame("menu-balanced")

	var selected: Array[Dictionary] = []
	for entry: Dictionary in CASES:
		if filter.is_empty() or String(entry["name"]).contains(filter):
			selected.append(entry)
	for index in range(selected.size()):
		var entry: Dictionary = selected[index]
		if index == 0 and filter.is_empty():
			# Real menu path: seed, size and settings collected by MainMenu.
			main.menu._on_new_world()
		else:
			main.start_new_game_prepared(int(entry["seed"]), false, String(entry["preset"]), entry["settings"])
		var waited := 0
		while (main.world == null or main.world.is_preparing() or main.player == null) and waited < 900:
			await process_frame
			waited += 1
		if main.world == null:
			printerr("World %s failed to start." % String(entry["name"]))
			quit(1)
			return
		# Let deferred terrain and water rebuilds finish so screenshots show the
		# rendered surface rather than the solid spring blocks underneath.
		for _settle in range(10):
			await process_frame
		main.world.finish_water_rebuilds()
		for _settle in range(4):
			await process_frame
		await RenderingServer.frame_post_draw
		main.hud.visible = false
		if index == 0:
			await _sample_frames()
		var state: Dictionary = main.world.get_world_state()
		print("Capture %s seed=%d palette=%s settings=%s" % [
			String(entry["name"]), int(entry["seed"]),
			str(state.get("palette", [])), GenerationSettings.describe(main.world.generation_settings),
		])
		await _capture_elevated(main, String(entry["name"]))
		await _capture_walking(main, String(entry["name"]))
		await _capture_coastal_views(main, String(entry["name"]))
		if String(entry["name"]) == "large-4242":
			await _capture_draw_distance(main, "large-4242", "low")
			await _capture_draw_distance(main, "large-4242", "high")
		if String(entry["name"]) in ["balanced-7777", "tropical"]:
			await _capture_round5_views(main, String(entry["name"]))
		if String(entry["name"]) == "tropical":
			await _capture_water_motion(main, String(entry["name"]))
			await _capture_river_motion(main, String(entry["name"]))
		await process_frame
	print("Captures written under %s" % ProjectSettings.globalize_path(OUTPUT_DIR))
	main.free()
	quit()

func _capture_elevated(main: Node, name: String) -> void:
	var world: VoxelWorld = main.world
	# A Medium or Large island is wider than the fog radius, so an overview
	# camera would photograph nothing but haze. Fog is a diagnostic setting
	# here; the draw-distance captures below deliberately keep it.
	var environment_node: WorldEnvironment = world.get_node_or_null("Environment")
	var fog_was := false
	if environment_node != null and environment_node.environment != null:
		fog_was = environment_node.environment.fog_enabled
		environment_node.environment.fog_enabled = false
	var camera := Camera3D.new()
	root.add_child(camera)
	var center := Vector3(float(world.chunks_x) * 8.0, 0.0, float(world.chunks_z) * 8.0)
	var span := maxi(world.chunks_x, world.chunks_z) * 16
	var position := center + Vector3(0.0, float(span) * 0.70, float(span) * 0.90)
	var target := center + Vector3(0.0, 10.0, 0.0)
	camera.position = position
	camera.look_at(target)
	await process_frame
	camera.current = true
	camera.position = position
	camera.look_at(target)
	await process_frame
	var active := root.get_viewport().get_camera_3d()
	print("Elevated %s: world=%dx%d camera=%s active=%s" % [
		name, world.chunks_x, world.chunks_z, str(camera.global_position),
		str(active.global_position) if active != null else "none",
	])
	await process_frame
	await RenderingServer.frame_post_draw
	_save_frame(name + "-elevated")
	camera.queue_free()
	if environment_node != null and environment_node.environment != null:
		environment_node.environment.fog_enabled = fog_was

func _capture_walking(main: Node, name: String) -> void:
	var world: VoxelWorld = main.world
	var center := Vector2(float(world.chunks_x) * 8.0, float(world.chunks_z) * 8.0)
	var point := _find_viewpoint(world, center)
	var camera := Camera3D.new()
	root.add_child(camera)
	camera.position = point
	var target := _clear_look_target(world, point, center)
	camera.look_at(target)
	await process_frame
	camera.current = true
	camera.position = point
	camera.look_at(target)
	await process_frame
	await process_frame
	await RenderingServer.frame_post_draw
	_save_frame(name + "-walking")
	camera.queue_free()

## Beach-level views toward the ocean and inland, an offshore view back toward
## the island, and a river-bank view. These use the same world data as normal
## gameplay so the finite map edge and water presentation can be reviewed.
func _capture_coastal_views(main: Node, name: String) -> void:
	var world: VoxelWorld = main.world
	var shore := _find_shore_cell(world)
	print("Coastal view %s: shore=%s sea=%d" % [name, str(shore), WorldGenerator.V8_SEA_LEVEL])
	if shore.x >= 0:
		var eye := Vector3(shore.x + 0.5, float(shore.y) + 1.65, shore.z + 0.5)
		var ocean_dir := _outward_direction(world, shore)
		await _capture_from(world, name + "-beach-ocean", eye, eye + ocean_dir * 22.0 + Vector3(0.0, -1.2, 0.0))
		var center := Vector3(float(world.chunks_x) * 8.0, eye.y, float(world.chunks_z) * 8.0)
		var inland_dir := Vector3(center.x - eye.x, 0.0, center.z - eye.z).normalized()
		await _capture_from(world, name + "-beach-inland", eye, eye + inland_dir * 24.0 + Vector3(0.0, 1.2, 0.0))
		var offshore := eye
		for step in range(1, 9):
			var candidate := eye + ocean_dir * float(step)
			var limit_x := world.chunks_x * 16.0 - 3.0
			var limit_z := world.chunks_z * 16.0 - 3.0
			if candidate.x < 3.0 or candidate.z < 3.0 or candidate.x > limit_x or candidate.z > limit_z:
				break
			if not Blocks.is_water(world.get_block(Vector3i(floori(candidate.x), WorldGenerator.V8_SEA_LEVEL, floori(candidate.z)))):
				break
			offshore = candidate
		offshore.y = float(WorldGenerator.V8_SEA_LEVEL) + 6.0
		var island_target := Vector3(
			float(world.chunks_x) * 8.0, float(WorldGenerator.V8_SEA_LEVEL) + 6.0,
			float(world.chunks_z) * 8.0
		)
		if offshore != eye:
			await _capture_from(world, name + "-offshore", offshore, island_target)
	var river := _find_inland_water(world)
	if river.x >= 0:
		var column: Array[int] = []
		for y in range(river.y + 2, river.y - 2, -1):
			column.append(world.get_block(Vector3i(river.x, y, river.z)))
		print("River view %s: water=%s blocks=%s" % [name, str(river), str(column)])
		# A slightly raised three-quarter view clears the graded banks and shows
		# both water depth and the accessible shoreline.
		var eye := Vector3(river.x + 7.0, float(river.y) + 7.0, river.z + 7.0)
		var target := Vector3(river.x + 0.5, float(river.y) + 0.6, river.z + 0.5)
		await _capture_from(world, name + "-river", eye, target)

## Ground-level overview that reaches the fog boundary at a chosen draw
## distance, so Low and High can be compared on the same island and seed.
func _capture_draw_distance(main: Node, name: String, key: String) -> void:
	var world: VoxelWorld = main.world
	var center := Vector3(float(world.chunks_x) * 8.0, 0.0, float(world.chunks_z) * 8.0)
	var span := float(maxi(world.chunks_x, world.chunks_z)) * 16.0
	# Stand on the southern third of the island and look north across it, so the
	# frame is filled with terrain that recedes into the fog instead of open sea.
	var eye := center + Vector3(0.0, 40.0, -span * 0.30)
	var column := Vector3i(eye.floor())
	for y in range(50, 2, -1):
		if world.is_walkable(Vector3i(column.x, y, column.z)):
			eye.y = float(y) + 1.7
			break
	var target := center + Vector3(0.0, eye.y - 14.0, span * 0.30)
	world.set_draw_distance(key)
	# Residency follows the stream focus, so move it to the camera before
	# deciding what the boundary looks like from here.
	var extras: Array[Vector3] = []
	world.set_stream_focus(eye, extras)
	for _step in range(600):
		if world.step_streaming(1000000.0) == 0:
			break
	var camera := Camera3D.new()
	root.add_child(camera)
	camera.far = maxf(600.0, span * 2.0)
	camera.position = eye
	camera.look_at(target)
	await process_frame
	camera.current = true
	await process_frame
	await RenderingServer.frame_post_draw
	_save_frame("%s-draw-%s" % [name, key])
	print("Draw-distance capture %s: %s resident=%d fog=%.0f..%.0f" % [
		name, key, int(world.chunk_streaming_state()["chunks_resident"]),
		DrawDistance.fog_start(key), DrawDistance.fog_end(key),
	])
	camera.queue_free()
	await process_frame
	world.set_stream_focus(main.player.global_position, extras)
	for _step in range(200):
		if world.step_streaming(1000000.0) == 0:
			break
	world.set_draw_distance("medium")

func _capture_from(world: VoxelWorld, name: String, eye: Vector3, target: Vector3) -> void:
	var camera := Camera3D.new()
	root.add_child(camera)
	camera.position = eye
	camera.look_at(target)
	await process_frame
	camera.current = true
	camera.position = eye
	camera.look_at(target)
	await process_frame
	await process_frame
	await RenderingServer.frame_post_draw
	_save_frame(name)
	camera.queue_free()
	await process_frame

## Fixed positions for the Round 5 water and atmosphere review. The three
## elevated frames also expose sorting changes that a single still can miss.
func _capture_round5_views(main: Node, name: String) -> void:
	var world: VoxelWorld = main.world
	var shore := _find_shore_cell(world)
	if shore.x >= 0:
		var water_dir := _outward_direction(world, shore)
		var above := Vector3(shore.x + 0.5, float(WorldGenerator.V8_SEA_LEVEL) + 2.0, shore.z + 0.5)
		var found_water := false
		for step in range(2, 10):
			var candidate := above + water_dir * float(step)
			var water_cell := Vector3i(floori(candidate.x), WorldGenerator.V8_SEA_LEVEL, floori(candidate.z))
			if Blocks.is_water(world.get_block(water_cell)) and world.get_block(water_cell + Vector3i.UP) == Blocks.AIR:
				above = candidate
				found_water = true
				break
		if not found_water:
			for z in range(2, world.chunks_z * 16 - 2):
				for x in range(2, world.chunks_x * 16 - 2):
					var cell := Vector3i(x, WorldGenerator.V8_SEA_LEVEL, z)
					if Blocks.is_water(world.get_block(cell)) and world.get_block(cell + Vector3i.UP) == Blocks.AIR:
						above = Vector3(x + 0.5, float(WorldGenerator.V8_SEA_LEVEL) + 2.0, z + 0.5)
						found_water = true
						break
				if found_water:
					break
		var center := Vector3(float(world.chunks_x) * 8.0, 15.0, float(world.chunks_z) * 8.0)
		await _capture_from(world, name + "-shallow", above, center)
		var submerged := above
		submerged.y = float(WorldGenerator.V8_SEA_LEVEL) + 0.55
		print("Underwater %s: camera=%s cell=%d" % [name, str(submerged), world.get_block(Vector3i(floori(submerged.x), floori(submerged.y), floori(submerged.z)))])
		await _capture_from(world, name + "-underwater", submerged,
			submerged + water_dir * 6.0 + Vector3(0, -3.0, 0))
		for height in [12.0, 30.0, 64.0]:
			var moving_eye := above + Vector3(0, height, 0)
			await _capture_from(world, name + "-water-sweep-%d" % int(height), moving_eye, above + water_dir * 8.0)
	world.clock.set_time(18, 15)
	world.update_daylight()
	await process_frame
	await _capture_walking(main, name + "-evening")
	world.clock.set_time(12, 0)
	world.update_daylight()

## A rendered camera move across the same coast and changing altitude. Frames
## can be played as a recording and inspected for temporal surface artifacts.
func _capture_water_motion(main: Node, name: String) -> void:
	var world: VoxelWorld = main.world
	var shore := _find_shore_cell(world)
	if shore.x < 0:
		return
	var outward := _outward_direction(world, shore)
	var center := Vector3(shore.x + 0.5, float(WorldGenerator.V8_SEA_LEVEL) + 1.0, shore.z + 0.5)
	var start := center - outward * 7.0 + Vector3.UP * 6.0
	var finish := center + outward * 13.0 + Vector3.UP * 47.0
	var camera := Camera3D.new()
	root.add_child(camera)
	camera.current = true
	for frame in range(48):
		var fraction := float(frame) / 47.0
		camera.position = start.lerp(finish, fraction)
		camera.look_at(center)
		await process_frame
		await RenderingServer.frame_post_draw
		_save_frame("motion-%s-%03d" % [name, frame])
	camera.queue_free()
	await process_frame

func _capture_river_motion(main: Node, name: String) -> void:
	var world: VoxelWorld = main.world
	var river := _find_inland_water(world)
	if river.x < 0:
		return
	var center := Vector3(river.x + 0.5, float(river.y) + 0.5, river.z + 0.5)
	var camera := Camera3D.new()
	root.add_child(camera)
	camera.current = true
	for frame in range(32):
		var fraction := float(frame) / 31.0
		camera.position = (center + Vector3(8, 9, 8)).lerp(center + Vector3(-8, 19, -8), fraction)
		camera.look_at(center)
		await process_frame
		await RenderingServer.frame_post_draw
		_save_frame("river-motion-%s-%03d" % [name, frame])
	camera.queue_free()
	await process_frame

## A dry sand cell on the open coast, next to the border ocean band. Scoring by
## surrounding water rejects river-mouth canals, which would otherwise be the
## nearest sand cell with water beside it.
var _shore_outward := Vector3.ZERO

func _find_shore_cell(world: VoxelWorld) -> Vector3i:
	var width := world.chunks_x * 16
	var depth := world.chunks_z * 16
	var center := Vector2i(width / 2, depth / 2)
	var best := Vector3i(-1, -1, -1)
	var best_score := -1.0
	_shore_outward = Vector3.ZERO
	for z in range(2, depth - 2):
		for x in range(2, width - 2):
			for y in range(WorldGenerator.V8_SEA_LEVEL + 3, WorldGenerator.V8_SEA_LEVEL - 2, -1):
				if world.get_block(Vector3i(x, y, z)) != Blocks.SAND:
					continue
				if world.get_block(Vector3i(x, y + 1, z)) != Blocks.AIR:
					continue
				var outward := Vector3i.ZERO
				for dir: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
					for drop in range(0, 5):
						var water_cell := Vector3i(x + dir.x, y - drop, z + dir.y)
						if not Blocks.is_water(world.get_block(water_cell)):
							continue
						var water_border := mini(mini(water_cell.x, width - 1 - water_cell.x), mini(water_cell.z, depth - 1 - water_cell.z))
						if water_border <= 12:
							outward = Vector3i(dir.x, 0, dir.y)
						break
					if outward != Vector3i.ZERO:
						break
				if outward == Vector3i.ZERO:
					continue
				if not _inland_clear(world, Vector3i(x, y, z), Vector3(outward)):
					continue
				if not _open_sky(world, Vector3i(x, y, z)):
					continue
				# Prefer broad open water around the cell over a narrow channel.
				var water_count := 0
				for dz in range(-4, 5):
					for dx in range(-4, 5):
						for drop in range(1, 4):
							if Blocks.is_water(world.get_block(Vector3i(x + dx, y - drop, z + dz))):
								water_count += 1
								break
				var distance := Vector2(x - center.x, z - center.y).length()
				var score := float(water_count) * 8.0 - distance
				if score > best_score:
					best_score = score
					best = Vector3i(x, y, z)
					_shore_outward = Vector3(outward)
	return best

## Rejects river mouths and tidal inlets: the land behind a normal beach is dry
## for several cells instead of continuing as a narrow water channel.
func _inland_clear(world: VoxelWorld, shore: Vector3i, outward: Vector3) -> bool:
	var inward := -outward
	for step in range(2, 9):
		var x := shore.x + roundi(inward.x * step)
		var z := shore.z + roundi(inward.z * step)
		for y in range(WorldGenerator.V8_SEA_LEVEL - 1, WorldGenerator.V8_SEA_LEVEL + 6):
			if Blocks.is_water(world.get_block(Vector3i(x, y, z))):
				return false
	return true

## Rejects sitting in a notch with a sand wall beside the camera.
func _open_sky(world: VoxelWorld, shore: Vector3i) -> bool:
	for dz in range(-3, 4):
		for dx in range(-3, 4):
			for y in range(shore.y + 2, shore.y + 5):
				var block := world.get_block(Vector3i(shore.x + dx, y, shore.z + dz))
				if Blocks.is_solid(block) or Blocks.is_water(block):
					return false
	return true

## Requires uninterrupted ocean for the offshore view, rejecting narrow river
## mouths and bays that do not show the surrounding sea.
func _open_ocean(world: VoxelWorld, shore: Vector3i, direction: Vector3) -> bool:
	for step in range(1, 15):
		var x := shore.x + roundi(direction.x * step)
		var z := shore.z + roundi(direction.z * step)
		var found := false
		for y in range(WorldGenerator.V8_SEA_LEVEL + 2, WorldGenerator.V8_SEA_LEVEL - 2, -1):
			if Blocks.is_water(world.get_block(Vector3i(x, y, z))):
				found = true
				break
		if not found:
			return false
	return true

func _outward_direction(world: VoxelWorld, shore: Vector3i) -> Vector3:
	if _shore_outward != Vector3.ZERO:
		return _shore_outward
	for dir: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
		for drop in range(0, 4):
			if Blocks.is_water(world.get_block(Vector3i(shore.x + dir.x, shore.y - drop, shore.z + dir.y))):
				return Vector3(dir.x, 0.0, dir.y)
	return Vector3.ZERO

## Inland river/lake water: fresh water far from the border ocean, with a
## reachable bank within a few cells.
func _find_inland_water(world: VoxelWorld) -> Vector3i:
	var width := world.chunks_x * 16
	var depth := world.chunks_z * 16
	for z in range(20, depth - 20):
		for x in range(20, width - 20):
			for y in range(8, WorldGenerator.V8_SEA_LEVEL + 10):
				if not Blocks.is_water(world.get_block(Vector3i(x, y, z))):
					continue
				if not Blocks.is_passable(world.get_block(Vector3i(x, y + 1, z))):
					continue
				if _find_bank_near(world, Vector3i(x, y, z)).x >= 0:
					return Vector3i(x, y, z)
	return Vector3i(-1, -1, -1)

func _find_bank_near(world: VoxelWorld, water: Vector3i) -> Vector3i:
	for radius in range(1, 7):
		for dir: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var x := water.x + dir.x * radius
			var z := water.z + dir.y * radius
			# Stand on dry ground above the waterline, never on the channel bed.
			for y in range(water.y + 4, water.y, -1):
				var cell := Vector3i(x, y, z)
				if world.is_walkable(cell) and world.get_block(cell + Vector3i.UP * 3) == Blocks.AIR:
					return cell
	return Vector3i(-1, -1, -1)

func _sample_frames() -> void:
	var previous_vsync := DisplayServer.window_get_vsync_mode()
	var previous_cap := Engine.max_fps
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	# Shader compilation and first-use resource creation are not representative of
	# steady gameplay, so discard the first ten frames before sampling.
	for _frame in range(10):
		await process_frame
	var samples: Array[float] = []
	var last := Time.get_ticks_usec()
	for _frame in range(120):
		await process_frame
		var now := Time.get_ticks_usec()
		samples.append(float(now - last) / 1000.0)
		last = now
	samples.sort()
	var median := samples[samples.size() / 2]
	var p95 := samples[int(samples.size() * 0.95)]
	print("Windowed frame sample: 120 frames, median %.2f ms, p95 %.2f ms, max %.2f ms" % [
		median, p95, samples[samples.size() - 1],
	])
	DisplayServer.window_set_vsync_mode(previous_vsync)
	Engine.max_fps = previous_cap

func _find_viewpoint(world: VoxelWorld, center: Vector2) -> Vector3:
	var directions := [
		Vector2i(1, 0), Vector2i(0, 1), Vector2i(-1, 0), Vector2i(0, -1),
		Vector2i(1, 1), Vector2i(-1, 1), Vector2i(1, -1), Vector2i(-1, -1),
	]
	for radius: int in [22, 18, 14, 10]:
		for direction: Vector2i in directions:
			var x := int(center.x) + direction.x * radius
			var z := int(center.y) + direction.y * radius
			if x < 3 or z < 3 or x >= world.chunks_x * 16 - 3 or z >= world.chunks_z * 16 - 3:
				continue
			for y in range(30, 10, -1):
				if not world.is_walkable(Vector3i(x, y, z)):
					continue
				# Require open sky above the eye so the capture is not buried under a
				# canopy or an overhang.
				var open := true
				for lift in range(1, 5):
					open = open and world.get_block(Vector3i(x, y + lift, z)) == Blocks.AIR
				if open:
					return Vector3(x + 0.5, float(y) + 1.65, z + 0.5)
	return world.spawn_position + Vector3(0.0, 1.65, 0.0)

func _clear_look_target(world: VoxelWorld, eye: Vector3, center: Vector2) -> Vector3:
	var inward := Vector3(center.x - eye.x, 0.0, center.y - eye.z).normalized()
	var candidates: Array[Vector3] = [inward]
	for angle: float in [0.785, -0.785, 1.5708, -1.5708, 2.356, -2.356, 3.1416]:
		candidates.append(inward.rotated(Vector3.UP, angle))
	for direction: Vector3 in candidates:
		var target := eye + direction * 14.0 + Vector3(0.0, -1.0, 0.0)
		if world.raycast_blocks(eye, (target - eye).normalized(), 14.0).is_empty():
			return target
	return eye + inward * 10.0

func _save_frame(name: String) -> void:
	var image: Image = root.get_texture().get_image()
	if image == null or image.is_empty():
		printerr("No frame drawn for %s" % name)
		return
	var path := "%s/%s.png" % [OUTPUT_DIR, name]
	var error := image.save_png(ProjectSettings.globalize_path(path))
	print("Capture %s: %s (%s)" % [name, ProjectSettings.globalize_path(path), error_string(error)])
