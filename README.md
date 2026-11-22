# Good Blocks — Milestone 5.2

Good Blocks is an original, lightweight 3D voxel sandbox built with **Godot 4.7**
(GDScript, **Compatibility / OpenGL renderer**). The player and three villagers
share a voxel world, limited inventories, timed gathering, recipes and survival
needs. Each villager can carry out a whole job locally.

There is still **no LLM integration**. Villagers use a small deterministic
controller behind an interchangeable interface, so a future scripted or LLM
controller can issue high-level intentions while movement stays local and
validated (see [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md)).

## Implemented features

### First day in survival

1. Hold **left click** on a visible trunk block until the log enters your bag.
   Bare hands work. An equipped axe is faster. Each swing cuts one block.
2. Gather three logs. Press **I**, select **Plank**, set **Batches** to 3 and
   craft. Make sticks from planks in the same recipe book.
3. Craft a wooden pickaxe from three planks and two sticks directly in the
   inventory. Move it into the hotbar and select it to equip.
4. Mine the exposed stone bordering the blue spring, four blocks east and four
   north of spawn. Stone also lies beneath the soil. Dirt and leaves clear by
   hand. Stone tools use three stone and two sticks each.
5. Harvest bushes for berries. Eat or drink from the inventory. Drinking leaves
   an empty flask. Use **Refill flask** beside the spring. **Rest** takes three
   seconds of standing still. Movement interrupts it.
6. Approach a villager and press **E**. Ask them to gather two logs or mine
   stone, collect a log they own, or give them berries. A busy villager can
   finish the current job or you can cancel it in the dialogue.

The bag has 24 slots, with eight in the hotbar and sixteen in the backpack.
Matching items stack automatically. A full bag leaves the
resource in the world. The HUD shows food, water and energy reserves from 0 to
100, plus the day and time. Sprinting requires all three reserves above 12.
A day takes 20 real minutes by default. Escape opens a pause menu and freezes
simulation. Inventory, dialogue and the developer console also suspend simulation.
Developer terrain editing is available from the console with `terrain_mode on`
and `terrain_mode off`; it is not exposed in the survival inventory. The legacy
`mode survival|creative` command remains as an alias.

Craft a **Bed** from four planks and two sticks. Select it in the hotbar and
right-click a solid floor. The bed extends two cells along your heading and
needs clear headroom and support across both cells. Aim at a bed from nearby
and press **E** to sleep. Press **E** or **Esc** to wake. Energy recovers
gradually while world time and villager activity continue. Hold left click
on the bed to break it and walk over the dropped item to recover it.

### HUD and usability

- A modular code-built HUD: bottom-centre hotbar with textured block/item
  icons, quantities and a selected-slot highlight; bottom-left hunger, thirst
  and energy bars; a compact top-right day/time pill; crosshair-adjacent
  interaction prompts; and stacked harvest/craft/save/task notifications.
- Press `1`–`8` or scroll the mouse wheel to select one of the eight real hotbar
  slots. The active slot equips a tool, selects a block or consumable, or leaves
  the player with bare hands. Right-click uses selected berries or a flask.
- Survival harvests provide dirt from grass and dirt, plus leaves, logs, stone,
  planks and cobblestone from matching blocks. Stone and cobblestone require a
  pickaxe. Walk up to the dropped item to collect it. A full bag leaves the
  remainder on the ground, including across saves. Right click to place a selected block and spend one item. Paid blocks
  can be recovered. Free creative placements give no survival drops.
- The pause menu offers Resume, Settings, Save Game, Return to Main Menu and
  Quit Game. Leaving the world requires confirmation. Settings apply immediately.
- `F1` hides the HUD; `F3` shows an optional FPS/frame/chunk/position overlay.
  Both preferences, V-Sync, FPS cap and display mode persist in
  `user://settings.cfg` (machine-level, not per world).
