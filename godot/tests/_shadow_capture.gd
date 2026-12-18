extends SceneTree
## Round 5 windowed visual capture harness.
##
##   godot --path godot --resolution 1366x768 --windowed \
##     --script res://tests/round5_capture.gd -- <plan.json>
##
## One process builds one world, then takes every shot in the plan from fixed
## coordinates, clock times and graphics presets so before/after comparisons are
## reproducible. The plan is JSON:
##
##   {
##     "seed": 7777, "size": "medium", "preset": "medium",
##     "shots": [
##       {"label": "grass-midday", "time": "12:00", "x": 64, "z": 64,
##        "pitch": -6, "yaw": 0, "preset": "medium"}
##     ]
##   }
##
## Optional shot keys: "height" (metres above the surface), "item" (equip a
## registered item), "hide_npcs", "draw_distance", "pose" ("crouch").
## A summary with the exact camera transform and clock label is written next to
## the images in `capture_log.json`.

const OUTPUT_DIR := "res://.godot/shadow_probe"
const EYE_HEIGHT := 1.62
const SETTLE_FRAMES := 70
const STREAM_FRAMES := 120

var _main: Node = null
var _log: Array = []

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	if DisplayServer.get_name() == "headless":
		printerr("Round 5 capture needs a windowed Godot run.")
		quit(1)
		return
	var args := OS.get_cmdline_user_args()
	if args.is_empty():
		printerr("Usage: --script res://tests/round5_capture.gd -- <plan.json>")
		quit(1)
		return
	var plan_path := String(args[0])
	if not FileAccess.file_exists(plan_path):
		printerr("Capture plan not found: %s" % plan_path)
		quit(1)
		return
	var plan: Variant = JSON.parse_string(FileAccess.get_file_as_string(plan_path))
	if not plan is Dictionary:
		printerr("Capture plan is not a JSON object.")
		quit(1)
		return
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUTPUT_DIR))

	_main = load("res://scenes/main.tscn").instantiate()
	_main.save_path = "user://saves/round5_capture.json"
	_main.settings_path = "user://round5_capture_settings.cfg"
	root.add_child(_main)
	await process_frame
	await process_frame
	_main.menu._save_available = false
	_main.menu.set_continue_available(false)
	_main.settings.graphics_preset = String(plan.get("preset", "medium"))
	_main.settings.draw_distance = String(plan.get("draw_distance", "medium"))
	_main.settings.shadows_enabled = bool(plan.get("shadows", true))
	_main.settings.vegetation_quality = String(plan.get("vegetation", "auto"))
	_main.settings.texture_quality = String(plan.get("texture", "auto"))
	_main.settings.hud_visible = false
	var island := String(plan.get("island", ""))
	var world_settings := GenerationSettings.preset(island) if island != "" else {}
	_main.start_new_game(int(plan.get("seed", 7777)), false, String(plan.get("size", "medium")), world_settings)
	if _main.world == null or _main.player == null:
		printerr("Capture could not start the world.")
		quit(1)
		return
	_main.hud.visible = false
	_main.world.simulation_paused = false
	await _wait_world()

	for raw: Variant in plan.get("shots", []):
		if raw is Dictionary:
			await _capture(raw)

	var log_path := "%s/capture_log.json" % OUTPUT_DIR
	var file := FileAccess.open(log_path, FileAccess.WRITE)
	if file != null:
		file.store_string(JSON.stringify(_log, "  "))
		file.close()
	print("Round 5 capture finished: %d shots" % _log.size())
	_main.free()
	quit()

func _wait_world() -> void:
	var waited := 0
	while (_main.world.is_preparing() or not _main.player.controls_active) and waited < 1200:
		await process_frame
		waited += 1

func _surface_y(world: VoxelWorld, x: float, z: float) -> float:
	var cell := Vector3i(floori(x), 0, floori(z))
	for y in range(WorldConfig.WORLD_HEIGHT - 1, -1, -1):
		cell.y = y
		var block := world.get_block(cell)
		if block != Blocks.AIR and Blocks.is_solid(block):
			return float(y + 1)
	return 1.0

func _apply_preset(preset: String, draw_distance: String) -> void:
	_main.settings.graphics_preset = preset
	_main.settings.draw_distance = draw_distance
	_main.world.apply_graphics(
		preset,
		_main.settings.shadows_enabled,
		_main.settings.effects,
		_main.settings.texture_quality,
		_main.settings.vegetation_quality
	)
	_main.world.set_draw_distance(draw_distance)

func _equip(item: String) -> void:
	if item == "":
		return
	var bag = _main.player.survival.inventory
	if bag.count(item) <= 0:
		bag.add(item, 1)
	for index in range(bag.capacity):
		if String(bag.slot_at(index).get("item", "")) == item:
			bag.select_hotbar(index)
			return

