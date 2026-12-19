class_name VoxelWorld
extends Node3D
## Authoritative voxel world state and the only writer of block data.
##
## Rendering and collision are derived from this data: set_block()/set_blocks()
## update the chunk, rebuild the affected meshes (plus any neighbouring chunk
## whose border faces changed) and emit signals. Nothing else may mutate chunks.
##
## Public operations are intentionally usable by future AI villagers:
##   get_block(position), set_block(position, block_id), remove_block(position),
##   is_walkable(position), get_world_state(), place_structure(template, origin)

signal block_changed(world_pos: Vector3i, block_id: int)
signal chunk_rebuilt(chunk_pos: Vector2i)
signal structure_placed(template_id: String, origin: Vector3i)

const CHUNK_SIZE := WorldConfig.CHUNK_SIZE
const WORLD_HEIGHT := WorldConfig.WORLD_HEIGHT

var world_seed: int = 0
var biome_environment: Dictionary = {}
var generation_version: int = WorldGenerator.GENERATION_VERSION
## Version 9 natural-world inputs. Empty means the balanced island defaults.
var generation_settings: Dictionary = {}
var chunks_x: int = WorldConfig.DEFAULT_CHUNKS_X
var chunks_z: int = WorldConfig.DEFAULT_CHUNKS_Z
var spawn_position: Vector3 = Vector3(8.5, 30.0, 8.5)

## Vector2i chunk position -> Chunk (data)
var chunks: Dictionary = {}
## Vector2i chunk position -> ChunkNode (rendering + collision)
var chunk_nodes: Dictionary = {}

var _material: StandardMaterial3D = null
var _environment_node: WorldEnvironment = null
var _sun: DirectionalLight3D = null
var _sky_disk: DirectionalLight3D
var _plant_material: ShaderMaterial
var _grass_material: ShaderMaterial
## The developer console can switch to a flat background independently of lighting.
var _enhanced_visuals := true
var _graphics_preset := GameSettings.DEFAULT_GRAPHICS
var _shadows_enabled := true
var villager_material := StandardMaterial3D.new()

## Rolling timings of the most recent block edits (see `edit_stats`).
var edit_profiler := EditProfiler.new()
var clock := SimulationClock.new()
var navigation := NavigationScheduler.new()
var navigation_epoch := 0
var navigation_revision := 0
var beds := BedSites.new()
## Placed processing stations (furnaces). Data is authoritative here; visuals
## follow chunk residency and never hold simulation state.
var stations := ProcessingStations.new()
## Authoritative campfire state remains alive when streamed visuals are culled.
var fire_sources := FireSources.new()
## Cooking state for campfires. Fuel and visuals stay in FireSources.
var campfire_cooking := CampfireCooking.new()
## Authoritative settlement registry. Hearth fire state lives in
## [FireSources]; this registry only records identity and home membership.
var settlements := SettlementRegistry.new()
## Bounded communal resource knowledge, keyed by settlement identity. Membership
## is read from [SettlementRegistry] at use time; this directory stores only
## resource facts.
var settlement_knowledge := SettlementKnowledge.new()
## Placed player boats. Boats move, so they are a small list rather than cells.
var boats: Array[Boat] = []
var _next_boat_id := 1
var simulation_paused := false
## Observation speed is local to this instance and never serialised.
var sim_speed := 1
var last_sim_steps := 1

## Biome-weighted rain schedule. Intervals are dry gaps after rain; durations
## are in simulated minutes (1 day = 1440 minutes).
const RAIN_PROFILES := {
	"tropical": {"min_interval_minutes": 1440.0, "max_interval_minutes": 2880.0, "min_duration_minutes": 180.0, "max_duration_minutes": 360.0},
	"temperate": {"min_interval_minutes": 2880.0, "max_interval_minutes": 4320.0, "min_duration_minutes": 180.0, "max_duration_minutes": 300.0},
	"highland": {"min_interval_minutes": 2880.0, "max_interval_minutes": 4320.0, "min_duration_minutes": 180.0, "max_duration_minutes": 300.0},
	"arid": {"min_interval_minutes": 11520.0, "max_interval_minutes": 14400.0, "min_duration_minutes": 120.0, "max_duration_minutes": 180.0},
}
const RAIN_TINT_COLOR := Color(0.46, 0.52, 0.58)
## Lightweight rain state, driven strictly by simulated minutes. Rain is
## cosmetic and gentle: it restores farmland moisture on the farm update tick.
var is_raining := false
var rain_remaining_minutes := 0.0
var next_rain_minutes := 1440.0
var _weather_rng := RandomNumberGenerator.new()
var _sky_rain := false
var _rain_particles: GPUParticles3D = null
var _rain_particles_camera: Camera3D = null
## Resource blocks explicitly placed by a builder are excluded from NPC jobs.
## Player-built harvestable cells. True means placed for free in creative.
var placed_resources: Dictionary = {}
var _sky_minute := -1
## Terrain atlas tier preference, applied by `_apply_texture_tier()`.
var _texture_quality := GraphicsConfig.TEXTURE_QUALITY_AUTO
var _vegetation_quality := GameSettings.DEFAULT_VEGETATION_QUALITY
var _grass_lod_focus := Vector2(INF, INF)
var _structure_footprint_revision := 0

## Incremental render preparation. Geometry data is built on the main thread in
## bounded slices; no scene-tree or physics work leaves the main thread.
var geometry_revision := 0
var _prep_queue: Array[Vector2i] = []
var _prep_index := 0
var _prep_total := 0
var _prep_revision := 0
var _preparing := false

## Runtime terrain rebuild scheduling. Real gameplay enables this after initial
## preparation; direct unit-test worlds remain synchronous by default. Keys are
## deduplicated so rapid edits rebuild each affected chunk only once with the
## latest authoritative voxel data.
var terrain_jobs := TerrainJobs.new()
var _terrain_collision_cache: Dictionary = {}
var _collision_dirty: Dictionary = {}
var async_terrain := false
var _single_job_terrain_turn := true
var defer_runtime_rebuilds := false
var rebuild_budget_ms := 5.0
var _rebuild_queue: Array[Vector2i] = []
var _rebuild_pending: Dictionary = {}
var _rebuild_vegetation_flags: Dictionary = {}
var _rebuild_max_pending := 0

## Water-only rebuild scheduling. Voxel writes stay immediate; the visible
## surface is coalesced per chunk, built on worker threads from a consistent
## snapshot, and applied on the main thread only while the snapshot still
## matches the world. `defer_water_rebuilds` is enabled in gameplay alongside
## the terrain queue; direct unit-test worlds stay synchronous by default.
var defer_water_rebuilds := false
var water_rebuild_budget_ms := 3.0
var _water_queue: Array[Vector2i] = []
var _water_pending: Dictionary = {}
var _water_jobs: Dictionary = {}
var _water_max_pending := 0
## Workers in flight for one world. A completed job is applied by the step that
## observes it, so this also bounds the finished-result backlog. Once the cap is
## reached the remaining requests stay queued nearest-first.
const WATER_MAX_JOBS := 3
## Requests that arrived while the chunk already had queued or in-flight work.
var water_duplicate_requests := 0
## Completed results dropped because their chunk was no longer rendered.
var water_results_discarded := 0
## Number of completed worker results dropped because the world or a chunk had
## changed since their snapshot was taken.
var water_stale_results := 0
## Bumped whenever the whole world is replaced, so in-flight jobs from an old
## world are never applied to a new one.
var water_generation := 0
## Per-chunk revision of the authoritative bytes. A water job validates both
## its centre chunk and the eight neighbours used for shared corners.
var _chunk_revisions: Dictionary = {}
var _water_applied_revision: Dictionary = {}

## Opt-in main-thread timings (`profile on` in the developer console). Declared
## before `water` so it exists when the simulation is configured.
var profiler := PerfProfiler.new()

var water := WaterSimulation.new()
var farm: Agriculture

# ---------------------------------------------------------------------------
# Draw distance and chunk residency (rendering only)
# ---------------------------------------------------------------------------
## Authoritative voxel data is always resident. These fields only decide which
## chunks also carry a mesh, vegetation, water surface and collision. Streaming
## never regenerates terrain, never changes a save and never touches the block
## data other systems query.
var streaming_enabled := false
var draw_distance := DrawDistance.DEFAULT_KEY
## Point the rendered region follows. Set by the session each frame; spawn is a
## safe default for headless callers that never enable streaming.
var stream_focus := Vector3.ZERO
## Extra points whose chunks need local collision even outside the visual
## radius (for example villagers working beyond the player's view).
var stream_focus_points: Array[Vector3] = []
var stream_budget_ms := 4.0
var _resident: Dictionary = {}
var _collision_held: Dictionary = {}
var _stream_queue: Array[Vector2i] = []
var _stream_pending: Dictionary = {}
var _stream_origin := Vector3(INF, INF, INF)
var _stream_built := 0
var _stream_released := 0
var _stream_collision_built := 0

func _physics_process(delta: float) -> void:
	if streaming_enabled and not _preparing and not simulation_paused:
		step_streaming(stream_budget_ms)
	if defer_runtime_rebuilds and not simulation_paused:
		step_runtime_rebuilds(rebuild_budget_ms)
	if defer_water_rebuilds and not simulation_paused:
		step_water_rebuilds(water_rebuild_budget_ms)
	if sim_speed == 1 and not _preparing and not simulation_paused:
		step_water(delta)
	_step_grass_lod()

func step_water(delta: float) -> void:
	if profiler.enabled:
		var started := Time.get_ticks_usec()
		var ticked := water.advance(delta)
		if ticked:
			profiler.record("water_tick", Time.get_ticks_usec() - started)
			profiler.add_count("water_cells", water.processed)
		profiler.set_gauge("water_pending", water.pending_count())
	else:
		water.advance(delta)

## Records real frame intervals for `profile report`. The profiler is off by
## default, so this is one branch in the unprofiled game.
func _process(delta: float) -> void:
	navigation.advance_frame(Engine.get_process_frames(), simulation_paused or _preparing)
	if not farm.dirty_chunks.is_empty():
		farm.flush_visuals()
	_update_rain_visuals()
	if profiler.enabled:
		profiler.record_frame(int(delta * 1000000.0))

func _ready() -> void:
	# Static face tables are shared by every worker build; initialise them on
	# the main thread before the first task is dispatched.
	WaterMesh.warm_up()
	_ensure_environment()

func contains_water(point: Vector3) -> bool:
	var cell := Vector3i(floori(point.x), floori(point.y), floori(point.z))
	var id := get_block(cell)
	return Blocks.is_water(id) and point.y < float(cell.y) + WaterMesh.height(id)

## Surface height of the water block under a point, or -INF when dry.
func water_surface(point: Vector3) -> float:
	var cell := Vector3i(floori(point.x), floori(point.y), floori(point.z))
	for probe in range(0, 4):
		var search := cell - Vector3i(0, probe, 0)
		var id := get_block(search)
		if Blocks.is_water(id):
			return float(search.y) + WaterMesh.height(id)
		if Blocks.is_solid(id):
			return -INF
	return -INF

# ---------------------------------------------------------------------------
# Boats
# ---------------------------------------------------------------------------

## Places a boat item into a validated water cell. Returns false without
## changing anything when the placement is invalid.
func place_boat(cell: Vector3i, heading: float) -> bool:
	var check := Boat.can_place_at(self, cell)
	if not check["ok"]:
		return false
	var water_cell := cell + Vector3i.DOWN
	var surface := float(water_cell.y) + WaterMesh.height(get_block(water_cell))
	var origin := Vector3(float(cell.x) + 0.5, surface - Boat.DRAFT, float(cell.z) + 0.5)
	return spawn_boat_at(origin, heading, "") != null

func spawn_boat_at(origin: Vector3, heading: float, boat_id := "") -> Boat:
	if not is_inside(Vector3i(floori(origin.x), floori(origin.y), floori(origin.z))):
		return null
	var id := boat_id.strip_edges()
	if id == "" or get_boat(id) != null:
		id = _allocate_boat_id()
	var boat := Boat.new()
	boat.setup(self, id)
	add_child(boat)
	boat.position = origin
	boat.heading = heading
	boat.rotation.y = heading
	boats.append(boat)
	return boat

func _allocate_boat_id() -> String:
	while get_boat("boat_%d" % _next_boat_id) != null:
		_next_boat_id += 1
	var id := "boat_%d" % _next_boat_id
	_next_boat_id += 1
	return id

func get_boat(boat_id: String) -> Boat:
	for boat: Boat in boats:
		if is_instance_valid(boat) and boat.boat_id == boat_id:
			return boat
	return null

## Nearest boat whose hull is within [param radius] horizontally of a cell.
func boat_near(cell: Vector3i, radius: float) -> Boat:
	var best: Boat = null
	var best_distance := radius
	for boat: Boat in boats:
		if not is_instance_valid(boat):
			continue
		var distance := Vector2(boat.position.x - (float(cell.x) + 0.5), boat.position.z - (float(cell.z) + 0.5)).length()
		if distance <= best_distance:
			best_distance = distance
			best = boat
	return best

## Boats under the aim ray, nearest first. Used by boarding and recovery.
func aimed_boat(origin: Vector3, direction: Vector3, reach: float) -> Boat:
	if boats.is_empty() or direction.length_squared() < 0.000001:
		return null
	var end := origin + direction.normalized() * reach
	var best: Boat = null
	var best_distance := INF
	for boat: Boat in boats:
		if not is_instance_valid(boat):
			continue
		var hit: Variant = boat.bounds().intersects_segment(origin, end)
		if hit == null:
			continue
		var distance := origin.distance_to(hit)
		if distance < best_distance:
			best_distance = distance
			best = boat
	return best

## Removes an unoccupied boat and leaves it as a ground item for recovery.
## Returns false (and keeps the boat) when it is occupied or there is no room.
func remove_boat(boat: Boat) -> bool:
	if boat == null or not is_instance_valid(boat) or boat.occupied_by != null:
		return false
	var cell := Vector3i(floori(boat.position.x), floori(boat.position.y), floori(boat.position.z))
	var landing := drop_landing(cell, "boat")
	if not drops.has(landing) and drops.size() >= DROP_LIMIT:
		return false
	boats.erase(boat)
	spawn_drop(landing, "boat")
	if boat.is_inside_tree():
		boat.queue_free()
	else:
		boat.free()
	return true

func _clear_boats() -> void:
	for boat: Boat in boats:
		if boat != null and is_instance_valid(boat):
			if boat.is_inside_tree():
				boat.queue_free()
			else:
				boat.free()
	boats.clear()
	_next_boat_id = 1

func _init() -> void:
	block_changed.connect(_navigation_changed)
	farm = Agriculture.new(self)
	water.configure(get_block, is_inside, _apply_water_edits)
	# Worker builds share these static tables, so initialise them on whichever
	# thread creates the world (unit-test worlds never enter the scene tree).
	WaterMesh.warm_up()

func _apply_water_edits(edits: Array) -> void:
	# One protected cell must not reject an entire independent flow batch. Beds
	# stay dry; ground items float in water instead of holding open dry pockets.
	var allowed: Array = []
	for edit: Dictionary in edits:
		var cell: Vector3i = edit.position
		if beds.footprint.has(cell) or beds.footprint.has(cell - Vector3i.UP) or beds.footprint.has(cell + Vector3i.UP):
			continue
		allowed.append(edit)
	if not allowed.is_empty():
		set_blocks(allowed)

# ---------------------------------------------------------------------------
# Setup
# ---------------------------------------------------------------------------

func _ensure_environment() -> void:
	if _material == null:
		_material = StandardMaterial3D.new()
		_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_material.vertex_color_use_as_albedo = true
		_material.albedo_texture = Blocks.TERRAIN_ATLAS
		# Trilinear sampling stabilizes the detailed atlas on oblique ground views.
		# Nearest mip levels produced moving rows even with shadows disabled.
		_material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
		_material.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
		# Double-sided: internal faces are already culled by the mesher, and
		# disabling back-face culling removes hairline sky slivers where a top
		# face meets a side face at block corners on some rasterizers.
		_material.cull_mode = BaseMaterial3D.CULL_DISABLED
		_plant_material = ShaderMaterial.new()
		_plant_material.shader = preload("res://scripts/world/plant_breeze.gdshader")
		_plant_material.set_shader_parameter("atlas", Vegetation.PLANTS)
		_grass_material = GrassCover.create_material()
		villager_material.vertex_color_use_as_albedo = true
		villager_material.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
		villager_material.cull_mode = BaseMaterial3D.CULL_DISABLED

	if _environment_node == null:
		var environment := Environment.new()
		environment.background_mode = Environment.BG_COLOR
		environment.background_color = Color(0.53, 0.71, 0.92)
		environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
		environment.ambient_light_color = Color(0.62, 0.70, 0.80)
		environment.ambient_light_sky_contribution = 0.0
		environment.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
		# A gentle filmic curve restores contrast without crushing shaded voxel
		# faces. The old linear output made sun and ambient contributions nearly
		# indistinguishable on the pale grass atlas.
		environment.tonemap_mode = Environment.TONE_MAPPER_FILMIC
		environment.tonemap_exposure = GraphicsConfig.TONEMAP_EXPOSURE
		_environment_node = WorldEnvironment.new()
		_environment_node.name = "Environment"
		_environment_node.environment = environment
		add_child(_environment_node)

		_sun = DirectionalLight3D.new()
		_sun.name = "Sun"
		_sun.sky_mode = DirectionalLight3D.SKY_MODE_LIGHT_ONLY
		_sun.directional_shadow_split_1 = 0.5
		_sun.directional_shadow_fade_start = 0.7
		# Round 4 carried a very large bias (0.25) and normal bias (1.8). They
		# removed acne at the cost of every contact shadow: tree and terrain
		# shadows were pushed off their casters and effectively invisible. Values
		# this size only need to cover the 34-64 m directional range.
		# Compatibility shadow maps show horizontal acne bands on bright vertical
		# sand faces at the close camera distance. A modest increase removes the
		# self-shadow pattern while retaining attached tree contact shadows.
		_sun.shadow_bias = 0.06
		_sun.shadow_normal_bias = 0.9
		add_child(_sun)
		# ProceduralSkyMaterial uses light energy for the disk. Keep the disk
		# independent so dim twilight lighting cannot darken it below the sky.
		_sky_disk = DirectionalLight3D.new()
		_sky_disk.name = "SkySunDisk"
		_sky_disk.sky_mode = DirectionalLight3D.SKY_MODE_SKY_ONLY
		_sky_disk.light_energy = 1.25
		add_child(_sky_disk)
		apply_graphics(_graphics_preset, _shadows_enabled, effect_preferences, _texture_quality, _vegetation_quality)
		apply_fog_range()

	_apply_visuals()