- In the inventory, left-click to pick up, place, merge or swap stacks.
  Right-click picks up the larger half or places one item. Shift-click transfers
  between the hotbar and backpack, merging first. With keyboard focus on a slot,
  Enter or Space performs the left-click action. Add Alt to split or Shift to
  quick-transfer. Closing returns a held stack to its reserved slot.
- The recipe book shows ingredients, availability and batch output. Every
  recipe is crafted directly in the inventory with an atomic ingredient/output
  transaction. Villagers keep their deterministic field crafting routines.
  Crafting tables from older saves remain placeable decorative blocks.
- World rendering is prepared incrementally after deterministic data
  generation: chunk meshes and collision commit in bounded frame slices with a
  progress overlay, and cancellation is safe on teardown/save/load.

### NPC communication foundation

- A central, bounded event stream records NPC speech, task start/completion/
  failure, important need-band changes and general NPC/world events. Events are
  schema-validated dictionaries with IDs, simulation timestamps, optional
  targets, text, priority and small serializable metadata.
- `NpcManager.speak(actor_id, text, target_id)` lets a villager talk without
  pausing movement, gathering or crafting. It validates the speaker, target and
  text, applies a cooldown and never interprets text as a command.
- Nearby villagers hear speech within a configurable 8-block radius. Directed
  speech marks the target; others in range overhear it. Each villager keeps its
  own bounded, expiring inbox, so there is no omniscient shared memory.
- Receiving an event never changes a task by itself. A deterministic attention
  policy labels events informational, conversational or important, and a
  future planner can explicitly continue, respond, suspend or resume through
  `request_social_action()`. This reuses the existing task executor.
- Directed speech opens a short-lived conversation record for future
  turn-taking. There is no speech generation, external model or HTTP call.
- Speech and relevant task or need outcomes can appear as brief HUD notifications.
  Gameplay feedback expires separately from the event bus's bounded history.

### World and building

- Configurable world size: Small 4×4 chunks (64×64 blocks), Medium 6×6 (96×96),
  Large 8×8 (128×128); height stays 64.
- Deterministic, versioned terrain: broad rolling plains, low ridges, shallow
  valleys, occasional exposed stone, seeded ponds, sand/gravel banks, three
  refined tree shapes, and terrain-aware pixel vegetation. The flat spawn
  plateau stays clear for the village; seed-specific large-scale noise changes
  the landscape silhouette.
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
- Autonomous villagers wander, gather logs, craft a pickaxe and seek exposed
  stone. They also eat, refill at the spring, drink and rest as reserves run low.
- Villagers try shared beds when their energy is low. Evening and night make
  rest more likely between jobs. Critical needs interrupt ordinary work, and
  critical hunger or thirst can wake a villager. Without a reachable, available
  bed, villagers rest on the ground. `npc_info ID` shows routine phase, bed
  search and reservation details, and the result of the last rest.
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

- An equipped tool replaces the first-person hand entirely and is held
  diagonally, Minecraft-style: it bobs with each footstep while walking, dips
  when the hotbar selection changes, and swings down and inward on every
  strike. Each tool's hotbar sprite also defines its 3D silhouette. Chopping,
  mining and bare-hand gathering have distinct strokes, with chips at impact
  and progressive cracks on the targeted block. Toggle it with `V` or
  `viewmodel on|off`.
- Original 16-pixel terrain tiles distinguish bark from end grain and grass
  tops from dirt banks. Stepped grass, flower crowns and berry bushes use
  instanced pixel cutouts.
- Villagers wear individual skins and accessories. Their boots point along
  their path, and the walk cycle follows distance travelled. Back-of-head hair
  and accessory swatches are repainted per actor, so a villager seen from
  behind keeps a clean hair fall instead of a face-like pattern.
- Refined tree generation: minimum trunk spacing, lean and pruned canopies,
  visible branches, varied heights, and leaf color variation.
