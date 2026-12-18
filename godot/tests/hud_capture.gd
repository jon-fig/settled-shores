extends SceneTree
## Manual graphical verification helper (requires a real window):
##   godot --path godot --resolution 1280x720 --script res://tests/hud_capture.gd
##
## Saves clean HUD, debug overlay and inventory screenshots into tests/. These
## images are ignored by git and are not part of the automated suite.

const CLEAN_PATH := "res://tests/hud_check.png"
const DEBUG_PATH := "res://tests/hud_debug_check.png"
const DEV_OVERLAY_PATH := "res://tests/hud_dev_overlay_check.png"
const INVENTORY_PATH := "res://tests/inventory_check.png"
const SETTINGS_PATH := "user://hud_capture_settings.cfg"

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	if DisplayServer.get_name() == "headless":
		printerr("hud_capture requires a windowed Godot run")
		quit(1)
		return
	if FileAccess.file_exists(SETTINGS_PATH):
		DirAccess.remove_absolute(SETTINGS_PATH)
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 60
	var main = preload("res://scenes/main.tscn").instantiate()
	main.settings_path = SETTINGS_PATH
	root.add_child(main)
	await process_frame
	main.start_new_game(2026, false, "small")
	main.world.simulation_paused = true
	await process_frame
	await process_frame

	main.world.clock.set_time(17, 20)
	main.world.update_daylight()
	main.player.apply_saved_transform(main.world.spawn_position, [-0.55, -0.12])
	main.player.survival.needs.satiety = 72.0
	main.player.survival.needs.hydration = 58.0
	main.player.survival.needs.energy = 84.0
	main.player.survival.inventory.add("stone_axe")
	main.player.survival.inventory.equip("stone_axe")
	main.hud.set_interaction_prompt("E — Talk to Ada")
	main.hud.show_notification("Collected Wood log.", 8.0, "success")
	main.hud.show_notification("World saved.", 8.0, "success")
	main.hud.refresh_stats()
	main.hud.set_debug_visible(false)
	for _frame in range(3):
		await process_frame
	await _save(CLEAN_PATH)

	main.hud.set_debug_visible(true)
	for _frame in range(2):
		await process_frame
	await _save(DEBUG_PATH)
	main.hud.set_debug_visible(false)
	main.hud.set_fps_overlay(true)
	main.hud.set_coords_overlay(true)
	for _frame in range(3):
		await process_frame
	await _save(DEV_OVERLAY_PATH)

	# Inventory/crafting view.
	main.player.survival.inventory.add("log", 3)
	main.player.survival.inventory.add("stone", 2)
	main.hud.visible = false
	main.player.set_controls_enabled(false)
	main.player.set_mouse_captured(false)
	main.inventory_ui.open(main.player, main.world)
	main.inventory_ui.select_recipe("stone_axe")
	for _frame in range(3):
		await process_frame
	await _save(INVENTORY_PATH)

	main.inventory_ui.close()
	if FileAccess.file_exists(SETTINGS_PATH):
		DirAccess.remove_absolute(SETTINGS_PATH)
	# The SceneTree frees the session during shutdown; manually freeing it while
	# the renderer still holds its textures causes false leak warnings.
	quit(0)

func _save(path: String) -> void:
	await process_frame
	var image := root.get_texture().get_image()
	var error := image.save_png(path)
	print("HUD_CAPTURE %s %dx%d error=%d" % [path, image.get_width(), image.get_height(), error])
