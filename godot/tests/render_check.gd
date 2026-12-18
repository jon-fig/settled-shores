extends SceneTree
## Graphical check: renders the generated world and saves a PNG so the output can
## be inspected. Requires a real window (do not pass --headless).
##
##   godot --path godot --script res://tests/render_check.gd
##
## This is a manual verification helper, not part of the automated suite.

func _initialize() -> void:
	var world = load("res://scenes/world.tscn").instantiate()
	root.add_child(world)
	world.generate(1234, 2, 2)

	var camera := Camera3D.new()
	camera.fov = 70.0
	camera.near = 0.05
	camera.far = 300.0
	root.add_child(camera)
	camera.current = true

	_capture(camera)

func _capture(camera: Camera3D) -> void:
	# Position after the tree is live so global transforms are valid.
	await process_frame
	camera.global_position = Vector3(32.0, 34.0, 56.0)
	camera.look_at(Vector3(32.0, 22.0, 32.0))
	for _frame in range(5):
		await process_frame
	var image := root.get_texture().get_image()
	image.save_png("res://tests/render_check.png")
	print("RENDER_CHECK_SAVED size=%dx%d" % [image.get_width(), image.get_height()])
	quit()