var _cloud_texture: NoiseTexture2D
var _ao := true
var _ao_revision := 0
## Current solar elevation in [-1, 1]; unshaded surfaces use it to stay
## consistent with the lit terrain without sampling the sun again.
var _sun_elevation := 0.0
var effect_preferences := {}

func apply_graphics(
	preset: String,
	shadows: bool,
	effects := {},
	texture_quality := "auto",
	vegetation_quality := "auto"
) -> void:
	var previous_ao := _ao
	var previous_grass := _effective_grass_quality()
	var unlit := preset in ["minimum", "low"]
	_ao = not unlit and effects.get("ao", true)
	_graphics_preset = preset
	effect_preferences = effects.duplicate()
	_shadows_enabled = shadows
	_vegetation_quality = vegetation_quality
	_apply_texture_tier(texture_quality)
	var next_grass := _effective_grass_quality()
	if _grass_material != null:
		_grass_material.set_shader_parameter("max_distance", GrassCover.visibility_distance(next_grass))
	if previous_grass != next_grass and not _resident.is_empty():
		_refresh_resident_grass()
	if _sun == null:
		return
	if previous_ao != _ao:
		_ao_revision += 1
		_refresh_ao(_ao_revision)
	var split_shadows := preset in ["high", "ultra"]
	_sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS if split_shadows else DirectionalLight3D.SHADOW_ORTHOGONAL
	_sun.directional_shadow_blend_splits = split_shadows
	if preset == "ultra":
		_sun.directional_shadow_max_distance = GraphicsConfig.SHADOW_DISTANCE_ULTRA
	elif preset == "high":
		_sun.directional_shadow_max_distance = GraphicsConfig.SHADOW_DISTANCE_HIGH
	else:
		_sun.directional_shadow_max_distance = GraphicsConfig.SHADOW_DISTANCE_MEDIUM
	var shading := BaseMaterial3D.SHADING_MODE_UNSHADED if unlit else BaseMaterial3D.SHADING_MODE_PER_PIXEL
	_material.shading_mode = shading
	villager_material.shading_mode = shading
	_sky_minute = -1
	update_daylight()
	_update_grass_lods(true)

## Terrain texture resolution follows the stored preference, or the preset when
## the preference is auto. A tier change rebuilds one shared atlas and refreshes
## visible UVs; voxel data, collision and decorations are untouched.
func _apply_texture_tier(texture_quality: String) -> void:
	_texture_quality = texture_quality
	var tier := GraphicsConfig.texture_tier(texture_quality, _graphics_preset)
	if _material != null and Blocks.TEXTURE_TIER == tier:
		return
	if not Blocks.set_texture_tier(tier):
		return
	# Padding scales with the tile, so a tile covers the same fraction of the
	# atlas at every tier and normalised UVs are tier-invariant. Only the one
	# shared texture binding changes: no chunk mesh is rebuilt on a preset swap.
	if _material != null:
		_material.albedo_texture = Blocks.TERRAIN_ATLAS

## Refresh visible surfaces one chunk per frame. Physics shapes and decorations
## stay valid because changing AO only changes coplanar triangles and colors.
func _refresh_ao(revision: int) -> void:
	for pos: Vector2i in chunk_nodes.keys():
		if revision != _ao_revision:
			return
		var node: ChunkNode = chunk_nodes.get(pos)
		if node and node.mesh_instance.mesh:
			if async_terrain:
				terrain_jobs.request(pos)
				continue
			node.mesh_instance.mesh = ChunkMesher.build_chunk_geometry(chunks, pos, false, _ao).mesh
			if is_inside_tree():
				await get_tree().process_frame

## Toggles the optional sky/sun treatment. Everything gameplay-related is
## unaffected; only the environment background and sun visibility change.
func set_enhanced_visuals(enabled: bool) -> void:
	_enhanced_visuals = enabled
	_ensure_environment()

func get_enhanced_visuals() -> bool:
	return _enhanced_visuals

func _apply_visuals() -> void:
	if _environment_node == null or _environment_node.environment == null:
		return
	var environment := _environment_node.environment
	if _enhanced_visuals:
		var sky_material := ProceduralSkyMaterial.new()
		sky_material.sky_top_color = Color(0.25, 0.45, 0.78)
		sky_material.sky_horizon_color = Color(0.71, 0.83, 0.94)
		sky_material.sky_curve = 0.12
		sky_material.ground_bottom_color = Color(0.28, 0.40, 0.28)
		sky_material.ground_horizon_color = Color(0.56, 0.68, 0.60)
		sky_material.sun_angle_max = 12.0
		sky_material.sun_curve = 0.1
		var sky := Sky.new()
		sky.sky_material = sky_material
		environment.sky = sky
		environment.background_mode = Environment.BG_SKY
	else:
		environment.sky = null
		environment.background_mode = Environment.BG_COLOR
		environment.background_color = Color(0.53, 0.71, 0.92)
	_sky_minute = -1
	update_daylight()

## Returns the biome name used to weight rain frequency and duration.
func weather_biome() -> String:
	for source: Variant in [generation_settings, biome_environment]:
		if not source is Dictionary:
			continue
		var data: Dictionary = source
		for key: String in ["custom_base", "weather_biome", "biome", "preset"]:
			var explicit := String(data.get(key, ""))
			if RAIN_PROFILES.has(explicit):
				return explicit
	var allowed_raw: Variant = generation_settings.get("allowed_biomes", [])
	if allowed_raw is Array:
		var allowed: Array = allowed_raw
		if allowed.size() == 1 and String(allowed[0]) == "desert":
			return "arid"
		if allowed.has("snowy_highlands"):
			return "highland"
		if allowed.size() == 2 and allowed.has("plains") and allowed.has("temperate_forest"):
			return "tropical"
	var env_settings: Variant = biome_environment.get("settings", {})
	if env_settings is Dictionary:
		var env_allowed: Variant = (env_settings as Dictionary).get("allowed_biomes", [])
		if env_allowed is Array:
			var list: Array = env_allowed
			if list.size() == 1 and String(list[0]) == "desert":
				return "arid"
			if list.has("snowy_highlands"):
				return "highland"
			if list.size() == 2 and list.has("plains") and list.has("temperate_forest"):
				return "tropical"
	return "temperate"

static func rain_profile(biome: String) -> Dictionary:
	return RAIN_PROFILES.get(biome, RAIN_PROFILES["temperate"])

func _weather_reset() -> void:
	is_raining = false
	rain_remaining_minutes = 0.0
	_weather_rng.seed = (world_seed * 1103515245 + 12345) & 0x7FFFFFFF
	var profile := rain_profile(weather_biome())
	next_rain_minutes = _weather_rng.randf_range(
		float(profile["min_interval_minutes"]), float(profile["max_interval_minutes"])
	)

## Advances rain by simulated minutes only. Paused callers do not advance the
## world clock, so weather pauses with it; sim_speed repeats the same step.
func advance_weather(minutes: float) -> void:
	if not is_finite(minutes) or minutes <= 0.0:
		return
	var remaining := minutes
	var changed := false
	var guard := 0
	while remaining > 0.0 and guard < 4096:
		guard += 1
		if is_raining:
			if rain_remaining_minutes <= remaining:
				remaining -= maxf(rain_remaining_minutes, 0.0)
				is_raining = false
				rain_remaining_minutes = 0.0
				_schedule_next_rain()
				changed = true
			else:
				rain_remaining_minutes -= remaining
				remaining = 0.0
		else:
			if next_rain_minutes <= remaining:
				remaining -= maxf(next_rain_minutes, 0.0)
				_start_rain()
				changed = true
			else:
				next_rain_minutes -= remaining
				remaining = 0.0
	if changed:
		update_daylight()
		if not is_raining:
			_detach_rain_particles()

func _start_rain() -> void:
	var profile := rain_profile(weather_biome())
	is_raining = true
	rain_remaining_minutes = _weather_rng.randf_range(
		float(profile["min_duration_minutes"]), float(profile["max_duration_minutes"])
	)
	next_rain_minutes = 0.0
	update_daylight()
	_update_rain_visuals()

## Developer/test override. Rain timing remains in simulated minutes; the
## ambience controller observes the state on its next normal audio update.
func set_raining(enabled: bool) -> void:
	if is_raining == enabled:
		_update_rain_visuals()
		return
	if enabled:
		_start_rain()
	else:
		is_raining = false
		rain_remaining_minutes = 0.0
		_schedule_next_rain()
		update_daylight()
		_detach_rain_particles()

func _schedule_next_rain() -> void:
	var profile := rain_profile(weather_biome())
	next_rain_minutes = _weather_rng.randf_range(
		float(profile["min_interval_minutes"]), float(profile["max_interval_minutes"])
	)

func _restore_weather(raw: Variant) -> void:
	if not raw is Dictionary:
		if not is_raining and next_rain_minutes <= 0.0:
			_schedule_next_rain()
		return
	var data: Dictionary = raw
	var raining_value: Variant = data.get("is_raining", false)
	var remaining_value: Variant = data.get("rain_remaining_minutes", 0.0)
	var next_value: Variant = data.get("next_rain_minutes", 0.0)
	var valid_remaining: bool = (remaining_value is int or remaining_value is float) and is_finite(float(remaining_value)) and float(remaining_value) > 0.0
	var valid_next: bool = (next_value is int or next_value is float) and is_finite(float(next_value)) and float(next_value) > 0.0
	if raining_value is bool and bool(raining_value) and valid_remaining:
		is_raining = true
		rain_remaining_minutes = float(remaining_value)
		next_rain_minutes = 0.0
	else:
		is_raining = false
		rain_remaining_minutes = 0.0
		if valid_next:
			next_rain_minutes = float(next_value)
		else:
			_schedule_next_rain()

static func _rain_tint(color: Color) -> Color:
	return color.lerp(RAIN_TINT_COLOR, 0.42)

static func _desaturate(color: Color, amount: float) -> Color:
	var gray := color.get_luminance()
	return color.lerp(Color(gray, gray, gray, color.a), clampf(amount, 0.0, 1.0))

func _update_rain_visuals() -> void:
	if not is_raining or DisplayServer.get_name() == "headless" or not is_inside_tree():
		_detach_rain_particles()
		return
	var camera := get_viewport().get_camera_3d()
	if camera == null or not is_instance_valid(camera):
		_detach_rain_particles()
		return
	_ensure_rain_particles(camera)

func _ensure_rain_particles(camera: Camera3D) -> void:
	if _rain_particles != null and is_instance_valid(_rain_particles) and _rain_particles_camera == camera:
		_rain_particles.emitting = true
		return
	_detach_rain_particles()
	var particles := GPUParticles3D.new()
	particles.name = "RainParticles"
	var particle_process := ParticleProcessMaterial.new()
	particle_process.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	particle_process.emission_box_extents = Vector3(9.0, 6.0, 9.0)
	particle_process.direction = Vector3(0.0, -1.0, 0.0)
	particle_process.spread = 4.0
	particle_process.gravity = Vector3(0.0, -16.0, 0.0)
	particle_process.initial_velocity_min = 16.0
	particle_process.initial_velocity_max = 22.0
	particle_process.scale_min = 0.55
	particle_process.scale_max = 1.0
	particles.process_material = particle_process
	var mesh := QuadMesh.new()
	mesh.size = Vector2(0.025, 0.34)
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.albedo_color = Color(0.72, 0.82, 0.92, 0.42)
	material.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	mesh.material = material
	particles.draw_pass_1 = mesh
	particles.amount = 70 if _graphics_preset in ["minimum", "low"] else 120
	particles.lifetime = 0.78
	particles.preprocess = 0.78
	particles.local_coords = false
	particles.visibility_aabb = AABB(Vector3(-12.0, -10.0, -12.0), Vector3(24.0, 20.0, 24.0))
	particles.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	particles.emitting = true
	camera.add_child(particles)
	particles.position = Vector3.ZERO
	_rain_particles = particles
	_rain_particles_camera = camera

func _detach_rain_particles() -> void:
	if _rain_particles != null and is_instance_valid(_rain_particles):
		_rain_particles.emitting = false
		var parent := _rain_particles.get_parent()
		if parent != null:
			parent.remove_child(_rain_particles)
		if _rain_particles.is_inside_tree():
			_rain_particles.queue_free()
		else:
			_rain_particles.free()
	_rain_particles = null
	_rain_particles_camera = null

func update_daylight() -> void:
	var bucket := floori(clock.minute_of_day())
	var raining := is_raining
	if (bucket == _sky_minute and raining == _sky_rain) or _environment_node == null:
		return
	_sky_minute = bucket
	_sky_rain = raining
	var phase := TAU * (bucket / 1440.0 - 0.25)
	# Capped solar arc (see SUN_PEAK_ELEVATION_DEGREES). The lighting scalar and
	# the light direction both come from this pitch, so the visible sun, the sky
	# disk and the shaded faces never disagree about where the sun is.
	var peak := deg_to_rad(GraphicsConfig.SUN_PEAK_ELEVATION_DEGREES)
	var elevation := clampf(sin(phase), -1.0, 1.0) * sin(peak)
	var pitch := asin(elevation)
	_sun_elevation = elevation
	var light := smoothstep(-0.20, 0.44, elevation)
	var direct := smoothstep(0.0, 0.52, elevation)
	var twilight := light * (1.0 - direct)
	var lit := not (_graphics_preset in ["minimum", "low"])
	var horizon := Color(0.14, 0.18, 0.31).lerp(Color(0.71, 0.83, 0.94), light)
	if raining:
		horizon = _rain_tint(horizon)
	var env := _environment_node.environment
	env.background_color = horizon
	if lit:
		# Cool fill in shade, warm at twilight, and much weaker than the sun at
		# midday so voxel faces keep their own light/dark structure.
		env.ambient_light_color = GraphicsConfig.AMBIENT_SHADE_COLOR.lerp(
			GraphicsConfig.AMBIENT_DAY_COLOR, light
		).lerp(GraphicsConfig.AMBIENT_TWILIGHT_COLOR, twilight * 0.55)
		env.ambient_light_energy = lerpf(
			GraphicsConfig.AMBIENT_NIGHT_ENERGY,
			GraphicsConfig.AMBIENT_MIDDAY_ENERGY,
			light
		)
	else:
		# Low keeps the flat single-pass look but still gets a moonlit floor,
		# so night terrain silhouettes stay readable.
		env.ambient_light_color = GraphicsConfig.AMBIENT_NIGHT_COLOR.lerp(
			GraphicsConfig.AMBIENT_DAY_COLOR.darkened(0.10), light
		)
		env.ambient_light_energy = lerpf(0.46, 0.72, light)
	if raining:
		env.ambient_light_color = _desaturate(env.ambient_light_color, 0.28).darkened(0.14)
		env.ambient_light_energy *= 0.90
	if env.sky != null:
		if lit:
			var atmosphere := env.sky.sky_material as ShaderMaterial
			if atmosphere == null:
				atmosphere = ShaderMaterial.new()
				atmosphere.shader = preload("res://scripts/world/atmosphere.gdshader")
				if _cloud_texture == null:
					var noise := FastNoiseLite.new()
					noise.frequency = 0.027
					noise.fractal_octaves = 3
					_cloud_texture = NoiseTexture2D.new()
					_cloud_texture.width = 256
					_cloud_texture.height = 256
					_cloud_texture.seamless = true
					_cloud_texture.noise = noise
				atmosphere.set_shader_parameter("cloud_texture", _cloud_texture)
				env.sky.sky_material = atmosphere
			horizon = horizon.lerp(Color("#e6ac92"), twilight * 0.85)
			if raining:
				horizon = _rain_tint(horizon)
			atmosphere.set_shader_parameter("horizon", horizon)
			var zenith := Color("#17233d").lerp(Color("#3f86c4"), light)
			if raining:
				zenith = zenith.lerp(RAIN_TINT_COLOR, 0.35)
			atmosphere.set_shader_parameter("zenith", zenith)
			var clouds_enabled: bool = effect_preferences.get("clouds", true)
			atmosphere.set_shader_parameter("cloud_cover", (0.52 if raining else 0.38) if clouds_enabled else -1.0)
			atmosphere.set_shader_parameter("daylight", light)
			atmosphere.set_shader_parameter("sun_direction", Basis.from_euler(Vector3(-pitch, deg_to_rad(38.0), 0.0)).z)
		else:
			var sky := env.sky.sky_material as ProceduralSkyMaterial
			if sky == null:
				sky = ProceduralSkyMaterial.new()
				sky.sky_curve = 0.12
				sky.sun_angle_max = 12.0
				sky.sun_curve = 0.1
				sky.ground_bottom_color = Color(0.28, 0.40, 0.28)
				env.sky.sky_material = sky
			var top_color := Color(0.025, 0.04, 0.10).lerp(Color(0.25, 0.45, 0.78), light)
			if raining:
				top_color = _rain_tint(top_color)
			sky.sky_top_color = top_color
			sky.sky_horizon_color = horizon
			sky.ground_horizon_color = horizon
	env.fog_enabled = lit and effect_preferences.get("fog", true)
	var fog_density := GraphicsConfig.FOG_DENSITY_MEDIUM
	if _graphics_preset == "high":
		fog_density = GraphicsConfig.FOG_DENSITY_HIGH
	elif _graphics_preset == "ultra":
		fog_density = GraphicsConfig.FOG_DENSITY_ULTRA
	env.fog_density = lerpf(GraphicsConfig.FOG_DENSITY_NIGHT, fog_density, light)
	if raining:
		env.fog_density *= 1.35
	# Depth fog is what actually hides the edge of the rendered region, so it
	# follows the selected draw distance instead of a fixed distance.
	env.fog_mode = Environment.FOG_MODE_DEPTH
	env.fog_depth_begin = DrawDistance.fog_start(draw_distance)
	env.fog_depth_end = DrawDistance.fog_end(draw_distance)
	env.fog_depth_curve = 1.0
	env.fog_light_color = horizon.lerp(GraphicsConfig.FOG_DAY_COLOR, light * 0.35)
	if raining:
		env.fog_light_color = _desaturate(_rain_tint(env.fog_light_color), 0.20)
	env.fog_sky_affect = 0.0
	_sky_disk.rotation = Vector3(-pitch, deg_to_rad(38.0), 0.0)
	_sky_disk.visible = _enhanced_visuals and elevation > -0.04
	_sky_disk.light_color = Color("#ffc382").lerp(Color("#fff2ce"), light)
	_sun.rotation = _sky_disk.rotation
	if not lit and elevation < -0.04:
		_sky_disk.rotation.x += PI
		_sky_disk.visible = _enhanced_visuals
		_sky_disk.light_color = Color("#b7cbe4")
	_sun.visible = lit and elevation > 0.0
	_sun.light_color = Color("#ffb87e").lerp(Color("#fff3dc"), direct)
	_sun.light_energy = lerpf(GraphicsConfig.SUN_SUNSET_ENERGY, GraphicsConfig.SUN_MIDDAY_ENERGY, direct)

	_sun.shadow_enabled = lit and _shadows_enabled and elevation > 0.10
	_sun.shadow_opacity = GraphicsConfig.SUN_SHADOW_OPACITY * smoothstep(0.10, 0.32, elevation)

	_material.albedo_color = Color.WHITE if lit else Color(0.52, 0.56, 0.68).lerp(Color.WHITE, light)
	# Sun and ambient contributions, shared by every unshaded surface below.
	# Lit presets take the scene values; unlit presets (minimum/low) keep the
	# original single-pass albedo modulation.
	var sun_contrib := Color.BLACK
	if lit and _sun.visible:
		sun_contrib = _sun.light_color * (_sun.light_energy * maxf(elevation, 0.0))
	var ambient_contrib: Color = env.ambient_light_color * env.ambient_light_energy if lit else _material.albedo_color
	_plant_material.set_shader_parameter("wind_strength", GraphicsConfig.WIND_GRASS if lit and effect_preferences.get("wind", true) else 0.0)
	# Plants are vertical cards, so they read like a shaded terrain face: about
	# two thirds of the direct term, never fully black at night.
	_plant_material.set_shader_parameter("tint", (ambient_contrib + sun_contrib * 0.62).clamp(
		Color(0.20, 0.22, 0.28), Color.WHITE))
	if _grass_material != null:
		var grass_wind := 0.0
		if _graphics_preset != "minimum" and effect_preferences.get("wind", true):
			grass_wind = GraphicsConfig.WIND_GRASS if lit else GraphicsConfig.WIND_GRASS * 0.65
		_grass_material.set_shader_parameter("wind_strength", grass_wind)
		_grass_material.set_shader_parameter("ambient_light", ambient_contrib)
		_grass_material.set_shader_parameter("sun_light", sun_contrib)
		# Local basis, not global: tests and generators create worlds outside the
		# tree, where global transforms are unavailable. The sun has no parent
		# transform, so its local basis is its world basis.
		_grass_material.set_shader_parameter("sun_direction",
			_sun.transform.basis.z.normalized() if _sun.visible else Vector3.UP)
		_grass_material.set_shader_parameter("max_distance", GrassCover.visibility_distance(_effective_grass_quality()))
	var water_fog := env.fog_light_color
	for node: ChunkNode in chunk_nodes.values():
		var material := node.water_instance.material_override as ShaderMaterial
		if material != null:
			material.set_shader_parameter("fog_color", water_fog)
			material.set_shader_parameter("animation", GraphicsConfig.WATER_ANIMATION if effect_preferences.get("water", true) else 0.0)
			material.set_shader_parameter("world_size", Vector2(chunks_x * CHUNK_SIZE, chunks_z * CHUNK_SIZE)
				if WorldGenerator.is_natural_version(generation_version) else Vector2.ZERO)
			material.set_shader_parameter("coastal_fade", GraphicsConfig.COASTAL_WATER_FADE)
	if _ocean_material != null:
		_ocean_material.set_shader_parameter("horizon_color", water_fog.lerp(GraphicsConfig.OCEAN_HORIZON, 0.55))
		_ocean_material.set_shader_parameter("animation", 1.0 if effect_preferences.get("water", true) else 0.0)
		_ocean_material.set_shader_parameter("daylight", light)

