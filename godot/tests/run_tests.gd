extends SceneTree
## Headless test runner.
##
## Run with:
##   godot --headless --path godot --script res://tests/run_tests.gd
## Exit code is 0 when every check passes.

const SUITES := [
	preload("res://tests/test_navigation_phase1.gd"),
	preload("res://tests/test_phase2_memory.gd"),
	preload("res://tests/test_water.gd"),
	preload("res://tests/test_water_phase2.gd"),
	preload("res://tests/test_water_phase3.gd"),
	preload("res://tests/test_water_surface.gd"),
	preload("res://tests/test_water_rebuild.gd"),
	preload("res://tests/test_streaming_round1.gd"),
	preload("res://tests/test_streaming_round2.gd"),
	preload("res://tests/test_streaming_round3.gd"),
	preload("res://tests/test_chunk.gd"),
	preload("res://tests/test_world.gd"),
	preload("res://tests/test_mesh.gd"),
	preload("res://tests/test_preparation.gd"),
	preload("res://tests/test_structures.gd"),
	preload("res://tests/test_save.gd"),
	preload("res://tests/test_console.gd"),
	preload("res://tests/test_settings.gd"),
	preload("res://tests/test_user_data_migration.gd"),
	preload("res://tests/test_social.gd"),
	preload("res://tests/test_communication.gd"),
	preload("res://tests/test_milestone12.gd"),
	preload("res://tests/test_milestone2.gd"),
	preload("res://tests/test_survival.gd"),
	preload("res://tests/test_survival_actions.gd"),
	preload("res://tests/test_processing.gd"),
	preload("res://tests/test_cooking_round4.gd"),
	preload("res://tests/test_fire_round3.gd"),
	preload("res://tests/test_settlement_round6.gd"),
	preload("res://tests/test_inventory_slots.gd"),
	preload("res://tests/test_milestone43.gd"),
	preload("res://tests/test_generation_v8.gd"),
	preload("res://tests/test_round6_world_scale.gd"),
	preload("res://tests/test_round7_world.gd"),
	preload("res://tests/test_llm.gd"),
	preload("res://tests/test_developer_tooling.gd"),
	preload("res://tests/test_agriculture.gd"),
	preload("res://tests/test_villager_farming.gd"),
	preload("res://tests/test_farm_regressions.gd"),
	preload("res://tests/test_graphics_round1.gd"),
	preload("res://tests/test_graphics_round2.gd"),
	preload("res://tests/test_natural_tone.gd"),
	preload("res://tests/test_audio.gd"),
]
const SMOKE_TEST := preload("res://tests/smoke_test.gd")

func _initialize() -> void:
	print("=== Settled Shores test suite ===")
	InputActions.setup()

	var tf := TestFramework.new()
	for suite_script: GDScript in SUITES:
		var suite: RefCounted = suite_script.new()
		suite.run(tf)

	# The smoke test needs a running scene tree, so it reports the final result
	# and exits the process.
	var smoke: Node = SMOKE_TEST.new()
	smoke.framework = tf
	root.add_child(smoke)
