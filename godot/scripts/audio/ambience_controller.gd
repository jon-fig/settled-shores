class_name AmbienceController
extends Node
## Environmental layer: a soft wind bed, ocean wash near water, occasional
## daytime birdsong and a quiet night bed. It runs independently of the music
## scheduler and stays audible between compositions.
##
## Terrain is sampled once per second in a small footprint around the player
## instead of every frame, which keeps the cost negligible while still letting
## the ocean swell as the player approaches a shoreline.

const WIND_GAIN := 0.40
const OCEAN_GAIN := 0.85
const LAKE_GAIN := 0.65
const RAIN_GAIN := 0.70
const NIGHT_GAIN := 0.55
const BIRD_GAIN := 0.45
const SAMPLE_SECONDS := 1.0
const BIRD_MIN_SECONDS := 12.0
const BIRD_MAX_SECONDS := 35.0
const WATER_RADIUS := 4
const RAMP_PER_SECOND := 0.45

var library: AudioLibrary
var enabled := true
var is_day := true
## Smoothed water proximity in the range 0..1, exposed for diagnostics and tests.
## `water_level` is the ocean bed; `freshwater_level` covers lakes, ponds and
## rivers above sea level.
var water_level := 0.0
var freshwater_level := 0.0

var _wind: AudioStreamPlayer
var _ocean: AudioStreamPlayer
var _lake: AudioStreamPlayer
var _rain: AudioStreamPlayer
var _night: AudioStreamPlayer
var _birds_player: AudioStreamPlayer
var _birds: Array[AudioStream] = []
var _bird_index := 0
var _sample_timer := 0.0
var _bird_timer := 0.0
var _rng := RandomNumberGenerator.new()

func setup(audio_library: AudioLibrary, seed_value := 0) -> void:
	library = audio_library
	if seed_value == 0:
		_rng.randomize()
	else:
		_rng.seed = seed_value
	_wind = _player("Wind")
	_ocean = _player("Ocean")
	_lake = _player("Lake")
	_rain = _player("Rain")
	_night = _player("Night")
	_birds_player = _player("Birds")
	_wind.stream = library.resource(String(AudioLibrary.AMBIENCE["wind"]))
	_ocean.stream = library.resource(String(AudioLibrary.AMBIENCE["ocean"]))
	_lake.stream = library.resource(String(AudioLibrary.AMBIENCE["lake"]))
	_rain.stream = library.resource(String(AudioLibrary.AMBIENCE["rain"]))
	_night.stream = library.resource(String(AudioLibrary.AMBIENCE["night"]))
	_birds = library.streams("birds")
	_bird_timer = _rng.randf_range(BIRD_MIN_SECONDS, BIRD_MAX_SECONDS)

func _player(node_name: String) -> AudioStreamPlayer:
	var player := AudioStreamPlayer.new()
	player.name = node_name
	player.bus = AudioDirector.BUS_AMBIENCE
	player.volume_db = AudioDirector.volume_db(0.0)
	add_child(player)
	return player

## Starts the looping beds. Safe to call when files are missing: the players
## simply stay silent.
func attach() -> void:
	water_level = 0.0
	freshwater_level = 0.0
	_sample_timer = 0.0
	_bird_timer = _rng.randf_range(BIRD_MIN_SECONDS, BIRD_MAX_SECONDS)
	for player: AudioStreamPlayer in [_wind, _ocean, _lake, _rain, _night]:
		if player == null or player.stream == null:
			continue
		player.volume_db = AudioDirector.volume_db(0.0)
		if not player.playing:
			player.play()

func detach() -> void:
	for player: AudioStreamPlayer in [_wind, _ocean, _lake, _rain, _night, _birds_player]:
		if player != null and player.playing:
			player.stop()
	water_level = 0.0
	freshwater_level = 0.0

