extends RefCounted
## Audio scheduling, level math, asset resolution and settings persistence.
##
## Playback itself is not audible in a headless run, so these checks cover the
## deterministic decisions behind it: when music may start, which theme is
## chosen, how long fades last, that only one theme is ever scheduled, and that
## buses, volumes and missing assets behave predictably.

func run(tf: TestFramework) -> void:
	tf.begin_suite("Audio")
	_music_schedule(tf)
	_music_phase_changes(tf)
	_levels_and_buses(tf)
	_footsteps(tf)
	_swimming_audio(tf)
	_villager_audio(tf)
	_audio_debug_tools(tf)
	_consumption_mappings(tf)
	_ambience_math(tf)
	_asset_resolution(tf)
	_settings_persistence(tf)

func _music_schedule(tf: TestFramework) -> void:
	var scheduler := MusicScheduler.new(4242)
	scheduler.begin()
	tf.check(scheduler.state == MusicScheduler.State.SILENT, "a fresh world begins in silence")
	var gap := scheduler.gap_seconds()
	tf.check(gap >= scheduler.gap_min and gap <= scheduler.gap_max, "the first silence is randomized inside 60-180 seconds")
	tf.check(scheduler.update(gap * 0.5) == "", "no music starts before the silence elapses")
	tf.check(scheduler.update(gap * 0.5 + 0.01) == MusicScheduler.ACTION_START, "music starts when the silence completes")

	scheduler.start_track("day", 220.0)
	tf.equal(scheduler.state, MusicScheduler.State.FADING_IN, "the chosen track begins fading in")
	tf.check(is_equal_approx(scheduler.gap_seconds(), gap), "the completed gap is still reportable")
	tf.check(scheduler.update(1.0) == "", "a fade-in does not retrigger the start action")
	tf.check(scheduler.update(7.1) == "", "the fade-in finishes quietly")
	tf.equal(scheduler.state, MusicScheduler.State.PLAYING, "the track is playing after the fade-in")

	# 220 s track, 8 s fade in, 8 s fade out: the fade-out starts at 212 s.
	tf.check(scheduler.update(203.5) == "", "the composition plays through instead of restarting")
	tf.check(scheduler.update(0.6) == MusicScheduler.ACTION_FADE_OUT, "the track fades out near its end")
	tf.equal(scheduler.state, MusicScheduler.State.FADING_OUT, "fade-out is its own phase")
	tf.check(scheduler.update(7.9) == "", "the fade-out runs for its configured duration")
	tf.check(scheduler.update(0.2) == "", "finishing the fade-out does not start another track")
	tf.equal(scheduler.state, MusicScheduler.State.SILENT, "silence returns between compositions")
	tf.equal(scheduler.track, "", "no track stays scheduled during the silence")
	var next_gap := scheduler.gap_seconds()
	tf.check(next_gap >= 60.0 and next_gap <= 180.0, "the following silence is randomized again")

	var lengths: Array[float] = []
	var schedulers := 40
	for index in range(schedulers):
		var seeded := MusicScheduler.new(1000 + index)
		lengths.append(seeded.gap_seconds())
	lengths.sort()
	tf.check(lengths[0] >= 60.0 and lengths[-1] <= 180.0, "every randomized gap stays inside the configured window")
	tf.check(lengths[-1] - lengths[0] > 20.0, "gaps vary rather than repeating one value")

	var short_track := MusicScheduler.new(77)
	short_track.begin()
	short_track.start_track("day", 12.0)
	tf.equal(short_track.update(8.0), MusicScheduler.ACTION_FADE_OUT, "a short composition fades out without an overlapping restart")

func _music_phase_changes(tf: TestFramework) -> void:
	var scheduler := MusicScheduler.new(99)
	scheduler.begin()
	tf.equal(scheduler.track_key(), "day", "daytime selects the daytime theme")
	scheduler.set_phase(false)
	tf.equal(scheduler.track_key(), "night", "nighttime selects the nighttime theme")

	scheduler.begin()
	scheduler.start_track("day", 240.0)
	scheduler.set_phase(false)
	tf.equal(scheduler.track, "day", "a day/night change does not interrupt the playing theme")
	tf.check(scheduler.update(1.0) == "", "playback continues across the phase change")
	tf.equal(scheduler.state, MusicScheduler.State.FADING_IN, "the change alone never restarts playback")
	scheduler.update(7.1)
	scheduler.update(200.0)
	tf.equal(scheduler.state, MusicScheduler.State.PLAYING, "the theme keeps playing after the phase change")
	tf.equal(scheduler.update(40.0), MusicScheduler.ACTION_FADE_OUT, "the running theme still ends on its own schedule")
	tf.equal(scheduler.track_key(), "night", "the next cycle uses the new time of day")