## Light multiplier for unshaded first-person props. The viewmodel shares the
## world's ambient fill and most of the direct sun, so a tool is bright in
## daylight, dimmer in shade, and readable but never glowing at night.
func held_item_light() -> Color:
	if _environment_node == null or _environment_node.environment == null or _material == null:
		return Color.WHITE
	if _graphics_preset in ["minimum", "low"]:
		return _material.albedo_color
	var environment := _environment_node.environment
	var direct := Color.BLACK
	if _sun != null and _sun.visible:
		direct = _sun.light_color * (_sun.light_energy * maxf(_sun_elevation, 0.0) * GraphicsConfig.HELD_LIGHT_SUN)
	var floor_value := GraphicsConfig.HELD_LIGHT_FLOOR
	var fill: Color = environment.ambient_light_color * environment.ambient_light_energy + direct
	return fill.clamp(Color(floor_value, floor_value, floor_value * 1.12), Color.WHITE)

func spring_cell() -> Vector3i:
	return Vector3i(chunks_x * CHUNK_SIZE / 2 + 4, WorldGenerator.SPAWN_LEVEL, chunks_z * CHUNK_SIZE / 2 - 4)

## One water tile ringed by exposed stone on the village plateau. On migration
## only grass with open air or a plant above is eligible for replacement.
func establish_spring() -> void:
	var center := spring_cell()
	var edits := []
	for offset: Vector3i in [Vector3i.ZERO, Vector3i.LEFT, Vector3i.RIGHT, Vector3i.FORWARD, Vector3i.BACK]:
		var cell := center + offset
		var above := get_block(cell + Vector3i.UP)
		if get_block(cell) != Blocks.GRASS or not Blocks.is_passable(above):
			continue
		if above != Blocks.AIR:
			edits.append({"position": cell + Vector3i.UP, "block": Blocks.AIR})
		edits.append({"position": cell, "block": Blocks.SPRING if offset == Vector3i.ZERO else Blocks.STONE})
	if not edits.is_empty():
		set_blocks(edits)

## Generates (or regenerates) the whole world from a seed.
## [param p_rebuild] is false only for save loading, which replaces chunk data
## first and then rebuilds everything once instead of twice.
func generate(
	p_seed: int,
	p_chunks_x := WorldConfig.DEFAULT_CHUNKS_X,
	p_chunks_z := WorldConfig.DEFAULT_CHUNKS_Z,
	p_rebuild := true
) -> void:
	_ensure_environment()
	cancel_preparation()
	geometry_revision += 1
	clear()
	world_seed = p_seed
	chunks_x = maxi(1, p_chunks_x)
	chunks_z = maxi(1, p_chunks_z)

	for cx in range(chunks_x):
		for cz in range(chunks_z):
			var chunk_pos := Vector2i(cx, cz)
			chunks[chunk_pos] = Chunk.new(chunk_pos)

	spawn_position = WorldGenerator.generate(
		chunks, world_seed, chunks_x, chunks_z, generation_version, generation_settings
	)
	biome_environment = WorldGenerator.last_environment.duplicate(true)
	_weather_reset()

	# Terrain generation is not a player edit: chunks start unmodified so saves
	# only contain real edits.
	for chunk: Chunk in chunks.values():
		chunk.modified = false

	_create_chunk_nodes()
	if streaming_enabled:
		# A fresh world is entered at its spawn; the session may move the focus
		# afterwards (save loading restores the player position).
		stream_focus = spawn_position
		_stream_origin = Vector3(INF, INF, INF)
	apply_fog_range()
	if p_rebuild:
		rebuild_all()

const DROP_LIMIT := 256
var drops := {}
const PickupArt := preload("res://scripts/player/tool_model.gd")

func drop_landing(cell: Vector3i, item: String) -> Vector3i:
	while cell.y > 0 and get_block(cell + Vector3i.DOWN) == Blocks.AIR:
		var below := cell + Vector3i.DOWN
		if beds.footprint.has(below) or stations.footprint.has(below) or fire_sources.footprint.has(below):
			break
		if drops.has(below):
			var pile: Node = drops[below]
			if pile.get_meta("item") == item and pile.get_meta("count") < Items.DEFINITIONS[item].stack:
				return below
			break
		cell = below
	return cell

func spawn_drop(cell: Vector3i, id: String, count := 1) -> void:
	if drops.has(cell):
		var existing: Node = drops[cell]
		existing.set_meta("count", int(existing.get_meta("count")) + count)
		return
	var node := Sprite3D.new()
	node.texture = PickupArt.icon(id)
	node.pixel_size = 0.0075
	node.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	node.shaded = false
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.offset.y = 10
	node.position = Vector3(cell) + Vector3(0.5, 0.22, 0.5)
	node.set_meta("item", id)
	node.set_meta("count", count)
	add_child(node)
	drops[cell] = node
	if not is_inside_tree():
		return
	var bob := node.create_tween().set_loops().set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	bob.tween_property(node, "offset:y", 17.0, 0.8)
	bob.tween_property(node, "offset:y", 10.0, 0.8)
	node.scale = Vector3.ONE * 0.1
	node.create_tween().tween_property(node, "scale", Vector3.ONE, 0.15)

## Shared player/LLM drop transaction. Search a bounded patch in front of
## the actor; require a visible solid landing and never merge unlike piles.
func drop_inventory_slot(bag: Inventory, index: int, amount: int, feet: Vector3, forward: Vector3) -> String:
	var direction := Vector3(forward.x, 0.0, forward.z).normalized()
	if direction.length_squared() < 0.5:
		direction = Vector3.FORWARD
	var origin := Vector3i((feet + direction * 2.5).floor())
	var landing := FireSources.NO_CELL
	for y in [0, -1, 1]:
		for x in [0, -1, 1]:
			for z in [0, -1, 1]:
				var candidate := origin + Vector3i(x, y, z)
				var offset := Vector3(candidate) + Vector3.ONE * 0.5 - feet
				if offset.dot(direction) < 1.6 or not is_inside(candidate) or not is_walkable(candidate):
					continue
				if drops.has(candidate) or beds.footprint.has(candidate) or stations.footprint.has(candidate) or fire_sources.footprint.has(candidate):
					continue
				if not HarvestAction.can_reach(self, feet + Vector3.UP * 1.4, candidate + Vector3i.DOWN, 4.0):
					continue
				landing = candidate
				break
			if landing != FireSources.NO_CELL:
				break
		if landing != FireSources.NO_CELL:
			break
	if landing == FireSources.NO_CELL or drops.size() >= DROP_LIMIT:
		return "There is no safe space to drop that item."
	return bag.drop_slot_with_edit(index, amount, func(stack: Dictionary) -> bool:
		var item := String(stack.item)
		if stack.has("burn_remaining"):
			return spawn_torch_drop(landing, item, float(stack.burn_remaining))
		spawn_drop(landing, item, amount)
		return true)

func spawn_torch_drop(cell: Vector3i, id: String, remaining: float) -> bool:
	if id not in ["lit_torch", "used_torch", "spent_torch"] or not is_finite(remaining):
		return false
	var landing := FireSources.NO_CELL
	for step in range(0, 12):
		var probe := cell + Vector3i.UP * step
		if not is_inside(probe):
			break
		if not drops.has(probe):
			landing = probe
			break
		landing = FireSources.NO_CELL
	if landing == FireSources.NO_CELL or (not drops.has(landing) and drops.size() >= DROP_LIMIT):
		return false
	spawn_drop(landing, id, 1)
	var node: Node = drops[landing]
	node.set_meta("burn_remaining", remaining)
	return true

func spawn_fire_drop(cell: Vector3i, id: String) -> bool:
	for step in range(0, 12):
		var landing := cell + Vector3i.UP * step
		if not is_inside(landing):
			break
		if drops.has(landing):
			continue
		if drops.size() >= DROP_LIMIT:
			return false
		spawn_drop(landing, id)
		return true
	return false

## Picks up reachable ground piles. Returns the number of units collected so
## callers can play a single pickup sound per successful collection.
func collect_near(feet: Vector3, bag: Inventory) -> int:
	if drops.is_empty():
		return 0
	var started_us := Time.get_ticks_usec()
	var stacks := 0
	var units := 0
	var origin := Vector3i(feet.floor())
	for x in range(-1, 2):
		for z in range(-1, 2):
			for y in range(-1, 3):
				var cell := origin + Vector3i(x, y, z)
				var node: Sprite3D = drops.get(cell)
				if node == null or node.scale.x < 0.99 or node.position.distance_to(feet + Vector3.UP * 0.6) > 1.55:
					continue
				var id: String = node.get_meta("item")
				var count := int(node.get_meta("count"))
				if node.has_meta("burn_remaining") and id in ["lit_torch", "used_torch"]:
					var remaining := float(node.get_meta("burn_remaining"))
					if bag.add_torch_instance("used_torch" if id == "lit_torch" else id, remaining, _take_drop.bind(cell, count - 1)) == "":
						stacks += 1
						units += 1
					continue
				var amount := mini(count, bag.space_for(id))
				if amount > 0:
					if bag.exchange_with_edit({}, {id: amount}, _take_drop.bind(cell, count - amount)) == "":
						stacks += 1
						units += amount
	if stacks > 0:
		edit_profiler.record_pickup(Time.get_ticks_usec() - started_us, stacks, units)
	return units

func _take_drop(cell: Vector3i, remaining: int) -> bool:
	var node: Node3D = drops[cell]
	if remaining > 0:
		node.set_meta("count", remaining)
	else:
		drops.erase(cell)
		if is_inside_tree():
			var tween := node.create_tween()
			tween.tween_property(node, "scale", Vector3.ONE * 0.01, 0.10)
			tween.tween_callback(node.queue_free)
		else:
			node.free()
	return true

func clear() -> void:
	navigation.clear()
	_detach_rain_particles()
	is_raining = false
	rain_remaining_minutes = 0.0
	next_rain_minutes = 1440.0
	_sky_rain = false
	navigation_epoch += 1
	terrain_jobs.cancel()
	_structure_footprint_revision += 1
	_terrain_collision_cache.clear()
	_collision_dirty.clear()
	if is_instance_valid(_ocean_horizon):
		_ocean_horizon.free()
	_ocean_horizon = null
	sim_speed = 1
	last_sim_steps = 1
	farm = Agriculture.new(self)
	water.clear()
	_ao_revision += 1
	_clear_boats()
	beds.clear()
	stations.clear()
	campfire_cooking.clear()
	fire_sources.clear()
	settlements.clear()
	settlement_knowledge.clear()
	for node: Node in drops.values():
		_destroy_node(node)
	drops.clear()
	cancel_preparation()
	cancel_runtime_rebuilds()
	cancel_water_rebuilds()
	for node: Node in chunk_nodes.values():
		_destroy_node(node)
	chunk_nodes.clear()
	chunks.clear()
	placed_resources.clear()
	_chunk_revisions.clear()
	_water_applied_revision.clear()
	_resident.clear()
	_collision_held.clear()
	_stream_queue.clear()
	_stream_pending.clear()
	_stream_origin = Vector3(INF, INF, INF)

func _exit_tree() -> void:
	_detach_rain_particles()
	navigation.clear()
	terrain_jobs.cancel()
	# A worker must never outlive the job it writes into.
	cancel_water_rebuilds()

func _create_chunk_nodes() -> void:
	_build_ocean_horizon()
	for chunk_pos: Vector2i in chunks.keys():
		var node := ChunkNode.new(chunk_pos)
		chunk_nodes[chunk_pos] = node
		add_child(node)

# ---------------------------------------------------------------------------
# World queries
# ---------------------------------------------------------------------------

func is_inside(world_pos: Vector3i) -> bool:
	return (
		world_pos.x >= 0 and world_pos.x < chunks_x * CHUNK_SIZE
		and world_pos.z >= 0 and world_pos.z < chunks_z * CHUNK_SIZE
		and world_pos.y >= 0 and world_pos.y < WORLD_HEIGHT
	)

func has_chunk(chunk_pos: Vector2i) -> bool:
	return chunks.has(chunk_pos)

func get_chunk(chunk_pos: Vector2i) -> Chunk:
	return chunks.get(chunk_pos)

func get_chunks() -> Dictionary:
	return chunks

func get_active_chunk_count() -> int:
	return chunk_nodes.size()

## Returns the block id at a world position; air for anything out of bounds.
func get_block(world_pos: Vector3i) -> int:
	if not is_inside(world_pos):
		return Blocks.AIR
	var chunk: Chunk = chunks.get(WorldConfig.world_to_chunk(world_pos))
	if chunk == null:
		return Blocks.AIR
	return chunk.get_block(WorldConfig.local_from_world(world_pos))

## True when an NPC-sized entity can stand in this cell: the cell and the one
## above it are air and the block below is solid ground (not a cactus).
func is_walkable(world_pos: Vector3i) -> bool:
	if not is_inside(world_pos):
		return false
	if not is_inside(world_pos + Vector3i.UP):
		return false
	if beds.footprint.has(world_pos) or beds.footprint.has(world_pos + Vector3i.UP):
		return false
	if stations.footprint.has(world_pos):
		return false
	# Decorations (grass, flowers, bushes) are walk-through.
	if not Blocks.is_passable(get_block(world_pos)) or not Blocks.is_passable(get_block(world_pos + Vector3i.UP)):
		return false
	var support := get_block(world_pos + Vector3i.DOWN)
	# Cacti block movement, but their narrow trunk collision is not a safe
	# standing surface for villagers. Treating their marker as ordinary solid
	# support lets grid paths send actors onto the cactus top, where the narrow
	# collider can leave them perched and unable to follow a ground route.
	return Blocks.is_solid(support) and support != Blocks.NATURAL_CACTUS

