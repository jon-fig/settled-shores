class_name AudioDirector
extends Node
## Session-level audio owner.
##
## One director exists per application session. It creates the Master, Music,
## Ambience and SFX buses, schedules the two exploration themes, runs the
## environmental layer, emits footsteps and plays one-shot gameplay effects
## through a small bounded voice pool. Every method tolerates a missing world,
## missing assets or an unavailable audio device.
##
## The director keeps processing while the tree is paused so music and ambience
## continue softly behind the pause menu; gameplay effects only fire while the
## world is running.

const BUS_MASTER := "Master"
const BUS_MUSIC := "Music"
const BUS_AMBIENCE := "Ambience"
const BUS_SFX := "SFX"
const CATEGORY_BUSES := {
	"master": BUS_MASTER,
	"music": BUS_MUSIC,
	"ambience": BUS_AMBIENCE,
	"sfx": BUS_SFX,
}
const SILENT_DB := -80.0
const MUSIC_PLAY_DB := 0.0
const SFX_VOICES := 8
## Villager footsteps and work effects use their own small pool so an active
## village can never steal the player's feedback voices.
const WORLD_SFX_VOICES := 3
const NPC_HEARING_NEAR := 4.0
const NPC_HEARING_FAR := 8.0
const NPC_FOOTSTEP_GAIN := 0.20
const MIN_STEP_SPEED := 0.6
const MAX_STEP_SECONDS := 0.60
const MIN_STEP_SECONDS := 0.24
const MIN_SWIM_SOUND_SPEED := 0.25
const MIN_SWIM_SOUND_SECONDS := 0.75
const MAX_SWIM_SOUND_SECONDS := 1.15
const WATER_TRANSITION_COOLDOWN_MS := 650
const DAY_ELEVATION_THRESHOLD := 0.02
const MUSIC_RETRY_SECONDS := 10.0

var library: AudioLibrary
var music: MusicScheduler
var ambience: AmbienceController
var settings: GameSettings
var world: VoxelWorld
var player: Player
## Session villagers, bound by Main. Null outside a session or in tests.
var npcs: NpcManager = null
var enabled := true
var npc_audio_enabled := true
var player_footsteps_enabled := true
var audio_debug_enabled := false
var _debug_window := 0.0
var _debug_counts := {}

var _music_player: AudioStreamPlayer
var _water_transition_player: AudioStreamPlayer
var _water_transition_next_msec := 0
var _music_tween: Tween
var _music_retry := 0.0
var _sfx_players: Array[AudioStreamPlayer] = []
var _sfx_next := 0
var _world_sfx_players: Array[AudioStreamPlayer] = []
var _world_sfx_next := 0
var _npc_step_timers := {}
var _step_timer := 0.0
var _swim_timer := MAX_SWIM_SOUND_SECONDS
var _rng := RandomNumberGenerator.new()

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_rng.randomize()
	ensure_buses()
	library = AudioLibrary.new()
	music = MusicScheduler.new()
	ambience = AmbienceController.new()
	ambience.name = "Ambience"
	add_child(ambience)
	ambience.setup(library)
	_music_player = AudioStreamPlayer.new()
	_music_player.name = "Music"
	_music_player.bus = BUS_MUSIC
	_music_player.volume_db = SILENT_DB
	add_child(_music_player)
	_water_transition_player = AudioStreamPlayer.new()
	_water_transition_player.name = "WaterTransition"
	_water_transition_player.bus = BUS_SFX
	add_child(_water_transition_player)
	for index in range(SFX_VOICES):
		var voice := AudioStreamPlayer.new()
		voice.name = "Sfx%d" % index
		voice.bus = BUS_SFX
		voice.volume_db = 0.0
		add_child(voice)
		_sfx_players.append(voice)
	for index in range(WORLD_SFX_VOICES):
		var voice := AudioStreamPlayer.new()
		voice.name = "WorldSfx%d" % index
		voice.bus = BUS_SFX
		voice.volume_db = 0.0
		add_child(voice)
		_world_sfx_players.append(voice)

## Applies machine-level volumes. Safe to call repeatedly for live updates.
func apply_settings(game_settings: GameSettings) -> void:
	settings = game_settings
	if settings == null:
		return
	ensure_buses()
	for key: String in CATEGORY_BUSES:
		var linear: float = settings.audio.get(key, 0.0)
		var index := AudioServer.get_bus_index(CATEGORY_BUSES[key])
		if index >= 0:
			AudioServer.set_bus_volume_db(index, volume_db(linear))