func _levels_and_buses(tf: TestFramework) -> void:
	tf.equal(AudioDirector.volume_db(0.0), AudioDirector.SILENT_DB, "zero volume is an exact mute")
	tf.check(is_equal_approx(AudioDirector.volume_db(1.0), 0.0), "full volume is unity gain")
	tf.check(is_equal_approx(AudioDirector.volume_db(0.5), linear_to_db(0.5)), "half volume uses the standard dB curve")
	tf.equal(AudioDirector.volume_db(-1.0), AudioDirector.SILENT_DB, "negative gains clamp to silence")

	AudioDirector.ensure_buses()
	for bus_name: String in [AudioDirector.BUS_MUSIC, AudioDirector.BUS_AMBIENCE, AudioDirector.BUS_SFX]:
		var index := AudioServer.get_bus_index(bus_name)
		tf.check(index >= 0, bus_name + " bus exists")
		if index >= 0:
			tf.equal(AudioServer.get_bus_send(index), AudioDirector.BUS_MASTER, bus_name + " routes through Master")

	var stem := "user://test_audio_%d" % OS.get_process_id()
	var settings := GameSettings.new(stem + ".cfg", stem + "_legacy.cfg")
	var director := AudioDirector.new()
	director.apply_settings(settings)
	var music_index := AudioServer.get_bus_index(AudioDirector.BUS_MUSIC)
	tf.check(
		is_equal_approx(AudioServer.get_bus_volume_db(music_index), AudioDirector.volume_db(GameSettings.AUDIO_DEFAULTS["music"])),
		"the music bus follows the saved preference"
	)
	settings.audio["music"] = 0.0
	director.apply_settings(settings)
	tf.equal(AudioServer.get_bus_volume_db(music_index), AudioDirector.SILENT_DB, "a zero category mutes its bus immediately")
	settings.audio["music"] = GameSettings.AUDIO_DEFAULTS["music"]
	director.apply_settings(settings)
	director.free()

func _footsteps(tf: TestFramework) -> void:
	var slow := AudioDirector.step_interval(2.2)
	var walk := AudioDirector.step_interval(Player.WALK_SPEED)
	var sprint := AudioDirector.step_interval(Player.SPRINT_SPEED)
	tf.check(slow > walk and walk > sprint, "faster movement shortens the footstep interval")
	tf.check(sprint >= AudioDirector.MIN_STEP_SECONDS, "sprinting keeps a sane minimum interval")
	tf.equal(AudioDirector.step_interval(0.0), AudioDirector.MAX_STEP_SECONDS, "a stationary player has no rapid stepping")
	tf.check(walk > 0.2 and walk < 0.6, "walking cadence is a natural half-second or so")

	tf.equal(AudioDirector.surface_for_block(Blocks.GRASS), "grass", "grass steps use the grass surface")
	tf.equal(AudioDirector.surface_for_block(Blocks.SAND), "sand", "sand steps use the sand surface")
	tf.equal(AudioDirector.surface_for_block(Blocks.DIRT), "sand", "dirt steps reuse the sand surface")
	tf.equal(AudioDirector.surface_for_block(Blocks.STONE), "stone", "stone steps use the stone surface")
	tf.equal(AudioDirector.surface_for_block(Blocks.PLANKS), "wood", "wood steps use the wood surface")
	tf.equal(AudioDirector.surface_for_block(Blocks.NATURAL_OAK), "wood", "tree canopies use the wood surface")

	tf.check(AudioDirector.is_daytime(12 * 60), "midday is daytime")
	tf.check(not AudioDirector.is_daytime(0), "midnight is nighttime")
	tf.check(AudioDirector.is_daytime(8 * 60), "morning is daytime")
	tf.check(not AudioDirector.is_daytime(22 * 60), "late evening is nighttime")