## Advances the layer. `player` may be null while a world is still loading.
func update(delta: float, world: VoxelWorld, player: Player, daytime: bool) -> void:
	if not enabled or not is_instance_valid(world) or delta <= 0.0:
		return
	is_day = daytime
	_sample_timer -= delta
	if _sample_timer <= 0.0 or _sample_timer > SAMPLE_SECONDS:
		_sample_timer = SAMPLE_SECONDS
		if is_instance_valid(player):
			var kinds := water_fractions(world, player.global_position)
			water_level = move_toward(water_level, kinds.x, RAMP_PER_SECOND)
			freshwater_level = move_toward(freshwater_level, kinds.y, RAMP_PER_SECOND)
	_set_gain(_wind, WIND_GAIN if is_day else WIND_GAIN * 0.7, delta)
	_set_gain(_ocean, OCEAN_GAIN * proximity_gain(water_level), delta)
	_set_gain(_lake, LAKE_GAIN * proximity_gain(freshwater_level), delta)
	_set_gain(_rain, RAIN_GAIN if world.is_raining else 0.0, delta)
	_set_gain(_night, 0.0 if is_day else NIGHT_GAIN, delta)
	_update_birds(delta)

func _update_birds(delta: float) -> void:
	if not is_day:
		_bird_timer = _rng.randf_range(BIRD_MIN_SECONDS, BIRD_MAX_SECONDS)
		return
	_bird_timer -= delta
	if _bird_timer > 0.0:
		return
	_bird_timer = _rng.randf_range(BIRD_MIN_SECONDS, BIRD_MAX_SECONDS)
	if _birds.is_empty() or _birds_player == null:
		return
	_birds_player.stream = _birds[_bird_index % _birds.size()]
	_bird_index += 1
	_birds_player.pitch_scale = _rng.randf_range(0.94, 1.06)
	_birds_player.volume_db = AudioDirector.volume_db(BIRD_GAIN)
	_birds_player.play()

## Ramps a player's gain toward its target so phase changes never click.
func _set_gain(player: AudioStreamPlayer, target: float, delta: float) -> void:
	if player == null or player.stream == null:
		return
	var current := db_to_linear(player.volume_db) if player.volume_db > -79.0 else 0.0
	var next := move_toward(current, clampf(target, 0.0, 1.0), RAMP_PER_SECOND * delta)
	player.volume_db = AudioDirector.volume_db(next)
	if next > 0.0005 and not player.playing:
		player.play()
	elif next <= 0.0005 and player.playing and player != _wind:
		player.stop()

## Shares of sampled cells that contain water, split into ocean and inland
## freshwater (lakes, ponds and rivers). One pass keeps the footprint cheap.
static func water_fractions(world: VoxelWorld, feet: Vector3, radius := WATER_RADIUS) -> Vector2:
	if not is_instance_valid(world):
		return Vector2.ZERO
	var origin := Vector3i(feet.floor())
	var sea_level := int(world.biome_environment.get("sea_level", WorldGenerator.V8_SEA_LEVEL))
	var ocean := 0
	var fresh := 0
	var total := 0
	for x in range(-radius, radius + 1):
		for z in range(-radius, radius + 1):
			total += 1
			for y in range(-2, 2):
				var cell := origin + Vector3i(x, y, z)
				if Blocks.is_water(world.get_block(cell)):
					if is_ocean_cell(world, cell, sea_level):
						ocean += 1
					else:
						fresh += 1
					break
	var divisor := float(maxi(total, 1))
	return Vector2(float(ocean) / divisor, float(fresh) / divisor)

## True for generated sea water. Inland lakes and rivers sit above sea level.
static func is_ocean_cell(world: VoxelWorld, cell: Vector3i, sea_level := -1) -> bool:
	if sea_level < 0:
		sea_level = int(world.biome_environment.get("sea_level", WorldGenerator.V8_SEA_LEVEL)) if is_instance_valid(world) else WorldGenerator.V8_SEA_LEVEL
	return cell.y <= sea_level

## Total share of sampled cells that contain water, limited to a small footprint.
static func water_fraction(world: VoxelWorld, feet: Vector3, radius := WATER_RADIUS) -> float:
	var kinds := water_fractions(world, feet, radius)
	return kinds.x + kinds.y

## Turns a water fraction into an ocean gain. Nearby water is audible, a single
## glimpsed shoreline stays subtle, and open land keeps only the wind.
static func proximity_gain(fraction: float) -> float:
	return smoothstep(0.02, 0.32, clampf(fraction, 0.0, 1.0))
