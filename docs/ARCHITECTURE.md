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
| Spawning, registry, debug, persistence | `scripts/npc/npc_manager.gd` (`NpcManager`) |
| HUD / menu / dialogue | `scripts/ui/hud.gd`, `main_menu.gd`, `dialogue_ui.gd` |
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
- writes packed vertex/normal/colour arrays and commits once with
  `add_surface_from_arrays()`;
- bakes face brightness and a deterministic per-block tint into vertex colours;
  leaves use a wider tint range so canopies read as leaf clumps;
- skips buried blocks and decoration blocks entirely;
- returns `{mesh, faces, face_count}`. `ChunkNode` hands the same triangle list
  to `ConcavePolygonShape3D.set_faces()`, so collision always matches visible
  geometry and is replaced synchronously with the mesh.

One `MeshInstance3D` and one `StaticBody3D` per chunk; no per-block nodes.

## 4. World edits

`VoxelWorld.set_blocks()` validates the whole batch, writes chunks, removes
decorations whose support disappeared, marks dirty chunks and rebuilds meshes
and collision. A neighbouring chunk is rebuilt only when a border edit changes
opacity; vegetation only when a decoration changed. `block_changed` is emitted
per changed cell and drives villager path invalidation. `EditProfiler` records
timings for `edit_stats`.

## 4b. Vegetation

The five decorations (`TALL_GRASS`, three flower colours, `BUSH`) are block ids
with `solid: false`, `opaque: false`, `decoration: true`.

- The mesher skips them, so they produce no cubes and no collision.
- `Vegetation` builds one `MultiMesh` per chunk and plant type from shared
  tapered-quad meshes: five-blade grass tufts, flower stems with four petals and
  a centre, and layered bushes. Per-instance colours add deterministic hue and
  brightness variation; transforms come from position hashes.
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

`VillagerModel` builds head, torso, arms, legs, shoes, hair, eyes, mouth and a
billboard name label from boxes with unshaded materials. Animation is pure code:
limb pivots swing in a walk cycle, idle breathing/sway otherwise. No skeleton,
animation player, external assets or collision on the visual nodes.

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

## 7. Save / load

The following is the legacy format 2 layout. Format 3 retains these fields.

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
units survive a reload exactly once. The list of builder-placed resource
coordinates is checked against the saved chunks. For older chunks, comparison
with seeded terrain identifies added resource blocks. Earlier saves cannot
distinguish a natural block replaced with an identical block in the same cell.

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
- Environment uses a flat colour by default; the optional enhancement uses
  `ProceduralSkyMaterial` (gradient sky, horizon, sun disk) plus a shadow-free
  `DirectionalLight3D`. `visuals on|off` switches between sky and flat colour and
  hides the sun.
- The first-person arm is a compact set of boxes (sleeve, cuff, bare forearm,
  wrist band, hand, thumb, fingers) with idle/walk bob and a short swing. No
  collision, camera change or raycast involvement; `V`/`viewmodel` toggles it.

## 10. Performance

Measured headless debug builds (not a GTX 750 Ti gameplay test):

- Block edits: interior 12 ms, border 22 ms, 96-cell shelter 9 ms (profiler:
  `bench_edits.gd`).
- Generation: ~0.4 s small, ~0.9 s medium, ~1.5–1.8 s large; save reloads
  rebuild once.
- Villager path planning (6×6 world, 120 goals, radius 11): median 2.3 ms,
  average 3.3 ms after the heap + walkability cache (was 7.4 ms average before
  those two changes). Searches are bounded at 1,500 expansions.
- Three villagers for 600 physics ticks: ~2.3–2.9 ms average physics/process
  CPU in headless, nine destination requests, no path failures observed.
- Debug overlays refresh at 4 Hz and use one `ImmediateMesh`; they are off by
  default.

The Milestone 3 graphical benchmark (`tests/bench_survival.gd`) sampled a
stationary Windows spawn view with three working villagers, 36 chunks and the
GTX 750 Ti at 1280×720. A verification run over 20 uncapped seconds measured
603 FPS, a 1.55 ms median frame time, 2.52 ms p95 and a 16.89 ms worst frame;
three tasks completed. Earlier runs reached 742 FPS, so the result varies with
background load. This benchmark includes rendering, voxel searches, work, clock
updates and needs.

Collision and navigation stay on the main thread: no delayed invisible walls and
no off-thread voxel mutation.

## 11. Chunk streaming readiness

Streaming is **not** implemented. The NPC layer intentionally depends only on
`VoxelWorld` chunk data and bounds, never on `chunk_nodes` or meshes. If chunks
later become unrendered/unloaded, navigation can keep using authoritative data
(existing chunks) without changing villager behaviour; rendering visibility and
world existence remain separate concepts.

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
  cancellation, bounded search failure and v3 save validation;
- `smoke_test`: scene startup, console isolation, real-physics villager walking,
  `E` dialogue, physics ray on foliage and the new console commands;
- `survival_smoke`: real crouch movement and low ceilings, canopy landing
  regressions, held-click harvesting, inventory crafting, timed rest, physical
  NPC gathering/mining/refilling, dialogue transfers and orders, display
  transitions, and v1/v2/v3 session reloads.

Benchmarks (`bench_edits.gd`, `bench_worlds.gd`, `bench_npcs.gd`,
`bench_survival.gd`) are manual helpers, not pass/fail checks.

## 13. Survival and simulation

`Items` defines string IDs, stack limits, tool categories, action times and
explicit block-to-drop mappings. `Inventory` packs identical items, plans
debits and credits against final slot capacity, and commits only a valid
exchange. Transfers validate both bags first. `Recipes` uses the same exchange
for ingredient consumption and batched output. `HarvestAction` validates the
voxel, reach, line of sight and held tool at the work site and on completion.
It reserves space for a deterministic drop, removes one voxel through
`VoxelWorld`, and returns the drop directly to the bag. NPC selection skips
builder-placed resources. Clearing a leaf or soil yields no collectible.

`SimulationClock.advance(seconds)` returns elapsed simulated minutes.
`Main` advances the clock and each actor's reserves on unpaused physics ticks.
The environment reads time in five-minute buckets, reusing the sky, sun and
shared terrain material. Console time changes update the display directly.
Each simulated hour spends 1.6 satiety, 2.4 hydration and 1.8 energy points.
Food restores 45, water restores 55, and a three-second rest restores 60.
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