func _swimming_audio(tf: TestFramework) -> void:
	tf.equal(
		AudioDirector.swimming_movement_speed(0.0, 0.4, false),
		0.0,
		"passive buoyancy is not treated as active swimming"
	)
	tf.equal(
		AudioDirector.swimming_movement_speed(0.0, 0.4, true),
		0.4,
		"vertical swim input counts as movement"
	)
	tf.check(
		not AudioDirector.swimming_sound_ready(true, 0.0, 0.0),
		"stationary swimmers do not trigger movement sounds"
	)
	tf.check(
		not AudioDirector.swimming_sound_ready(true, 1.0, 0.2),
		"swimming sounds wait for their cooldown"
	)
	tf.check(
		AudioDirector.swimming_sound_ready(true, 1.0, 0.0),
		"moving swimmers can trigger a sound after the cooldown"
	)
	tf.check(
		not AudioDirector.water_transition_allowed(true, 0),
		"water transitions cannot overlap an active water sound"
	)
	tf.check(
		not AudioDirector.water_transition_allowed(false, 100),
		"water transitions respect the anti-jitter cooldown"
	)
	tf.check(
		AudioDirector.water_transition_allowed(false, 0),
		"water transitions can play again after the voice and cooldown clear"
	)

func _villager_audio(tf: TestFramework) -> void:
	tf.begin_suite("Villager audio")
	tf.check(is_equal_approx(AudioDirector.npc_hearing_gain(0.0), 1.0), "a nearby villager effect is at full gain")
	tf.check(is_equal_approx(AudioDirector.npc_hearing_gain(AudioDirector.NPC_HEARING_NEAR), 1.0), "the near radius keeps full gain")
	tf.equal(AudioDirector.npc_hearing_gain(AudioDirector.NPC_HEARING_FAR), 0.0, "the hearing boundary is silent")
	tf.equal(AudioDirector.npc_hearing_gain(AudioDirector.NPC_HEARING_FAR + 10.0), 0.0, "effects beyond the hearing radius are dropped")
	var midpoint := (AudioDirector.NPC_HEARING_NEAR + AudioDirector.NPC_HEARING_FAR) * 0.5
	var middle := AudioDirector.npc_hearing_gain(midpoint)
	tf.check(middle > 0.0 and middle < 1.0, "distance fades villager effects smoothly")
	tf.check(
		AudioDirector.npc_hearing_gain(AudioDirector.NPC_HEARING_NEAR + 1.0) > AudioDirector.npc_hearing_gain(AudioDirector.NPC_HEARING_NEAR + 3.0),
		"farther villager effects are quieter"
	)
	tf.equal(AudioDirector.npc_hearing_gain(8.0), 0.0, "villager audio is rejected at the short hearing cutoff")
	tf.check(AudioDirector.npc_hearing_gain(6.0) > 0.0 and AudioDirector.npc_hearing_gain(6.0) < 1.0, "villager volume fades smoothly inside the short radius")
	tf.check(AudioDirector.NPC_FOOTSTEP_GAIN < 0.3, "villager footsteps use a conservative gain")

	tf.equal(VillagerTasks.farming_work_sound("harvest"), "pickup", "harvesting a crop uses the pickup tick")
	tf.equal(VillagerTasks.farming_work_sound("plant"), "pickup", "planting uses the pickup tick")
	tf.equal(VillagerTasks.farming_work_sound("till"), "impact", "tilling uses a soil impact")
	tf.equal(VillagerTasks.farming_work_sound("water"), "impact", "watering uses a soil impact")

	var world := _small_world()
	var npc: Villager = preload("res://scenes/villager.tscn").instantiate()
	npc.world = world
	npc.position = world.spawn_position
	var events: Array[String] = []
	npc.tasks.work_sound.connect(func(key: String, _position: Vector3, _gain: float) -> void: events.append(key))
	world.set_block(Vector3i(9, 11, 8), Blocks.WOOD)
	world.set_block(Vector3i(8, 11, 9), Blocks.WOOD)
	npc.request_task({"action": "gather", "resource": "wood"})
	npc.tasks.tick(npc, 0.1)
	npc.tasks.tick(npc, SurvivalBalance.TREE_HAND_SECONDS + 0.5)
	tf.check(events.has("swing"), "a gathering villager raises a swing event")
	tf.check(events.has("impact"), "a gathering villager raises an impact event")
	events.clear()
	npc.request_task({"action": "craft", "recipe": "plank"})
	npc.tasks.tick(npc, 0.1)
	tf.check(events.has("swing"), "a crafting villager raises a swing event")
	npc.tasks.tick(npc, SurvivalBalance.craft_seconds("plank") + 0.1)
	tf.check(events.has("impact"), "a crafting villager raises a work event")
	npc.free()
	world.free()