- Optional procedural sky and sun (`visuals on|off`). Terrain and characters
  use baked face shading, and villagers have a small contact shadow underfoot.

### Safety and persistence

- Solid leaves use outward-facing collision triangles on all six sides.
  Placement and teleport checks use the actual centered body footprint. Hold
  Ctrl to crawl under a low canopy. The player stands again when clear.
- Save format 4 stores the player’s ordered stacks and active hotbar slot.
  Loading format 3 converts its shortcut assignments into real stacks and
  preserves equipment and quantities. Formats 1 and 2 still load, and villager
  inventories, needs, task progress and world edits are preserved.
- Restored villager positions are validated and relocated to safe ground.
- Beds and their orientation persist. Loading wakes the player and lets
  villagers revalidate pending rest jobs and their preferred bed.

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
3. Press `Escape` in gameplay to pause or resume.

## Controls

| Input | Action |
|---|---|
| WASD | Move |
| Mouse | Look |
| Space | Jump |
| Shift | Sprint |
| Ctrl (hold) | Crouch and crawl. Standing requires headroom |
| I | Open or close inventory, crafting, supplies and mode selection |
| Escape | Wake from sleep, pause or resume gameplay, close inventory or dialogue |
| Hold left click / right click | Harvest / place or use the selected item in survival |
| Mouse wheel / 1–8 | Select hotbar slot in either mode |
| Left click / right click | Break / place in creative. Left places the preview in structure mode |
| B | Toggle creative structure mode |
| R | Rotate structure 90° (structure mode) |
| E | Sleep in an aimed bed, wake, or talk to a nearby villager |
| V | Show / hide the first-person viewmodel |
| F1 | Show / hide the HUD |
| F3 | Toggle the FPS/performance overlay |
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
| `help`, `/help`, `help COMMAND`, `/help COMMAND` | List commands or show a command's description and argument usage |
| `time`, `time set HH:MM` | Inspect the clock or set the hour and minute of the current day |
| `day_length [SECONDS]` | Inspect or set the real duration of a simulated day |
| `mode survival\|creative` | Legacy alias for survival or Terrain Placement Mode |
| `terrain_mode [on\|off]` | Inspect or toggle free developer terrain placement |
| `display [windowed\|fullscreen\|borderless]` | Inspect or save the display mode. Also available on the start menu |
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
| `viewmodel on\|off` | Show or hide the first-person hand and tool |
| `npcs` | List active villagers and their states |
| `npc_info ID` | Show state, destination, path, replans and last failure |
| `npc_debug on\|off` | Toggle path lines, destination markers and state labels |
| `npc_visit ID` | Move the player to a safe spot near an existing villager |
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
godot --headless --path . --script res://tests/run_tests.gd       # full suite and scene smoke tests
godot --headless --path . --script res://tests/bench_edits.gd     # edit costs
godot --headless --path . --script res://tests/bench_worlds.gd    # preset costs and generation phases
godot --headless --path . --script res://tests/bench_terrain_variety.gd  # five-seed comparison
godot --headless --path . --script res://tests/world_diagnostics.gd     # JSON world diagnostics
# one seed/preset/version: --script res://tests/world_diagnostics.gd -- 1111 small 3
godot --headless --path . --script res://tests/bench_npcs.gd      # 3 villagers
godot --headless --path . --script res://tests/bench_mesh.gd      # meshing evidence
godot --headless --path . --script res://tests/run_social.gd      # focused social suite
godot --path . --resolution 1280x720 --script res://tests/bench_survival.gd
```

The current suite reports **1,190 checks, 0 failures**; the focused social suite
reports **97 checks, 0 failures**. It covers coordinate math,
chunk storage, deterministic terrain,
meshing/culling, collision, edits, selective rebuilds, edit profiling, world
sizes, vegetation, save compatibility, structures, teleport safety, console
parsing/isolation, canopy collision regressions, NPC definitions/ids/spawns,
navigation (flat, steps, obstacles, drops, bounds, unreachable), dynamic path
invalidation, controller recovery, NPC save/load and dialogue. The smoke test
also runs villagers under real physics, tests `E` interaction, physics rays on
foliage and console commands. It also covers HUD state updates, hotbar equipping,
inventory/craft feedback, three HUD resolutions, settings persistence and
incremental preparation cancellation/save-load behaviour, social event
validation, hearing boundaries, inbox bounds/deduplication, explicit task
suspend/resume and activity-feed deduplication. Survival suites
exercise actual crouch movement and held-click harvesting, transactions,
crafting, pausing, needs, interruption and resumption, physical NPC work, and
v1–v4 save loading, cursor reservations, hotbar cycling and direct inventory
crafting.

Milestone 3.2 adds continuous first-person harvesting, material-colored voxel
fragments and villager work gestures. Player and villager tools share procedural
geometry. The Windows graphical suite passed 1,023 checks, including the
near-wall arm render test. The same stationary benchmark described below
measured 475.2 FPS, 1.92 ms median, 3.17 ms p95 and a 29.04 ms longest frame
in one Milestone 3.2 run.

Milestone 4.2 passes all 1,064 headless checks. The five-seed comparison
(`tests/bench_terrain_variety.gd`) measured surface elevation ranges of 23–24
blocks, with Small-world pond coverage varying from 78 to 159 water blocks and
surface stone columns from 11 to 19. Two Medium seeds differed from 318 to 565
water blocks and from 994 to 1,042 vegetation blocks. Rendered seed captures
are written to `.godot/terrain-*.png` by `tests/terrain_capture.gd`.

Milestone 4.3 keeps every existing generation-version block hash unchanged in
an 18-case seed/preset/version comparison (three representative cases are
pinned as SHA-256 fixtures in the test suite). It removes redundant scans from
terrain generation: direct column writes, a pond-proximity index and cached
chunk columns during canopy sealing. On the local debug headless benchmark,
data-only generation fell from 1.5 s to about 0.3 s (Small), 4.8 s to 1.2 s
(Medium) and 9.2 s to 2.2 s (Large); full generation plus initial
mesh/collision fell from 2.3/5.3/9.8 s to about 1.1/1.6/3.0 s. The tree canopy
seal remains the largest generation phase.

Editing diagnostics now separate validation/writes, mesh build, mesh
assignment, collision replacement, vegetation rebuild and pickup transactions.
Headless interior edits measured 12.7–16.1 ms (mesh build 9.2–11.0 ms,
collision 3.3–5.0 ms); border edits 22.9–24.3 ms across two chunks (build
16.9–18.1 ms, collision 5.8–6.2 ms); a pickup cost 0.1–0.3 ms. Picking or
placing a flower/bush previously rebuilt a whole chunk mesh and collision; it
now rebuilds only vegetation, measured at 0.9–1.1 ms. These figures are CPU
timings on a headless debug build, not rendered frame times.

World diagnostics (`tests/world_diagnostics.gd`) report elevation, surface
materials, water bodies, exposed stone, trees/flowers/bushes, walkable coverage
and reachable spawn-area resources as JSON. Across Small seeds 1111 and 7777,
Medium seeds 31337 and 9001 and Large seed 2026, wood, exposed stone, berry
bushes and usable water were all reachable by bounded A* from spawn (20–381
nodes). Nearest water lay 19–21.5 blocks away, outside the villager target
search's 900-cell budget from spawn; that bounded-search gap is documented as a
known limitation rather than silently widening the search.

On Windows with the GTX 750 Ti, OpenGL Compatibility, Medium world (seed 2026),
three villagers and a 1280×720 window, the final stationary sample measured
549.8 FPS, 1.68 ms median, 2.73 ms p95 and a 26.68 ms worst frame. Scripted
harvesting and pickup measured 522.8 FPS, 1.60 ms median, 2.72 ms p95 and an
85.83 ms worst frame. The worst frame followed a synchronous edit/pickup call
that took 59.47 ms; the earlier 108–179 ms spikes were not reproduced.
This identifies a costly edit path in the scripted sample but does not explain
the earlier runs' full spikes.

The final 4×4 seed 2026 meshing benchmark measured 19,132 visible quads,
137.52 ms mesh construction, 20.50 ms collision construction, and 185.1 ms
incremental preparation with a 16.93 ms longest step. Data-only generation was
1.58 s. Full generation plus mesh/collision took 2.40 s Small, 5.25 s Medium,
and 9.48 s Large in the local headless debug benchmark.

The graphical survival benchmark samples 20 seconds at spawn and another
20 seconds with scripted harvests and pickup attempts. On Windows
with a GTX 750 Ti, OpenGL 3.3, a 1280×720 window, Medium world (seed 2026),
and three active villagers, two Milestone 3.1 verification runs measured
**456.5 and 412.8 FPS uncapped** at a stationary spawn view. Median frame time
was 2.04–2.11 ms, p95 was 3.32–4.24 ms and the longest frame was 17.47–33.44 ms.
Three local tasks finished during each run. Treat these figures as a
representative range rather than a fixed target.

On the i5-4590 / GTX 750 Ti machine, the game-feel branch measured 299.4 FPS
at spawn (median 2.49 ms, p95 7.22 ms, worst 108.57 ms). In the second window,
40 scripted harvests with pile creation and pickup measured 301.9 FPS
(median 2.26 ms, p95 5.85 ms, worst 179.49 ms). These are single runs.
The edit window includes chunk mesh and collision rebuilds. The benchmark
does not attribute the longest frame to a particular subsystem.

For visual inspection, run `tests/polish_capture.gd` with the graphical
command above in place of `tests/bench_survival.gd`. It writes PNGs of the
punch, axe strike, dropped item, pickup, food, flask and two villager poses
to `.godot/polish-*.png`.

`bench_mesh.gd` measured 17,468 visible quads (34,936 triangles) for the 4×4
world. The current face-culled mesher took 117–365 ms for all 16 chunks
(7.3–22.8 ms/chunk) and collision creation 25–33 ms. A greedy-meshing
investigation found 79.5% fewer quads without tint preservation and 43.0% fewer
with four tint buckets, but the GDScript analysis alone took 2.5–4.3 s. The
mesher was therefore retained; see [`docs/MESHING.md`](docs/MESHING.md).
Incremental preparation committed the same 16 chunks in 169 ms wall time with a
15.9 ms worst step (10.7 ms median) after shared-resource warm-up.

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
scripts/survival/        items, inventory, recipes, needs and timed harvesting
scripts/building/        block editing + structure tool
scripts/ui/              HUD, crosshair, main menu, dialogue, inventory
scripts/ui/hud/          theme, item icons, bars, hotbar components
scripts/social/          events, speech/perception, inbox, attention, conversations
scripts/dev/             developer console + command registry
tests/                   headless suites, smoke test, manual benchmarks
docs/ARCHITECTURE.md     storage, meshing, NPC/navigation design, AI-facing API
docs/MESHING.md          meshing benchmark evidence and decision
docs/STREAMING.md        chunk-streaming readiness and prerequisites
```

