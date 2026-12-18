extends RefCounted
## Round 6 coverage: world-size presets, draw-distance presets and the chunk
## residency manager.
##
## Worlds are created but never added to the tree, so streaming is stepped
## manually and the assertions stay deterministic in a headless run. Every
## residency assertion also checks that authoritative voxel data survives,
## because rendering distance must never change the world itself.

const GenSettings = preload("res://scripts/world/generation_settings.gd")
const SETTINGS_PATH := "user://round6_test_settings.cfg"

var _world: VoxelWorld

func run(tf: TestFramework) -> void:
	_world_sizes(tf)
	_draw_distance_presets(tf)
	_preparation_bounded(tf)
	_streaming_region(tf)
	_hidden_edits_survive(tf)
	_collision_retained(tf)
	_settings_round_trip(tf)
	if _world != null:
		_world.free()
		_world = null

func _world_sizes(tf: TestFramework) -> void:
	tf.begin_suite("Round 6 world sizes")
	tf.equal(WorldConfig.preset_chunks("small"), Vector2i(4, 4), "small is a 64x64-block island")
	tf.equal(WorldConfig.preset_chunks("medium"), Vector2i(8, 8), "medium is a 128x128-block island")
	tf.equal(WorldConfig.preset_chunks("large"), Vector2i(16, 16), "large is a 256x256-block island")
	tf.equal(WorldConfig.preset_chunks("huge"), Vector2i(32, 32), "huge is a 512x512-block island")
	tf.equal(WorldConfig.DEFAULT_PRESET, "medium", "medium is the default island size")
	var previous := 0
	for key: String in WorldConfig.PRESET_ORDER:
		var dims := WorldConfig.preset_chunks(key)
		var area := dims.x * dims.y
		tf.check(area > previous, "%s is larger than the previous preset" % key)
		previous = area
	tf.equal(WorldConfig.preset_key_for(8, 8), "medium", "a saved 8x8 grid maps back to medium")
	tf.equal(WorldConfig.preset_key_for(12, 12), "custom", "an unsupported grid stays a custom size")
	tf.equal(
		WorldConfig.preset_chunks("nonsense"),
		WorldConfig.preset_chunks(WorldConfig.DEFAULT_PRESET),
		"an unknown preset falls back to the default"
	)

func _draw_distance_presets(tf: TestFramework) -> void:
	tf.begin_suite("Round 6 draw-distance presets")
	tf.equal(DrawDistance.ORDER.size(), 4, "four draw-distance presets are offered")
	var previous_chunks := 0
	for key: String in DrawDistance.ORDER:
		var distance_chunks := DrawDistance.chunks(key)
		tf.check(distance_chunks > previous_chunks, "%s renders farther than the previous preset" % key)
		tf.check(
			DrawDistance.fog_end(key) < DrawDistance.blocks(key),
			"%s fog finishes inside the rendered radius" % key
		)
		tf.check(
			DrawDistance.fog_start(key) > 0.0 and DrawDistance.fog_start(key) < DrawDistance.fog_end(key),
			"%s fog starts before it ends" % key
		)
		previous_chunks = distance_chunks
	tf.equal(DrawDistance.normalized_key("bogus"), DrawDistance.DEFAULT_KEY, "an unknown draw distance falls back")
	tf.equal(DrawDistance.blocks("medium"), 96.0, "medium draw distance is 96 blocks")

func _preparation_bounded(tf: TestFramework) -> void:
	tf.begin_suite("Round 6 bounded preparation")
	var world := _ensure_world()
	world.enable_streaming(true)
	world.set_draw_distance("medium")
	# The initial region is centred on spawn, like a real session.
	world.set_stream_focus(world.spawn_position)
	tf.equal(
		int(world.chunk_streaming_state()["chunks_resident"]),
		0,
		"data-only generation renders no chunk yet"
	)
	tf.equal(int(world.chunk_streaming_state()["chunks_total"]), 64, "every chunk of the world exists as data")
	tf.check(world.begin_preparation(), "streaming preparation starts")
	tf.equal(
		int(world.get_preparation_progress()["total"]),
		25,
		"only the initial 5x5 region is prepared up front"
	)
	while world.is_preparing():
		world.step_preparation(1000000.0)
	tf.equal(
		int(world.chunk_streaming_state()["chunks_resident"]),
		25,
		"prepared chunks are resident and rendered"
	)
	tf.check(
		int(world.chunk_streaming_state()["chunks_resident"]) < 64,
		"the rest of the world is not built before gameplay"
	)

