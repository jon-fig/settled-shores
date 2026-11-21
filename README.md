# Good Blocks — Milestone 2

Good Blocks is an original, lightweight 3D voxel sandbox built with **Godot 4.7**
(GDScript, **Compatibility / OpenGL renderer**). Milestone 2 turns the sandbox
into the beginning of a living village: three autonomous villagers with local
voxel navigation, player dialogue, safer tree canopies and refined vegetation
and first-person visuals.

There is still **no LLM integration**. Villagers use a small deterministic
controller behind an interchangeable interface, so a future scripted or LLM
controller can issue high-level intentions while movement stays local and
validated (see [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md)).

## Implemented features

### World and building

- Configurable world size: Small 4×4 chunks (64×64 blocks), Medium 6×6 (96×96),
  Large 8×8 (128×128); height stays 64.
- Deterministic seeded terrain: grassy hills, dirt, stone, three refined tree
  shapes with branches and subtle leaf tinting, grass tufts, multi-petal
  flowers and bushes, plus a flat spawn plateau kept clear for the village.
- Chunk storage (one byte per block), visible-face meshing, one mesh and one
  collision body per chunk, fast edits (12 ms interior / 22 ms border in a
  headless debug benchmark).
- Block breaking/placing, hotbar, structure preview and placement.
- Decorative plants are real block ids but render as per-type `MultiMesh`
  batches with no collision; removing their support removes them.

### Villagers

- Reusable `CharacterBody3D` villager scene with a procedural blocky body
  (head, torso, arms, legs, face, hair, clothing colors, name label), idle and
  walking animation, and a capsule collider.
- Three named villagers — **Ada**, **Milo** and **Tess** — whose names,
  appearance and scripted dialogue are data-driven.
- Bounded grid A* over authoritative voxel data (no navigation mesh bake), with
  one-block step-ups, drops up to three blocks, world-bound awareness and
  failed-search limits.
- Autonomous wandering: idle → reachable destination → walk → pause, with
  seeded decisions, failed-destination memory and bounded replanning.
- Paths invalidate when a nearby block edit blocks them; villagers replan a
  bounded number of times, then report `blocked` and recover instead of
  oscillating.
- Walk up to a villager and press **E** to talk. A prompt appears in range, a
  dialogue panel shows the name and a scripted line, player controls freeze and
  the building tool is disabled while it is open. **E** or **Escape** closes it.
- A central NPC manager handles spawning, stable ids, the active registry, a
  configurable NPC limit, safe removal, save/load and optional debug overlays.
- Console commands `npcs`, `npc_info`, `npc_debug` and `npc_spawn`.

### Visuals

- Reworked first-person arm made of a sleeve, cuff, bare forearm, wrist band,
  hand, thumb and fingers, with idle/walk bob and a short break/place swing.
  Toggle with `V` or `viewmodel on|off`.
- Improved vegetation silhouettes: five-blade tapered grass tufts, four-petal
  flowers with stems and centers, layered bushes, per-instance color variation.
- Refined tree generation: minimum trunk spacing, lean and pruned canopies,
  visible branches, varied heights, and leaf color variation.
- Optional procedural sky and sun (`visuals on|off`). Terrain and characters
  stay unshaded and shadow-free, so this adds no lighting cost to blocks.

### Safety and persistence

- Canopies can no longer form the one-block crawlspace that could wedge the
  1.7 m player capsule inside leaves; sealing also closes one-wide canopy
  shafts. Foliage stays solid, and `unstuck` / block breaking remain available.
- Save format version 2 stores NPC id, name, appearance, position and state;
  version 1 saves still load and spawn the three default villagers.
- Restored villager positions are validated and relocated to safe ground.

## Requirements

- Godot **4.7.x** standard (non-.NET) build, Windows or Linux.
- OpenGL 3.3 capable GPU (the target GTX 750 Ti is fine). No Vulkan needed.

### Install and run (Windows)

1. Download the standard build from <https://godotengine.org/download/windows/>.
2. Extract it, e.g. to `C:\Godot\Godot_v4.7.2-stable_win64.exe`.
3. Run from the project folder:

```bash
"C:/Godot/Godot_v4.7.2-stable_win64.exe" --path .
```

### Linux / CachyOS

```bash
godot --path .                                      # play
godot --headless --path . --import                  # first-time import
godot --headless --path . --script res://tests/run_tests.gd
```

## Launching the game

1. Pick a world size, optionally enter a seed, and press **Play / Create World**.
   If a save exists, a confirmation dialog appears first (single save slot).
2. **Continue Saved World** restores the seed, size, edits, player transform and
   villagers.
3. Click the window if the mouse is released; `Escape` releases it.

## Controls