## Save files

Saves use Godot's `user://` directory:

- Windows: `%APPDATA%\Godot\app_userdata\Good Blocks\saves\world_save.json`
- Linux: `~/.local/share/godot/app_userdata/Good Blocks/saves/world_save.json`

`world_save.json.bak` holds the previous save. The loader regenerates unchanged
terrain from the seed. Actors from formats 1 and 2 receive two berry servings, one filled
flask and full reserves. Old worlds start on day 1 at 08:00. The spring is
installed on eligible grass at the village plateau. Machine preferences live
separately in `user://settings.cfg` (`user://display.cfg` is still read for
backwards compatibility).

New saves record a terrain generation version separately from the save format.
Version 1 saves without metadata and 4.1 version 2 saves keep their original
terrain algorithm; new worlds use version 3. Natural ponds use static water
blocks, and their banks use sand or gravel. Flasks can be refilled near any
reachable water source using the same reach and line-of-sight checks. Rivers
and fluid simulation are not part of this version.

## Known limitations

- Finite worlds up to 8×8 chunks; no streaming, no infinite terrain, no vertical
  chunk sections (navigation is already independent of rendered chunks).
- One save slot. World size is fixed at creation.
- A split-stack swap needs a free slot when the original slot still contains
  items. The bag keeps both stacks if there is no room.
