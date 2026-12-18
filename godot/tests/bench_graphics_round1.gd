extends SceneTree
## Manual graphical-foundation benchmark (not a pass/fail suite):
##   godot --headless --path godot --script res://tests/bench_graphics_round1.gd
##
## Measures both terrain atlas builds and the terrain mesh build cost for a 4x4
## medium world with the Medium graphics preset. Run it before and after a
## graphical change with the same seed, world size and preset; it reports
## timings only.

const SEED := 2026
const CHUNKS := 4

func _initialize() -> void:
	_run()
	quit(0)

func _run() -> void:
	var started := Time.get_ticks_usec()
	var legacy := TerrainAtlas.build(TerrainAtlas.Tier.LEGACY)
	var legacy_ms := float(Time.get_ticks_usec() - started) / 1000.0
	started = Time.get_ticks_usec()
	var detailed := TerrainAtlas.build(TerrainAtlas.Tier.DETAILED)
	var detailed_ms := float(Time.get_ticks_usec() - started) / 1000.0
	print("[graphics] legacy atlas %dx%d built in %.2f ms (%.0f KiB)" % [
		legacy.get_width(), legacy.get_height(), legacy_ms,
		float(TerrainAtlas.estimated_bytes(TerrainAtlas.Tier.LEGACY)) / 1024.0
	])
	print("[graphics] detailed atlas %dx%d built in %.2f ms (%.0f KiB with mips)" % [
		detailed.get_width(), detailed.get_height(), detailed_ms,
		float(TerrainAtlas.estimated_bytes(TerrainAtlas.Tier.DETAILED)) / 1024.0
	])
	print("[graphics] active atlas %dx%d, tier %d" % [
		Blocks.TERRAIN_ATLAS.get_width(), Blocks.TERRAIN_ATLAS.get_height(), Blocks.TEXTURE_TIER
	])

	var world = load("res://scenes/world.tscn").instantiate()
	root.add_child(world)
	world.generate(SEED, CHUNKS, CHUNKS, false)

	ChunkMesher.warm_up()
	var mesh_started := Time.get_ticks_usec()
	var faces := 0
	var vertices := 0
	for chunk_pos: Vector2i in world.chunks.keys():
		var geometry: Dictionary = ChunkMesher.build_chunk_geometry(world.chunks, chunk_pos)
		faces += int(geometry["face_count"])
		vertices += int(geometry["faces"].size())
	var mesh_ms := float(Time.get_ticks_usec() - mesh_started) / 1000.0
	print("[graphics] %d chunks: %d faces, %d collision vertices, %.1f ms (%.3f ms/chunk)" % [
		world.chunks.size(), faces, vertices, mesh_ms, mesh_ms / float(world.chunks.size())
	])
	world.free()
