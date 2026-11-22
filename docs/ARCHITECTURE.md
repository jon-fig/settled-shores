# Good Blocks — Architecture

Voxel data is the source for rendering, collision, navigation and harvesting.
`VoxelWorld` owns runtime terrain edits. Player and villager actions share
inventory transactions, resource checks and crafting recipes.

## 1. Responsibilities

| Concern | File |
|---|---|
| World data, edits, ray casting, structures | `scripts/world/world.gd` (`VoxelWorld`) |
| Block storage per chunk | `scripts/world/chunk.gd` (`Chunk`) |
| Chunk scene node (mesh + collision) | `scripts/world/chunk_node.gd` (`ChunkNode`) |
| Mesh generation | `scripts/world/chunk_mesher.gd` (`ChunkMesher`) |
| Block registry | `scripts/world/blocks.gd` (`Blocks`) |
| Terrain + trees + plants | `scripts/world/world_generator.gd` (`WorldGenerator`) |
| Read-only world diagnostics | `scripts/world/world_diagnostics.gd` (`WorldDiagnostics`) |
| Vegetation rendering | `scripts/world/vegetation.gd` (`Vegetation`) |
| Save format + file IO | `scripts/world/save_manager.gd` (`SaveManager`) |
| Player controls | `scripts/player/player.gd` (`Player`) |
| First-person arm | `scripts/player/viewmodel.gd` (`Viewmodel`) |
| Block editing / structure tool | `scripts/building/building_tool.gd` (`BuildingTool`) |
| NPC data definitions | `scripts/npc/npc_definition.gd` (`NpcDefinition`) |
| Villager body + state machine | `scripts/npc/villager.gd` (`Villager`) |
| Blocky humanoid model | `scripts/npc/villager_model.gd` (`VillagerModel`) |
| Grid navigation | `scripts/npc/voxel_navigation.gd` (`VoxelNavigation`) |
| Controller interface | `scripts/npc/npc_controller.gd` (`NpcController`) |
| Local decisions and wandering | `scripts/npc/village_controller.gd`, `wander_controller.gd` |
| Task execution and target search | `scripts/npc/villager_tasks.gd`, `resource_search.gd` |
| Actor state, items and recipes | `scripts/survival/` |
| Simulation time | `scripts/world/simulation_clock.gd` |
| Spawning, registry, debug, persistence, speech API | `scripts/npc/npc_manager.gd` (`NpcManager`) |
| Structured event bus and schema | `scripts/social/world_event_bus.gd`, `world_event.gd` |
| Speech, hearing, attention and planner context | `scripts/social/social_pipeline.gd` |
| Per-actor inbox and conversation lifecycle | `scripts/social/perception_inbox.gd`, `conversation_ledger.gd` |
| Event classification | `scripts/social/attention_policy.gd` |
| HUD / menu / dialogue | `scripts/ui/hud.gd`, `scripts/ui/hud/`, `main_menu.gd`, `dialogue_ui.gd` |
| Inventory / crafting panel | `scripts/ui/inventory_panel.gd` |
| Pause and in-game preferences | `scripts/ui/pause_menu.gd`, `scripts/main.gd` |
| Machine settings persistence | `scripts/core/game_settings.gd` (`GameSettings`) |
| Console UI + commands | `scripts/dev/dev_console.gd`, `console_registry.gd` |
| Teleport / unstuck safety | `scripts/player/player_safety.gd` (`PlayerSafety`) |
| Session flow, saves, interaction | `scripts/main.gd` |

## 2. Chunk storage and coordinates

- Chunk footprint 16 × 16, world height 64, one vertical stack per grid cell.
- Presets: Small 4 × 4 chunks (64 × 64 blocks), Medium 6 × 6 (96 × 96), Large
  8 × 8 (128 × 128) in `WorldConfig.WORLD_PRESETS`.
- `chunks_x` / `chunks_z` live on `VoxelWorld`, are written into save metadata
  and drive bounds checks, spawning, teleport validation and generation.
- Chunks are 2D (`Vector2i(x, z)`); each stores a 16 384-byte `PackedByteArray`,
  one byte per block id. Air is `0`.
- Index: `(y * 16 + z) * 16 + x` (`WorldConfig.chunk_index`).
- `Chunk` tracks `modified` (saves only real edits) and `_max_non_air_y` (mesher
  and vegetation skip empty sky).

Navigation works on these chunk arrays through `VoxelWorld`, **not** on meshes
or chunk nodes, so it remains valid with future chunk streaming.

## 3. Meshing and collision

`ChunkMesher.build_chunk_geometry()` is a pure function over chunk data:

- visits each block's six neighbours (including adjacent chunks) and emits only
  faces whose neighbour is not opaque;
- writes packed vertex, normal, colour and atlas UV arrays and commits once with
  `add_surface_from_arrays()`;
- bakes face brightness, deterministic tint and top-edge contact shading into
  vertex colours. Grass and leaves alternate between two tile patterns.
- skips buried blocks and decoration blocks entirely;
- returns `{mesh, faces, face_count}`. `ChunkNode` hands the same triangle list
  to `ConcavePolygonShape3D.set_faces()`, so collision always matches visible
  geometry and is replaced synchronously with the mesh.

One `MeshInstance3D` and one `StaticBody3D` per chunk; no per-block nodes.

Greedy meshing was investigated in Milestone 3.1 and **rejected** for now. The
mesher's deterministic per-block tint is part of the visual identity; preserving
it needs tint buckets, and a GDScript merge pass benchmarked far slower than the
current build even though it would emit 43% fewer quads. Measurements, method
and the localized-update trade-off are in
[`MESHING.md`](MESHING.md). `ChunkMesher.warm_up()` only precompiles shared
material/array resources; it does not change output.