- Rivers and fluid simulation are deferred. Ponds are static and shallow; the
  existing village spring remains as a reliable source near spawn.
- Older saves only record provenance for the resources they marked as
  player-built. Unmarked blocks from those saves use the ordinary harvest rules.
- Procedural block-data generation is synchronous; render/collision preparation
  is incremental with a progress overlay. After the 4.3 optimization, version 3
  data generation took about 0.3 s Small, 1.1 s Medium and 2.0 s Large in the
  local debug headless benchmark. The canopy-sealing pass dominates that time.
- Greedy meshing is not implemented; the investigation and evidence are in
  `docs/MESHING.md`. Edits still rebuild one chunk (and a neighbour at a border);
  decoration-only edits now rebuild vegetation but not cube geometry or collision.
- Villagers check up to 900 reachable standing cells and also look for exposed
  resource columns within 32 blocks horizontally. Distant, enclosed or
  disconnected resources can still produce a bounded search failure. Inspect
  the last result with `npc_info ID` and visit the site with `npc_visit ID`.
- Edit spikes are dominated by synchronous chunk mesh generation, then
  collision-shape replacement. Pickup and small inventory transactions measured
  well below 1 ms. Collision remains deliberately synchronous with the visible mesh.
- One structure template (wooden shelter).
- Terrain uses baked face and contact shading. The renderer targets OpenGL
  Compatibility and does not use dynamic shadow maps or post-processing.
