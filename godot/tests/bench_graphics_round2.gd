extends SceneTree
## Round 2 graphical benchmark (headless):
##   godot --headless --path godot --script res://tests/bench_graphics_round2.gd
##
## Measures:
## - TerrainAtlas cold + cached build times and VRAM across 16, 64, 128, 256 px tiers
## - ChunkMesher terrain build timing (with macro vertex modulation & rotated UVs)
## - GrassCover instance generation timings & visible counts across Low/Medium/High/Ultra

const SEED := 2026
const CHUNKS := 4

func _initialize() -> void:
	_run()
	quit(0)

func _run() -> void:
	print("=== Round 2 graphics benchmark ===")
	for tier: int in [
		TerrainAtlas.Tier.LEGACY, TerrainAtlas.Tier.DETAILED,
		TerrainAtlas.Tier.HIGH, TerrainAtlas.Tier.ULTRA,
	]:
		var cache_file := TerrainAtlas.cache_path(tier)
		if tier != TerrainAtlas.Tier.LEGACY and FileAccess.file_exists(cache_file):
			DirAccess.remove_absolute(cache_file)
		var t0 := Time.get_ticks_usec()
		var tex := TerrainAtlas.build(tier, true)
		var cold_ms := float(Time.get_ticks_usec() - t0) / 1000.0
		var t1 := Time.get_ticks_usec()
		var _cached := TerrainAtlas.build(tier, true)
		var cached_ms := float(Time.get_ticks_usec() - t1) / 1000.0
		print("[atlas] tier=%d tile=%dpx sheet=%dx%d cold=%.2f ms cached=%.2f ms vram=%.0f KiB" % [
			tier, TerrainAtlas.tile_px(tier), tex.get_width(), tex.get_height(),
			cold_ms, cached_ms, float(TerrainAtlas.estimated_bytes(tier)) / 1024.0,
		])
		if tier != TerrainAtlas.Tier.LEGACY and FileAccess.file_exists(cache_file):
			DirAccess.remove_absolute(cache_file)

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
	print("[mesher] %d chunks: %d faces, %d vertices, %.1f ms (%.3f ms/chunk)" % [
		world.chunks.size(), faces, vertices, mesh_ms, mesh_ms / float(world.chunks.size()),
	])

	GrassCover.warm_up()
	for quality: String in [
		GrassCover.QUALITY_LOW, GrassCover.QUALITY_MEDIUM,
		GrassCover.QUALITY_HIGH, GrassCover.QUALITY_ULTRA,
	]:
		var g_started := Time.get_ticks_usec()
		var instances := 0
		var core := 0
		for chunk_pos: Vector2i in world.chunks.keys():
			var data := GrassCover.build_chunk_data(world.chunks, chunk_pos, quality, world.biome_environment)
			instances += int(data["count"])
			core += int(data["core_count"])
		var g_ms := float(Time.get_ticks_usec() - g_started) / 1000.0
		print("[grass] quality=%s dist=%.0fm instances=%d (core=%d) tris=%d build=%.2f ms (%.3f ms/chunk)" % [
			quality, GrassCover.visibility_distance(quality), instances, core,
			instances * 24, g_ms, g_ms / float(world.chunks.size()),
		])
	world.free()