## 3b. Incremental chunk preparation

World **data** generation stays synchronous and deterministic. Rendering and
collision are committed through a bounded main-thread queue so a new game or a
load does not freeze for the whole mesh build:

- `VoxelWorld.begin_preparation()` snapshots the chunks that need meshes,
  starts at 0% and records `geometry_revision`.
- `step_preparation(budget_ms)` commits chunk nodes and vegetation until the
  time budget (5 ms in `Main`) is exhausted, then returns progress and the
  current step duration. `Main` shows this in the loading overlay and keeps
  processing input.
- Each chunk is still built by the unchanged `ChunkMesher`; there is no
  threading, no partial mesh, and no change to collision layout.
- `finish_preparation()` drains the queue synchronously. Edits call it first
  when preparation is active so a raycast never hits stale collision.
- `cancel_preparation()` clears the queue and revision. Save/load and shutdown
  cancel before mutating or freeing the world; deferred save payloads are
  applied only after the previous session is gone.
- A stale prepared result is guarded by the revision counter and by the world
  instance that owns the queue, so late steps cannot commit into a new world.

Tests cover progress, budget bounds, cancellation, stale deferral and save/load
during preparation (`tests/test_preparation.gd`).

## 4. World edits

`VoxelWorld.set_blocks()` validates the whole batch, writes chunks, removes
decorations whose support disappeared, marks dirty chunks and rebuilds meshes
and collision. A neighbouring chunk is rebuilt only when a border edit changes
opacity; vegetation only when a decoration changed. Decoration <-> air edits do
not affect cube faces or collision, so they rebuild vegetation only and skip the
chunk mesh/collision path entirely. `block_changed` is emitted per changed cell
and drives villager path invalidation. `EditProfiler` records total edit latency,
mesh build, mesh assignment, collision replacement, vegetation rebuild and
pickup transactions for `edit_stats`.

## 4b. Vegetation

The five decorations (`TALL_GRASS`, three flower colours, `BUSH`) are block ids
with `solid: false`, `opaque: false`, `decoration: true`.

- The mesher skips them, so they produce no cubes and no collision.
- `Vegetation` builds one `MultiMesh` per chunk and plant type from crossed
  pixel-art cutouts. A top face gives each flower a visible crown from above.
  Position hashes vary the orientation, scale and colour of each plant.
- `ChunkNode` owns the `MultiMeshInstance3D` nodes and hides types that vanish.
- `world.is_walkable()` treats decorations as passable; villagers walk through
  them. Removing the support removes the plant.

## 4c. Canopy safety (tree collision investigation)

A 1.7 m player capsule occupies two block layers and fits a 1 m wide gap. Tree
canopies on sloping terrain could therefore sit exactly **one block** above
rising ground: the capsule's head was inside the leaf cell before the player
could see the gap, and Godot's concave collision pushed the embedded capsule
further into the canopy instead of out. Overlapping canopies could also create
one-wide shafts.

Foliage remains solid. Milestone 2 added generation-time clearance rules:

- `MIN_TREE_SPACING = 5` keeps canopies from merging into narrow slots;
- every tree records a canopy volume; a sealing pass fills (a) one-block gaps
  under leaves and (b) one-wide shafts/pockets with solid sides and a nearby
  ceiling, repeating until stable;
- volumes extend below the trunk so canopies overhanging lower terrain seal the
  notch beneath them;
- a fallback tree guarantees at least one tree per world.

These rules cover sampled generated shapes. Slopes, overlapping leaf clusters,
edited blocks and player posture also affect whether a route is passable.

The Milestone 3 physics probe sent front-face-only rays and swept the real
capsule against all six sides of an isolated leaf. Both X rays missed before
the fix. All six capsule sweeps registered contact. Two faces had reversed
winding, which the double-sided render material concealed. The cube table now
emits outward-facing Godot triangles for every axis. A separate placement bug
treated the feet as the minimum X/Z corner of the capsule. Placing a block on
its negative side could embed the body in a hollow concave collider before its
next movement tick. Placement, safe-position searches and save restoration now
use centered bounds. Attribution of each reported incident would require its
world edits, position and input sequence.

The physical regressions cover jumps against edited overhangs crossing a chunk
seam, backing away, canopy landings, all six faces and crouching under a one-block
ceiling. Ctrl changes a scene-local capsule from 1.70 m to 0.92 m at 4.8 m/s,
keeping the feet fixed and the eye 0.15 m below the top. Standing requires voxel
clearance and an upward physics sweep. Crouching overrides sprint and jump.
Legitimate enclosed pits can be opened by hand. The explicit `unstuck` search
also looks for an onward walkable cell.

## 5. Building tool

`BuildingTool` raycasts voxel data (reach 6), highlights the aimed block,
places/breaks blocks, previews and places the shelter structure, rejects
placement inside the player capsule and disables itself whenever the player is
not controlling (console, dialogue, menu).

## 6. Villager system

### 6a. Data and models

`NpcDefinition` holds the three default villagers (id, name, appearance hex
colours, greeting, responses) plus generated names/appearances for extra
spawns. `NpcDefinition.sanitize_appearance()` always returns a complete valid
palette, so corrupted saves cannot produce invisible characters.

`VillagerModel` maps a pixel skin onto rigid limb pivots. The stable actor ID
selects a skin and accessory, and the saved appearance recolours its palette.
The face and boot toes point along local −Z. Horizontal travel sets the stride
phase, and the feet pause while the body turns around.

### 6b. Villager and controllers