- Villagers search a bounded local area. They can report an inaccessible
  resource, a full bag or a missing tool. Berries and ore deposits are finite.
- A deliberately enclosed pit may still require clearing blocks or using
  `unstuck`. Creative constructions can cover or remove the spring.
- Path planning is bounded but runs on the main thread: a typical query is
  ~2–3 ms (headless debug, 6×6 world), with occasional longer searches.
- Collision is one trimesh per chunk rebuilt synchronously on edits.
- The graphical benchmark samples a stationary view. Interactive frame times
  depend on camera motion, placement edits, rendering resolution and V-Sync.
- Speech, perception inboxes, conversations and the bounded event history are
  session state, not save data. A reload starts with empty inboxes and clears
  the old event stream, avoiding stale actor IDs.
- Hearing is distance-only with no walls, occlusion or acoustic propagation.
  Speech is script-validated text; there is no generated dialogue or LLM
  personality logic yet.
- Windowed game sessions on this Godot/GLES3 build print two GPU texture leak
  warnings at shutdown. Headless runs and menu-only shutdown are clean, and no
  nodes, scripts or RIDs are reported leaked; this appears to be a renderer
  shutdown-order warning rather than a gameplay lifecycle defect.

## Recommended next steps

1. Extend village rest and shelter behavior in Milestone 5.2.
2. Incremental/greedy meshing and background chunk preparation.
3. Chunk streaming using the "world data first, rendering second" separation and
   the prerequisites in [`docs/STREAMING.md`](docs/STREAMING.md).
4. Renewable village supplies and longer scripted schedules using the existing
   task requests and completion results.
5. An external agent service issuing validated high-level intentions (move,
   inspect, gather, build); the engine keeps executing movement deterministically.
