class_name AudioLibrary
extends RefCounted
## Central registry for every shipped audio file.
##
## Paths live in one place so gameplay code asks for a semantic key ("pickup")
## instead of a file path. Missing or unreadable files resolve to an empty list
## and log once, so a partial install or a headless run can never crash the game.
## Only registered ambience beds loop. One-shot ambience and gameplay effects
## retain their imported loop mode.

const MUSIC := {
	"day": "res://assets/audio/music/stones_beneath_the_tide.ogg",
	"night": "res://assets/audio/music/where_the_lanterns_sleep.ogg",
}

const AMBIENCE := {
	"wind": "res://assets/audio/ambience/wind_loop.wav",
	"ocean": "res://assets/audio/ambience/ocean_loop.wav",
	"lake": "res://assets/audio/ambience/lake_loop.wav",
	"rain": "res://assets/audio/ambience/rain_loop.wav",
	"night": "res://assets/audio/ambience/night_loop.wav",
	"birds": [
		"res://assets/audio/ambience/birds_day_1.wav",
		"res://assets/audio/ambience/birds_day_2.wav",
		"res://assets/audio/ambience/birds_day_3.wav",
	],
}

const LOOPING_AMBIENCE := ["wind", "ocean", "lake", "rain", "night"]

const SFX := {
	"footstep_grass": [
		"res://assets/audio/sfx/footsteps/grass_1.wav",
		"res://assets/audio/sfx/footsteps/grass_2.wav",
		"res://assets/audio/sfx/footsteps/grass_3.wav",
	],
	"footstep_sand": [
		"res://assets/audio/sfx/footsteps/sand_1.wav",
		"res://assets/audio/sfx/footsteps/sand_2.wav",
		"res://assets/audio/sfx/footsteps/sand_3.wav",
	],
	"footstep_stone": [
		"res://assets/audio/sfx/footsteps/stone_1.wav",
		"res://assets/audio/sfx/footsteps/stone_2.wav",
		"res://assets/audio/sfx/footsteps/stone_3.wav",
	],
	"footstep_wood": [
		"res://assets/audio/sfx/footsteps/wood_1.wav",
		"res://assets/audio/sfx/footsteps/wood_2.wav",
		"res://assets/audio/sfx/footsteps/wood_3.wav",
	],
	"impact": [
		"res://assets/audio/sfx/interactions/impact_1.wav",
		"res://assets/audio/sfx/interactions/impact_2.wav",
		"res://assets/audio/sfx/interactions/impact_3.wav",
	],
	"swing": [
		"res://assets/audio/sfx/interactions/swing_1.wav",
		"res://assets/audio/sfx/interactions/swing_2.wav",
	],
	"pickup": [
		"res://assets/audio/sfx/interactions/pickup_1.wav",
		"res://assets/audio/sfx/interactions/pickup_2.wav",
	],
	"eat": [
		"res://assets/audio/sfx/consumption/eat_1.wav",
		"res://assets/audio/sfx/consumption/eat_2.wav",
		"res://assets/audio/sfx/consumption/eat_3.wav",
	],
	"drink": [
		"res://assets/audio/sfx/consumption/drink_1.wav",
		"res://assets/audio/sfx/consumption/drink_2.wav",
	],
	"block_place": [
		"res://assets/audio/sfx/environment/block_place_1.wav",
		"res://assets/audio/sfx/environment/block_place_2.wav",
	],
	"water_enter": [
		"res://assets/audio/sfx/environment/water_enter_1.wav",
		"res://assets/audio/sfx/environment/water_enter_2.wav",
	],
	"water_exit": [
		"res://assets/audio/sfx/environment/water_exit_1.wav",
		"res://assets/audio/sfx/environment/water_exit_2.wav",
	],
	"swimming": [
		"res://assets/audio/sfx/environment/swimming_1.wav",
		"res://assets/audio/sfx/environment/swimming_2.wav",
	],
	"hoe_till": [
		"res://assets/audio/sfx/environment/hoe_till_1.wav",
		"res://assets/audio/sfx/environment/hoe_till_2.wav",
	],
	"seed_plant": [
		"res://assets/audio/sfx/environment/seed_plant_1.wav",
	],
}

var _streams := {}
var _warned := {}

## Loads one key from [constant MUSIC], [constant AMBIENCE] or [constant SFX].
## Returns an empty array when the key is unknown or every file is missing.
func streams(key: String) -> Array[AudioStream]:
	var paths := _paths_for(key)
	var loaded: Array[AudioStream] = []
	for path: String in paths:
		var stream := resource(path)
		if stream != null:
			loaded.append(stream)
	if loaded.is_empty() and not _warned.has(key):
		_warned[key] = true
		push_warning("Audio asset group '%s' is unavailable; audio stays silent." % key)
	return loaded

## Loads a single streaming music resource, or null when it is unavailable.
func music_stream(key: String) -> AudioStream:
	return resource(String(MUSIC.get(key, "")))

## Loads a resource by path with caching. Only explicitly registered beds loop.
func resource(path: String) -> AudioStream:
	if path == "":
		return null
	if _streams.has(path):
		var cached: AudioStream = _streams[path]
		_apply_loop_policy(cached, path)
		return cached
	var stream: AudioStream = null
	if ResourceLoader.exists(path):
		var loaded: Variant = load(path)
		if loaded is AudioStream:
			stream = loaded
	_apply_loop_policy(stream, path)
	_streams[path] = stream
	return stream

func _apply_loop_policy(stream: AudioStream, path: String) -> void:
	if not stream is AudioStreamWAV:
		return
	var wav := stream as AudioStreamWAV
	if _is_looping_ambience(path):
		if wav.loop_mode == AudioStreamWAV.LOOP_DISABLED:
			wav.loop_begin = 0
			wav.loop_end = int(round(wav.get_length() * float(wav.mix_rate)))
			wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
	elif path.begins_with("res://assets/audio/sfx/") or _is_bird_call(path):
		wav.loop_mode = AudioStreamWAV.LOOP_DISABLED

func _is_looping_ambience(path: String) -> bool:
	for key: String in LOOPING_AMBIENCE:
		if AMBIENCE.get(key, "") == path:
			return true
	return false

func _is_bird_call(path: String) -> bool:
	for bird_path: String in AMBIENCE["birds"]:
		if bird_path == path:
			return true
	return false

static func _paths_for(key: String) -> Array:
	if SFX.has(key):
		return SFX[key]
	if AMBIENCE.has(key):
		var value: Variant = AMBIENCE[key]
		return value if value is Array else [value]
	if MUSIC.has(key):
		return [MUSIC[key]]
	return []