## Begins a world's audio. Music starts silent and ambience fades in.
func attach_world(active_world: VoxelWorld, active_player: Player) -> void:
	detach_world()
	if not is_instance_valid(active_world):
		return
	world = active_world
	player = active_player if is_instance_valid(active_player) else null
	if player != null:
		player.audio = self
	music.begin()
	ambience.attach()
	_step_timer = 0.0
	_swim_timer = MAX_SWIM_SOUND_SECONDS
	_music_retry = 0.0

## Stops every voice and forgets the world, so no loop or track survives a load.
func detach_world() -> void:
	unbind_npcs()
	if _music_tween != null and _music_tween.is_valid():
		_music_tween.kill()
	_music_tween = null
	if _music_player != null:
		_music_player.stop()
		_music_player.stream = null
		_music_player.volume_db = SILENT_DB
	if _water_transition_player != null:
		_water_transition_player.stop()
		_water_transition_player.stream = null
	_water_transition_next_msec = 0
	if ambience != null:
		ambience.detach()
	for voice: AudioStreamPlayer in _sfx_players:
		if voice.playing:
			voice.stop()
	for voice: AudioStreamPlayer in _world_sfx_players:
		if voice.playing:
			voice.stop()
	if player != null and is_instance_valid(player) and player.audio == self:
		player.audio = null
	player = null
	world = null

func _process(delta: float) -> void:
	if not enabled or not is_instance_valid(world) or not is_instance_valid(player):
		return
	var daytime := is_daytime(world.clock.minute_of_day())
	music.set_phase(daytime)
	ambience.update(delta, world, player, daytime)
	_update_music(delta, daytime)
	_update_footsteps(delta)
	_update_swimming(delta)
	_update_villager_footsteps(delta)

func _update_music(delta: float, daytime: bool) -> void:
	if _music_retry > 0.0:
		_music_retry -= delta
		return
	var action := music.update(delta)
	match action:
		MusicScheduler.ACTION_START:
			var key := music.track_key()
			var stream := library.music_stream(key)
			if stream == null:
				# A broken or missing file must not spin the scheduler every frame.
				_music_retry = MUSIC_RETRY_SECONDS
				music.defer(MUSIC_RETRY_SECONDS)
				return
			_play_music(stream, music.fade_in_seconds)
			music.start_track(key, stream.get_length())
		MusicScheduler.ACTION_FADE_OUT:
			_fade_music(SILENT_DB, music.fade_out_seconds, true)

func _play_music(stream: AudioStream, fade_in: float) -> void:
	if _music_tween != null and _music_tween.is_valid():
		_music_tween.kill()
	_music_player.stream = stream
	_music_player.volume_db = SILENT_DB
	_music_player.play()
	_music_tween = create_tween()
	_music_tween.tween_property(_music_player, "volume_db", MUSIC_PLAY_DB, maxf(fade_in, 0.05))

func _fade_music(target_db: float, seconds: float, stop_after: bool) -> void:
	if _music_tween != null and _music_tween.is_valid():
		_music_tween.kill()
	_music_tween = create_tween()
	_music_tween.tween_property(_music_player, "volume_db", target_db, maxf(seconds, 0.05))
	if stop_after:
		_music_tween.tween_callback(func() -> void:
			if _music_player != null:
				_music_player.stop())

func _update_footsteps(delta: float) -> void:
	if not player_footsteps_enabled or get_tree().paused or not player.is_controlling() or player.is_sleeping() or player.is_in_boat() or player.swimming:
		_step_timer = 0.0
		return
	if not player.is_on_floor():
		_step_timer = 0.0
		return
	var speed := Vector2(player.velocity.x, player.velocity.z).length()
	if speed < MIN_STEP_SPEED:
		_step_timer = 0.0
		return
	_step_timer -= delta
	if _step_timer > 0.0:
		return
	_step_timer = step_interval(speed)
	play_sfx("footstep_" + surface_at(world, player.global_position), 0.85, 0.10)

