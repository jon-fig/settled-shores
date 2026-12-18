extends SceneTree
## Graphical comparison captures for the five representative Milestone 4.2 seeds.
## Run with a window: Godot --path godot --resolution 1280x720 --script res://tests/terrain_capture.gd

const CASES := [
	{"seed": 1111, "preset": "small"},
	{"seed": 7777, "preset": "small"},
	{"seed": 31337, "preset": "medium"},
	{"seed": 9001, "preset": "medium"},
	{"seed": 2026, "preset": "large"},
]

func _initialize() -> void:
	call_deferred("_capture")

func _capture() -> void:
	for item: Dictionary in CASES:
		var dims := WorldConfig.preset_chunks(String(item.preset))
		var world: VoxelWorld = load("res://scenes/world.tscn").instantiate()
		root.add_child(world)
		world.generate(int(item.seed), dims.x, dims.y, true)
		world.establish_spring()
		var camera := Camera3D.new()
		root.add_child(camera)
		camera.current = true
		var width := dims.x * WorldConfig.CHUNK_SIZE
		var depth := dims.y * WorldConfig.CHUNK_SIZE
		camera.position = Vector3(width * 0.5, 70.0, depth + 65.0)
		camera.look_at(Vector3(width * 0.5, 14.0, depth * 0.5))
		await process_frame
		await process_frame
		await RenderingServer.frame_post_draw
		var filename := "res://.godot/terrain-%s-%d.png" % [String(item.preset), int(item.seed)]
		var error := root.get_texture().get_image().save_png(filename)
		print("%s error=%d" % [filename, error])
		camera.queue_free()
		world.queue_free()
		await process_frame
	quit()