`Villager` (`CharacterBody3D`, capsule radius 0.3, height 1.6) owns execution:

- `move_to_cell(goal)` validates/normalises the goal through navigation and
  stores a path;
- `_physics_process` follows waypoints with gravity, `move_and_slide`, a small
  hop for one-block steps, smooth facing, arrival radius and stuck detection;
- states: `IDLE`, `WANDERING`, `INTERACTING`, `BLOCKED`;
- blocking edits are detected through `notify_block_changed()`; the villager
  replans at most twice per destination, then reports `BLOCKED`;
- `begin_interaction()` / `end_interaction()` stop movement and freeze state.

`NpcController` is the interchangeable decision layer. `WanderController` picks
a deterministic nearby destination, walks, pauses and repeats. It remembers
failed destinations for a cooldown, limits attempts per decision, recovers from
`BLOCKED`, and never plans every frame.

```
future LLM / scripted controller
        │  high-level intention (move_to_cell, stop, later inspect/build)
        ▼
Villager (validated execution, physics, state)  ←─────────┐
        │                                                  │
        └── VoxelNavigation (bounded A*, authoritative data)
```

Movement never needs another model request; a controller only chooses goals.

### 6c. Navigation

`VoxelNavigation.find_path()` is a custom grid A* over `VoxelWorld.is_walkable()`:

- four cardinal directions (no diagonal corner cutting);
- one-block step up, drops up to 3 blocks through open air;
- results snapped to nearby walkable cells when the request is inside geometry;
- bounded by `DEFAULT_MAX_NODES` (1,500) so unreachable goals fail quickly;
- binary min-heap open set and a per-query walkability cache;
- deterministic (no RNG), returns `{ok, path, error, nodes, cost, start, goal,
  snapped}`.

Godot's navigation mesh is not used: the world is finite, editable and
block-based, and rebaking a navmesh per edit would cost far more than one local
query. Navigation never reads rendered meshes, so hidden/unloaded chunks in a
future streaming system cannot desynchronise it.

Dynamic terrain: `NpcManager` subscribes to `VoxelWorld.block_changed` and
forwards edits to each villager. Any edit on or adjacent to the remaining route
invalidates it; the villager replans once, then blocks safely. Newly opened
routes are found on the next attempt after recovery.

### 6d. Manager, interaction and debugging

`NpcManager` (child of the world node) spawns villagers on safe ground via
`PlayerSafety`, allocates stable ids (`villager_N`), enforces `max_npcs`,
exposes the registry and handles save/load. It can draw optional debug lines
(path, destination, state colour) and state labels; `npc_debug` toggles them at
0.25 s intervals.

`Main` polls the nearest villager within 3.4 m for the `E — Talk to …` prompt.
Pressing `E` opens `DialogueUi` with a text string supplied by the villager (or,
in the future, any external controller), disables player controls and block
editing, releases the mouse, and restores everything on `E`/`Escape`. Opening
the console closes dialogue first.

### 6e. Future AI integration

- The controller interface issues intentions; the villager validates and
  executes them locally.
- Move, gather, craft, eat, drink and rest use validated task requests. New
  action types can follow the request and result contract in section 14.
- The developer console is never reachable from `Villager` or `NpcController`.
- No engine assumptions tie NPCs to rendered chunks, leaving room for streaming.
- Speech and perception are exposed as data and explicit actions, never as
  permission to run text or mutate tasks directly (section 6f).

### 6f. Social events, speech and perception

`NpcManager` owns one `WorldEventBus` and one `SocialPipeline` for the session.
Gameplay signals (task `finished`, world edits, HUD bindings) remain in place;
the bus adds a structured stream rather than replacing them.

**Event schema.** `WorldEvent` validates every dictionary before publication:
`id`, `type`, `source`, `timestamp`, optional `target`, `text`, `priority`
(0..1) and small metadata. Metadata is recursively checked for JSON-safe values
and bounded depth/size. IDs are session-monotonic. Types are speech, task
started/completed/failed, need changed, status and general world events. The
bus keeps the most recent 128 events; callers can inspect `recent()` but there
is no unbounded log.

**Speech.** `NpcManager.speak(actor_id, text, target_id = "")` returns
`{ok, error, event, heard_by}`. It validates that the speaker and optional
target exist, rejects non-string/empty/overlong text, normalizes whitespace and
applies a per-actor simulation-time cooldown. Text is stored and displayed as
data only; it is never parsed as a console command or executable expression.
Speech does not touch movement or tasks, so a villager can talk while walking,
gathering or crafting.

**Hearing.** The pipeline compares the speaker's world position with each live
villager. Actors at or inside `hearing_radius` (default 8 blocks, with a small
boundary epsilon) receive a copy; the speaker is skipped. Directed speech marks
the target's copy `directed_at_me`; other listeners overhear it. Missing or
despawned actors are skipped/validated, and each listener stores only what it
actually heard in its own inbox.

**Inbox.** `PerceptionInbox` holds 12 entries by default, ordered by arrival,
with a 120-simulated-second retention window. Re-delivery of the same event ID
is rejected even after acknowledgement within the bounded seen-ID window.
Actors can inspect, acknowledge or consume events. Inboxes live on the villager,
so removal discards them. Reload clears event history, conversations, rate
limits and need baselines, then rebinds the bus to `VoxelWorld.clock`.

**Attention and interruption.** `AttentionPolicy` only labels events:
directed speech is conversational; overheard speech and ordinary status are
informational; failed tasks and critical need bands are important. Reception
never suspends work. A future planner calls
`NpcManager.request_social_action(actor_id, action, event_id)` with `continue`,
`respond`, `suspend` or `resume`. Suspend reuses `VillagerTasks`: movement
stops, execution state resets, the original job remains in place and ticking is
paused. Resume clears that flag. No new scheduler is introduced.