func _small_world() -> VoxelWorld:
	var world := VoxelWorld.new()
	world.chunks_x = 1
	world.chunks_z = 1
	var chunk := Chunk.new(Vector2i.ZERO)
	world.chunks[Vector2i.ZERO] = chunk
	for x in range(16):
		for z in range(16):
			chunk.set_block(Vector3i(x, 10, z), Blocks.GRASS)
	world.spawn_position = Vector3(8.5, 11.0, 8.5)
	return world

func _ambience_math(tf: TestFramework) -> void:
	tf.check(is_equal_approx(AmbienceController.proximity_gain(0.0), 0.0), "no nearby water means no ocean wash")
	tf.check(is_equal_approx(AmbienceController.proximity_gain(1.0), 1.0), "surrounded by water gives the full ocean layer")
	var partial := AmbienceController.proximity_gain(0.15)
	tf.check(partial > 0.0 and partial < 1.0, "a shoreline produces a partial ocean layer")
	tf.check(
		AmbienceController.proximity_gain(0.30) > AmbienceController.proximity_gain(0.05),
		"ocean ambience grows with proximity"
	)
	tf.check(AmbienceController.BIRD_MIN_SECONDS < AmbienceController.BIRD_MAX_SECONDS, "birdsong intervals are randomized")
	tf.check(AmbienceController.BIRD_MIN_SECONDS >= 5.0, "birdsong never repeats on a short loop")

func _asset_resolution(tf: TestFramework) -> void:
	var library := AudioLibrary.new()
	tf.equal(library.streams("no_such_group").size(), 0, "an unknown audio group resolves to silence")
	tf.equal(library.resource("res://assets/audio/does_not_exist.wav"), null, "a missing asset resolves to null instead of crashing")
	tf.equal(library.streams("footstep_grass").size(), 3, "footsteps offer three variations")
	tf.equal(library.streams("pickup").size(), 2, "frequently repeated effects offer variations")
	for key: String in [
		"footstep_grass", "impact", "swing", "pickup", "eat", "drink",
		"block_place", "water_enter", "water_exit", "swimming", "hoe_till", "seed_plant",
	]:
		tf.check(library.streams(key).size() > 0, key + " assets load")
	for key: String in AudioLibrary.MUSIC:
		tf.check(library.music_stream(key) != null, key + " soundtrack loads")
	var day := library.music_stream("day")
	var night := library.music_stream("night")
	tf.check(day != null and night != null and day != night, "both exploration themes are distinct")
	if day != null:
		tf.check(day.get_length() > 30.0, "the daytime theme is a full composition")
	var ambience := library.resource(String(AudioLibrary.AMBIENCE["wind"]))
	tf.check(ambience is AudioStreamWAV, "ambience beds are uncompressed loops")
	if ambience is AudioStreamWAV:
		tf.equal((ambience as AudioStreamWAV).loop_mode, AudioStreamWAV.LOOP_FORWARD, "ambience beds loop forward")
	for key: String in AudioLibrary.SFX:
		for stream: AudioStream in library.streams(key):
			if stream is AudioStreamWAV:
				tf.equal((stream as AudioStreamWAV).loop_mode, AudioStreamWAV.LOOP_DISABLED, "%s remains a one-shot WAV" % key)
	var bird: AudioStream = library.resource(String(AudioLibrary.AMBIENCE["birds"][0]))
	if bird is AudioStreamWAV:
		tf.equal((bird as AudioStreamWAV).loop_mode, AudioStreamWAV.LOOP_DISABLED, "bird calls remain one-shot ambience")
	var water_enter: AudioStream = library.resource(String(AudioLibrary.SFX["water_enter"][0]))
	if water_enter is AudioStreamWAV:
		(water_enter as AudioStreamWAV).loop_mode = AudioStreamWAV.LOOP_FORWARD
		library.resource(String(AudioLibrary.SFX["water_enter"][0]))
		tf.equal((water_enter as AudioStreamWAV).loop_mode, AudioStreamWAV.LOOP_DISABLED, "water replacements are forced to one-shot even if imported as looping")
	for key: String in AudioLibrary.LOOPING_AMBIENCE:
		var stream: AudioStream = library.resource(String(AudioLibrary.AMBIENCE[key]))
		if stream is AudioStreamWAV:
			tf.equal((stream as AudioStreamWAV).loop_mode, AudioStreamWAV.LOOP_FORWARD, "%s ambience bed loops" % key)