## Lightweight water rendering statistics for the developer console. Counts
## existing meshes; nothing is rebuilt or scanned per frame.
func water_mesh_stats() -> Dictionary:
	var chunks := 0
	var triangles := 0
	for chunk_pos: Vector2i in chunk_nodes:
		var node: ChunkNode = chunk_nodes[chunk_pos]
		if node == null or node.water_instance == null or node.water_instance.mesh == null:
			continue
		chunks += 1
		var mesh: ArrayMesh = node.water_instance.mesh
		if mesh.get_surface_count() > 0:
			var arrays := mesh.surface_get_arrays(0)
			triangles += (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size() / 3
	return {"chunks": chunks, "triangles": triangles}

func get_world_state() -> Dictionary:
	var modified := 0
	var non_air := 0
	for chunk: Chunk in chunks.values():
		if chunk.modified:
			modified += 1
		non_air += chunk.get_non_air_count()
	return {
		"seed": world_seed,
		"chunks_x": chunks_x,
		"chunks_z": chunks_z,
		"chunk_size": CHUNK_SIZE,
		"height": WORLD_HEIGHT,
		"generation_version": generation_version,
		"generation_settings": generation_settings.duplicate(true),
		"palette": biome_environment.get("palette", []).duplicate(),
		"chunks_loaded": chunks.size(),
		"chunks_modified": modified,
		"non_air_blocks": non_air,
		"spawn": spawn_position,
		"streaming_enabled": streaming_enabled,
		"draw_distance": draw_distance,
		"draw_blocks": int(DrawDistance.blocks(draw_distance)),
		"chunks_visible": _resident.size(),
		"chunks_collision": _collision_held.size(),
		"stations": stations.count(),
		"stations_rendered": stations.rendered_count(),
	}

# ---------------------------------------------------------------------------
# Editing
# ---------------------------------------------------------------------------

func set_block(world_pos: Vector3i, block_id: int, built := false, paid := false) -> bool:
	return set_blocks([{"position": world_pos, "block": block_id}], built, paid)

func remove_block(world_pos: Vector3i) -> bool:
	return set_block(world_pos, Blocks.AIR)

func tree_root(cell: Vector3i) -> Vector3i:
	if not Blocks.is_tree(get_block(cell)):
		return cell
	var probe := cell
	while probe.y > 0 and get_block(probe) == Blocks.NATURAL_TRUNK:
		probe += Vector3i.DOWN
	return probe

## Removes one natural tree identity in a single edit and briefly animates its
## shared mesh around the base. The authoritative markers vanish immediately,
## preventing duplicate harvests and resource-search reservations.
func fell_tree(cell: Vector3i) -> bool:
	var root := tree_root(cell)
	var species := get_block(root)
	if not Blocks.is_tree(species) or species == Blocks.NATURAL_TRUNK:
		return false
	var height := 1
	while get_block(root + Vector3i.UP * height) == Blocks.NATURAL_TRUNK:
		height += 1
	var edits: Array = []
	for offset in range(height):
		edits.append({"position": root + Vector3i.UP * offset, "block": Blocks.AIR})
	if not set_blocks(edits):
		return false
	if is_inside_tree() and Blocks.is_solid(species):
		var pivot := Node3D.new()
		pivot.position = Vector3(root) + Vector3(0.5, 0.0, 0.5)
		var visual := MeshInstance3D.new()
		visual.mesh = Trees.mesh_for(species, clampi(height, 1 if species == Blocks.NATURAL_CACTUS else 4, 8), posmod(root.x * 5 + root.z * 11, 3))
		pivot.add_child(visual)
		add_child(pivot)
		var direction := -1.0 if Vegetation._hash01(root.x, root.z, world_seed + 503) < 0.5 else 1.0
		var tween := pivot.create_tween().set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
		tween.tween_property(pivot, "rotation:z", direction * 1.48, 0.85)
		tween.tween_interval(0.18)
		tween.tween_callback(pivot.queue_free)
	return true

func place_bed(cell: Vector3i, facing: int) -> bool:
	for part: Vector3i in [cell, cell + BedSites.DIRECTIONS[posmod(facing, 4)]]:
		if (stations.footprint.has(part) or stations.footprint.has(part + Vector3i.UP)
			or fire_sources.footprint.has(part) or fire_sources.footprint.has(part + Vector3i.UP) or fire_sources.footprint.has(part + Vector3i.DOWN)):
			return false
	if not beds.place(self, cell, facing):
		return false
	_refresh_bed_grass(cell, facing)
	block_changed.emit(cell, Blocks.AIR)
	block_changed.emit(cell + BedSites.DIRECTIONS[facing], Blocks.AIR)
	return true

func remove_bed(cell: Vector3i) -> bool:
	if not beds.entries.has(cell) or drops.size() >= DROP_LIMIT:
		return false
	var facing := int(beds.entries[cell].facing)
	beds.remove(cell)
	_refresh_bed_grass(cell, facing)
	spawn_drop(cell, "bed")
	return true

func aimed_bed(origin: Vector3, direction: Vector3, reach: float) -> Vector3i:
	if beds.entries.is_empty():
		return BedSites.NONE
	return raycast_blocks(origin, direction, reach, true).get("bed", BedSites.NONE)

## Cell of the placed processing station under the aim ray, or NO_CELL.
func aimed_station(origin: Vector3, direction: Vector3, reach: float) -> Vector3i:
	if stations.entries.is_empty():
		return ProcessingStations.NO_CELL
	return raycast_blocks(origin, direction, reach, false, true).get("station", ProcessingStations.NO_CELL)

func aimed_campfire(origin: Vector3, direction: Vector3, reach: float) -> Vector3i:
	if fire_sources.entries.is_empty():
		return FireSources.NO_CELL
	var cell: Vector3i = raycast_blocks(origin, direction, reach, false, false, true).get("fire_source", FireSources.NO_CELL)
	return cell if fire_sources.kind_at(cell) == "campfire" else FireSources.NO_CELL

func aimed_hearth(origin: Vector3, direction: Vector3, reach: float) -> Vector3i:
	if fire_sources.entries.is_empty():
		return FireSources.NO_CELL
	var cell: Vector3i = raycast_blocks(origin, direction, reach, false, false, true).get("fire_source", FireSources.NO_CELL)
	return cell if fire_sources.kind_at(cell) == "hearth" else FireSources.NO_CELL

func aimed_fire_source(origin: Vector3, direction: Vector3, reach: float) -> Vector3i:
	if fire_sources.entries.is_empty():
		return FireSources.NO_CELL
	return raycast_blocks(origin, direction, reach, false, false, true).get("fire_source", FireSources.NO_CELL)

func place_campfire(cell: Vector3i, facing := 0, initial_fuel := 0.0) -> bool:
	var started_us := Time.get_ticks_usec() if profiler.enabled else 0
	if not fire_sources.place(self, cell, facing, initial_fuel):
		if profiler.enabled:
			profiler.record("campfire_place", Time.get_ticks_usec() - started_us)
		return false
	var vegetation_started := Time.get_ticks_usec() if profiler.enabled else 0
	_refresh_structure_vegetation(cell)
	if profiler.enabled:
		profiler.record("structure_vegetation_queue", Time.get_ticks_usec() - vegetation_started)
		profiler.record("campfire_place", Time.get_ticks_usec() - started_us)
	return true

func place_torch(cell: Vector3i, facing: int, lit: bool, remaining: float) -> bool:
	var started_us := Time.get_ticks_usec() if profiler.enabled else 0
	if not fire_sources.place_torch(self, cell, facing, lit, remaining):
		if profiler.enabled:
			profiler.record("torch_place", Time.get_ticks_usec() - started_us)
		return false
	var vegetation_started := Time.get_ticks_usec() if profiler.enabled else 0
	_refresh_structure_vegetation(cell)
	if profiler.enabled:
		profiler.record("structure_vegetation_queue", Time.get_ticks_usec() - vegetation_started)
		profiler.record("torch_place", Time.get_ticks_usec() - started_us)
	return true

## Dismantles a campfire, recovering its stored cooking ingredients, processed
## food, returned containers and the spent campfire itself. Nothing is removed
## when the planned ground recovery does not fit.
func remove_campfire(cell: Vector3i) -> bool:
	var recovered := campfire_cooking.recover_stacks(cell)
	if not fire_sources.remove(self, cell, recovered):
		return false
	campfire_cooking.remove(cell)
	_refresh_structure_vegetation(cell)
	return true

## Places a Settlement Hearth from its crafted item. The cell is validated by
## the fire source rules; the hearth registers a FireSources entry of kind
## "hearth" with the initial settlement fuel and creates the matching
## settlement registry entry.
func place_settlement_hearth(cell: Vector3i, facing := 0) -> bool:
	var started_us := Time.get_ticks_usec() if profiler.enabled else 0
	if settlements.count() >= SettlementRegistry.LIMIT:
		return false
	var check := fire_sources.can_place(self, cell)
	if not check.ok:
		return false
	if not fire_sources.place(self, cell, facing, FireBalance.HEARTH_INITIAL_FUEL, "hearth"):
		return false
	if settlements.create(cell) == "":
		fire_sources.remove(self, cell, [], false)
		return false
	var vegetation_started := Time.get_ticks_usec() if profiler.enabled else 0
	_refresh_structure_vegetation(cell)
	if profiler.enabled:
		profiler.record("structure_vegetation_queue", Time.get_ticks_usec() - vegetation_started)
		profiler.record("hearth_place", Time.get_ticks_usec() - started_us)
	return true

## Removes the settlement whose hearth sits at `cell`. Remaining hearth fuel
## is recovered as wood items. Home memberships are cleared.
func remove_settlement_hearth(cell: Vector3i) -> bool:
	var data := _settlement_at_cell(cell)
	if data.is_empty():
		return false
	var state: FireState = fire_sources.get_state(cell)
	var recovery: Array = []
	if state != null:
		recovery = FireBalance.items_for_seconds(state.stored_fuel + state.burn_remaining)
	recovery.append({"item": "settlement_hearth", "count": 1})
	if not fire_sources.remove(self, cell, recovery, false):
		return false
	var settlement_id := String(data.get("id", ""))
	settlements.remove(settlement_id)
	settlement_knowledge.remove(settlement_id)
	_refresh_structure_vegetation(cell)
	return true

func _settlement_at_cell(cell: Vector3i) -> Dictionary:
	for data: Dictionary in settlements.get_all():
		var saved: Variant = data.get("cell", [])
		if saved is Array and Vector3i(int(saved[0]), int(saved[1]), int(saved[2])) == cell:
			return data
	return {}

## Assigns a villager to a settlement. Returns "" or a reason.
func assign_villager_home(villager_id: String, settlement_id: String) -> String:
	return settlements.assign(villager_id, settlement_id)

## Returns the settlement a villager is a home member of, or an empty dict.
func home_settlement(villager_id: String) -> Dictionary:
	return settlements.home_of(villager_id)

## Settlement id lookup by hearth cell, for diagnostics and actions.
func settlement_at_cell(cell: Vector3i) -> Dictionary:
	return _settlement_at_cell(cell)

## Cooking station for a campfire. Created lazily and always bound to the
## campfire's authoritative FireState.
func campfire_station(cell: Vector3i) -> ProcessingStation:
	return campfire_cooking.ensure(self, cell)

func refuel_campfire(cell: Vector3i, bag: Inventory, slot: int) -> String:
	return fire_sources.refuel_with_inventory(cell, bag, slot)

## Places a Stone Furnace from its item. Facing follows the player's view when
## supplied; the registry validates the cell before anything is written.
func place_furnace(cell: Vector3i, facing: int) -> bool:
	var started_us := Time.get_ticks_usec() if profiler.enabled else 0
	if stations.place(self, cell, facing) == null:
		if profiler.enabled:
			profiler.record("furnace_place", Time.get_ticks_usec() - started_us)
		return false
	var vegetation_started := Time.get_ticks_usec() if profiler.enabled else 0
	_refresh_structure_vegetation(cell)
	if profiler.enabled:
		profiler.record("structure_vegetation_queue", Time.get_ticks_usec() - vegetation_started)
		profiler.record("furnace_place", Time.get_ticks_usec() - started_us)
	return true

## Removes a station and recovers it plus its contents as ground items. The
## result is {ok, error, recovered} and nothing changes on failure.
func remove_furnace(cell: Vector3i) -> Dictionary:
	var result := stations.remove(self, cell)
	if bool(result.get("ok", false)):
		_refresh_structure_vegetation(cell)
	return result

## Applies a batch of {"position": Vector3i, "block": int} edits atomically.
## All edits are validated first; if any is invalid nothing is written.
## Built resources are reserved from NPC harvests. Paid blocks can be recovered by the player.
func set_blocks(edits: Array, built := false, paid := false) -> bool:
	if edits.is_empty():
		return false
	var edit_started_us := Time.get_ticks_usec()

	# An edit during incremental preparation must never race a queued chunk.
	# Complete the queued work synchronously first; player controls are disabled
	# while a prepared session is loading, so this is an exceptional path.
	if _preparing:
		finish_preparation()

	var writes: Array = []
	var dirty: Dictionary = {}
	for edit: Dictionary in edits:
		var world_pos: Vector3i = edit.get("position", Vector3i.ZERO)
		var block_id := int(edit.get("block", Blocks.AIR))
		if (block_id != Blocks.AIR and (beds.footprint.has(world_pos) or beds.footprint.has(world_pos - Vector3i.UP))) or (not Blocks.is_solid(block_id) and beds.footprint.has(world_pos + Vector3i.UP)):
			return false
		# A station owns its cell. Digging out the support beneath it is also
		# refused, so a furnace can never be left floating or half-detached.
		if stations.footprint.has(world_pos) or (not Blocks.is_solid(block_id) and stations.footprint.has(world_pos + Vector3i.UP)):
			return false
		if fire_sources.footprint.has(world_pos) or (not Blocks.is_solid(block_id) and fire_sources.footprint.has(world_pos + Vector3i.UP)):
			return false
		# Water may share a cell with a ground item so flow cannot be dammed by
		# a pickup; other block placement still leaves drops alone.
		if block_id != Blocks.AIR and not Blocks.is_water(block_id) and drops.has(world_pos):
			return false
		if not is_inside(world_pos) or not Blocks.is_valid(block_id):
			return false
		var chunk_pos := WorldConfig.world_to_chunk(world_pos)
		var chunk: Chunk = chunks.get(chunk_pos)
		if chunk == null:
			return false
		var local := WorldConfig.local_from_world(world_pos)
		# A natural tree is one harvestable identity. Never overwrite its marker
		# or trunk with a different block: that would leave an orphaned column
		# with no root and no valid felling animation. Clearing it to AIR is how
		# harvesting and support collapse remove trees.
		if block_id != Blocks.AIR and Blocks.is_tree(chunk.get_block(local)):
			return false
		writes.append({"chunk": chunk, "local": local, "block": block_id, "position": world_pos})

	var changed_positions: Array[Vector3i] = []
	var changed: Array[Dictionary] = []
	for write: Dictionary in writes:
		var chunk: Chunk = write["chunk"]
		var local: Vector3i = write["local"]
		var previous := chunk.get_block(local)
		if chunk.set_block(local, write["block"]):
			placed_resources.erase(write.position)
			changed_positions.append(write["position"])
			changed.append({
				"position": write["position"],
				"local": local,
				"previous": previous,
				"block": int(write["block"]),
			})

	if changed_positions.is_empty():
		return false
	geometry_revision += 1

	# Decorations cannot float: removing whatever supported one removes it too.
	_remove_dangling_decorations(changed, changed_positions)
	# A tree is anchored at its root. Digging out the soil beneath that root
	# collapses the whole marker column rather than leaving a floating tree that
	# can still be harvested in mid-air.
	_collapse_unsupported_trees(changed, changed_positions)
	farm.blocks_changed(changed)
	if built:
		# A shelter can incorporate an existing log. Its ownership changes
		# even when that particular post already had the requested voxel ID.
		for write: Dictionary in writes:
			var chunk: Chunk = write.chunk
			if Items.HARVEST.get(chunk.get_block(write.local), {}).has("item"):
				placed_resources[write.position] = not paid
				chunk.modified = true

	# A neighbouring chunk only needs a rebuild when the opacity of the edited
	# border block changed (that is the only way its visible faces can change).
	# Decoration <-> air transitions never affect the cube mesh or collision
	# (both skip decorations), so picking a flower only rebuilds vegetation.
	var vegetation_dirty: Dictionary = {}
	var water_dirty: Dictionary = {}
	for change: Dictionary in changed:
		var local: Vector3i = change["local"]
		var previous: int = change["previous"]
		var block: int = change["block"]
		var chunk_pos := WorldConfig.world_to_chunk(change["position"])
		var decoration_change := Blocks.is_decoration(previous) or Blocks.is_decoration(block)
		if decoration_change and ((Blocks.is_decoration(previous) and not Blocks.is_crop(previous)) or (Blocks.is_decoration(block) and not Blocks.is_crop(block))):
			vegetation_dirty[chunk_pos] = true
		if (previous == Blocks.AIR or Blocks.is_decoration(previous)) and (block == Blocks.AIR or Blocks.is_decoration(block)):
			continue
		# Any transition involving water can change a shared corner, including
		# water <-> solid (which also needs a terrain rebuild below).
		if Blocks.is_water(previous) or Blocks.is_water(block):
			_mark_water_dirty(water_dirty, chunk_pos, local)
		if (previous == Blocks.AIR or Blocks.is_water(previous)) and (block == Blocks.AIR or Blocks.is_water(block)):
			continue
		dirty[chunk_pos] = true
		if Blocks.is_opaque(previous) == Blocks.is_opaque(block) and not Blocks.is_water(previous) and not Blocks.is_water(block):
			continue
		if _ao and local.x in [0, CHUNK_SIZE-1] and local.z in [0, CHUNK_SIZE-1]:
			_add_if_loaded(dirty, chunk_pos + Vector2i(-1 if local.x == 0 else 1, -1 if local.z == 0 else 1))
		if local.x == 0:
			_add_if_loaded(dirty, chunk_pos + Vector2i.LEFT)
		elif local.x == CHUNK_SIZE - 1:
			_add_if_loaded(dirty, chunk_pos + Vector2i.RIGHT)
		if local.z == 0:
			_add_if_loaded(dirty, chunk_pos + Vector2i.UP)
		elif local.z == CHUNK_SIZE - 1:
			_add_if_loaded(dirty, chunk_pos + Vector2i.DOWN)

	# A chunk revision changes only when its own bytes change. A background
	# build that read an older revision (or an old neighbour revision) is stale.
	for change: Dictionary in changed:
		var chunk_pos := WorldConfig.world_to_chunk(change["position"])
		_chunk_revisions[chunk_pos] = int(_chunk_revisions.get(chunk_pos, 0)) + 1

	var mesh_us := 0
	var collision_us := 0
	var vegetation_us := 0
	var mesh_build_us := 0
	var mesh_assign_us := 0
	var mesh_chunks := 0
	if defer_runtime_rebuilds:
		for chunk_pos: Vector2i in dirty.keys():
			queue_runtime_rebuild(chunk_pos, vegetation_dirty.has(chunk_pos))
	else:
		for chunk_pos: Vector2i in dirty.keys():
			# A hidden chunk has no surfaces to refresh; its bytes are already
			# authoritative and the mesh is built on reveal.
			if streaming_enabled and not _resident.has(chunk_pos):
				continue
			var timings := _rebuild_chunk(chunk_pos, vegetation_dirty.has(chunk_pos))
			mesh_chunks += 1
			mesh_us += int(timings["mesh_us"])
			collision_us += int(timings["collision_us"])
			vegetation_us += int(timings["vegetation_us"])
			mesh_build_us += int(timings["mesh_build_us"])
			mesh_assign_us += int(timings["mesh_assign_us"])
	for chunk_pos: Vector2i in vegetation_dirty.keys():
		if dirty.has(chunk_pos):
			continue
		if defer_runtime_rebuilds:
			queue_runtime_rebuild(chunk_pos, true)
		else:
			vegetation_us += _rebuild_vegetation(chunk_pos)
	if defer_water_rebuilds:
		# Water is queued even when a terrain rebuild is also pending: the
		# surface then catches up without waiting for the terrain queue.
		for chunk_pos: Vector2i in water_dirty:
			queue_water_rebuild(chunk_pos)
	else:
		for chunk_pos: Vector2i in water_dirty:
			if dirty.has(chunk_pos) or not chunk_nodes.has(chunk_pos):
				continue
			var water_started := Time.get_ticks_usec()
			chunk_nodes[chunk_pos].water_instance.mesh = WaterMesh.build(chunks, chunk_pos,
				WorldGenerator.is_natural_version(generation_version))
			_water_applied_revision[chunk_pos] = int(_chunk_revisions.get(chunk_pos, 0))
			if profiler.enabled:
				# The immediate water-only path used to be invisible to the profiler.
				profiler.record("water_mesh", Time.get_ticks_usec() - water_started)
				profiler.add_count("water_chunks_built", 1)
	var edit_elapsed_us := Time.get_ticks_usec() - edit_started_us
	edit_profiler.record(
		edit_elapsed_us, mesh_us, collision_us, mesh_chunks,
		vegetation_us, mesh_build_us, mesh_assign_us
	)
	if profiler.enabled:
		profiler.record("edit", edit_elapsed_us)
		profiler.set_gauge("dirty_chunks", _rebuild_pending.size() + _water_pending.size())

	for position: Vector3i in changed_positions:
		water.changed(position)
		block_changed.emit(position, get_block(position))
	return true

## Removes decorations whose supporting block was just removed, so plants never
## hang in the air after an edit.
func _remove_dangling_decorations(changed: Array[Dictionary], changed_positions: Array[Vector3i]) -> void:
	var dangling := {}
	for change: Dictionary in changed:
		var position: Vector3i = change.position
		var above := position + Vector3i.UP
		var plant := get_block(above)
		var support := get_block(position)
		if Blocks.is_decoration(plant) and (not Blocks.is_solid(support) or (Blocks.is_crop(plant) and support != Blocks.FARMLAND)):
			dangling[above] = true
		if Blocks.is_crop(support) and support != Blocks.MELON \
			and get_block(position + Vector3i.DOWN) != Blocks.FARMLAND:
			dangling[position] = true

	for position: Vector3i in dangling:
		var chunk: Chunk = chunks.get(WorldConfig.world_to_chunk(position))
		if chunk == null:
			continue
		var local := WorldConfig.local_from_world(position)
		var previous := chunk.get_block(local)
		if chunk.set_block(local, Blocks.AIR):
			placed_resources.erase(position)
			changed.append({
				"position": position,
				"local": local,
				"previous": previous,
				"block": Blocks.AIR,
			})
			changed_positions.append(position)

## A natural tree remains only while its root still sits on solid ground. Losing
## that support removes the entire marker column in the same edit, so the visual
## mesh, collision, resource search and save data all agree about the tree.
func _collapse_unsupported_trees(changed: Array[Dictionary], changed_positions: Array[Vector3i]) -> void:
	var roots := {}
	for change: Dictionary in changed:
		var root := Vector3i(change.position) + Vector3i.UP
		var species := get_block(root)
		if Blocks.is_tree(species) and species != Blocks.NATURAL_TRUNK and not Blocks.is_solid(get_block(root + Vector3i.DOWN)):
			roots[root] = true
	for root: Vector3i in roots.keys():
		var height := 1
		while get_block(root + Vector3i.UP * height) == Blocks.NATURAL_TRUNK:
			height += 1
		for offset in range(height):
			var position := root + Vector3i.UP * offset
			var chunk: Chunk = chunks.get(WorldConfig.world_to_chunk(position))
			if chunk == null:
				continue
			var local := WorldConfig.local_from_world(position)
			var previous := chunk.get_block(local)
			if not Blocks.is_tree(previous):
				continue
			if chunk.set_block(local, Blocks.AIR):
				placed_resources.erase(position)
				changed.append({
					"position": position,
					"local": local,
					"previous": previous,
					"block": Blocks.AIR,
				})
				changed_positions.append(position)

func _add_if_loaded(dirty: Dictionary, chunk_pos: Vector2i) -> void:
	if chunk_nodes.has(chunk_pos):
		dirty[chunk_pos] = true

## A water edit at a chunk border changes corner heights in the four
## orthogonal neighbours and, at a chunk corner, in the diagonal one too.
func _mark_water_dirty(water_dirty: Dictionary, chunk_pos: Vector2i, local: Vector3i) -> void:
	water_dirty[chunk_pos] = true
	var left := local.x == 0
	var right := local.x == CHUNK_SIZE - 1
	var up := local.z == 0
	var down := local.z == CHUNK_SIZE - 1
	if left:
		_add_if_loaded(water_dirty, chunk_pos + Vector2i.LEFT)
	elif right:
		_add_if_loaded(water_dirty, chunk_pos + Vector2i.RIGHT)
	if up:
		_add_if_loaded(water_dirty, chunk_pos + Vector2i.UP)
	elif down:
		_add_if_loaded(water_dirty, chunk_pos + Vector2i.DOWN)
	if left or right:
		var dx := -1 if left else 1
		if up:
			_add_if_loaded(water_dirty, chunk_pos + Vector2i(dx, -1))
		elif down:
			_add_if_loaded(water_dirty, chunk_pos + Vector2i(dx, 1))

## Adds one chunk to the bounded runtime queue. Repeated edits only update the
## existing entry, so the eventual build always uses current voxel bytes.
func queue_runtime_rebuild(chunk_pos: Vector2i, with_vegetation := false) -> void:
	if async_terrain:
		if _resident.has(chunk_pos) or _collision_held.has(chunk_pos):
			_collision_dirty[chunk_pos] = true
			terrain_jobs.request(chunk_pos)
		return
	if not chunk_nodes.has(chunk_pos):
		return
	# A hidden chunk has no surfaces to refresh. Its block data is already
	# authoritative; the mesh is built from current bytes when it is revealed.
	if streaming_enabled and not _resident.has(chunk_pos):
		return
	if with_vegetation:
		_rebuild_vegetation_flags[chunk_pos] = true
	if _rebuild_pending.has(chunk_pos):
		return
	_rebuild_pending[chunk_pos] = geometry_revision
	_rebuild_queue.append(chunk_pos)
	_rebuild_max_pending = maxi(_rebuild_max_pending, _rebuild_pending.size())

## Applies at least one queued result, then stops after the per-frame budget.
## Scene-tree, rendering and physics shape changes remain on the main thread.
func step_runtime_rebuilds(budget_ms := 5.0) -> int:
	var started := Time.get_ticks_usec()
	var budget_us := maxi(0, int(maxf(0.0, budget_ms) * 1000.0))
	var completed := 0
	while not _rebuild_queue.is_empty():
		var chunk_pos: Vector2i = _rebuild_queue.pop_front()
		if not _rebuild_pending.erase(chunk_pos):
			continue
		if streaming_enabled and not _resident.has(chunk_pos):
			continue
		# During gameplay the water queue owns the surface, so a terrain rebuild
		# does not duplicate that work or block on it.
		_rebuild_chunk(chunk_pos, _rebuild_vegetation_flags.erase(chunk_pos), not defer_water_rebuilds)
		completed += 1
		if Time.get_ticks_usec() - started >= budget_us:
			break
	if profiler.enabled:
		profiler.set_gauge("dirty_chunks", _rebuild_pending.size())
		profiler.set_gauge("max_dirty_chunks", _rebuild_max_pending)
	return completed

func pending_runtime_rebuilds() -> int:
	if async_terrain:
		return terrain_jobs.pending.size() + terrain_jobs.active.size() + terrain_jobs.ready.size()
	return _rebuild_pending.size()

func finish_runtime_rebuilds() -> void:
	if async_terrain:
		step_streaming(1000000.0)
		return
	while not _rebuild_queue.is_empty():
		step_runtime_rebuilds(1000000000.0)

func cancel_runtime_rebuilds() -> void:
	terrain_jobs.cancel()
	_terrain_collision_cache.clear()
	_rebuild_queue.clear()
	_rebuild_pending.clear()
	_rebuild_vegetation_flags.clear()
	_rebuild_max_pending = 0

# ---------------------------------------------------------------------------
# Water-only rebuild queue
# ---------------------------------------------------------------------------

## Coalesces repeated requests for one chunk. A running job is deliberately not
## duplicated: when its result arrives, stale-revision detection re-queues it
## from current bytes.
func queue_water_rebuild(chunk_pos: Vector2i) -> void:
	if not chunk_nodes.has(chunk_pos):
		return
	if streaming_enabled and not _resident.has(chunk_pos):
		return
	if _water_pending.has(chunk_pos) or _water_jobs.has(chunk_pos):
		water_duplicate_requests += 1
		if profiler.enabled:
			profiler.add_count("water_duplicate_requests", 1)
		return
	_water_pending[chunk_pos] = geometry_revision
	_water_queue.append(chunk_pos)
	_water_max_pending = maxi(_water_max_pending, _water_pending.size())

## Applies finished geometry and dispatches queued snapshots within a per-frame
## budget. CPU construction happens on workers; only mesh creation and scene
## assignment happen here. Returns the number of surfaces applied this step.
func step_water_rebuilds(budget_ms := 3.0) -> int:
	var started := Time.get_ticks_usec()
	var budget_us := maxi(0, int(maxf(0.0, budget_ms) * 1000.0))
	var applied := 0
	for chunk_pos: Vector2i in _water_jobs.keys():
		var entry: Dictionary = _water_jobs[chunk_pos]
		var task_id := int(entry["task_id"])
		if not WorkerThreadPool.is_task_completed(task_id):
			continue
		WorkerThreadPool.wait_for_task_completion(task_id)
		_water_jobs.erase(chunk_pos)
		var job: WaterMesh.Job = entry["job"]
		var snapshot: WaterMesh.Snapshot = entry["snapshot"]
		if not snapshot.matches(_chunk_revisions, water_generation) or not chunk_nodes.has(chunk_pos):
			# A newer edit, a terrain rebuild or a different world owns this
			# surface now. Drop the stale result and build from fresh bytes.
			water_stale_results += 1
			if profiler.enabled:
				profiler.add_count("water_stale_results", 1)
			if int(_water_applied_revision.get(chunk_pos, -1)) < int(_chunk_revisions.get(chunk_pos, 0)):
				queue_water_rebuild(chunk_pos)
			continue
		if streaming_enabled and not _resident.has(chunk_pos):
			# Released while the job was running. The chunk must not regain a
			# surface, and the reveal rebuilds it from current bytes.
			water_results_discarded += 1
			if profiler.enabled:
				profiler.add_count("water_results_discarded", 1)
			continue
		_apply_water_geometry(chunk_pos, job, entry)
		applied += 1
		if applied >= 1 and Time.get_ticks_usec() - started >= budget_us:
			break

	# Nearest pending surfaces first. A focus jump can queue a whole region at
	# once, and the player should not wait for the far edge of it.
	if _water_queue.size() > 1:
		var water_sort_started := Time.get_ticks_usec()
		var priority_focus := _focus_chunk()
		_water_queue.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
			return _chunk_distance(a, priority_focus) < _chunk_distance(b, priority_focus))
		if profiler.enabled:
			profiler.record("water_sort", Time.get_ticks_usec() - water_sort_started)

	var dispatched := 0
	while not _water_queue.is_empty():
		if dispatched > 0 and Time.get_ticks_usec() - started >= budget_us:
			break
		var reserved := 0
		if not terrain_jobs.pending.is_empty() and (terrain_jobs.limit > 1 or _single_job_terrain_turn):
			reserved = maxi(0, 1 - terrain_jobs.active.size() - terrain_jobs.ready.size())
		if _water_jobs.size() + terrain_jobs.active.size() + terrain_jobs.ready.size() + reserved >= terrain_jobs.limit:
			break
		var chunk_pos: Vector2i = _water_queue.pop_front()
		if not _water_pending.erase(chunk_pos) or not chunk_nodes.has(chunk_pos):
			continue
		if streaming_enabled and not _resident.has(chunk_pos):
			# Released while queued: the surface is rebuilt when it returns.
			_water_applied_revision.erase(chunk_pos)
			continue
		var revision := int(_chunk_revisions.get(chunk_pos, 0))
		if int(_water_applied_revision.get(chunk_pos, -1)) >= revision:
			continue
		var source_chunk: Chunk = chunks.get(chunk_pos)
		if source_chunk == null or not source_chunk.has_water():
			# A chunk with no water cells emits no faces, whatever its
			# neighbours hold, so it needs no snapshot copy at all.
			chunk_nodes[chunk_pos].water_instance.mesh = null
			_water_applied_revision[chunk_pos] = revision
			continue
		var prepare_started := Time.get_ticks_usec()
		var snapshot := WaterMesh.make_snapshot(chunks, chunk_pos, _chunk_revisions, water_generation,
			WorldGenerator.is_natural_version(generation_version))
		var prepare_us := Time.get_ticks_usec() - prepare_started
		if snapshot == null or not snapshot.has_water:
			# A drained chunk clears a stale mesh without a worker round trip.
			chunk_nodes[chunk_pos].water_instance.mesh = null
			_water_applied_revision[chunk_pos] = revision
			continue
		var job := WaterMesh.Job.new()
		job.snapshot = snapshot
		var task_id := WorkerThreadPool.add_task(
			Callable(job, "build"), false, "water_mesh_%d_%d" % [chunk_pos.x, chunk_pos.y])
		_water_jobs[chunk_pos] = {
			"job": job, "snapshot": snapshot, "task_id": task_id, "revision": revision,
		}
		dispatched += 1
		if terrain_jobs.limit == 1:
			_single_job_terrain_turn = true
		if profiler.enabled:
			profiler.record("water_worker_prepare", prepare_us)
			profiler.add_count("async_water_requests", 1)

	if profiler.enabled:
		profiler.set_gauge("water_pending_chunks", _water_pending.size() + _water_jobs.size())
		profiler.set_gauge("max_water_pending", _water_max_pending)
		profiler.set_gauge("water_active_builds", _water_jobs.size())
	return applied