func _update_swimming(delta: float) -> void:
	if get_tree().paused or not player.swimming:
		_swim_timer = MAX_SWIM_SOUND_SECONDS
		return
	var horizontal_speed := Vector2(player.velocity.x, player.velocity.z).length()
	var vertical_input := Input.is_action_pressed("jump") or Input.is_action_pressed("crouch")
	var speed := swimming_movement_speed(horizontal_speed, player.velocity.y, vertical_input)
	if speed < MIN_SWIM_SOUND_SPEED:
		_swim_timer = MAX_SWIM_SOUND_SECONDS
		return
	_swim_timer -= delta
	if not swimming_sound_ready(player.swimming, speed, _swim_timer):
		return
	_swim_timer = _rng.randf_range(MIN_SWIM_SOUND_SECONDS, MAX_SWIM_SOUND_SECONDS)
	play_sfx("swimming", 0.28, 0.12)

## Binds the session's villagers so their footsteps and work effects use the
## same SFX bus and asset library as the player. Safe with a null or missing
## manager, which keeps headless worlds silent without failing.
func bind_npcs(manager: NpcManager) -> void:
	if manager == npcs:
		return
	unbind_npcs()
	if not is_instance_valid(manager):
		return
	npcs = manager
	if not npcs.npc_spawned.is_connected(_on_npc_spawned):
		npcs.npc_spawned.connect(_on_npc_spawned)
	if not npcs.npc_removed.is_connected(_on_npc_removed):
		npcs.npc_removed.connect(_on_npc_removed)
	for villager: Villager in npcs.npcs:
		_connect_villager(villager)

func unbind_npcs() -> void:
	if is_instance_valid(npcs):
		if npcs.npc_spawned.is_connected(_on_npc_spawned):
			npcs.npc_spawned.disconnect(_on_npc_spawned)
		if npcs.npc_removed.is_connected(_on_npc_removed):
			npcs.npc_removed.disconnect(_on_npc_removed)
	npcs = null
	_npc_step_timers.clear()

func _connect_villager(villager: Villager) -> void:
	if not is_instance_valid(villager) or villager.tasks == null:
		return
	if not villager.tasks.work_sound.is_connected(_on_villager_work_sound):
		villager.tasks.work_sound.connect(_on_villager_work_sound)

func _on_npc_spawned(_npc_id: String) -> void:
	if not is_instance_valid(npcs):
		return
	_connect_villager(npcs.get_by_id(_npc_id))

func _on_npc_removed(npc_id: String) -> void:
	_npc_step_timers.erase(npc_id)

func _on_villager_work_sound(key: String, position: Vector3, gain: float) -> void:
	# A detached director can still receive a late signal from a villager that
	# has not been freed yet; it must stay silent.
	if not is_instance_valid(npcs):
		return
	play_world_sfx(key, position, gain)

## Plays a one-shot at a world position, attenuated against the player's
## camera and dropped past the hearing radius. Ambient actor effects never
## steal a player voice and are skipped when the small pool is busy.
func play_world_sfx(key: String, position: Vector3, gain := 1.0, pitch_variance := 0.08) -> bool:
	if not enabled or library == null or not is_instance_valid(player):
		return false
	if not npc_audio_enabled:
		return false
	var distance := _listener_position().distance_to(position)
	var attenuation := npc_hearing_gain(distance)
	if attenuation <= 0.0:
		_debug_playback(key, "npc", position, 0.0, -1, distance, null)
		return false
	var variants := library.streams(key)
	if variants.is_empty():
		return false
	var voice := _next_world_voice()
	if voice == null:
		return false
	voice.stream = variants[_rng.randi_range(0, variants.size() - 1)]
	voice.volume_db = volume_db(clampf(gain * attenuation, 0.0, 1.0))
	voice.pitch_scale = 1.0 + _rng.randf_range(-absf(pitch_variance), absf(pitch_variance))
	voice.play()
	_debug_playback(key, "npc", position, gain * attenuation, variants.find(voice.stream), distance, voice)
	return true