func _audio_debug_tools(tf: TestFramework) -> void:
	var console := DevConsole.new()
	console._register_commands()
	for command: String in ["audio_debug", "npc_audio", "player_steps", "sfx_list", "sfx_play"]:
		tf.check(console.registry.has_command(command), "audio debug command %s is registered" % command)
	var listing := console.execute("sfx_list")
	for key: String in AudioLibrary.SFX:
		tf.check(listing.contains(key), "sound effect listing includes %s" % key)
	tf.check(console.execute("sfx_play unknown") .begins_with("Error:"), "unknown SFX playback keys are rejected")
	console.free()

func _consumption_mappings(tf: TestFramework) -> void:
	tf.equal(AudioLibrary.SFX.has("eat"), true, "food consumption maps to the registered eat key")
	tf.equal(AudioLibrary.SFX.has("drink"), true, "drink consumption maps to the registered drink key")
	tf.equal(
		AudioLibrary.SFX["seed_plant"][0],
		"res://assets/audio/sfx/environment/seed_plant_1.wav",
		"seed planting has its own replaceable placeholder"
	)
	tf.equal(AudioLibrary.SFX.has("food"), false, "the gameplay category is not used as an SFX key")

func _settings_persistence(tf: TestFramework) -> void:
	var stem := "user://test_audio_settings_%d" % OS.get_process_id()
	var path := stem + ".cfg"
	var legacy := stem + "_legacy.cfg"
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)

	var settings := GameSettings.new(path, legacy)
	tf.equal(settings.load_settings(), "", "missing audio settings fall back to defaults")
	tf.equal(settings.audio_volume("master"), 0.65, "master defaults to 65 percent")
	tf.equal(settings.audio_volume("music"), 0.30, "music defaults to 30 percent")
	tf.equal(settings.audio_volume("ambience"), 0.30, "ambience defaults to 30 percent")
	tf.equal(settings.audio_volume("sfx"), 0.35, "effects default to 35 percent")
	for key: String in GameSettings.AUDIO_KEYS:
		tf.check(settings.audio_volume(key) >= 0.0 and settings.audio_volume(key) <= 1.0, key + " default is in range")

	tf.equal(settings.set_audio_volume("music", 0.2), "", "music volume saves")
	tf.equal(settings.set_audio_volume("sfx", 0.0), "", "a category can be muted")
	tf.check(settings.set_audio_volume("music", 1.5) != "", "volumes above 100 percent are rejected")
	tf.check(settings.set_audio_volume("music", -0.2) != "", "negative volumes are rejected")
	tf.check(settings.set_audio_volume("bogus", 0.5) != "", "unknown categories are rejected")
	tf.equal(settings.audio_volume("music"), 0.2, "rejected volumes keep the prior value")

	var reloaded := GameSettings.new(path, legacy)
	tf.equal(reloaded.load_settings(), "", "saved audio settings reload cleanly")
	tf.equal(reloaded.audio_volume("music"), 0.2, "music volume round-trips")
	tf.equal(reloaded.audio_volume("sfx"), 0.0, "muted categories round-trip")
	tf.equal(reloaded.as_dictionary()["audio"], settings.as_dictionary()["audio"], "audio categories round-trip together")

	var tampered := ConfigFile.new()
	tampered.set_value("settings", "audio_master", 2.0)
	tampered.set_value("settings", "audio_music", "loud")
	tampered.set_value("settings", "audio_sfx", 0.25)
	tampered.save(path)
	var fallback := GameSettings.new(path, legacy)
	tf.equal(fallback.load_settings(), "", "malformed audio values are tolerated")
	tf.equal(fallback.audio_volume("master"), 0.65, "out-of-range saved volume falls back to the default")
	tf.equal(fallback.audio_volume("music"), 0.30, "wrongly typed saved volume falls back to the default")
	tf.equal(fallback.audio_volume("sfx"), 0.25, "valid saved volumes survive tampering elsewhere")

	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