func _apply_water_geometry(chunk_pos: Vector2i, job: WaterMesh.Job, entry: Dictionary) -> void:
	var started := Time.get_ticks_usec()
	var node: ChunkNode = chunk_nodes.get(chunk_pos)
	if node != null and (not streaming_enabled or _resident.has(chunk_pos)):
		node.water_instance.mesh = WaterMesh.mesh_from_geometry(job.geometry)
		_water_applied_revision[chunk_pos] = int(entry["revision"])
	else:
		# A released chunk must not record the revision as applied, or the
		# reveal would skip the rebuild its surface needs.
		_water_applied_revision.erase(chunk_pos)
	var elapsed := Time.get_ticks_usec() - started
	if profiler.enabled:
		profiler.record("water_mesh", elapsed)
		profiler.record("water_result_apply", elapsed)
		profiler.record("water_mesh_build", int(job.elapsed_us))
		profiler.add_count("water_chunks_built", 1)

## Drains every pending build synchronously. Used by tests and by teardown.
## Completion is always observed through `is_task_completed` first: waiting on a
## task invalidates its ID, so the step that applies it must own that wait.
func finish_water_rebuilds() -> void:
	var guard := 0
	while guard < 10000 and (not _water_queue.is_empty() or not _water_jobs.is_empty()):
		guard += 1
		step_water_rebuilds(1000000000.0)
		if not _water_jobs.is_empty():
			OS.delay_msec(1)

func pending_water_rebuilds() -> int:
	return _water_pending.size() + _water_jobs.size()

## Waits for outstanding workers before dropping their jobs. Bumping the world
## generation makes any result that was already in flight stale.
func cancel_water_rebuilds() -> void:
	for entry: Dictionary in _water_jobs.values():
		WorkerThreadPool.wait_for_task_completion(int(entry["task_id"]))
	_water_jobs.clear()
	_water_queue.clear()
	_water_pending.clear()
	_water_max_pending = 0
	water_generation += 1

## Rebuilds one chunk's render mesh + collision (and optionally its vegetation).
## Returns timing data.
## Rebuilds only the instanced decorations of one chunk.
func _rebuild_vegetation(chunk_pos: Vector2i) -> int:
	var chunk: Chunk = chunks.get(chunk_pos)
	var node: ChunkNode = chunk_nodes.get(chunk_pos)
	if chunk == null or node == null:
		return 0
	var started_us := Time.get_ticks_usec()
	node.set_vegetation(Vegetation.build_chunk_vegetation(chunks, chunk_pos, _vegetation_exclusions()), _plant_material)
	_apply_decorative_grass(chunk_pos, node)
	var markers := Trees.scan(chunks, chunk_pos)
	node.set_trees(Trees.build_chunk_from(markers), Trees.collision_faces_from(markers))
	var elapsed_us := Time.get_ticks_usec() - started_us
	chunk_rebuilt.emit(chunk_pos)
	return elapsed_us

func _rebuild_chunk(chunk_pos: Vector2i, rebuild_vegetation := false, build_water := true) -> Dictionary:
	var chunk: Chunk = chunks.get(chunk_pos)
	var node: ChunkNode = chunk_nodes.get(chunk_pos)
	if chunk == null or node == null:
		return {
			"mesh_us": 0, "collision_us": 0, "vegetation_us": 0,
			"mesh_build_us": 0, "mesh_assign_us": 0,
		}
	var started_us := Time.get_ticks_usec()
	var water_us := 0
	if build_water:
		node.water_instance.mesh = WaterMesh.build(chunks, chunk_pos,
			WorldGenerator.is_natural_version(generation_version))
		_water_applied_revision[chunk_pos] = int(_chunk_revisions.get(chunk_pos, 0))
		water_us = Time.get_ticks_usec() - started_us
	var geometry := ChunkMesher.build_chunk_geometry(chunks, chunk_pos, false, _ao)
	var mesh_build_us := Time.get_ticks_usec() - started_us - water_us
	var timings := node.set_geometry(geometry["mesh"], _material, geometry["faces"])
	_collision_dirty.erase(chunk_pos)
	# One marker discovery pass feeds both the MultiMesh batches and the trunk
	# collision boxes, instead of scanning the chunk column twice.
	var tree_started := Time.get_ticks_usec()
	var markers := Trees.scan(chunks, chunk_pos)
	var tree_scan_us := Time.get_ticks_usec() - tree_started
	var visual_started := Time.get_ticks_usec()
	var tree_visuals := Trees.build_chunk_from(markers)
	var tree_visual_us := Time.get_ticks_usec() - visual_started
	var tree_collision_started := Time.get_ticks_usec()
	var tree_faces := Trees.collision_faces_from(markers)
	var tree_collision_us := Time.get_ticks_usec() - tree_collision_started
	node.set_trees(tree_visuals, tree_faces)
	var mesh_assign_us := int(timings["mesh_us"])
	if profiler.enabled:
		if build_water:
			profiler.record("water_mesh", water_us)
			profiler.add_count("synchronous_water_builds", 1)
		profiler.record("terrain_mesh", mesh_build_us)
		profiler.record("terrain_mesh_assign", mesh_assign_us)
		profiler.record("collision", int(timings["collision_us"]))
		profiler.record("tree_scan", tree_scan_us)
		profiler.record("tree_visuals", tree_visual_us)
		profiler.record("tree_collision", tree_collision_us)
		profiler.record("chunk_rebuild", Time.get_ticks_usec() - started_us)
		profiler.add_count("visual_chunk_builds", 1)
	timings["mesh_us"] = mesh_build_us + mesh_assign_us
	timings["mesh_build_us"] = mesh_build_us
	timings["mesh_assign_us"] = mesh_assign_us
	timings["tree_collision_us"] = tree_collision_us
	timings["vegetation_us"] = 0
	if rebuild_vegetation:
		var veg_started := Time.get_ticks_usec()
		node.set_vegetation(Vegetation.build_chunk_vegetation(chunks, chunk_pos, _vegetation_exclusions()), _plant_material)
		timings["vegetation_us"] = Time.get_ticks_usec() - veg_started
	var grass_started := Time.get_ticks_usec()
	_apply_decorative_grass(chunk_pos, node)
	timings["vegetation_us"] = int(timings["vegetation_us"]) + (Time.get_ticks_usec() - grass_started)
	chunk_rebuilt.emit(chunk_pos)
	return timings