**Context.** `get_social_context(actor_id)` returns actor ID/name, compact
current task, pending event summaries, needs and suspension state. It contains
only dictionaries, strings and numbers, so it can become planner input later.

**Conversations.** Directed speech opens a `ConversationLedger` record with two
participants, an ID, open time and a bounded expiry. Records are reused for the
same pair, pruned on access/open, and capped at 16. `end()` exists for a future
turn manager; there is no automatic back-and-forth dialogue.

**Activity feed.** `Main` subscribes to the bus and maps selected events to the
existing HUD notification stack: speech, completed/failed tasks, critical needs
and need-maintenance starts. It ignores ordinary task starts and need-band
improvements, deduplicates by event ID, and the HUD keeps at most four toasts.

## 7. Save / load

The following is the legacy format 2 layout. Formats 3 and 4 retain these fields.

```json
{
  "game": "Good Blocks",
  "format_version": 2,
  "saved_at": "…",
  "seed": 1234,
  "chunks_x": 4, "chunks_z": 4,
  "chunk_size": 16, "height": 64,
  "spawn": [x, y, z],
  "player": {"position": [x, y, z], "look": [yaw, pitch]},
  "chunks": {"0,0": "<base64 of 16384 bytes>"},
  "npcs": [
    {"id": "villager_1", "name": "Ada", "appearance": {"shirt": "#b8544a"},
     "position": [x, y, z], "state": "idle"}
  ]
}
```

- Only modified chunks are stored; terrain and plants regenerate from the seed.
- `npcs` is optional: version 1 saves still validate and load, spawning the three
  default villagers. Version 2 validation rejects malformed entries, duplicate
  ids, non-string names, malformed appearances and non-finite positions.
- Restored positions are re-validated against the edited world; a buried
  villager is relocated to safe ground near the world spawn.
- Writes are atomic (`<path>.tmp`, `<path>.bak`); all validation happens before
  the world is touched. Nodes are never serialized.

Format 3 adds `clock` (elapsed game minutes and real seconds per day), player
mode and crouch state, and `survival` on each actor. The latter contains item
stacks, equipped item ID and numeric reserves. NPCs checkpoint current and
suspended intentions, committed quantity, remaining timeout and retries.
Loading reconstructs a fresh search and swing. Inventory gains from completed
units survive a reload exactly once. Social event history, perception inboxes
and conversation records are intentionally session-only; saves store task
checkpoints, not overheard dialogue. The list of builder-placed resource
coordinates is checked against the saved chunks. For older chunks, comparison
with seeded terrain identifies added resource blocks. Earlier saves cannot
distinguish a natural block replaced with an identical block in the same cell.

Format 4 stores `player.survival.inventory.slots` as 24 stack records or empty
objects, plus `selected` (zero-based, 0–7). A format-3 migration places one real
stack at each matching `player.hotbar` assignment, fills remaining slots in
saved order, and moves the equipped tool into the hotbar when necessary.
Unoccupied or stale assignments produce no items. NPCs retain their
16-slot stack list and explicit equipped ID. The settings file is unchanged.

## 8. Developer console boundary

The console is a player-only UI built from a `LineEdit`, a scrollable output and
a registry of explicitly registered commands. It splits text and checks argument
counts only; it never evaluates GDScript, shell commands or player code. It calls
ordinary public methods (`Main.save_world`, `Player.teleport_to`,
`NpcManager.spawn_extra`, …). `VoxelWorld`, `Villager` and `NpcManager` have no
reference to the console, so villagers and future agents cannot reach it.

## 9. Visuals

- Terrain and characters remain unshaded for the flat voxel look and to avoid
  lighting/shadow cost on the target GPU.
- The default sky uses `ProceduralSkyMaterial` and a shadow-free
  `DirectionalLight3D`. `visuals off` selects a flat background and hides the sun.
- The camera holds a painted fist for bare-handed punches, replaced by a
  diagonal tool grip whenever a tool is equipped, so only the tool is drawn.
  It is purely visual. `V` or `viewmodel` toggles it.

## 9b. HUD and settings

`Hud` is built from reusable controls under `scripts/ui/hud/`.
These include `HudTheme` (palette, spacing, panel and bar styles),
`ItemIcon` (block atlas faces and item sprites), `NeedIcon`,
`NeedMeter`, `SurvivalBar` and `HotbarSlot` (selection/quantity rendering).

- Inventory and tool changes arrive through `Inventory.changed` and
  `Player.survival_mode_changed`, so the HUD never owns a second copy of
  authoritative state. Slow values (needs, clock) are polled at 5 Hz.
- The survival hotbar reads slots 0–7 of the 24-slot player inventory. The
  remaining slots are the backpack. The building tool handles wheel and number
  input only during captured gameplay. Equipment derives from the active slot.
  UI controls reuse `HotbarSlot` and redraw on inventory signals.
- `Inventory` validates stack moves, merges, splits and cross-section transfers.
  The cursor reserves units in an existing slot. Committed moves update the
  ordered stacks, and saving or closing retains any remaining units in their
  reserved slot. Split swaps require room for the displaced stack.
- The recipe book previews atomic batch transactions. All player recipes,
  including tools, are available directly in the inventory. Legacy crafting
  table IDs remain loadable for old saves, but tables no longer unlock crafting
  and are not listed as a recipe or harvest drop. NPC tasks retain field
  crafting for their existing tool recipes and use the same transaction rules.