## Plays one randomized variant of a named group. Returns false when the group
## is unknown or every file in it is unavailable.
func play_sfx(key: String, gain := 1.0, pitch_variance := 0.08) -> bool:
	if not enabled or library == null:
		return false
	var variants := library.streams(key)
	if variants.is_empty():
		return false
	var voice := _next_voice()
	if voice == null:
		return false
	voice.stream = variants[_rng.randi_range(0, variants.size() - 1)]
	voice.volume_db = volume_db(clampf(gain, 0.0, 1.0))
	voice.pitch_scale = 1.0 + _rng.randf_range(-absf(pitch_variance), absf(pitch_variance))
	voice.play()
	_debug_playback(key, "player", _listener_position(), gain, variants.find(voice.stream), 0.0, voice)
	return true

## Transition sounds share one non-overlapping voice and ignore rapid water-state jitter.
func play_water_transition(key: String, gain := 1.0, pitch_variance := 0.08) -> bool:
	if (
		not enabled
		or library == null
		or not is_instance_valid(_water_transition_player)
		or key not in ["water_enter", "water_exit"]
	):
		return false
	var now := Time.get_ticks_msec()
	if not water_transition_allowed(_water_transition_player.playing, _water_transition_next_msec - now):
		return false
	var variants := library.streams(key)
	if variants.is_empty():
		return false
	_water_transition_player.stream = variants[_rng.randi_range(0, variants.size() - 1)]
	_water_transition_player.volume_db = volume_db(clampf(gain, 0.0, 1.0))
	_water_transition_player.pitch_scale = 1.0 + _rng.randf_range(-absf(pitch_variance), absf(pitch_variance))
	_water_transition_player.play()
	_water_transition_next_msec = now + WATER_TRANSITION_COOLDOWN_MS
	_debug_playback(key, "player", _listener_position(), gain, variants.find(_water_transition_player.stream), 0.0, _water_transition_player)
	return true

func _debug_playback(key: String, source: String, position: Vector3, gain: float, variation: int, distance: float, voice: AudioStreamPlayer) -> void:
	if not audio_debug_enabled:
		return
	var count_key := "%s/%s" % [source, key]
	_debug_counts[count_key] = int(_debug_counts.get(count_key, 0)) + 1
	var now := Time.get_ticks_msec() / 1000.0
	if now - _debug_window >= 1.0:
		for counted_key: String in _debug_counts:
			print("[AudioDebug] rate=%s count=%d/s" % [counted_key, _debug_counts[counted_key]])
		_debug_counts.clear()
		_debug_window = now
	var frames := get_stack()
	var caller := String(frames[3].get("source", "unknown")) if frames.size() > 3 else "unknown"
	var path := voice.get_path() if is_instance_valid(voice) else NodePath("rejected")
	print("[AudioDebug] key=%s source=%s caller=%s position=%s distance=%.1fm gain=%.2f variation=%d voice=%s" % [key, source, caller, position, distance, gain, variation, path])

func _next_voice() -> AudioStreamPlayer:
	if _sfx_players.is_empty():
		return null
	for offset in range(_sfx_players.size()):
		var voice: AudioStreamPlayer = _sfx_players[(_sfx_next + offset) % _sfx_players.size()]
		if not voice.playing:
			_sfx_next = (_sfx_next + offset + 1) % _sfx_players.size()
			return voice
	var fallback: AudioStreamPlayer = _sfx_players[_sfx_next]
	_sfx_next = (_sfx_next + 1) % _sfx_players.size()
	return fallback

func _next_world_voice() -> AudioStreamPlayer:
	if _world_sfx_players.is_empty():
		return null
	for offset in range(_world_sfx_players.size()):
		var voice: AudioStreamPlayer = _world_sfx_players[(_world_sfx_next + offset) % _world_sfx_players.size()]
		if not voice.playing:
			_world_sfx_next = (_world_sfx_next + offset + 1) % _world_sfx_players.size()
			return voice
	return null

func _listener_position() -> Vector3:
	if not is_instance_valid(player):
		return Vector3.ZERO
	var camera := player.get_camera()
	if camera != null and is_instance_valid(camera):
		return camera.global_position
	return player.global_position

