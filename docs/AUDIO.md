# Audio

Settled Shores has a small, centralized audio layer: two original exploration
themes, an independent environmental bed, gameplay effects and four persisted
volume categories. Audio is presentation only — it never drives simulation,
world edits or saves.

## Modules

| Responsibility | Code |
| --- | --- |
| Session owner: buses, volumes, music, actor footsteps and effect pools | `godot/scripts/audio/audio_director.gd` |
| Asset registry and graceful missing-file handling | `godot/scripts/audio/audio_library.gd` |
| Music timing state machine (pure logic) | `godot/scripts/audio/music_scheduler.gd` |
| Wind, ocean proximity, birdsong and night bed | `godot/scripts/audio/ambience_controller.gd` |
| Volume preferences and persistence | `godot/scripts/core/game_settings.gd` |
| Volume controls | `godot/scripts/ui/pause_menu.gd` |
| Asset generator (development only) | `cli/generate_audio.py` |

`Main` creates one `AudioDirector` for the application session, applies the
saved volumes, and attaches it to each world in `_create_session()`. Teardown
detaches it before the world and player are freed, so a reload cannot leave a
track, loop or voice behind.

Buses are created on demand: `Master` ships with the engine, and `Music`,
`Ambience` and `SFX` route into it. Master scales every category, and a
category at zero is set to an exact -80 dB mute.

## Music

Two compositions are shipped in `godot/assets/audio/music/`:

- `stones_beneath_the_tide.ogg` — daytime exploration.
- `where_the_lanterns_sleep.ogg` — nighttime exploration.

Playback is deliberately intermittent. `MusicScheduler` runs one cycle at a
time: silence for a randomized 60–180 seconds, fade in over 8 seconds, play
most of the composition, fade out over 8 seconds, then silence again. A single
`AudioStreamPlayer` owns the music, so the two themes can never overlap.

Daytime is `sin(TAU * (minute / 1440 - 0.25)) > 0.02`, matching the sign of the
sun elevation used by `VoxelWorld.update_daylight()`. A phase change never
interrupts the current track: it only selects the theme for the next cycle,
which gives both compositions a natural chance to play. Music also does not
start when a world finishes loading; the first silence always runs first.

The timing parameters are fields on `MusicScheduler` (`gap_min`, `gap_max`,
`fade_in_seconds`, `fade_out_seconds`) rather than scattered constants.

## Ambience

`AmbienceController` runs independently of music and stays audible between
cycles:

- Wind is always present, slightly quieter at night.
- Ocean wash scales with water proximity. Every second it samples a 9×9 column
  footprint around the player and counts columns containing water, then ramps
  the ocean gain toward the result, so a shoreline swells and recedes smoothly
  without per-frame terrain searches.
- Birdsong fires at random 12–35 second intervals during the day and never at
  night.
- A quiet night bed fades in after dusk and out after dawn.

All four use looping or one-shot streams on the `Ambience` bus; the wind, ocean
and night beds loop forward seamlessly because their sources are periodic by
construction.

## Gameplay effects

A bounded pool of eight `AudioStreamPlayer` voices plays the player's one-shot
effects with randomized variant selection and slight pitch variation:

| Event | Sound |
| --- | --- |
| Walking on grass, sand/dirt, stone or wood | Surface-specific footsteps, one per step at a cadence derived from speed |
| Holding left click to harvest | Repeated soft impacts plus a completion impact |
| Left-click swings (including bare-handed) | Soft whoosh |
| Placing a block | One-shot sound after a successful block edit |
| Entering or leaving water | Subtle one-shot splash/movement sound on each state transition |
| Swimming | Intermittent one-shots only while moving through water |
| Tilling with a hoe | One-shot sound only after successful tilling |
| Planting seeds | Dedicated one-shot placeholder after successful planting |
| Collecting ground items | Pickup tick |
| Harvesting a crop | Pickup tick |
| Eating or drinking successfully | Consumption sounds |
| Villager walking on a surface | The same surface footsteps, quieter with distance |
| Villager gathering, farming, crafting or consuming | Swing, impact, pickup and consumption sounds at the work position |