## Rebuilds every chunk including its vegetation (generation and save loading).
func rebuild_all() -> void:
	cancel_preparation()
	cancel_runtime_rebuilds()
	cancel_water_rebuilds()
	_resident.clear()
	_collision_held.clear()
	for chunk_pos: Vector2i in chunks.keys():
		_rebuild_chunk(chunk_pos, true)
		var node: ChunkNode = chunk_nodes.get(chunk_pos)
		if node != null:
			node.visible = true
		_resident[chunk_pos] = true
		_collision_held[chunk_pos] = true

# ---------------------------------------------------------------------------
# Incremental preparation
# ---------------------------------------------------------------------------

## Queues every chunk for a bounded, frame-by-frame geometry build. Deterministic
## generation is unchanged; only render/collision construction is spread out.
## Queues chunks for the bounded preparation pass. With streaming enabled the
## default is a small region around the focus: the rest of the radius is built
## afterwards by [method step_streaming], so a large island becomes playable
## without waiting for every chunk.
func begin_preparation(near_chunks := -1) -> bool:
	cancel_preparation()
	if chunks.is_empty():
		return false
	var radius := near_chunks
	if radius < 0 and streaming_enabled:
		radius = DrawDistance.INITIAL_CHUNKS
	_prep_queue.clear()
	if radius >= 0:
		var focus := _focus_chunk()
		for offset_x in range(-radius, radius + 1):
			for offset_z in range(-radius, radius + 1):
				var pos := focus + Vector2i(offset_x, offset_z)
				if chunks.has(pos):
					_prep_queue.append(pos)
		_prep_queue.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
			return _chunk_distance(a, focus) < _chunk_distance(b, focus))
	else:
		for chunk_pos: Vector2i in chunks.keys():
			_prep_queue.append(chunk_pos)
	_prep_total = _prep_queue.size()
	_prep_index = 0
	_prep_revision = geometry_revision
	_preparing = _prep_total > 0
	return _preparing

## Builds chunks until [param budget_ms] is spent (at least one chunk per call).
## Returns {preparing, done, completed, total, progress}.
func step_preparation(budget_ms := 4.0) -> Dictionary:
	if not _preparing:
		return _preparation_state()
	if _prep_revision != geometry_revision:
		# A newer edit or world load superseded this queue.
		cancel_preparation()
		return _preparation_state()
	var budget_us := maxi(0, int(maxf(0.0, budget_ms) * 1000.0))
	var started := Time.get_ticks_usec()
	var chunk_started := 0
	while _prep_index < _prep_total:
		var chunk_pos: Vector2i = _prep_queue[_prep_index]
		_prep_index += 1
		chunk_started = Time.get_ticks_usec()
		_rebuild_chunk(chunk_pos, true)
		var prepared_node: ChunkNode = chunk_nodes.get(chunk_pos)
		if prepared_node != null:
			prepared_node.visible = true
		_resident[chunk_pos] = true
		_collision_held[chunk_pos] = true
		if profiler.enabled:
			profiler.record("preparation", Time.get_ticks_usec() - chunk_started)
		if Time.get_ticks_usec() - started >= budget_us:
			break
	if _prep_index >= _prep_total:
		_preparing = false
	return _preparation_state()

## Finishes the queue synchronously. Used before an edit must apply.
func finish_preparation() -> void:
	while _preparing:
		step_preparation(1000000000.0)

## Drops queued work. Completed chunks keep their geometry; the caller either
## rebuilds later or tears the world down.
func cancel_preparation() -> void:
	_preparing = false
	_prep_queue.clear()
	_prep_index = 0
	_prep_total = 0

func is_preparing() -> bool:
	return _preparing

func get_preparation_progress() -> Dictionary:
	return _preparation_state()

func _preparation_state() -> Dictionary:
	return {
		"preparing": _preparing,
		"done": not _preparing,
		"completed": _prep_index,
		"total": _prep_total,
		"progress": float(_prep_index) / float(_prep_total) if _prep_total > 0 else 1.0,
	}

# ---------------------------------------------------------------------------
# Draw distance and chunk residency
# ---------------------------------------------------------------------------

## Turns chunk visibility management on for a gameplay session. Headless
## callers and existing tests keep the previous behaviour (every chunk built)
## unless they opt in, which keeps authoritative queries deterministic.
func enable_streaming(enabled: bool) -> void:
	if streaming_enabled == enabled:
		return
	terrain_jobs.cancel()
	_terrain_collision_cache.clear()
	streaming_enabled = enabled
	_stream_queue.clear()
	_stream_pending.clear()
	_stream_origin = Vector3(INF, INF, INF)

## Selects a draw-distance preset. This never regenerates terrain; it releases
## or builds rendered geometry and updates the fog that conceals the boundary.
func set_draw_distance(key: String) -> void:
	draw_distance = DrawDistance.normalized_key(key)
	_stream_origin = Vector3(INF, INF, INF)
	apply_fog_range()

func draw_distance_chunks() -> int:
	return DrawDistance.chunks(draw_distance)

## Applies the fog range belonging to the current draw distance to the scene
## environment, the decorative ocean and every water surface.
func apply_fog_range() -> void:
	var start := DrawDistance.fog_start(draw_distance)
	var end := DrawDistance.fog_end(draw_distance)
	if _environment_node != null and _environment_node.environment != null:
		var env := _environment_node.environment
		env.fog_mode = Environment.FOG_MODE_DEPTH
		env.fog_depth_begin = start
		env.fog_depth_end = end
		env.fog_depth_curve = 1.0
	if _ocean_material != null:
		_ocean_material.set_shader_parameter("fog_start", start)
		_ocean_material.set_shader_parameter("fog_end", end)
	for pos: Vector2i in chunk_nodes:
		var node: ChunkNode = chunk_nodes[pos]
		if node == null:
			continue
		var material := node.water_instance.material_override as ShaderMaterial
		if material != null:
			material.set_shader_parameter("fog_start", start)
			material.set_shader_parameter("fog_end", end)

## Sets the point the rendered region follows. Extra points only keep local
## collision, so villagers outside the view can still walk and work.
func set_stream_focus(origin: Vector3, extra: Array[Vector3] = []) -> void:
	stream_focus = origin
	stream_focus_points = extra

func is_chunk_resident(chunk_pos: Vector2i) -> bool:
	return _resident.has(chunk_pos)

## Read-only counters for the developer console, the debug overlay and tests.
func chunk_streaming_state() -> Dictionary:
	return {
		"streaming_enabled": streaming_enabled,
		"draw_distance": draw_distance,
		"draw_chunks": draw_distance_chunks(),
		"draw_blocks": int(DrawDistance.blocks(draw_distance)),
		"chunks_total": chunks.size(),
		"chunks_resident": _resident.size(),
		"chunks_collision": _collision_held.size(),
		"stream_pending": _stream_queue.size(),
		"stream_built": _stream_built,
		"stream_released": _stream_released,
		"stream_collision_built": _stream_collision_built,
	}

## Builds bounded work near the focus and releases geometry behind it. One
## chunk is always allowed to finish, so a slow build can exceed the budget.
## Returns the number of chunks built in this step.
func step_streaming(budget_ms := 4.0) -> int:
	# Explicit deterministic drain used by direct tools/tests, never the gameplay
	# frame budget. Normal streaming only polls already completed tasks.
	if async_terrain and budget_ms >= 1000000.0:
		var count := 0
		var deadline := Time.get_ticks_msec() + 30000
		while Time.get_ticks_msec() < deadline:
			count += _step_async_terrain(4.0)
			step_water_rebuilds(3.0)
			if _stream_queue.is_empty() and terrain_jobs.pending.is_empty() and terrain_jobs.active.is_empty() and terrain_jobs.ready.is_empty():
				break
			OS.delay_msec(1)
		return count
	if async_terrain and streaming_enabled and not _preparing:
		return _step_async_terrain(budget_ms)
	if not streaming_enabled or chunks.is_empty() or _preparing:
		return 0
	var step_started := Time.get_ticks_usec()
	var radius := draw_distance_chunks()
	if is_inf(_stream_origin.x) or _stream_origin.distance_squared_to(stream_focus) >= 16.0:
		var region_started := Time.get_ticks_usec()
		_refresh_stream_region(radius)
		if profiler.enabled:
			profiler.record("stream_region", Time.get_ticks_usec() - region_started)
	var focus := _focus_chunk()
	# The chunk the player stands in, and its neighbours, must exist before the
	# next movement step or collision would arrive too late. These builds are
	# deliberately unbudgeted: falling through the world is worse than a spike.
	var guarantee := DrawDistance.GUARANTEE_CHUNKS
	var guarantee_started := Time.get_ticks_usec()
	var guarantee_builds := 0
	for offset_x in range(-guarantee, guarantee + 1):
		for offset_z in range(-guarantee, guarantee + 1):
			var pos := focus + Vector2i(offset_x, offset_z)
			if chunks.has(pos) and not _resident.has(pos) and not _preparing:
				_build_stream_chunk(pos)
				guarantee_builds += 1
	if profiler.enabled and guarantee_builds > 0:
		profiler.record("guarantee_ring", Time.get_ticks_usec() - guarantee_started)
		profiler.add_count("guarantee_ring_builds", guarantee_builds)
	var villager_started := Time.get_ticks_usec()
	for point: Vector3 in stream_focus_points:
		_ensure_collision_ring(point, DrawDistance.GUARANTEE_CHUNKS)
	if profiler.enabled and not stream_focus_points.is_empty():
		profiler.record("villager_ring", Time.get_ticks_usec() - villager_started)
	var started := Time.get_ticks_usec()
	var budget_us := maxi(0, int(maxf(0.0, budget_ms) * 1000.0))
	var built := 0
	while not _stream_queue.is_empty():
		var pos: Vector2i = _stream_queue.pop_front()
		_stream_pending.erase(pos)
		if not chunks.has(pos) or _resident.has(pos):
			continue
		if _chunk_distance(pos, focus) > radius:
			continue
		_build_stream_chunk(pos)
		built += 1
		if Time.get_ticks_usec() - started >= budget_us:
			break
	if profiler.enabled:
		profiler.record("stream_step", Time.get_ticks_usec() - step_started)
		profiler.set_gauge("stream_pending", _stream_queue.size())
		profiler.set_gauge("resident_chunks", _resident.size())
	return built

## Recomputes the desired resident region, releases what is clearly outside it
## and queues the rest nearest-first.
func _refresh_stream_region(radius: int) -> void:
	_stream_origin = stream_focus
	var focus := _focus_chunk()
	var release_started := Time.get_ticks_usec()
	var released := 0
	for pos: Vector2i in _resident.keys():
		if async_terrain and released >= 2:
			break
		if _chunk_distance(pos, focus) > radius + DrawDistance.RELEASE_MARGIN_CHUNKS:
			_release_chunk_visual(pos)
			released += 1
	var collision_radius := radius + DrawDistance.COLLISION_MARGIN_CHUNKS + DrawDistance.RELEASE_MARGIN_CHUNKS
	var local_radius := DrawDistance.GUARANTEE_CHUNKS + DrawDistance.RELEASE_MARGIN_CHUNKS
	for pos: Vector2i in _collision_held.keys():
		if _chunk_distance(pos, focus) > collision_radius and not _near_focus_point(pos, local_radius):
			_release_chunk_collision(pos)
			if async_terrain:
				break
	if profiler.enabled and (released > 0 or async_terrain):
		profiler.record("release", Time.get_ticks_usec() - release_started)
		profiler.add_count("released_chunks", released)
	_stream_queue.clear()
	_stream_pending.clear()
	for offset_x in range(-radius, radius + 1):
		for offset_z in range(-radius, radius + 1):
			var pos := focus + Vector2i(offset_x, offset_z)
			if not chunks.has(pos) or _resident.has(pos):
				continue
			_stream_queue.append(pos)
			_stream_pending[pos] = true
	_stream_queue.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return _chunk_distance(a, focus) < _chunk_distance(b, focus))

func _build_stream_chunk(chunk_pos: Vector2i) -> void:
	var node: ChunkNode = chunk_nodes.get(chunk_pos)
	if node == null or not chunks.has(chunk_pos):
		return
	# Registered first so the rebuild is allowed to write surfaces.
	_resident[chunk_pos] = true
	_collision_held[chunk_pos] = true
	# During gameplay the water surface goes through the existing worker queue
	# drained by `step_water_rebuilds`, so activating a streamed chunk no longer
	# blocks the main thread on synchronous water construction. Worlds that never
	# drain that queue (direct tests, generation) keep the synchronous path.
	var deferred_water := defer_water_rebuilds
	_rebuild_chunk(chunk_pos, true, not deferred_water)
	if deferred_water and chunks[chunk_pos].has_water():
		queue_water_rebuild(chunk_pos)
		if profiler.enabled:
			profiler.add_count("stream_water_requests", 1)
	node.visible = true
	stations.on_chunk_resident(self, chunk_pos)
	fire_sources.on_chunk_resident(self, chunk_pos)
	_stream_built += 1

func _release_chunk_visual(chunk_pos: Vector2i) -> void:
	# Only the station's visual leaves with the chunk; its data and progress
	# stay in the registry and keep ticking.
	stations.on_chunk_released(chunk_pos)
	fire_sources.on_chunk_released(chunk_pos)
	terrain_jobs.invalidate(chunk_pos)
	_terrain_collision_cache.erase(chunk_pos)
	var node: ChunkNode = chunk_nodes.get(chunk_pos)
	if node != null:
		node.clear_visual()
	_resident.erase(chunk_pos)
	_water_applied_revision.erase(chunk_pos)
	_drop_water_work(chunk_pos)
	_stream_released += 1

## Drops queued (not yet dispatched) water work for a chunk that is no longer
## resident. An in-flight worker is left alone: its result is discarded by the
## residency check and never marks the revision as applied.
func _drop_water_work(chunk_pos: Vector2i) -> void:
	if not _water_pending.erase(chunk_pos):
		return
	var index := _water_queue.find(chunk_pos)
	if index >= 0:
		_water_queue.remove_at(index)

func _release_chunk_collision(chunk_pos: Vector2i) -> void:
	_collision_dirty.erase(chunk_pos)
	terrain_jobs.invalidate(chunk_pos)
	_terrain_collision_cache.erase(chunk_pos)
	var node: ChunkNode = chunk_nodes.get(chunk_pos)
	if node != null:
		node.clear_collision()
	_collision_held.erase(chunk_pos)

## Collision-only build for a chunk that is not near the player. It keeps a
## villager standing on ground that is currently outside the view. Only data
## the physics server needs is created: no terrain render mesh is retained, no
## tree MultiMesh, no vegetation and no water surface.
func _ensure_collision_ring(point: Vector3, radius: int) -> void:
	var center := _chunk_of(point)
	for offset_x in range(-radius, radius + 1):
		for offset_z in range(-radius, radius + 1):
			var pos := center + Vector2i(offset_x, offset_z)
			if not chunks.has(pos) or _collision_held.has(pos) or _resident.has(pos):
				continue
			var node: ChunkNode = chunk_nodes.get(pos)
			if node == null:
				continue
			var started := Time.get_ticks_usec()
			var geometry := ChunkMesher.build_chunk_geometry(chunks, pos, false, _ao)
			var geometry_us := Time.get_ticks_usec() - started
			var terrain_started := Time.get_ticks_usec()
			node.set_collision(geometry["faces"])
			var terrain_us := Time.get_ticks_usec() - terrain_started
			var tree_started := Time.get_ticks_usec()
			var tree_faces := Trees.collision_faces(chunks, pos)
			var tree_us := Time.get_ticks_usec() - tree_started
			node.set_tree_collision(tree_faces)
			_collision_held[pos] = true
			_stream_collision_built += 1
			if profiler.enabled:
				profiler.record("collision_only", Time.get_ticks_usec() - started)
				profiler.record("collision_only_geometry", geometry_us)
				profiler.record("collision_only_tree", tree_us)
				profiler.record("collision", terrain_us)
				profiler.add_count("collision_chunk_builds", 1)
				profiler.add_count("villager_collision_builds", 1)

func _focus_chunk() -> Vector2i:
	return _chunk_of(stream_focus)

func _chunk_of(point: Vector3) -> Vector2i:
	return WorldConfig.world_to_chunk(Vector3i(floori(point.x), 0, floori(point.z)))

func _chunk_distance(a: Vector2i, b: Vector2i) -> int:
	return maxi(absi(a.x - b.x), absi(a.y - b.y))

func _near_focus_point(chunk_pos: Vector2i, radius: int) -> bool:
	for point: Vector3 in stream_focus_points:
		if _chunk_distance(chunk_pos, _chunk_of(point)) <= radius:
			return true
	return false

# ---------------------------------------------------------------------------
# Voxel ray casting (used by building tools and available to future agents)
# ---------------------------------------------------------------------------