- Survival edits use an inventory transaction around the voxel write. Protected
  resource coordinates identify player-built blocks to NPCs. The optional
  `paid_resources` list identifies placements that can return survival drops.
- Prompts, notifications and the loading overlay are transient and layered near
  the crosshair; no permanent debug text is shown. `F1` toggles the whole HUD,
  `F3` the FPS/frame/chunk/position overlay, and both choices persist.
- Layout is anchored to viewport edges with size-aware wrapping, verified at
  1280×720, 1920×1080 and 960×540 in `tests/hud_smoke.gd`.

`GameSettings` writes machine preferences (V-Sync, FPS cap, display mode, HUD
and debug-overlay visibility) to `user://settings.cfg`. It reads the legacy
`user://display.cfg` when the new file is absent and still writes the legacy
file for backward compatibility; world saves remain separate. Invalid or
missing keys fall back to documented defaults.

## 10. Performance

Measured headless debug builds (not a GTX 750 Ti gameplay test):

- Block edits (debug build, same unchanged edit path): interior 12–26 ms,
  border 22–83 ms, 96-cell shelter 9–12 ms across runs. Run-to-run variance on
  the development machine is large; the mesher itself did not change in 3.1
  (`bench_edits.gd`).
- Block-data generation: 1.6–3.6 s small, 3.6–7.0 s medium, 8.4–16.6 s large
  in debug headless runs; these are not release timings (`bench_worlds.gd`).
- Mesh preparation after warm-up (4×4 world): 169 ms wall time, 16 steps,
  10.7 ms median and 15.9 ms worst step, so every step fits a frame budget.
  Without warm-up the first step reached 92.7 ms.
- Mesh build and collision for the 4×4 world: 17,468 quads, 34,936 triangles,
  117–365 ms mesh creation, 25–33 ms collision setup, ~5.2 MB total geometry
  (`bench_mesh.gd`).
- Villager path planning (6×6 world, 120 goals, radius 11): median 2.3 ms,
  average 3.3 ms after the heap + walkability cache (was 7.4 ms average before
  those two changes). Searches are bounded at 1,500 expansions.
- Three villagers for 600 physics ticks: ~2.3–2.9 ms average physics/process
  CPU in headless, nine destination requests, no path failures observed.
- Debug overlays refresh at 4 Hz and use one `ImmediateMesh`; they are off by
  default.

Milestone 4.3 split edit latency in the headless debug build: interior edits
12.7–16.1 ms (mesh build 9.2–11.0 ms, mesh assignment <0.1 ms, collision
3.3–5.0 ms), border edits 22.9–24.3 ms over two chunks (build 16.9–18.1 ms,
collision 5.8–6.2 ms), and pickups 0.1–0.3 ms. A decoration-only edit costs
0.9–1.1 ms of vegetation rebuilding and no cube mesh or collision work. These
are CPU costs before rendering; the formerly reported 85.83 ms frame spike was
not reproduced and remains attributed to a synchronous edit path rather than
pickup or inventory work.

Generation phase profiling (`tests/bench_worlds.gd`) shows the canopy-sealing
pass as the remaining dominant cost. Optimizations preserve byte-identical block
output: direct initial column writes, a pond-column proximity index and cached
per-volume chunk columns during sealing. Data-only generation measured about
0.3 s Small, 1.1 s Medium and 2.0 s Large (down from 1.5/4.8/9.2 s).

`WorldDiagnostics` derives min/max/average elevation, an elevation histogram,
surface materials, water coverage and connected body sizes, exposed stone,
trees, flowers, bushes, approximate walkable coverage, and read-only spawn
reachability using the authoritative chunk arrays. `tests/world_diagnostics.gd`
runs it headless for representative seeds/presets/versions or one explicit case.

`tests/test_milestone43.gd` pins SHA-256 hashes for seed 4242 Small under
generation versions 1, 2 and 3; the same 18-case comparison used during
optimization covered Small seeds 1111/4242/2026, Medium seeds 31337/9001 and
Large seed 2026 and showed no block changes.

The Milestone 3.1 graphical benchmark (`tests/bench_survival.gd`) sampled a
stationary Windows spawn view with three working villagers, 36 chunks and the
GTX 750 Ti at 1280×720. Two verification runs over 20 uncapped seconds measured
456.5 and 412.8 FPS, 2.04–2.11 ms median frame time, 3.32–4.24 ms p95 and
17.47–33.44 ms worst frame; three tasks completed in each. Background load
shifts these figures. This benchmark includes rendering, voxel searches, work,
clock updates and needs.

Collision and navigation stay on the main thread: no delayed invisible walls and
no off-thread voxel mutation.

Windowed game sessions on this Godot/GLES3 build report two
`Texture with GL ID … leaked 349524 bytes` warnings at shutdown; a flat-sky probe
reported four. Menu-only shutdown and the entire headless suite (which creates
worlds, HUD instances and villagers) are clean, with no leaked nodes, scripts or
RIDs. This points to renderer shutdown ordering rather than game-state lifetime
and is documented as a known limitation.

## 11. Chunk streaming readiness

Streaming is **not** implemented. The NPC layer intentionally depends only on
`VoxelWorld` chunk data and bounds, never on `chunk_nodes` or meshes. If chunks
later become unrendered/unloaded, navigation can keep using authoritative data
(existing chunks) without changing villager behaviour; rendering visibility and
world existence remain separate concepts.

The complete assessment (already compatible systems, required changes,
scheduling, unloading, NPC behaviour near unloaded regions, collision
synchronisation and generation-version preservation) is in
[`STREAMING.md`](STREAMING.md).

## 12. Testing