func _capture(shot: Dictionary) -> void:
	var label := String(shot.get("label", "shot"))
	var preset := String(shot.get("preset", _main.settings.graphics_preset))
	var draw_distance := String(shot.get("draw_distance", _main.settings.draw_distance))
	if shot.has("shadows"):
		_main.settings.shadows_enabled = bool(shot["shadows"])
	_apply_preset(preset, draw_distance)
	if _main.world._sun != null:
		if shot.has("shadow_bias"):
			_main.world._sun.shadow_bias = float(shot["shadow_bias"])
		if shot.has("shadow_normal_bias"):
			_main.world._sun.shadow_normal_bias = float(shot["shadow_normal_bias"])
		if shot.has("shadow_opacity"):
			_main.world._sun.shadow_opacity = float(shot["shadow_opacity"])
	var nodes: Array = _main.world.chunk_nodes.values()
	if not nodes.is_empty():
		var terrain_material := (nodes[0] as ChunkNode).mesh_instance.material_override as StandardMaterial3D
		if terrain_material != null:
			if shot.has("texture_filter"):
				terrain_material.texture_filter = int(shot["texture_filter"])
			if shot.has("texture_anisotropy"):
				terrain_material.anisotropy = int(shot["texture_anisotropy"])
			if bool(shot.get("no_texture", false)):
				terrain_material.albedo_texture = null
	if shot.has("time"):
		var parts := String(shot["time"]).split(":")
		if parts.size() == 2:
			_main.world.clock.set_time(int(parts[0]), int(parts[1]))
	if bool(shot.get("hide_npcs", true)) and _main.npc_manager != null:
		for npc in _main.npc_manager.npcs:
			npc.visible = not bool(shot.get("hide_npcs", true))
	_main.player.set_flying(true)
	_main.player.viewmodel.visible = not bool(shot.get("hide_tools", false))
	_main.player.crouched = String(shot.get("pose", "")) == "crouch"
	var x := float(shot.get("x", 64.0))
	var z := float(shot.get("z", 64.0))
	var ground := _surface_y(_main.world, x, z)
	var height := float(shot.get("height", 0.0))
	var target := Vector3(x, ground + height + EYE_HEIGHT, z)
	_main.player.apply_saved_transform(target, [
		deg_to_rad(float(shot.get("yaw", 0.0))),
		deg_to_rad(float(shot.get("pitch", -6.0))),
	])
	_main.world.set_stream_focus(target)
	_equip(String(shot.get("item", "")))
	if bool(shot.get("exchange", false)):
		await _open_exchange()
	# Let streaming build the newly focused chunks before the frame is captured.
	var stream_wait := int(shot.get("stream_frames", STREAM_FRAMES))
	for _frame in range(stream_wait):
		await process_frame
	for _settle in range(SETTLE_FRAMES):
		await process_frame
	await RenderingServer.frame_post_draw
	var image: Image = root.get_texture().get_image()
	var path := "%s/%s.png" % [OUTPUT_DIR, label]
	var error := image.save_png(ProjectSettings.globalize_path(path))
	var camera: Camera3D = _main.player.get_camera()
	_log.append({
		"label": label,
		"path": ProjectSettings.globalize_path(path),
		"ok": error == OK,
		"seed": _main.world.world_seed,
		"size": [_main.world.chunks_x, _main.world.chunks_z],
		"preset": preset,
		"draw_distance": draw_distance,
		"clock": _main.world.clock.label(),
		"camera": _camera_state(camera),
		"image": [image.get_width(), image.get_height()],
	})
	print("capture %s: %s" % [label, error_string(error)])

## Opens the two-inventory exchange with the first villager, standing the player
## beside them, so the interface itself can be captured.
func _open_exchange() -> void:
	if _main.npc_manager == null or _main.npc_manager.npcs.is_empty():
		printerr("No villager available for the exchange capture.")
		return
	var npc = _main.npc_manager.npcs[0]
	var target: Vector3 = npc.get_world_position() + Vector3(1.2, 0.0, 0.0)
	_main.player.apply_saved_transform(target, [0.0, 0.0])
	_main.world.set_stream_focus(target)
	for _frame in range(20):
		await process_frame
	_main._open_npc_exchange(npc)
	for _frame in range(20):
		await process_frame

func _camera_state(camera: Camera3D) -> Dictionary:
	if camera == null:
		return {}
	return {
		"position": [camera.global_position.x, camera.global_position.y, camera.global_position.z],
		"rotation": [rad_to_deg(camera.rotation.x), rad_to_deg(camera.rotation.y)],
	}