## Amanatides & Woo voxel traversal from [param origin] along [param direction].
## Returns {} or {position: Vector3i, normal: Vector3i, block_id: int, distance: float}.
func raycast_blocks(origin: Vector3, direction: Vector3, max_distance: float, include_beds := false, include_stations := false, include_fires := false) -> Dictionary:
	if direction.length_squared() < 0.000001:
		return {}

	var dir := direction.normalized()
	var cell := Vector3i(floori(origin.x), floori(origin.y), floori(origin.z))
	var step := Vector3i(
		1 if dir.x > 0.0 else (-1 if dir.x < 0.0 else 0),
		1 if dir.y > 0.0 else (-1 if dir.y < 0.0 else 0),
		1 if dir.z > 0.0 else (-1 if dir.z < 0.0 else 0)
	)

	var components := [dir.x, dir.y, dir.z]
	var cell_components := [cell.x, cell.y, cell.z]
	var t_max := [INF, INF, INF]
	var t_delta := [INF, INF, INF]
	for axis in range(3):
		var component: float = components[axis]
		if is_zero_approx(component):
			continue
		t_delta[axis] = absf(1.0 / component)
		var fraction: float = origin[axis] - float(cell_components[axis])
		t_max[axis] = (1.0 - fraction) / component if component > 0.0 else (-fraction) / component

	var normal := Vector3i.ZERO
	var distance := 0.0
	var guard := 0
	while distance <= max_distance and guard < 512:
		guard += 1
		if include_beds and beds.footprint.has(cell):
			var bed: Vector3i = beds.footprint[cell]
			var hit: Variant = BedSites.bounds(bed, beds.entries[bed].facing).intersects_segment(origin, origin + dir * max_distance)
			if hit is Vector3:
				return {"bed": bed, "distance": origin.distance_to(hit)}
		if include_stations and stations.footprint.has(cell):
			return {"station": cell, "distance": distance}
		if include_fires and fire_sources.footprint.has(cell):
			return {"fire_source": cell, "distance": distance}
		var block_id := get_block(cell)
		if block_id != Blocks.AIR:
			return {
				"position": cell,
				"normal": normal,
				"block_id": block_id,
				"distance": distance,
			}

		var axis := 0
		if t_max[1] < t_max[axis]:
			axis = 1
		if t_max[2] < t_max[axis]:
			axis = 2
		if t_max[axis] == INF:
			return {}

		distance = t_max[axis]
		cell_components[axis] += step[axis]
		t_max[axis] += t_delta[axis]
		normal = Vector3i.ZERO
		normal[axis] = -step[axis]
		cell = Vector3i(cell_components[0], cell_components[1], cell_components[2])

	return {}

# ---------------------------------------------------------------------------
# Structures
# ---------------------------------------------------------------------------

## Validates a structure placement without writing anything.
func can_place_structure(template_id: String, origin: Vector3i, rotation := 0, avoid := AABB()) -> Dictionary:
	var blocks := StructureLibrary.get_blocks(template_id, rotation)
	if blocks.is_empty():
		return {"ok": false, "error": "unknown structure template"}

	for entry: Dictionary in blocks:
		var world_pos: Vector3i = origin + entry["offset"]
		if not is_inside(world_pos):
			return {"ok": false, "error": "structure does not fit inside the world here"}
		if beds.footprint.has(world_pos) or beds.footprint.has(world_pos - Vector3i.UP) or stations.footprint.has(world_pos) or fire_sources.footprint.has(world_pos) or fire_sources.footprint.has(world_pos - Vector3i.UP):
			return {"ok": false, "error": "structure would overlap a bed"}
		if avoid.has_volume() and block_intersects_aabb(world_pos, avoid):
			return {"ok": false, "error": "structure would overlap the player"}

	# The shelter is hollow, so checking its block cells is not enough: a player
	# standing in the empty interior would otherwise build the hut around
	# themselves and be trapped. Reject placements whose footprint the player
	# occupies. The same full-volume check rejects tree trunks inside the hollow
	# space, which would otherwise be overwritten by the surrounding roof.
	var placed_bounds := structure_bounds(template_id, origin, rotation)
	if avoid.has_volume() and placed_bounds.has_volume() and avoid.intersects(placed_bounds):
		return {"ok": false, "error": "you are standing inside the structure footprint"}
	if placed_bounds.has_volume():
		var start := Vector3i(placed_bounds.position.floor())
		var end := Vector3i((placed_bounds.position + placed_bounds.size).ceil())
		for x in range(maxi(0, start.x), mini(chunks_x * WorldConfig.CHUNK_SIZE, end.x)):
			for y in range(maxi(0, start.y), mini(WorldConfig.WORLD_HEIGHT, end.y)):
				for z in range(maxi(0, start.z), mini(chunks_z * WorldConfig.CHUNK_SIZE, end.z)):
					if Blocks.is_tree(get_block(Vector3i(x, y, z))):
						return {"ok": false, "error": "structure would intersect a tree trunk"}

	return {"ok": true, "error": "", "cells": blocks.size()}

## World-space bounding box of a structure placement (footprint + height).
func structure_bounds(template_id: String, origin: Vector3i, rotation := 0) -> AABB:
	var local_bounds := StructureLibrary.get_bounds(template_id, rotation)
	return AABB(local_bounds.position + Vector3(origin), local_bounds.size)

## Places a structure using the same set_blocks() API as manual edits.
## Returns {ok: bool, error: String, cells: int}.
func place_structure(template_id: String, origin: Vector3i, rotation := 0, avoid := AABB()) -> Dictionary:
	var check := can_place_structure(template_id, origin, rotation, avoid)
	if not check["ok"]:
		return check

	var edits: Array = []
	for entry: Dictionary in StructureLibrary.get_blocks(template_id, rotation):
		edits.append({"position": origin + entry["offset"], "block": entry["block"]})

	if not set_blocks(edits, true):
		return {"ok": false, "error": "could not write the structure blocks", "cells": 0}

	structure_placed.emit(template_id, origin)
	return {"ok": true, "error": "", "cells": edits.size()}

func block_intersects_aabb(world_pos: Vector3i, box: AABB) -> bool:
	return VoxelWorld.block_overlaps(world_pos, box)

static func block_overlaps(world_pos: Vector3i, box: AABB) -> bool:
	var block_min := Vector3(world_pos)
	var block_max := block_min + Vector3.ONE
	return (
		block_max.x > box.position.x and block_min.x < box.end.x
		and block_max.y > box.position.y and block_min.y < box.end.y
		and block_max.z > box.position.z and block_min.z < box.end.z
	)

# ---------------------------------------------------------------------------
# Persistence helpers (format and IO live in SaveManager)
# ---------------------------------------------------------------------------

func to_save_data(player_position: Vector3, player_look: Vector2, actor: SurvivalState = null, survival_mode := true, low := false) -> Dictionary:
	var payload := SaveManager.build_payload(
		world_seed, chunks_x, chunks_z, spawn_position, player_position, player_look, chunks
	)
	payload.generation_version = generation_version
	if generation_version >= WorldGenerator.V9_NATURAL_VERSION:
		payload.generation_settings = GenerationSettings.normalized(generation_settings)
	payload.beds = []
	for cell: Vector3i in beds.entries:
		var facing: int = beds.entries[cell].facing
		payload.beds.append([cell.x, cell.y, cell.z, facing])
		# Include supporting terrain so the loader can validate beds before
		# replacing the current session, even in otherwise untouched chunks.
		for part: Vector3i in [cell, cell + BedSites.DIRECTIONS[facing]]:
			var chunk_pos := WorldConfig.world_to_chunk(part)
			var key := "%d,%d" % [chunk_pos.x, chunk_pos.y]
			if not payload.chunks.has(key):
				payload.chunks[key] = Marshalls.raw_to_base64(chunks[chunk_pos].blocks)
	payload.stations = stations.save_data()
	# A station's own chunk and its supporting chunk are stored even when they
	# are otherwise untouched, so a load can validate the placement before the
	# current session is replaced.
	for row: Dictionary in payload.stations:
		var coords: Array = row.cell
		var station_cell := Vector3i(int(coords[0]), int(coords[1]), int(coords[2]))
		for part: Vector3i in [station_cell, station_cell + Vector3i.DOWN]:
			var chunk_pos := WorldConfig.world_to_chunk(part)
			var key := "%d,%d" % [chunk_pos.x, chunk_pos.y]
			if not payload.chunks.has(key):
				payload.chunks[key] = Marshalls.raw_to_base64(chunks[chunk_pos].blocks)
	payload.campfires = fire_sources.save_data()
	payload.campfire_cooking = campfire_cooking.save_data()
	payload.settlements = settlements.save_data()
	payload.settlement_knowledge = settlement_knowledge.save_data()
	for row: Dictionary in payload.campfires:
		var coords: Array = row.cell
		var fire_cell := Vector3i(int(coords[0]), int(coords[1]), int(coords[2]))
		for part: Vector3i in [fire_cell, fire_cell + Vector3i.DOWN, fire_cell + Vector3i.UP]:
			var chunk_pos := WorldConfig.world_to_chunk(part)
			var key := "%d,%d" % [chunk_pos.x, chunk_pos.y]
			if not payload.chunks.has(key):
				payload.chunks[key] = Marshalls.raw_to_base64(chunks[chunk_pos].blocks)
	payload.ground_items = []
	for cell: Vector3i in drops:
		var row := [cell.x, cell.y, cell.z, drops[cell].get_meta("item"), drops[cell].get_meta("count")]
		if drops[cell].has_meta("burn_remaining"):
			row.append(drops[cell].get_meta("burn_remaining"))
		payload.ground_items.append(row)
	payload.agriculture = farm.save_data()
	payload.clock = clock.save_data()
	payload.weather = {
		"is_raining": is_raining,
		"rain_remaining_minutes": rain_remaining_minutes,
		"next_rain_minutes": next_rain_minutes,
	}
	var player_state := actor if actor != null else SurvivalState.new(Inventory.PLAYER_CAPACITY)
	if player_state.inventory.capacity != Inventory.PLAYER_CAPACITY:
		var migrated := SurvivalState.new(Inventory.PLAYER_CAPACITY)
		migrated.restore(player_state.save_data())
		player_state = migrated
	payload.player.survival = player_state.save_data()
	payload.player.mode = "survival" if survival_mode else "creative"
	payload.player.crouched = low
	payload.placed_resources = []
	var paid_resources: Array = []
	for cell: Vector3i in placed_resources:
		var coords := [cell.x, cell.y, cell.z]
		payload.placed_resources.append(coords)
		if not placed_resources[cell]:
			paid_resources.append(coords)
	if not paid_resources.is_empty():
		payload.paid_resources = paid_resources
	payload.boats = []
	for boat: Boat in boats:
		if is_instance_valid(boat):
			payload.boats.append(boat.to_save_entry())
	return payload

## Validates the payload first, so a rejected save never mutates the world.
## [param defer_render] starts a bounded incremental preparation instead of
## rebuilding every chunk synchronously; existing callers keep the old default.
func apply_save_data(payload: Dictionary, defer_render := false) -> String:
	var validation_error := SaveManager.validate_payload(payload)
	if validation_error != "":
		return validation_error

	var decoded := SaveManager.decode_chunks(payload)
	if not decoded["ok"]:
		return String(decoded["error"])

	var loaded: Dictionary = decoded["chunks"]
	for chunk_pos: Vector2i in loaded.keys():
		var chunk_index: Vector2i = chunk_pos
		if chunk_index.x < 0 or chunk_index.x >= int(payload["chunks_x"]):
			return "save contains a chunk outside the world"
		if chunk_index.y < 0 or chunk_index.y >= int(payload["chunks_z"]):
			return "save contains a chunk outside the world"

	var farm_error := Agriculture.validate_saved(payload, loaded)
	if farm_error != "":
		return farm_error
	var bed_error := BedSites.validate_saved(payload, loaded)
	if bed_error != "":
		return bed_error
	var station_error := ProcessingStations.validate_saved(payload, loaded)
	if station_error != "":
		return station_error
	var fire_world_error := FireSources.validate_saved_world(payload, loaded)
	if fire_world_error != "":
		return fire_world_error
	var cooking_error := CampfireCooking.validate_saved(payload, loaded)
	if cooking_error != "":
		return cooking_error
	var saved_drops := {}
	var rows: Variant = payload.get("ground_items", [])
	if not rows is Array or rows.size() > DROP_LIMIT:
		return "invalid ground items"
	for row: Variant in rows:
		if not row is Array or row.size() not in [4, 5, 6] or not Items.DEFINITIONS.has(row[3]):
			return "invalid ground item"
		if not Items.whole(row[0], 0, int(payload.chunks_x) * CHUNK_SIZE - 1) or not Items.whole(row[2], 0, int(payload.chunks_z) * CHUNK_SIZE - 1) or not Items.whole(row[1], 0, WorldConfig.WORLD_HEIGHT - 1):
			return "invalid ground item position"
		var location := Vector3i(row[0], row[1], row[2])
		if saved_drops.has(location):
			return "duplicate ground item"
		var quantity: Variant = row[4] if row.size() == 5 else 1
		if not Items.whole(quantity, 1, Items.DEFINITIONS[row[3]].stack):
			return "invalid ground item count"
		if row[3] in ["lit_torch", "used_torch"]:
			if row.size() != 6 or quantity != 1 or not (row[5] is int or row[5] is float) or not is_finite(float(row[5])) or float(row[5]) <= FireState.EPSILON or float(row[5]) > FireBalance.TORCH_BURN_SECONDS:
				return "invalid ground torch fuel"
		elif row[3] == "spent_torch":
			if row.size() != 6 or quantity != 1 or not (row[5] is int or row[5] is float) or float(row[5]) != 0.0:
				return "invalid spent torch state"
		elif row.size() == 6:
			return "unexpected ground item state"
		var terrain: PackedByteArray = loaded.get(WorldConfig.world_to_chunk(location), PackedByteArray())
		var terrain_id := int(terrain[WorldConfig.chunk_index(WorldConfig.local_from_world(location))]) if not terrain.is_empty() else Blocks.AIR
		# Ground items may share a cell with water: runtime flow explicitly keeps
		# those pickups from damming the simulation. Solid terrain is still invalid.
		if terrain.is_empty() or (terrain_id != Blocks.AIR and not Blocks.is_water(terrain_id)):
			return "ground item intersects terrain"
		saved_drops[location] = [row[3], int(quantity), float(row[5]) if row.size() == 6 else -1.0]
	var protected_cells := {}
	for coords: Array in payload.get("placed_resources", []):
		var cell := Vector3i(int(coords[0]), int(coords[1]), int(coords[2]))
		var data: PackedByteArray = loaded.get(WorldConfig.world_to_chunk(cell), PackedByteArray())
		if data.is_empty() or not Items.HARVEST.get(int(data[WorldConfig.chunk_index(WorldConfig.local_from_world(cell))]), {}).has("item"):
			return "protected resource does not match saved terrain"
		protected_cells[cell] = true
	for coords: Array in payload.get("paid_resources", []):
		protected_cells[Vector3i(int(coords[0]), int(coords[1]), int(coords[2]))] = false

	# Skip the first build: loaded chunks are swapped in below and rebuilt once.
	generation_version = int(payload.get("generation_version", 1))
	generation_settings = GenerationSettings.normalized(payload.get("generation_settings", {}))
	if generation_version < WorldGenerator.V9_NATURAL_VERSION:
		generation_settings = {}
	generate(int(payload["seed"]), int(payload["chunks_x"]), int(payload["chunks_z"]), false)

	for chunk_pos: Vector2i in loaded.keys():
		var chunk: Chunk = chunks.get(chunk_pos)
		if chunk == null:
			continue
		if int(payload.format_version) < 3:
			# Old saves have no ownership list. Recognise builder-added resource
			# blocks by comparing the saved chunk to its original seed data.
			var raw: PackedByteArray = loaded[chunk_pos]
			for i in range(raw.size()):
				if raw[i] != chunk.blocks[i] and Items.HARVEST.get(int(raw[i]), {}).has("item"):
					var local := Vector3i(i % CHUNK_SIZE, i / (CHUNK_SIZE * CHUNK_SIZE), (i / CHUNK_SIZE) % CHUNK_SIZE)
					protected_cells[WorldConfig.chunk_origin(chunk_pos) + local] = true
		var generated := chunk.blocks.duplicate()
		chunk.replace_all(loaded[chunk_pos])
		# Loading replaces voxel bytes outside set_blocks(), so bump the chunk
		# revision that background builds are validated against.
		_chunk_revisions[chunk_pos] = int(_chunk_revisions.get(chunk_pos, 0)) + 1
		for i in range(chunk.blocks.size()):
			if Blocks.is_water(chunk.blocks[i]) or generated[i] != chunk.blocks[i]:
				var local := Vector3i(i % CHUNK_SIZE, i / (CHUNK_SIZE * CHUNK_SIZE), (i / CHUNK_SIZE) % CHUNK_SIZE)
				water.changed(WorldConfig.chunk_origin(chunk_pos) + local)

	farm.restore(payload.get("agriculture", []))
	for location: Vector3i in saved_drops:
		var saved_item: Array = saved_drops[location]
		spawn_drop(location, saved_item[0], saved_item[1])
		if saved_item[2] >= 0.0:
			drops[location].set_meta("burn_remaining", saved_item[2])
	_clear_boats()
	for entry: Variant in payload.get("boats", []):
		if not entry is Dictionary:
			continue
		var values: Array = entry.get("position", [])
		if values.size() != 3:
			continue
		var origin := Vector3(float(values[0]), float(values[1]), float(values[2]))
		spawn_boat_at(origin, float(entry.get("heading", 0.0)), String(entry.get("id", "")))
	for row: Array in payload.get("beds", []):
		beds.place(self, Vector3i(row[0], row[1], row[2]), int(row[3]))
	var station_restore := stations.restore(self, payload.get("stations", []))
	if station_restore != "":
		return station_restore
	var fire_restore := fire_sources.restore(self, payload.get("campfires", []))
	if fire_restore != "":
		return fire_restore
	var cooking_restore := campfire_cooking.restore(fire_sources, payload.get("campfire_cooking", []))
	if cooking_restore != "":
		return cooking_restore
	var settlement_rows: Variant = payload.get("settlements", [])
	var settlement_restore := settlements.restore(settlement_rows)
	if settlement_restore != "":
		return settlement_restore
	settlement_knowledge.restore(payload.get("settlement_knowledge", {}))
	# A save may contain stale communal directories from a removed settlement.
	# Keep knowledge scoped to settlements that survived authoritative restore;
	# orphaned ids must never become usable after a world load.
	for settlement_id: String in settlement_knowledge.directories.keys().duplicate():
		if not settlements.has(settlement_id):
			settlement_knowledge.remove(settlement_id)
	placed_resources = protected_cells
	clock = SimulationClock.new()
	if int(payload.format_version) >= 3:
		clock.restore(payload.clock)
	_restore_weather(payload.get("weather", null))
	_sky_minute = -1
	update_daylight()
	if payload.has("spawn"):
		spawn_position = _vector3_from_array(payload["spawn"], spawn_position)

	if int(payload.format_version) < 3:
		establish_spring()
	if defer_render:
		begin_preparation()
	else:
		rebuild_all()
	return ""

static func _vector3_from_array(values: Array, fallback: Vector3) -> Vector3:
	if values.size() < 3:
		return fallback
	return Vector3(float(values[0]), float(values[1]), float(values[2]))

static func _destroy_node(node: Node) -> void:
	if node == null or not is_instance_valid(node):
		return
	if node.is_inside_tree():
		node.queue_free()
		return
	var parent := node.get_parent()
	if parent != null:
		parent.remove_child(node)
	node.free()


var _ocean_horizon: Node3D
var _ocean_material: ShaderMaterial