`tests/run_tests.gd` runs headless suites plus a scene smoke test:

- `test_chunk`, `test_world`, `test_mesh`, `test_structures`, `test_save`,
  `test_console`, `test_milestone12` (world/edit/vegetation regressions);
- `test_milestone2`: canopy collision regressions, definitions/models, manager,
  navigation (flat, steps, walls, drops, bounds, unreachable, snapping),
  villager states/replanning, NPC persistence/legacy saves, dialogue UI;
- `test_survival`: inventory transactions, stack limits, recipes, atomic
  ingredient use, clock rollover, reserve depletion, timed harvesting, tool
  requirements, builder-resource protection, task interruption/resumption,
  cancellation, bounded search failure and v4 save validation;
- `smoke_test`: scene startup, console isolation, real-physics villager walking,
  `E` dialogue, physics ray on foliage and the new console commands;
- `survival_smoke`: real crouch movement and low ceilings, canopy landing
  regressions, held-click harvesting, inventory crafting, timed rest, physical
  NPC gathering/mining/refilling, dialogue transfers and orders, display
  transitions, and legacy/current session reloads;
- `test_inventory_slots` and `inventory_scene_smoke`: moves, splits, merge limits,
  cursor persistence, wheel wraparound, direct crafting and v3 slot migration;
- `test_settings`: defaults, persistence round-trip, legacy `display.cfg`
  fallback and malformed values;
- `test_preparation`: bounded steps, progress, cancellation, revision/stale
  results and save/load ownership;
- `test_social`: event schema/history, speech validation and cooldown, hearing
  boundaries, directed/overheard delivery, self-hearing prevention, inbox
  bounds/expiry/deduplication, acknowledgement, planner context, need events,
  explicit suspend/resume, activity deduplication, actor removal and reload;
- `hud_smoke`: HUD construction, inventory-driven hotbar updates, number-key
  equipping, three viewport sizes, prompt/notification state and social feed
  delivery without duplicates.
- `test_milestone43`: pinned SHA-256 generation fixtures for versions 1–3,
  diagnostics field consistency and read-only behavior, resource accessibility
  by bounded A* on representative seeds, pond/slope navigation, generation-version
  save round trips, pickup persistence, invalid generation metadata, edit
  profiling, border rebuilds and decoration-only rebuild selectivity.
- `world_diagnostics.gd` is a manual headless JSON reporter (not a pass/fail
  suite) that never writes world data or saves.

`tests/run_tests.gd` runs the full suite. `tests/run_social.gd` runs
the focused social tests alone (97 checks). Benchmarks (`bench_edits.gd`,
`bench_worlds.gd`, `bench_npcs.gd`, `bench_mesh.gd`, `bench_survival.gd`) are
manual helpers, not pass/fail checks.

## 13. Survival and simulation

`Items` defines string IDs, stack limits, tool categories, action times and
explicit block-to-drop mappings. `Inventory` packs identical items, plans
debits and credits against final slot capacity, and commits only a valid
exchange. Transfers validate both bags first. `Recipes` uses the same exchange
for ingredient consumption and batched output. `HarvestAction` validates the
voxel, reach, line of sight and held tool at the work site and on completion.
Player harvests leave a pile in the cleared cell or the open column beneath it.
Compatible piles in that column merge up to the registry stack limit. At 256
piles, harvests that need a new pile leave the voxel intact. Every 0.15 seconds
the player checks nearby cells and collects as much as the bag can hold.
The world snapshot stores each remaining quantity. Older saves start with
empty ground. NPC harvests validate capacity and credit their bag directly. NPC selection skips
builder-placed resources. Leaf and soil blocks now yield inventory items.
Decorative flowers and tall grass can be cleared without collectible drops.

`SimulationClock.advance(seconds)` returns elapsed simulated minutes.
`Main` advances the clock and each actor's reserves on unpaused physics ticks.
The environment reads time in five-minute buckets, reusing the sky, sun and
shared terrain material. Console time changes update the display directly.
Each simulated hour spends 1.6 satiety, 2.4 hydration and 1.8 energy points.
Movement adds 0.45 energy points per simulated hour and active harvesting
adds 1.2 in place of the movement surcharge. Before 5.2, idle, movement and
work all shared the same energy drain. Food restores 45, water restores 55,
and three real seconds of grounded rest restore 60. A bed restores 28 points
per simulated minute. At the default clock speed this is about 34 points per
second before baseline drain. Bed sleep leaves the clock advancing normally.
All reserves use a 0–100 scale. At 12 or below the player can still walk,
crouch, jump and gather. Sprinting resumes when all three reserves exceed 12.

## 14. Villager task contract

`villager.request_task(request)` accepts JSON-compatible dictionaries
and returns a pending acknowledgement or a failure with a reason. Requests are
allowlisted. The executor has no reference to the console, window or player UI.

| Request | Arguments |
|---|---|
| `gather` | `resource` is `wood`, `stone` or `food`. Optional `quantity` is 1–32 |
| `craft` | `recipe` is an output item ID. Optional `quantity` counts batches |
| `move` | `destination` is a three-integer standing cell |
| `eat`, `drink`, `rest` | No arguments |

A gather request such as `{"action":"gather","resource":"wood","quantity":2}`
moves from pending to running. A breadth-first search visits up to 12 standing
cells per tick and 900 per search using the same neighbour rules as A*. The
villager walks to a reachable work site, checks the target and tool, and
commits one unit at a time. Each job has 90 seconds of active time and two
target retries. Cancellation stops movement and reports the quantity already
collected. Terminal outcomes are compact dictionaries, for example
`{"action":"gather","resource":"wood","quantity":2,"status":"completed","collected":2}`.
The `villager.tasks.finished` signal delivers the result once when the job ends.
`last_result` reports work, and `last_need_result` reports need-driven actions.

