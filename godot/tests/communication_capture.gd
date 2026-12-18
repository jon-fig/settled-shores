extends SceneTree
## Graphical verification helper (requires a real window):
##   godot --path godot --resolution 1280x720 --script res://tests/communication_capture.gd
##
## The captures are written under .godot/ and are intentionally not committed.

const FLOOR_Y := 43
const SETTINGS_PATH := "user://communication_capture_settings.cfg"

var _main: Node
var _world: VoxelWorld
var _manager: NpcManager
var _player: Player
var _camera: Camera3D
var _ada: Villager
var _milo: Villager
var _tess: Villager
var _beds: Array[Vector3i] = []

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	if DisplayServer.get_name() == "headless":
		printerr("communication_capture requires a windowed Godot run")
		quit(1)
		return
	if FileAccess.file_exists(SETTINGS_PATH):
		DirAccess.remove_absolute(SETTINGS_PATH)
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	DisplayServer.window_set_size(Vector2i(1280, 720))
	root.size = Vector2i(1280, 720)
	Engine.max_fps = 60
	_main = preload("res://scenes/main.tscn").instantiate()
	_main.settings_path = SETTINGS_PATH
	root.add_child(_main)
	await process_frame
	_main.start_new_game(1234)
	_world = _main.world
	_manager = _main.npc_manager
	_player = _main.player
	var npcs: Array[Villager] = _manager.npcs
	_ada = npcs[0]
	_milo = npcs[1]
	_tess = npcs[2]
	_build_fixture()
	await _frames(20)
	_prepare_camera(Vector3(11.5, 47.0, 18.5), Vector3(10.0, 44.4, 9.5))
	await _sleeping_scene()
	await _save("communication_sleep_zzz")
	_focus_face(_ada)
	await _frames(3)
	await _save("communication_sleep_face_closeup")

	_ada.tasks.rest.phase = "waking"
	# Pose and indicator normally change together through the phase setter; keep
	# the capture deterministic even if a previous fixture hid that signal.
	_ada.model.set_sleeping_indicator(false)
	await _seconds(0.40)
	_focus_face(_ada)
	await _save("communication_sleep_waking")
	await _save("communication_awake_face_closeup")
	_prepare_camera(Vector3(11.5, 47.0, 18.5), Vector3(10.0, 44.4, 9.5))
	_ada.tasks.rest.phase = "sleeping"
	await _frames(10)

	await _multiple_sleepers()
	await _save("communication_multiple_sleepers")
	await _speech_scene()
	await _save("communication_speech_bubbles")
	await _foliage_scene()
	await _save("communication_bubbles_foliage")

	await _chat_scene()
	await _save("communication_chat_input")
	_main.chat._input_line.text_submitted.emit("Meet me by the spring at noon.")
	await _seconds(0.35)
	await _save("communication_chat_activity")

	if FileAccess.file_exists(SETTINGS_PATH):
		DirAccess.remove_absolute(SETTINGS_PATH)
	quit(0)

func _build_fixture() -> void:
	var edits := []
	for x in range(1, 27):
		for z in range(1, 23):
			for y in range(FLOOR_Y + 1, FLOOR_Y + 6):
				edits.append({"position": Vector3i(x, y, z), "block": Blocks.AIR})
			edits.append({"position": Vector3i(x, FLOOR_Y, z), "block": Blocks.PLANKS})
	_world.set_blocks(edits, true)
	_beds = [Vector3i(8, FLOOR_Y + 1, 8), Vector3i(8, FLOOR_Y + 1, 12), Vector3i(14, FLOOR_Y + 1, 9)]
	for index in range(_beds.size()):
		_world.place_bed(_beds[index], index)
	for npc: Villager in _manager.npcs:
		npc.set_controller(null)
		npc.stop_moving()
		npc.survival.needs.energy = 42.0
	_place_on_stand(_ada, _beds[0])
	_place_on_stand(_milo, _beds[1])
	_place_on_stand(_tess, _beds[2])
	# A small foliage backdrop for bubble contrast checks.
	for x in range(19, 24):
		for y in range(FLOOR_Y + 1, FLOOR_Y + 5):
			_world.set_block(Vector3i(x, y, 16), Blocks.LEAVES)
	_world.set_block(Vector3i(21, FLOOR_Y + 1, 15), Blocks.WOOD)
	_world.set_block(Vector3i(21, FLOOR_Y + 2, 15), Blocks.WOOD)
	_world.clock.set_time(21, 10)
	_world.update_daylight()
	_player.set_flying(false)
	_player.apply_saved_transform(Vector3(24.0, FLOOR_Y + 1, 20.0), [2.4, -0.2])

func _sleeping_scene() -> void:
	_put_to_bed(_ada, _beds[0])
	_main.hud.clear_notifications()
	_main.speech_bubbles.advance(30.0)
	await _frames(14)

func _multiple_sleepers() -> void:
	for index in range(_beds.size()):
		var npc: Villager = [_ada, _milo, _tess][index]
		_put_to_bed(npc, _beds[index])
	_prepare_camera(Vector3(11.5, 48.2, 20.5), Vector3(10.5, 44.2, 9.5))
	await _frames(18)
	await _benchmark("three_sleepers_with_zzz", 120)

