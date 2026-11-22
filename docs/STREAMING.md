# Chunk streaming readiness

This is a design investigation from Milestone 4.3. Current worlds have finite, fully generated chunk grids; runtime chunk streaming and infinite terrain are unimplemented. See [architecture](ARCHITECTURE.md) for the current world model and [performance notes](PERFORMANCE.md) for measured generation costs.

Streaming is **not implemented**. This note records which parts of the current
architecture already separate world data from rendered chunks, which parts still
assume one fully loaded finite world, and a conservative path to streaming
without changing deterministic terrain or save compatibility.

## 1. Already streaming-compatible

- **Authoritative data is independent of rendering.** `VoxelWorld.chunks`
  stores one `Chunk` (a 16 KiB `PackedByteArray`) per X/Z cell. Meshing,
  collision, navigation, harvesting, spawning and diagnostics read that data,
  not `ChunkNode` meshes.
- **Meshing is a pure function.** `ChunkMesher.build_chunk_geometry()` consumes
  a chunk dictionary and returns a mesh plus a triangle list. It never mutates
  data and only samples one block outside each border.
- **Rendering has a per-chunk lifecycle.** `ChunkNode` owns exactly one mesh
  instance, one static body and one collision shape; vegetation is one
  `MultiMesh` per plant type. Creating or freeing a chunk node does not touch
  block data.
- **Preparation is bounded and revision-guarded.** `begin_preparation()`,
  `step_preparation(budget_ms)` and `cancel_preparation()` already spread
  main-thread geometry commits over frames. A stale queue is rejected by
  `geometry_revision` and by the owning world instance.
- **Saves store edits, not the whole world.** Only chunks with `modified = true`
  are serialized. Terrain is regenerated from seed + `generation_version`.
  Pickups are stored as cell-coordinate rows, not scene nodes.
- **NPC decisions use voxel data.** Navigation is a bounded grid A* over
  `VoxelWorld`, with a per-query walkability cache; it has no navigation mesh,
  renderer or chunk-node dependency.
- **Generation is coordinate-hash based.** Trees, ponds, outcrops and plants use
  deterministic position hashes rather than engine RNG state, so a chunk-sized
  call can produce the same blocks as a whole-world call once the world origin
  and spawn plateau are passed in rather than inferred from the current grid.

## 2. Systems that need changes

| Assumption | Current code | Needed for streaming |
|---|---|---|
| Finite rectangular world | `VoxelWorld.is_inside()` uses `chunks_x/chunks_z`; `generate()` fills every chunk | Replace with a chunk provider and per-chunk loaded/bounds state; keep authored world limits if desired |
| All chunks loaded | `chunks` and `chunk_nodes` are complete dictionaries; `rebuild_all()` | Load/unload sets with a requested radius and a cache of recently used data |
| Whole-world generation | `WorldGenerator.generate(chunks, seed, chunks_x, chunks_z, version)` also derives the plateau centre from those dimensions | Split into a height/sample function of absolute `(x,z)` plus fixed world spawn/origin; then generate one chunk at a time |
| Synchronous data generation | `VoxelWorld.generate()` runs all data work on the main thread | Worker-thread pure generation returning bytes; scene-tree mutation stays on the main thread |
| One vertical stack | Chunks are 2D `Vector2i` with all 64 Y levels | Optional vertical sections if world height grows; navigation and saves must include a Y chunk coordinate |
| Global resource searches | `ResourceSearch` starts locally but can walk any loaded cell; diagnostics scan the whole world | Bound searches to loaded regions and report "region not loaded" distinctly from "no resource" |
| Fixed spawn/spring | `spring_cell()` and `establish_spring()` derive positions from `chunks_x/chunks_z` | Store an explicit world spawn/origin in save metadata and generation input |
| Save of modified chunks | `to_save_data()` iterates every loaded chunk; unloaded edits would be lost | Persist edits before unload, or keep edited chunk bytes in a world-level store independent of rendering |