Needs latch below 35 and release at 65. Moderate needs wait for active work.
At 12 or below, one job can be suspended during local recovery. A failed need
backs off for 30 seconds and work resumes with its original progress and budget.
Dialogue and paused UI stop the simulation. `VillageController` supplies a
short stocking routine and inherits seeded wandering when idle. Future
controllers can use the same request and result boundary.

### Resource discovery and navigation in 5.1

Alongside the reachable-cell search, each job scans up to 64 loaded columns
per tick in an outward spiral with a horizontal radius of 32. The scan reads
chunk data down to the first non-foliage surface. A natural resource needs an
adjacent standing cell with headroom and a clear harvest ray. Up to eight
candidate routes can be probed with bounded A* (256 nodes each, at most one
per tick). Local standing-cell search also detects resources below a canopy.
Travel and harvesting revalidate the route, block, equipment and interaction
distance. Neither search claims to inventory the entire world.

Inspect the last work and maintenance results with `npc_info ID`. Failed
searches report examined standing cells and columns, candidate observations
(which can repeat), valid stands and path probes. Codes distinguish an empty
search region, inaccessible candidates, missing interaction positions, and an
exhausted budget. Equipment, blocked routes and changed targets have separate
diagnostics. Reissuing a request starts a fresh search from the current cell.

The motion watchdog samples distance to the current waypoint. Advancing a
waypoint resets the progress check. Repeated stalls consume the existing
two-replan allowance. A physically enclosed villager can still need a terrain
edit before a safe exit exists. Critical hunger without stored food now starts
a bush harvest inside the meal task. Drinking uses water or refills an empty
flask at a reachable spring or pond. Rest requires ground contact.

### Beds and daily routines

`BedSites` indexes up to 128 two-cell beds by anchor and footprint. Furniture
has a low box collider and an original box-mesh model. Placement validates air
and headroom across both cells, solid support and actor clearance. A terrain
edit that would obstruct or undermine a bed requires removing the bed first.
The interaction ray checks indexed cells as it traverses terrain. The player
remains on their adjacent footing while camera roll and a HUD overlay
indicate sleep. In survival, holding left click on the bed for 0.6 seconds
creates one normal ground pickup.

`VillagerRest` ranks indexed beds within 24 blocks, favoring its last successful
bed. It tests up to 16 approach routes with a 256-node A* budget per route and
one probe per villager per physics tick. It consults current voxel navigation
and reserves a bed only after finding a route. One live actor can reserve a
bed at a time. Completion, cancellation, interruption, failed travel and
dialogue release the claim. Removing the bed invalidates it immediately.
Reservations use weak references, so discarded actors cannot block a bed.
Unreachable or occupied beds can lead to grounded rest.

`DailyRoutine` derives phases from the clock and a stable per-actor offset of up
to 30 minutes. Evening below 50 energy and night below 72 favor rest between
jobs. Ordinary jobs can be suspended by a critical reserve. Critical hunger
or thirst can replace an automatic rest without losing the original suspended
job. Time of day leaves active work and survival jobs running. Resumed jobs
revalidate their route, target, tool and inventory through the existing executor.

The rigid model blends from the standing pose to the bed's orientation and back
while the physics body stays at its navigation position. Format 4 saves include
optional bed records with integer anchors and headings, their supporting chunk
data, and optional preferred bed coordinates in villager task checkpoints.
Live claims and animation progress are rebuilt from the world and pending
intentions. Loading puts the player in normal controls and retries any
unfinished villager rest. Older saves can omit all bed fields. Generation
versions and procedural terrain are independent of the furniture records.

The search radius and probe budget can miss a reachable but circuitous route.
Physically enclosed villagers may still need a terrain edit. Beds are shared
and do not determine homes. Synchronized time skipping is deferred.

### Developer console

Enter submits and keeps the input editable. Up and Down recall commands and
restore the draft at the end of history. Output follows scroll-range changes
while at the bottom. Scrolling upward preserves the reading position until
another command is submitted or the user returns to the bottom.
`npc_spawn` creates a new villager. `npc_visit ID` moves the player near an
existing one. Use `npcs` for IDs and spaces between the coordinates of `tp`.
`npc_info ID` includes structured energy, need priority, routine phase,
sleep state, known and reserved beds, any bed rejection and the interrupted
job. Use `time set HH:MM` to exercise routine preferences.

## First-person and villager animation

The camera owns a rigid box arm for bare-handed punching and a tool grip that
replaces it, so an equipped tool is drawn on its own, held diagonally around
the sprite's grip pixel. Its overlay shader keeps the fist and tool in front of
nearby terrain. A sine bob follows ground speed and stops dead when standing
still, so a strike aimed at one voxel never wanders; changing hotbar slots
drops the new item out of the bottom of the frame and rises it back. Active
harvest work takes priority over short placement, use and creative edit
gestures. Wind-up, drive and recovery are smoothstepped pieces of one
0.26-second cycle, asymmetric so the downward drive is the fastest segment and
contact falls halfway through, matching the material chips. Both the strike
pose and contact feedback sample elapsed HarvestAction time on that cycle.
Pressing the mouse starts a complete stroke even between physics ticks.
Release cancels work immediately and lets the current stroke recover.
Eating lifts a supply sprite toward the mouth and drinking also tilts the flask.
The hotbar use gesture follows a successful inventory transaction.