## One continuous, non-colliding ocean sheet under the simulated waterline.
## It spans the playable rectangle and the sea beyond it, so the finite map edge
## never shows as a seam. It sits well below the authoritative water surface,
## removing the near-coplanar overlap that caused altitude-dependent flicker.
func _build_ocean_horizon() -> void:
	if not WorldGenerator.is_natural_version(generation_version):
		return
	if is_instance_valid(_ocean_horizon):
		_ocean_horizon.free()
	_ocean_horizon = Node3D.new()
	_ocean_horizon.name = "OceanHorizon"
	add_child(_ocean_horizon)
	var width := float(chunks_x * WorldConfig.CHUNK_SIZE)
	var depth := float(chunks_z * WorldConfig.CHUNK_SIZE)
	var reach := GraphicsConfig.OCEAN_REACH
	# Simulated ocean water spans y=12..13. A plane at y=12.25 is above the
	# seabed but 0.75 m below the water surface: no coplanar faces, and shallow
	# water still blends over a coherent dark ocean colour instead of bright
	# exposed seabed.
	var y := float(WorldGenerator.V8_SEA_LEVEL) + GraphicsConfig.OCEAN_SURFACE_OFFSET
	var vertices := PackedVector3Array([
		Vector3(-reach, y, -reach), Vector3(width + reach, y, -reach),
		Vector3(width + reach, y, depth + reach), Vector3(-reach, y, depth + reach),
	])
	var normals := PackedVector3Array([Vector3.UP, Vector3.UP, Vector3.UP, Vector3.UP])
	var uvs := PackedVector2Array([Vector2.ZERO, Vector2.ZERO, Vector2.ZERO, Vector2.ZERO])
	var indices := PackedInt32Array([0, 1, 2, 0, 2, 3])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	_ocean_material = ShaderMaterial.new()
	_ocean_material.shader = preload("res://scripts/world/ocean.gdshader")
	_ocean_material.set_shader_parameter("shallow_color", GraphicsConfig.OCEAN_SHALLOW)
	_ocean_material.set_shader_parameter("deep_color", GraphicsConfig.OCEAN_DEEP)
	_ocean_material.set_shader_parameter("horizon_color", GraphicsConfig.OCEAN_HORIZON)
	_ocean_material.set_shader_parameter("foam_color", GraphicsConfig.OCEAN_FOAM)
	_ocean_material.set_shader_parameter("wave_speed", GraphicsConfig.OCEAN_WAVE_SPEED)
	_ocean_material.set_shader_parameter("world_min", Vector2.ZERO)
	_ocean_material.set_shader_parameter("world_max", Vector2(width, depth))
	_ocean_material.set_shader_parameter("fog_start", DrawDistance.fog_start(draw_distance))
	_ocean_material.set_shader_parameter("fog_end", DrawDistance.fog_end(draw_distance))
	_ocean_material.set_shader_parameter("animation", 1.0 if effect_preferences.get("water", true) else 0.0)
	var sheet := MeshInstance3D.new()
	sheet.mesh = mesh
	sheet.material_override = _ocean_material
	sheet.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_ocean_horizon.add_child(sheet)


func inside_offshore_limit(point: Vector3) -> bool:
	if not WorldGenerator.is_natural_version(generation_version):
		return true
	return point.x >= 2.0 and point.z >= 2.0 and point.x <= chunks_x * WorldConfig.CHUNK_SIZE - 2.0 and point.z <= chunks_z * WorldConfig.CHUNK_SIZE - 2.0

## Streaming worker application is main-thread only. Direct callers retain the
## deterministic synchronous path unless the session opts in.
func _step_async_terrain(budget_ms: float) -> int:
	var started := Time.get_ticks_usec()
	var radius := draw_distance_chunks()
	if is_inf(_stream_origin.x) or _stream_origin.distance_squared_to(stream_focus) >= 16.0 or _has_distant_residents(radius):
		_refresh_stream_region(radius)
	var queue_started := Time.get_ticks_usec()
	var wanted_started := queue_started
	var wanted := {}
	# Safety requests precede visual requests and are deduplicated per chunk.
	var points: Array[Vector3] = [stream_focus]
	points.append_array(stream_focus_points)
	for point: Vector3 in points:
		var center := _chunk_of(point)
		for dz in range(-2, 3):
			for dx in range(-2, 3):
				var pos := center + Vector2i(dx, dz)
				if chunks.has(pos) and (not _collision_held.has(pos) or _collision_dirty.has(pos)):
					wanted[pos] = true
	# Entries can fall out of the radius by a single chunk when the focus moves
	# less than the refresh distance. They are visual targets only, so drop them
	# instead of rebuilding a surface the draw distance no longer shows.
	var stale_queue := 0
	var focus_chunk := _focus_chunk()
	for pos: Vector2i in _stream_queue:
		if _chunk_distance(pos, focus_chunk) > radius:
			stale_queue += 1
			continue
		wanted[pos] = true
	if stale_queue > 0:
		var kept: Array[Vector2i] = []
		for pos: Vector2i in _stream_queue:
			if _chunk_distance(pos, focus_chunk) > radius:
				_stream_pending.erase(pos)
				continue
			kept.append(pos)
		_stream_queue = kept
	for pos: Vector2i in terrain_jobs.pending.keys() + terrain_jobs.active.keys() + terrain_jobs.ready.keys():
		if _resident.has(pos) or _collision_held.has(pos):
			wanted[pos] = true

	for pos: Vector2i in wanted:
		if _terrain_collision_cache.has(pos):
			var cached: Dictionary = _terrain_collision_cache[pos]
			if (terrain_jobs.matches(cached, _chunk_revisions) and cached.job.ao == _ao
				and cached.job.grass_quality == _effective_grass_quality()
				and cached.job.bed_revision == beds.revision
				and cached.job.footprint_revision == _structure_footprint_revision):
				cached["reuse_collision"] = true
				terrain_jobs.ready[pos] = cached
				terrain_jobs.pending.erase(pos)
			_terrain_collision_cache.erase(pos)
		if not terrain_jobs.active.has(pos) and not terrain_jobs.ready.has(pos):
			terrain_jobs.request(pos)
	if profiler.enabled:
		profiler.record("terrain_queue_wanted", Time.get_ticks_usec() - wanted_started)
	var collect_started := Time.get_ticks_usec()
	terrain_jobs.collect(_chunk_revisions)
	for pos: Vector2i in terrain_jobs.pending.keys():
		if not wanted.has(pos):
			terrain_jobs.pending.erase(pos)
	var sort_started := Time.get_ticks_usec()
	if profiler.enabled:
		profiler.record("terrain_queue_collect", sort_started - collect_started)
	terrain_jobs.pending = _ordered_by_priority(terrain_jobs.pending)
	var ready_coords := terrain_jobs.ready.keys()
	ready_coords.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return _terrain_priority(a) < _terrain_priority(b))
	if profiler.enabled:
		profiler.record("terrain_queue_sort", Time.get_ticks_usec() - sort_started)
		profiler.record("terrain_queue", Time.get_ticks_usec() - queue_started)
	var applied := 0
	for pos: Vector2i in ready_coords:
		var entry: Dictionary = terrain_jobs.ready[pos]
		terrain_jobs.ready.erase(pos)
		if not wanted.has(pos):
			terrain_jobs.discarded += 1
			continue
		if not terrain_jobs.matches(entry, _chunk_revisions) or entry.job.ao != _ao:
			terrain_jobs.stale += 1
			terrain_jobs.request(pos)
			continue
		var job: ChunkMesher.Job = entry.job
		var apply_started := Time.get_ticks_usec()
		var node: ChunkNode = chunk_nodes[pos]
		var visual := _chunk_distance(pos, _focus_chunk()) <= radius
		var collision_started := Time.get_ticks_usec()
		if not entry.get("reuse_collision", false):
			var collision_times := node.set_collision(job.geometry["faces"], null, profiler.enabled)
			if profiler.enabled:
				profiler.record("terrain_shape_construct", collision_times.build_us)
				profiler.record("terrain_shape_attach", collision_times.attach_us)
		if profiler.enabled:
			profiler.record("terrain_collision_apply", Time.get_ticks_usec() - collision_started)
		var markers: Trees.Markers = entry.get("markers", null)
		if markers == null:
			markers = Trees.scan(chunks, pos)
		if not entry.get("reuse_collision", false):
			node.set_tree_collision(Trees.collision_faces_from(markers))
		_collision_held[pos] = true
		_collision_dirty.erase(pos)
		if visual:
			var mesh_started := Time.get_ticks_usec()
			var mesh := ChunkMesher.mesh_from_geometry(job.geometry)
			var attach_started := Time.get_ticks_usec()
			node.set_visual(mesh, _material)
			if profiler.enabled:
				profiler.record("terrain_mesh_construct", attach_started - mesh_started)
				profiler.record("terrain_mesh_attach", Time.get_ticks_usec() - attach_started)
			if profiler.enabled:
				profiler.record("terrain_mesh_construct_assign", Time.get_ticks_usec() - mesh_started)
			node.set_trees(Trees.build_chunk_from(markers), PackedVector3Array(), false)
			node.set_vegetation(Vegetation.build_chunk_vegetation(chunks, pos, _vegetation_exclusions()), _plant_material)
			var grass_data: Dictionary = job.grass_data
			if (job.grass_quality != _effective_grass_quality() or job.bed_revision != beds.revision
				or job.footprint_revision != _structure_footprint_revision):
				grass_data = GrassCover.build_chunk_data(
					chunks, pos, _effective_grass_quality(), biome_environment, _vegetation_exclusions()
				)
			node.set_decorative_grass(grass_data, _grass_material)
			node.update_grass_lod(Vector2(stream_focus.x, stream_focus.z), GrassCover.visibility_distance(_effective_grass_quality()))
			_resident[pos] = true
			_stream_built += 1
			node.visible = true
			_stream_queue.erase(pos)
			_stream_pending.erase(pos)
			if chunks[pos].has_water():
				queue_water_rebuild(pos)
			else:
				node.water_instance.mesh = null
				_water_applied_revision[pos] = int(_chunk_revisions.get(pos, 0))
		else:
			_stream_collision_built += 1
			entry["markers"] = markers
			_terrain_collision_cache[pos] = entry
		chunk_rebuilt.emit(pos)
		if profiler.enabled:
			profiler.add_count("visual_chunk_builds" if visual else "collision_chunk_builds", 1)
			profiler.record("terrain_worker", job.elapsed_us)
			profiler.record("terrain_apply", Time.get_ticks_usec() - apply_started)
		applied += 1
		if applied >= 2 or Time.get_ticks_usec() - started >= int(budget_ms * 1000.0):
			break
	var snapshot_before := terrain_jobs.snapshot_us
	var active_before := terrain_jobs.active.size()
	var water_reservation := _water_jobs.size()
	if not _water_queue.is_empty() and (terrain_jobs.limit > 1 or not _single_job_terrain_turn):
		water_reservation = maxi(water_reservation, 1)
	terrain_jobs.dispatch(
		chunks, _chunk_revisions, _ao, water_reservation,
		_effective_grass_quality(), biome_environment, _vegetation_exclusions(),
		beds.revision, _structure_footprint_revision
	)
	if terrain_jobs.limit == 1 and terrain_jobs.active.size() > active_before:
		_single_job_terrain_turn = false
	if profiler.enabled:
		profiler.record("terrain_snapshot", terrain_jobs.snapshot_us - snapshot_before)
		profiler.record("terrain_apply_step", Time.get_ticks_usec() - started)
		profiler.set_gauge("terrain_pending", terrain_jobs.pending.size())
		profiler.set_gauge("terrain_active", terrain_jobs.active.size())
		profiler.set_gauge("terrain_ready", terrain_jobs.ready.size())
		profiler.set_gauge("terrain_stale", terrain_jobs.stale)
		profiler.set_gauge("terrain_discarded", terrain_jobs.discarded)
		profiler.set_gauge("terrain_failures", terrain_jobs.failures)
		profiler.set_gauge("collision_pending", _collision_dirty.size())
		profiler.set_gauge("terrain_snapshot_total_us", terrain_jobs.snapshot_us)
		profiler.set_gauge("resident_chunks", _resident.size())
	return applied

## Check the swept actor footprint before physics movement. Missing collision
## queues safety work; the actor retains its current supported position.
func collision_ready_for_motion(origin: Vector3, motion: Vector3) -> bool:
	if not async_terrain or not streaming_enabled:
		return true
	# Sliding can deflect motion sideways. Check its conservative horizontal
	# envelope, including the capsule margin, rather than only the input ray.
	if not origin.is_finite() or not motion.is_finite():
		return false
	var reach := motion.length() + 0.5
	var first := _chunk_of(origin - Vector3(reach, 0, reach))
	var last := _chunk_of(origin + Vector3(reach, 0, reach))
	for z in range(maxi(0, first.y), mini(chunks_z - 1, last.y) + 1):
		for x in range(maxi(0, first.x), mini(chunks_x - 1, last.x) + 1):
			var pos := Vector2i(x, z)
			if chunks.has(pos) and (not _collision_held.has(pos) or _collision_dirty.has(pos)):
				terrain_jobs.request(pos)
				if profiler.enabled:
					profiler.add_count("collision_readiness_waits", 1)
				return false
	return true

## Orders queued chunks for dispatch in priority order without a comparator
## sort. A comparator recomputes the priority of both chunks for every
## comparison; while a draw-distance change has several hundred chunks queued
## that alone cost up to 96 ms of a frame. Priorities are small integers, so one
## priority pass plus a bucket walk gives the same order in linear time.
func _ordered_by_priority(entries: Dictionary) -> Dictionary:
	if entries.size() <= 1:
		return entries
	var focus_chunks: Array[Vector2i] = [_focus_chunk()]
	for point: Vector3 in stream_focus_points:
		focus_chunks.append(_chunk_of(point))
	var buckets: Array = []
	for pos: Vector2i in entries:
		var distance := _chunk_distance(pos, focus_chunks[0])
		for other: Vector2i in focus_chunks:
			distance = mini(distance, _chunk_distance(pos, other))
		# Chunks that already hold collision go after the ones that still need
		# it, exactly as `_terrain_priority` orders them.
		var priority := distance if not _collision_held.has(pos) or _collision_dirty.has(pos) else distance + 100
		while buckets.size() <= priority:
			buckets.append([])
		buckets[priority].append(pos)
	var ordered := {}
	for bucket: Array in buckets:
		for pos: Vector2i in bucket:
			ordered[pos] = true
	return ordered

func _terrain_priority(coord: Vector2i) -> int:
	var distance := _chunk_distance(coord, _focus_chunk())
	for point: Vector3 in stream_focus_points:
		distance = mini(distance, _chunk_distance(coord, _chunk_of(point)))
	return distance if not _collision_held.has(coord) or _collision_dirty.has(coord) else distance + 100

func _has_distant_residents(radius: int) -> bool:
	for coord: Vector2i in _resident:
		if _chunk_distance(coord, _focus_chunk()) > radius + DrawDistance.RELEASE_MARGIN_CHUNKS:
			return true
	var collision_radius := radius + DrawDistance.COLLISION_MARGIN_CHUNKS + DrawDistance.RELEASE_MARGIN_CHUNKS
	for coord: Vector2i in _collision_held:
		if _chunk_distance(coord, _focus_chunk()) > collision_radius and not _near_focus_point(coord, DrawDistance.GUARANTEE_CHUNKS + DrawDistance.RELEASE_MARGIN_CHUNKS):
			return true
	return false

func _effective_grass_quality() -> String:
	return GraphicsConfig.vegetation_quality(_vegetation_quality, _graphics_preset)

func _vegetation_exclusions() -> Dictionary:
	var excluded: Dictionary = beds.footprint.duplicate()
	for footprint: Dictionary in [stations.footprint, fire_sources.footprint]:
		for cell: Vector3i in footprint:
			excluded[cell] = true
			excluded[cell + Vector3i.UP] = true
	return excluded

func _refresh_structure_vegetation(cell: Vector3i) -> void:
	_structure_footprint_revision += 1
	queue_runtime_rebuild(WorldConfig.world_to_chunk(cell), true)

func _apply_decorative_grass(chunk_pos: Vector2i, node: ChunkNode) -> void:
	var quality := _effective_grass_quality()
	if quality == GrassCover.QUALITY_OFF:
		node.set_decorative_grass({}, _grass_material)
		return
	var data := GrassCover.build_chunk_data(chunks, chunk_pos, quality, biome_environment, _vegetation_exclusions())
	node.set_decorative_grass(data, _grass_material)
	node.update_grass_lod(Vector2(stream_focus.x, stream_focus.z), GrassCover.visibility_distance(quality))

func _refresh_resident_grass() -> void:
	var quality := _effective_grass_quality()
	var max_dist := GrassCover.visibility_distance(quality)
	var focus_xz := Vector2(stream_focus.x, stream_focus.z)
	for pos: Vector2i in _resident.keys():
		var node: ChunkNode = chunk_nodes.get(pos)
		if node == null:
			continue
		if quality == GrassCover.QUALITY_OFF:
			node.set_decorative_grass({}, _grass_material)
		else:
			node.set_decorative_grass(
				GrassCover.build_chunk_data(chunks, pos, quality, biome_environment, _vegetation_exclusions()),
				_grass_material
			)
			node.update_grass_lod(focus_xz, max_dist)

func _refresh_bed_grass(cell: Vector3i, facing: int) -> void:
	var visited := {}
	for part: Vector3i in [cell, cell + BedSites.DIRECTIONS[facing]]:
		var cpos := WorldConfig.world_to_chunk(part)
		if visited.has(cpos):
			continue
		visited[cpos] = true
		if streaming_enabled and not _resident.has(cpos):
			continue
		var node: ChunkNode = chunk_nodes.get(cpos)
		if node != null:
			_apply_decorative_grass(cpos, node)

func _step_grass_lod() -> void:
	if _resident.is_empty():
		return
	var focus_xz := Vector2(stream_focus.x, stream_focus.z)
	if not is_inf(_grass_lod_focus.x) and focus_xz.distance_squared_to(_grass_lod_focus) < 4.0:
		return
	_update_grass_lods(false)

func _update_grass_lods(force := false) -> void:
	var focus_xz := Vector2(stream_focus.x, stream_focus.z)
	if not force and not is_inf(_grass_lod_focus.x) and focus_xz.distance_squared_to(_grass_lod_focus) < 0.01:
		return
	_grass_lod_focus = focus_xz
	var max_dist := GrassCover.visibility_distance(_effective_grass_quality())
	for pos: Vector2i in _resident.keys():
		var node: ChunkNode = chunk_nodes.get(pos)
		if node != null:
			node.update_grass_lod(focus_xz, max_dist)

func _navigation_changed(_cell: Vector3i, _block: int) -> void:
	navigation_revision += 1

func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		navigation.clear()