func _speech_scene() -> void:
	for index in range(_beds.size()):
		var npc: Villager = [_ada, _milo, _tess][index]
		_release_bed(npc)
		npc.global_position = VoxelNavigation.center_of(_world.beds.stands(_world, _beds[index])[0])
		npc.tasks.rest.phase = ""
		npc.survival.needs.energy = 82.0
	_ada.global_position = Vector3(9.5, FLOOR_Y + 1, 14.5)
	_milo.global_position = Vector3(12.2, FLOOR_Y + 1, 14.2)
	_tess.global_position = Vector3(15.0, FLOOR_Y + 1, 15.1)
	_manager.social.speech_cooldown_seconds = 0.0
	_manager.social.player_cooldown_seconds = 0.0
	_main.speech_bubbles.advance(30.0)
	await _frames(8)
	_manager.speak(_ada.npc_id, "The spring is just east of the trees.")
	_manager.speak(_milo.npc_id, "I will bring the planks.")
	_manager.speak(_tess.npc_id, "Mind the low branches.")
	_manager.speak(SocialPipeline.PLAYER_ID, "Meet by the spring.", "")
	_player.apply_saved_transform(Vector3(11.5, FLOOR_Y + 1, 17.0), [0.0, -0.08])
	_world.clock.set_time(10, 20)
	_world.update_daylight()
	_prepare_camera(Vector3(12.0, 47.0, 24.0), Vector3(12.0, 44.6, 14.0))
	await _frames(14)
	await _benchmark("four_speech_bubbles", 120)

func _foliage_scene() -> void:
	_milo.global_position = Vector3(21.0, FLOOR_Y + 1, 17.5)
	_main.speech_bubbles.advance(30.0)
	_manager.speak(_milo.npc_id, "Mind the low branches here.")
	_prepare_camera(Vector3(21.0, 46.4, 22.0), Vector3(21.0, 45.0, 16.0))
	await _frames(10)

func _chat_scene() -> void:
	_main.hud.clear_notifications()
	_main.speech_bubbles.advance(30.0)
	_main.chat.close()
	_player.apply_saved_transform(Vector3(11.5, FLOOR_Y + 1, 16.0), [0.0, -0.12])
	if _camera != null and is_instance_valid(_camera):
		_camera.current = false
	_player.camera.current = true
	await _frames(3)
	_main._open_chat()
	_main.chat.set_input_text("Meet me by the spring at noon.")
	await _frames(4)

func _put_to_bed(npc: Villager, bed: Vector3i) -> void:
	var stands: Array[Vector3i] = _world.beds.stands(_world, bed)
	if stands.is_empty():
		return
	# A live maintenance task would immediately re-run its own search and wake
	# rules; the capture poses only need the presentation state.
	npc.cancel_task()
	npc.global_position = VoxelNavigation.center_of(stands[0])
	_world.beds.reserve(bed, npc)
	npc.tasks.rest.reserved = bed
	npc.tasks.rest.preferred = bed
	npc.tasks.rest.phase = "sleeping"
	npc.survival.needs.energy = 42.0

func _release_bed(npc: Villager) -> void:
	_world.beds.release(npc.tasks.rest.reserved, npc)
	npc.tasks.rest.reserved = BedSites.NONE

func _place_on_stand(npc: Villager, bed: Vector3i) -> void:
	var stands: Array[Vector3i] = _world.beds.stands(_world, bed)
	if not stands.is_empty():
		npc.global_position = VoxelNavigation.center_of(stands[0])

func _prepare_camera(at: Vector3, look_at: Vector3) -> void:
	if _camera == null or not is_instance_valid(_camera):
		_camera = Camera3D.new()
		_camera.name = "CaptureCamera"
		root.add_child(_camera)
	_camera.current = true
	_camera.position = at
	_camera.look_at(look_at)

func _focus_face(npc: Villager) -> void:
	var head: Node3D = npc.model._head
	var face := head.to_global(Vector3(0.0, 0.222, -0.2225))
	var normal := -head.global_basis.z.normalized()
	_prepare_camera(face + normal * 1.4 + Vector3(0.45, 0.0, 0.0), face)

func _frames(count: int) -> void:
	for _index in range(count):
		await process_frame

func _seconds(value: float) -> void:
	var until := Time.get_ticks_msec() + int(value * 1000.0)
	while Time.get_ticks_msec() < until:
		await process_frame

func _benchmark(label: String, frame_count: int) -> void:
	var saved_cap := Engine.max_fps
	Engine.max_fps = 0
	var samples: Array[float] = []
	var before := Time.get_ticks_usec()
	for _index in range(frame_count):
		await process_frame
		var now := Time.get_ticks_usec()
		samples.append((now - before) / 1000.0)
		before = now
	Engine.max_fps = saved_cap
	samples.sort()
	print("COMMUNICATION_BENCH %s frames=%d median=%.2f ms p95=%.2f ms max=%.2f ms" % [label, samples.size(), samples[samples.size() / 2], samples[int(samples.size() * 0.95)], samples[-1]])

func _save(name: String) -> void:
	await process_frame
	await RenderingServer.frame_post_draw
	var path := "res://.godot/%s.png" % name
	var image := root.get_texture().get_image()
	var error := image.save_png(path)
	print("COMMUNICATION_CAPTURE %s %dx%d error=%d" % [path, image.get_width(), image.get_height(), error])