A future visible torso and legs could be attached to the player's yaw pivot
and posed from the existing crouch height. Keep the head outside the camera
view and keep body meshes independent of the collision shape and overlay arm.

BuildingTool reuses one world-owned CPU particle emitter. Contact throws three
opaque material-colored cubes from the struck face. Completion throws eight.
Each burst replaces the previous one and lives for 0.24 seconds.

VillagerTasks exposes the current resource only during validated work. The
model swings while gathering, rests during the grounded rest timer, and plays
brief gestures after successful instantaneous crafting, eating and drinking.
Travel uses the ordinary walk cycle. Save data contains gameplay state only.
The scene tree freezes presentation during pause.

Edit tool silhouettes in `assets/items/tools.png`. `ToolModel` extrudes the
opaque pixels into a cached mesh for each item. Villager tools use world depth
and player tools use the overlay. For a timed NPC activity, expose its execution phase in visual_activity
and pose the limbs in VillagerModel.animate. Instantaneous activities can use
the executor's finished signal.

### Reproducing villager tool use

The graphical suite runs the generated-world fixture in
`tests/survival_smoke.gd`. Its villager receives a wooden axe and gathers a
natural log, then receives a wooden pickaxe and mines stone by the spring.
The checks sample the tool on the live model while the executor runs.
To see both workers together, pause a debug game with two idle villagers
near reachable natural wood and stone. From a breakpoint in Main, evaluate
the following statements and resume the game.

```gdscript
npc_manager.npcs[0].survival.inventory.add("wooden_axe")
npc_manager.npcs[1].survival.inventory.add("wooden_pickaxe")
npc_manager.npcs[0].request_task({"action": "gather", "resource": "wood"})
npc_manager.npcs[1].request_task({"action": "gather", "resource": "stone"})
```

VillageController can bootstrap a pickaxe from two reachable logs using the
NPC field recipes for planks, sticks and the wooden pickaxe. Its ordinary
routine has no axe-crafting step. A missing pickaxe fails the stone job, while
an unreachable work site fails during target selection or navigation.
### Milestone 4.1 resource and terrain rules

World generation remains deterministic from the seed and now records an explicit
`generation_version` in new saves. Existing saves without that field are treated
as legacy version 1 metadata and continue to validate without changing the save
format. New terrain includes sparse, slope-bound stone outcrops outside the
spawn clearing; the existing underground stone remains authoritative.

Harvest provenance is kept in `VoxelWorld.placed_resources`: free developer
terrain placements are protected from survival recovery and paid survival
placements retain their recovery behavior. The inventory no longer changes
player mode. Developer terrain editing is exposed through `terrain_mode on`,
`terrain_mode off`, and `terrain_mode`; `mode survival|creative` remains a
backwards-compatible alias.

### Milestone 4.2 generation

New worlds use generator version 3. It layers broad low-frequency elevation
with smaller hills and ridges, then carves deterministic shallow basins away
from the spawn plateau. Basin floors use dirt or gravel, and their banks use
the appended sand and gravel IDs (15 and 16); water uses the existing spring
block and does not simulate flow. Shoreline vegetation is sparse, open gentle
plains receive more grass and flowers, and tree sites avoid steep slopes.
Rivers are deferred because the finite-world water model uses static voxels.

Version 1 regenerates the pre-outcrop heightmap, version 2 retains the 4.1
heightmap and stone outcrops, and version 3 uses the new terrain. Saves without
generation metadata map to version 1. Saved edited chunks are overlaid after
their versioned base terrain is generated, preserving player edits and drops.
Generation version is independent of the save format version.

The final seed comparison covered Small seeds 1111 and 7777, Medium seeds
31337 and 9001, and Large seed 2026. Surface elevation range varied from 23 to
24 blocks; same-size seeds differed in pond water, shoreline material, surface
stone columns and decorative vegetation. The regression suite confirms
version-3 determinism, height bounds, chunk seam continuity, pond/material
presence, refill reachability and versioned save regeneration.

### Milestone 4.2 performance

On Windows/GTX 750 Ti, Compatibility renderer, 1280×720, Medium seed 2026 with
three villagers: stationary 549.8 FPS, 1.68 ms median, 2.73 ms p95 and 26.68 ms
worst; scripted editing 522.8 FPS, 1.60 ms median, 2.72 ms p95 and 85.83 ms
worst. Instrumentation found the worst editing frame immediately after a
synchronous edit/pickup callback of 59.47 ms. The earlier 108–179 ms spikes did
not recur in this run, and their cause remains unknown.

The 4×4 seed-2026 meshing benchmark measured 19,132 visible quads, 137.52 ms
mesh construction, 20.50 ms collision construction and 185.1 ms incremental
preparation (16.93 ms longest step). Full generation plus mesh/collision was
2.40 s Small, 5.25 s Medium and 9.48 s Large; data-only generation was 1.58 s.
The face-culled mesher and one-collision-body-per-chunk architecture remain in
place.

### Milestone 4.3 generation and performance

All three generator versions retain their block output. Generation uses direct
column writes instead of per-block validated setters during the initial fill,
a per-pond water-column index instead of 100 voxel probes per grass column, and
per-volume chunk-column caches during canopy sealing. The sealing scan order and
rules are unchanged, so sealed terrain is byte-identical.

Editing diagnostics distinguish total latency, mesh build, mesh assignment,
collision, vegetation and pickups. Decoration-only edits skip cube geometry and
collision. Resource accessibility was verified for wood, stone, bushes and water
on five representative seeds: all are reachable by bounded A* from spawn. The
villager target search's 900-cell budget can still miss ponds 19–21 blocks away;
it returns a bounded failure and is left unchanged for a future milestone.

