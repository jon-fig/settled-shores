# Audio System — Branch Changelog

Branch: `feature/audio-system` (explicitly named in the source).
Source: `audio-system.md` (archived locally in logs/audio-system.md).
These are archived implementation outcomes; no new verification was run during
this documentation backfill. The report provides no implementation commit hash.

## Undated — Audio and atmospheric immersion foundation

- Add session-owned `AudioDirector`, pure-timing `MusicScheduler`,
  `AmbienceController`, and cached `AudioLibrary` under `scripts/audio/`.
  Create Music, Ambience, and SFX buses routed through Master; reuse eight
  player-effect voices and degrade missing/unloadable sounds to silence.
- Add intermittent day/night exploration themes with 60–180-second quiet gaps,
  eight-second fades, one music player, and uninterrupted tracks across phase
  changes. Music scheduling follows real time rather than simulation speed.
- Add independent wind, ocean proximity, daytime bird calls, and night ambience.
  Sample the 9×9 water footprint once per second and smooth gain changes.
- Hook footsteps, swings, harvest impacts, pickups, eating, and drinking into
  `Player`, `BuildingTool`, `InventoryPanel`, and `VoxelWorld.collect_near()`.
  Ground-item collection returns the number of units actually picked up.
- Persist Master/Music/Ambience/Effects settings in `GameSettings` and expose
  them in Pause → Settings; defaults are 65%/30%/30%/35%, with exact mute.
- Add `cli/generate_audio.py`, development-only NumPy requirements, and audio
  documentation/provenance. Generation protects manually selected third-party
  SFX; soundtrack soundfont licensing remains unresolved in the source report.
- Key files: `scripts/audio/*.gd`, `scripts/core/game_settings.gd`,
  `scripts/ui/pause_menu.gd`, `scripts/main.gd`, player/building/inventory hooks,
  `assets/audio/CREDITS.md`, and `tests/test_audio.gd`.
- Recorded headless verification passed. Audible playback, subjective mix,
  and representative frame-time impact were not verified in this milestone.

## 2026-12-06 — One-shot playback and villager audio corrections

The follow-up has an explicit date; the foundation above has no separate date.

- Fix `AudioLibrary.resource()` forcing every WAV into a loop. Only wind,
  ocean, and night beds loop; gameplay SFX and birds remain one-shots.
- Fix silent hotbar eating by translating item category `food` to registered
  sound key `eat`; preserve the separate `drink` mapping and replacement steps.
- Add villager sounds with a smooth 4–8-block hearing curve, 20% footstep gain,
  and three dedicated voices. Reject distant events before allocating a voice.
- Add console controls `npc_audio`, `player_steps`, `sfx_list`, `sfx_play`, and
  opt-in `audio_debug` with source, distance, gain, variation, and voice details.
- The follow-up reports **3,636 checks, 0 failures**. Human listening remained
  outstanding; existing shutdown resource/lifetime warnings were recorded.

## Undated — Additional interaction SFX and water overlap fix

These are later sections of the same dated archive; their own dates are absent.

- Add success-only placement, hoe-tilling, and seed-planting effects; dirt shares
  the sand footstep group for player and villagers.
- Add water enter/exit and movement-gated randomized swimming one-shots.
  Separate third-party gameplay assets from procedural water placeholders in
  `assets/audio/CREDITS.md`; restrict regeneration to credited procedural paths.
- Regenerate only the six water/swimming WAVs after replacement loss. Serialize
  water transitions through a dedicated voice, reject overlapping playback,
  and apply a 650 ms cooldown.
- Enforce one-shot SFX even when a replacement WAV import requests looping.
  Add independent `seed_plant` mapping for successful planting.
- Recorded focused audio verification: **194 checks, 0 failures**. The report
  calls this work uncommitted at that point; no later commit hash is supplied.