## Villagers only need their own hearing radius and cadence; they never own an
## AudioStreamPlayer. Their footsteps follow the same surface keys and speed
## rule as the player's, quietened because several may be nearby at once.
func _update_villager_footsteps(delta: float) -> void:
	if not npc_audio_enabled or not is_instance_valid(npcs):
		return
	if get_tree().paused or world.simulation_paused or world.sim_speed > 1:
		_npc_step_timers.clear()
		return
	for villager: Villager in npcs.npcs:
		if not is_instance_valid(villager) or villager.is_queued_for_deletion():
			continue
		if villager.swimming or villager.state != Villager.STATE_WANDERING or not villager.is_on_floor():
			_npc_step_timers[villager.npc_id] = 0.0
			continue
		var speed := Vector2(villager.velocity.x, villager.velocity.z).length()
		if speed < MIN_STEP_SPEED:
			_npc_step_timers[villager.npc_id] = 0.0
			continue
		var timer := float(_npc_step_timers.get(villager.npc_id, 0.0)) - delta
		if timer > 0.0:
			_npc_step_timers[villager.npc_id] = timer
			continue
		_npc_step_timers[villager.npc_id] = step_interval(speed)
		var key := "footstep_" + surface_at(world, villager.global_position)
		play_world_sfx(key, villager.global_position, NPC_FOOTSTEP_GAIN, 0.12)

## Seconds between footsteps for a given horizontal speed.
static func step_interval(speed: float) -> float:
	return clampf(1.85 / maxf(speed, 0.1), MIN_STEP_SECONDS, MAX_STEP_SECONDS)

## Swimming SFX require active movement and an expired one-shot cooldown.
static func swimming_sound_ready(is_swimming: bool, speed: float, remaining: float) -> bool:
	return is_swimming and speed >= MIN_SWIM_SOUND_SPEED and remaining <= 0.0

static func water_transition_allowed(voice_playing: bool, cooldown_msec: int) -> bool:
	return not voice_playing and cooldown_msec <= 0

## Ignore the player's passive buoyancy unless they are actively swimming vertically.
static func swimming_movement_speed(horizontal: float, vertical: float, vertical_input: bool) -> float:
	return maxf(horizontal, absf(vertical) if vertical_input else 0.0)

## Gain for an actor effect at a distance from the listener. Full volume close
## by, linear fade to silence at the hearing boundary, and no sound beyond it.
static func npc_hearing_gain(distance: float) -> float:
	if not is_finite(distance) or distance >= NPC_HEARING_FAR:
		return 0.0
	if distance <= NPC_HEARING_NEAR:
		return 1.0
	var t := (distance - NPC_HEARING_NEAR) / (NPC_HEARING_FAR - NPC_HEARING_NEAR)
	return 1.0 - t * t * (3.0 - 2.0 * t)

## Footstep surface key for the block the player stands on.
static func surface_at(active_world: VoxelWorld, feet: Vector3) -> String:
	if not is_instance_valid(active_world):
		return "grass"
	var below := Vector3i(floori(feet.x), floori(feet.y - 0.05), floori(feet.z))
	return surface_for_block(active_world.get_block(below))

static func surface_for_block(id: int) -> String:
	if Blocks.is_tree(id):
		return "wood"
	match id:
		Blocks.DIRT, Blocks.SAND, Blocks.SNOW, Blocks.GRAVEL:
			return "sand"
		Blocks.STONE, Blocks.COBBLESTONE, Blocks.LOOSE_STONE, Blocks.MUD:
			return "stone"
		Blocks.WOOD, Blocks.PLANKS, Blocks.FARMLAND, Blocks.CRAFTING_TABLE:
			return "wood"
	return "grass"

## Daylight rule shared with the sky: the sun is above the horizon.
static func is_daytime(minute_of_day: int) -> bool:
	var phase := TAU * (float(minute_of_day) / float(SimulationClock.DAY_MINUTES) - 0.25)
	return sin(phase) > DAY_ELEVATION_THRESHOLD

## Linear 0..1 gain to bus decibels, with an exact -80 dB mute at zero.
static func volume_db(linear: float) -> float:
	var value := clampf(linear, 0.0, 1.0)
	return SILENT_DB if value <= 0.0001 else maxf(linear_to_db(value), SILENT_DB)

## Creates the category buses once. Public so headless tests can verify routing.
static func ensure_buses() -> void:
	for bus_name: String in [BUS_MUSIC, BUS_AMBIENCE, BUS_SFX]:
		if AudioServer.get_bus_index(bus_name) != -1:
			continue
		var index := AudioServer.bus_count
		AudioServer.add_bus(index)
		AudioServer.set_bus_name(index, bus_name)
		AudioServer.set_bus_send(index, BUS_MASTER)