## 3. Scheduling chunk generation

1. A deterministic, pure generator runs on a worker thread for one chunk and
   returns a `PackedByteArray`. It receives seed, generation version, world
   origin/spawn and absolute chunk coordinates. No scene, physics or
   `VoxelWorld` mutation happens off-thread.
2. The main thread installs the returned `Chunk` into `chunks` and queues its
   mesh/collision build through the existing bounded preparation queue.
3. Priority is by distance to the camera/player and view direction. Requests
   that fall outside the desired radius are cancelled before generation.
4. A per-chunk request generation counter (analogous to `geometry_revision`)
   discards late results after unload, teleport or save load.
5. Data generation and mesh preparation budgets stay separate so a frame can
   spend a few milliseconds on geometry commits without waiting for a whole
   world.

Edits remain main-thread-only, preserve the same `set_blocks()` validation and
apply to loaded authoritative data. They are never applied to a worker copy.

## 4. Unloading chunks while preserving edits and pickups

- A modified chunk is encoded into its save row (or an in-memory edited-chunk
  store) **before** its `Chunk` is dropped. Unmodified chunks can be discarded
  and regenerated from seed + version.
- Ground pickups already live in `VoxelWorld.drops`, keyed by world cell. Their
  save rows are independent of chunk nodes. Unloading should hide/remove the
  visual node but keep the pickup record; loading a chunk restores visible
  pickups whose cells fall inside it.
- `placed_resources` is a world-level coordinate map and should follow the same
  rule as pickups: persist with the save, not with chunk lifetime.
- Save loading must apply saved chunks before (or while) scheduling generation
  of the rest, so edits and drops are never temporarily overwritten by base
  terrain.

## 5. NPC behaviour near unloaded regions

- Treat an unloaded cell as **unknown/blocked**, never as air. `is_walkable()`
  should return false and navigation should report a distinct "region not
  loaded" reason.
- Keep a small loaded bubble around every active NPC. When a destination enters
  an unloaded region, the villager pauses, finishes its current unit of work,
  and retries after the region loads, or reports `BLOCKED`.
- Existing path invalidation on `block_changed` stays unchanged. Unload/load is
  an additional invalidation source, not a replacement for edit invalidation.
- Resource searches must not infer that a resource is absent because its chunk
  is not loaded; they should return "unknown" and retry later.
- Gameplay bounds (1,500 A* nodes, 900 target-search cells, four-directional
  movement, one-block step-ups, bounded drops) remain in force.

## 6. Collision synchronized with visible terrain

- Mesh and `ConcavePolygonShape3D` are committed together in one main-thread
  step (`ChunkNode.set_geometry()`), so a visible chunk always has matching
  collision and an unloaded chunk has neither.
- Load order: data first, then mesh + collision, then vegetation. Unload order:
  remove collision and mesh together, then release data if it is unmodified.
- Edits call `finish_preparation()` before mutating if a queue is active, which
  preserves the current guarantee that a raycast never hits stale collision.
- Near-player chunks are prepared first; a distant chunk must never be visible
  without collision or collide without being visible.

## 7. Preserving generation-version compatibility

- Keep `generation_version` in save metadata exactly as today. Every generated
  chunk uses that version's algorithm, including unloaded chunks regenerated
  later.
- Treat any terrain-output change as a new generator version. Never edit an
  existing version's algorithm in place.
- Saved edited chunks overlay the versioned base terrain after generation; the
  same rule applies when an unloaded chunk is reloaded.
- Keep the SHA-256 fixtures in `tests/test_milestone43.gd` for representative
  seeds/presets and extend them for any deliberate version change.
- Streaming must not change save format version; it changes when and where
  chunks are generated, not what a chunk contains.

## Non-goals for this milestone

No infinite world, no world-size expansion, no vertical chunk streaming, no
threaded voxel writes and no changes to the face-culled meshing strategy.