Footsteps require the player to be grounded, controlling, not sleeping, not
swimming and not in a boat; they stop as soon as movement does. Effects are
triggered by the existing gameplay paths (`BuildingTool`, `InventoryPanel`,
`VoxelWorld.collect_near`), and gameplay code reaches audio through
`Player.play_sfx()`, which is null-safe when no director exists.
Swimming sounds use a randomized cooldown and a movement-speed threshold, so
stationary players do not produce repeated effects.
Water entry/exit use one dedicated voice with a 650 ms anti-jitter cooldown;
the voice must finish before another transition can play. The audio library
also forces every WAV under `sfx/` to one-shot mode, regardless of its import
loop setting.

Villagers use the same boundary. `Main` binds the session's `NpcManager` with
`AudioDirector.bind_npcs()`, which follows spawns and removals. The director
reads each walking villager's own state and velocity for footsteps, and the
`VillagerTasks.work_sound` signal identifies the visible work moments: a raised
swing, a completed impact, a farming stroke, crafting or consuming gathered
food. Villager effects use three additional voices, faded smoothly from full
volume within 4 m to silence at 8 m and skipped when the small pool is busy.
Villager footsteps use 20% gain, and player feedback keeps its own eight voices.
They can never steal one of the player's eight voices, and pausing or
fast-forwarding the world emits none. A missing manager or audio asset leaves
villagers silent without affecting their tasks.

Paused gameplay plays no effects, while music and ambience keep running softly
behind the pause menu because the director processes in `PROCESS_MODE_ALWAYS`.

During development, open the console with backtick. `npc_audio on|off` and
`player_steps on|off` toggle those sounds for the current session. `sfx_list`
shows registered effect keys and `sfx_play KEY` auditions one. `audio_debug
on|off` enables playback logs showing the key, source, caller, distance, gain,
variation, voice and per-second event counts. Logging is off by default.

Gameplay effects and birdsong are one-shots. Only wind, ocean and night beds
are looped by the asset registry; imported looping ambience settings are not
applied to arbitrary WAV files.

## Settings

Pause → Settings exposes four sliders. Values are linear gains in [0, 1],
persisted in `user://settings.cfg` as `audio_master`, `audio_music`,
`audio_ambience` and `audio_sfx`. Defaults are conservative:

| Category | Default |
| --- | ---: |
| Master | 65% |
| Music | 30% |
| Ambience | 30% |
| Effects | 35% |

Changes apply immediately through `AudioDirector.apply_settings()`. Missing or
malformed stored values fall back to these defaults, matching the tolerant
behaviour of the other preferences.

## Assets and regeneration

The generator only creates the procedural files listed in the procedural section
of `godot/assets/audio/CREDITS.md`: ocean and night beds, birds, pickup effects, and
the water-enter, water-exit and swimming placeholders. It does not generate
wind, footsteps, impacts, swings, eating, drinking, block placement, tilling or
planting; those files are manually selected third-party assets and are protected
from generator writes. `CREDITS.md` is the provenance source of truth.

Regenerate the effects with the repository-local Python environment (NumPy is
the only extra dependency):

```text
.venv-tools/bin/pip install numpy
.venv-tools/bin/python cli/generate_audio.py --check
.venv-tools/bin/python cli/generate_audio.py
```

The generator is deterministic and normalizes each file to a category loudness
target, so regeneration does not silently change mix balance. Run `--check`
first to see its output paths. The game never runs Python and never reads the
ignored `agents/` directory.

## Testing and verification

`godot/tests/test_audio.gd` covers the deterministic parts: randomized gaps inside
their window, initial silence, fade durations, one theme at a time, phase
changes that never interrupt playback, the dB curve and exact mute, bus routing,
category volumes, player footstep cadence and surface mapping, villager hearing
attenuation and work-sound events, ambience proximity math, asset resolution
(including missing files and one-shot status for every SFX), dirt/sand footstep
mapping, swimming movement/cooldown gating, and settings round-trips and
fallbacks. They also verify that water transitions cannot overlap and that
water WAVs are forced back to one-shot mode after import.

The headless suite cannot listen. It verifies structure, timing and levels, not
whether the result sounds pleasant or natural; subjective quality still needs a
windowed listening pass. See the report in `agents/reports/audio-system.md` for what was and
was not verified in this milestone.
