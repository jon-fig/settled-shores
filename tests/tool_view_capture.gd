extends SceneTree
## Windowed first-person tool review.
##
##   godot --path . --resolution 1280x720 --windowed \
##     --script res://tests/tool_view_capture.gd -- [label]
##
## Writes `res://.godot/tool_view/<label>.png`. The scene uses the real menu and
## a real equipped item, so the captured mesh is the same one players see.

const OUTPUT_DIR := "res://.godot/tool_view"

func _initialize() -> void:
	call_deferred("_capture")

func _capture() -> void:
	if DisplayServer.get_name() == "headless":
		print("Tool capture needs a windowed Godot run.")
		quit(1)
		return
	var label := "hoe-before"
	var args := OS.get_cmdline_user_args()
	if not args.is_empty():
		label = String(args[0])
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUTPUT_DIR))
	var main = load("res://scenes/main.tscn").instantiate()
	main.save_path = "user://saves/tool_view_capture.json"
	main.settings_path = "user://tool_view_settings.cfg"
	root.add_child(main)
	await process_frame
	await process_frame
	main.menu._save_available = false
	main.menu.set_continue_available(false)
	main.menu._seed_input.text = "7777"
	main.menu._size_option.select(0)
	main.menu._apply_preset("temperate")
	await process_frame
	await process_frame
	main.menu._on_new_world()
	var waited := 0
	while (main.world == null or main.world.is_preparing() or main.player == null) and waited < 900:
		await process_frame
		waited += 1
	if main.player == null:
		printerr("Tool capture could not start the world.")
		quit(1)
		return
	var bag = main.player.survival.inventory
	bag.add("stone_hoe", 1)
	for index in range(bag.capacity):
		if bag.slot_at(index).get("item", "") == "stone_hoe":
			bag.select_hotbar(index)
			break
	for _settle in range(30):
		await process_frame
	await RenderingServer.frame_post_draw
	var image: Image = root.get_texture().get_image()
	var path := "%s/%s.png" % [OUTPUT_DIR, label]
	var error := image.save_png(ProjectSettings.globalize_path(path))
	print("Tool capture %s: %s (%s)" % [label, ProjectSettings.globalize_path(path), error_string(error)])
	main.free()
	quit()