func _streaming_region(tf: TestFramework) -> void:
	tf.begin_suite("Round 6 chunk residency")
	var world := _ensure_world()
	world.enable_streaming(true)
	world.set_draw_distance("medium")
	world.set_stream_focus(Vector3(8.5, 20.0, 8.5))
	_build_all_streaming(world)
	var state := world.chunk_streaming_state()
	tf.equal(
		int(state["chunks_resident"]),
		49,
		"medium radius renders the 7x7 chunks around the focus"
	)
	tf.check(world.is_chunk_resident(Vector2i(0, 0)), "the focus chunk is rendered")
	tf.check(not world.is_chunk_resident(Vector2i(7, 7)), "a chunk beyond the draw distance is not rendered")
	tf.check(
		world.get_chunk(Vector2i(7, 7)).get_max_non_air_y() >= 0,
		"an unrendered chunk keeps its authoritative blocks"
	)
	# Teleporting far outside the world releases every surface but no data.
	world.set_stream_focus(Vector3(700.0, 20.0, 700.0))
	_build_all_streaming(world)
	tf.equal(
		int(world.chunk_streaming_state()["chunks_resident"]),
		0,
		"moving far away releases rendered chunks"
	)
	tf.check(
		world.get_chunk(Vector2i(3, 3)).get_max_non_air_y() >= 0,
		"released chunks keep their authoritative blocks"
	)
	# Fog follows the selected distance so the boundary is never visible.
	world.set_draw_distance("high")
	var environment_node: WorldEnvironment = world.get_node_or_null("Environment")
	tf.check(environment_node != null, "the world owns a scene environment")
	if environment_node != null:
		tf.check(
			is_equal_approx(environment_node.environment.fog_depth_end, DrawDistance.fog_end("high")),
			"scene fog follows the draw distance"
		)
	world.set_draw_distance("medium")

func _hidden_edits_survive(tf: TestFramework) -> void:
	tf.begin_suite("Round 6 edits outside the draw distance")
	var world := _ensure_world()
	world.enable_streaming(true)
	world.set_draw_distance("low")
	world.set_stream_focus(Vector3(8.5, 20.0, 8.5))
	_build_all_streaming(world)
	var hidden := Vector2i(7, 7)
	tf.check(not world.is_chunk_resident(hidden), "the far corner is outside the low draw distance")
	var cell := WorldConfig.chunk_origin(hidden) + Vector3i(8, 20, 8)
	var before := world.get_block(cell)
	var target := Blocks.STONE if before != Blocks.STONE else Blocks.DIRT
	tf.check(world.set_block(cell, target), "editing a hidden chunk succeeds")
	tf.equal(world.get_block(cell), target, "the hidden edit is authoritative immediately")
	tf.check(
		not world.chunk_nodes[hidden].has_visual(),
		"a hidden chunk gains no rendered surface from an edit"
	)
	world.set_draw_distance("medium")
	world.set_stream_focus(Vector3(120.5, 20.0, 120.5))
	_build_all_streaming(world)
	tf.check(world.is_chunk_resident(hidden), "the edited chunk renders when revealed")
	tf.check(world.chunk_nodes[hidden].has_visual(), "the revealed chunk has a mesh")
	tf.equal(world.get_block(cell), target, "the edit survives the reveal")

func _collision_retained(tf: TestFramework) -> void:
	tf.begin_suite("Round 6 collision retention")
	var world := _ensure_world()
	world.enable_streaming(true)
	world.set_draw_distance("medium")
	world.set_stream_focus(Vector3(8.5, 20.0, 8.5))
	_build_all_streaming(world)
	var far := Vector2i(5, 5)
	tf.check(world.is_chunk_resident(far), "a chunk five chunks away is rendered at medium")
	tf.check(world.chunk_nodes[far].has_collision(), "a rendered chunk has collision")
	world.set_draw_distance("low")
	world.step_streaming(1000000.0)
	tf.check(not world.is_chunk_resident(far), "lowering the draw distance releases the far surface")
	tf.check(world.chunk_nodes[far].has_collision(), "collision survives the visual release")
	tf.check(world.is_chunk_resident(Vector2i(0, 0)), "the focus chunk stays rendered")

func _settings_round_trip(tf: TestFramework) -> void:
	tf.begin_suite("Round 6 draw-distance preference")
	var first := GameSettings.new(SETTINGS_PATH, SETTINGS_PATH)
	tf.equal(first.set_draw_distance("nonsense"), "Unknown draw distance.", "an invalid draw distance is rejected")
	tf.equal(first.set_draw_distance("high"), "", "a valid draw distance saves")
	var second := GameSettings.new(SETTINGS_PATH, SETTINGS_PATH)
	tf.equal(second.load_settings(), "", "the settings file reloads")
	tf.equal(second.draw_distance, "high", "the draw distance persists between sessions")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(SETTINGS_PATH))

# --- helpers ---------------------------------------------------------------

func _ensure_world() -> VoxelWorld:
	if _world != null:
		return _world
	var world := VoxelWorld.new()
	world.generation_version = WorldGenerator.NATURAL_VERSION
	world.generation_settings = GenSettings.defaults()
	world.generate(4242, 8, 8, false)
	_world = world
	return world

## Drains the streaming queue. Each step gets a very large budget so the test
## measures residency policy, not frame pacing.
func _build_all_streaming(world: VoxelWorld) -> void:
	for _attempt in range(400):
		if world.step_streaming(1000000.0) == 0:
			return