| Input | Action |
|---|---|
| WASD | Move |
| Mouse | Look |
| Space | Jump |
| Shift | Sprint |
| Escape | Release / recapture mouse, close dialogue |
| Left click | Break block (or place structure in structure mode) |
| Right click | Place selected block |
| Mouse wheel / 1–7 | Select hotbar block |
| B | Toggle structure mode |
| R | Rotate structure 90° (structure mode) |
| E | Talk to a nearby villager / close dialogue |
| V | Show / hide the first-person viewmodel |
| F5 | Save world |
| F9 | Reload saved world |
| H | Toggle controls overlay |
| Backtick (`) | Toggle developer console |

## Developer console

Press **backtick/tilde** to open it. The console releases the mouse, freezes
movement and block editing, and closes dialogue. It is a developer UI only:
commands are explicitly registered, arguments are validated, no arbitrary code
is evaluated, and villagers/LLM controllers never receive access to it.

| Command | Behaviour |
|---|---|
| `help` | List available commands |
| `pos` | Show the player's coordinates |
| `tp x y z` | Teleport to coordinates |
| `unstuck` | Move to a nearby safe standing position |
| `spawn` | Return to the world spawn |
| `fps` | Show FPS, FPS cap and V-Sync state |
| `vsync on\|off` | Enable or disable V-Sync |
| `fps_limit N` | Cap the frame rate (`0` = uncapped) |
| `chunks` | Show chunk count and world dimensions |
| `seed` | Show the world seed |
| `edit_stats` | Show edit timings and rebuilt-chunk counts |
| `viewmodel on\|off` | Show or hide the first-person arm |
| `npcs` | List active villagers and their states |
| `npc_info ID` | Show state, destination, path, replans and last failure |
| `npc_debug on\|off` | Toggle path lines, destination markers and state labels |
| `npc_spawn` | Spawn a villager on safe ground near the player |
| `visuals on\|off` | Toggle the optional sky/sun treatment |
| `save` | Save the world (including villagers) |
| `load` | Reload the saved world |
| `clear` | Clear the console output |

Teleporting rejects non-finite numbers and out-of-world positions, and relocates
targets inside solid blocks to the nearest safe standing spot. `unstuck` reports
failure rather than moving the player into geometry.

## Tests and benchmarks

```bash
godot --headless --path . --import                                # first run only
godot --headless --path . --script res://tests/run_tests.gd       # 453 checks
godot --headless --path . --script res://tests/bench_edits.gd     # edit costs
godot --headless --path . --script res://tests/bench_worlds.gd    # preset costs
godot --headless --path . --script res://tests/bench_npcs.gd      # 3 villagers
```

The suite covers coordinate math, chunk storage, deterministic terrain,
meshing/culling, collision, edits, selective rebuilds, edit profiling, world
sizes, vegetation, save compatibility, structures, teleport safety, console
parsing/isolation, canopy collision regressions, NPC definitions/ids/spawns,
navigation (flat, steps, obstacles, drops, bounds, unreachable), dynamic path
invalidation, controller recovery, NPC save/load and dialogue. The smoke test
also runs villagers under real physics, tests `E` interaction, physics rays on
foliage and the new console commands.

Benchmarks are manual helpers, not pass/fail tests.

## Project layout

```text
project.godot            Godot 4.7 project (GL Compatibility)
scenes/                  main.tscn, world.tscn, player.tscn, villager.tscn
scripts/core/            world constants, presets, input actions
scripts/world/           blocks, chunks, mesher, vegetation, generator,
                         structures, save format, edit profiler, world manager
scripts/npc/             villager scene script/model, navigation, controllers,
                         manager, definitions
scripts/player/          first-person controller + arm viewmodel
scripts/building/        block editing + structure tool
scripts/ui/              HUD, crosshair, main menu, dialogue
scripts/dev/             developer console + command registry
tests/                   headless suites, smoke test, manual benchmarks
docs/ARCHITECTURE.md     storage, meshing, NPC/navigation design, AI-facing API
```

## Save files

Saves use Godot's `user://` directory:

- Windows: `%APPDATA%\Godot\app_userdata\Good Blocks\saves\world_save.json`
- Linux: `~/.local/share/godot/app_userdata/Good Blocks/saves/world_save.json`

`world_save.json.bak` holds the previous save. Version 2 stores seed, world
dimensions, spawn, player transform, modified chunks and a validated villager
list. Untouched terrain and vegetation are regenerated from the seed. Version 1
saves load unchanged.

## Known limitations

- Finite worlds up to 8×8 chunks; no streaming, no infinite terrain, no vertical
  chunk sections (navigation is already independent of rendered chunks).
- One save slot; world size cannot be changed after creation.
- Generation is synchronous (status shown), ~1.5–1.8 s for a large world.
- One structure template (wooden shelter).
- Flat per-face colors, baked shading, unshaded terrain/characters, no textures,
  shadows or post-processing.
- Villager behaviour is intentionally limited to wandering and dialogue; no
  jobs, needs, memory, economy or LLM calls yet.
- Path planning is bounded but runs on the main thread: a typical query is
  ~2–3 ms (headless debug, 6×6 world), with occasional longer searches.
- Collision is one trimesh per chunk rebuilt synchronously on edits.
- Physical gameplay on the target GTX 750 Ti has **not** been measured; the
  numbers in this repository are automated CPU benchmarks plus windowed visual
  captures.
- V-Sync/FPS-cap changes are not persisted (V-Sync defaults on).

## Recommended next steps

1. Incremental/greedy meshing and background chunk preparation.
2. Scripted villager tasks and a richer dialogue controller, still behind the
   `NpcController` interface.
3. An external agent service issuing validated high-level intentions (move,
   inspect, gather, build); the engine keeps executing movement deterministically.
4. Chunk streaming using the existing "world data first, rendering second"
   separation.
