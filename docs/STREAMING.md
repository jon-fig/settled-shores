# Chunk residency and draw distance

Since Round 6 the world separates **authoritative data** from **rendered
geometry**. Every chunk of a finite island always exists as voxel bytes; only
the chunks near the player carry a mesh, vegetation, water surface and
collision. This is residency management, not data streaming: nothing is ever
unloaded from `VoxelWorld.chunks`, so saves, navigation, harvesting and villager
work see the complete world at all times.

See [architecture](ARCHITECTURE.md) for the world model, the
[development guide](DEVELOPMENT.md) for commands and the
[performance notes](PERFORMANCE.md) for measurements.

## 1. Three layers

| Layer | Contents | Lifetime |
| --- | --- | --- |
| Authoritative data | `VoxelWorld.chunks`, edits, water cells, beds, crops, placed resources | Whole session; written to the save |
| Rendered world | `ChunkNode` terrain mesh, water mesh, vegetation and tree `MultiMesh` batches | Only within the draw distance |
| Active simulation | Collision, player and villager physics, water propagation, navigation | Within the collision radius, independent of visibility |

A chunk outside the draw distance keeps answering `get_block()`, `is_walkable()`
and `raycast_blocks()` correctly. It simply has no surfaces.

## 2. Draw-distance presets

`DrawDistance` owns the presets. Distances are chunk units because the renderer
decides per chunk, and each preset also supplies the fog range that hides the
outer edge.

| Key | Rendered radius | Blocks | Fog start → end |
| --- | ---: | ---: | --- |
| `low` | 3 chunks | 48 | 25.0 m → 45.6 m |
| `medium` (default) | 6 chunks | 96 | 49.9 m → 91.2 m |
| `high` | 9 chunks | 144 | 74.9 m → 136.8 m |
| `very_high` | 12 chunks | 192 | 99.8 m → 182.4 m |

The setting is a machine preference (`GameSettings.draw_distance`), not part of
a save: changing it never regenerates terrain and never travels with a world.
The pause menu exposes it as **Draw distance**, and the console accepts
`draw_distance [key]`.

Fog is switched to Godot's depth mode and driven from the same preset, so the
rendered region fades into haze instead of ending in clear air. Round 7 moved
the start from 45% to 52% of the rendered radius to clear haze off nearby
terrain; the end remains at 95%, still ahead of the last geometry. Water surfaces
and the decorative ocean sheet receive the same range through their
`fog_start` / `fog_end` uniforms.

## 3. Chunk lifecycle

| State | Meaning |
| --- | --- |
| Data available | A `Chunk` exists in `chunks`; always true for a generated world |
| Queued | Position is in the nearest-first stream queue |
| Resident | A `ChunkNode` has terrain mesh, vegetation and (once its worker job lands) water surface |
| Collision held | The chunk has a terrain and tree collision shape |
| Released | Surfaces dropped; data and (for a margin) collision retained |

`VoxelWorld.step_streaming(budget_ms)` runs once per physics frame while a
session is playing:

1. Recompute the region when the focus moved at least 4 blocks, or when the
   preset changed. This releases visuals beyond `radius + 1` chunks and
   collision beyond `radius + 3`, queues missing chunks nearest-first, and
   clears duplicates.
2. Queue missing collision in a two-chunk ring around the player and every NPC,
   prioritizing safety work before nearby visual work. CPU geometry is built by
   `TerrainJobs` from immutable neighbourhood snapshots.
3. Apply at most two ready results within the stream time slice. No result is
   required to complete on a frame with workers still running. Individual
   engine calls may exceed the slice. Readiness gates prevent movement into
   chunks whose collision is missing or awaiting an edit replacement.
4. Hand resident wet chunks to `queue_water_rebuild`. Terrain and water share
   the configurable two-job CPU budget and reserve progress for both queues.
   Resource creation and assignment remain on the main thread.

Pending requests are deduplicated per chunk and bounded by the loaded world and
its visual/collision requirements. Active plus ready results and water jobs
share the worker cap. Direct synchronous worlds retain the old guarantee-ring
path; explicit large-budget tool/test calls provide a bounded drain operation.

`begin_preparation(near_chunks)` prepares only the initial 5×5 region around
spawn for a streaming session (`INITIAL_CHUNKS = 2`). The loading overlay
therefore measures a real, bounded amount of work; the rest of the radius fills
in while the player looks around.

## 4. Collision is not visibility

Collision is deliberately retained past the visual radius:

- A chunk keeps its collision for `COLLISION_MARGIN_CHUNKS + RELEASE_MARGIN_CHUNKS`
  (three) chunks beyond the draw distance.
- The player's local collision is prefetched asynchronously and checked before
  physics movement. Pending replacements retain their physical residency and
  have a separate dirty flag, so they can still be released correctly.
- Villagers contribute extra focus points. `set_stream_focus(origin, extra)`
  prefetches a two-chunk collision ring around each of them, so a villager working
  beyond the player's view still stands on solid ground. It builds collision
  only; those chunks are not rendered.

Actors wait for collision readiness before movement. Visual residency is not
required for collision-only NPC support. The readiness check covers a conservative
motion envelope, including possible sideways sliding.

## 5. Edits, water and vegetation

- **Edits** apply to voxel data first. A visible chunk rebuilds immediately (or
  through the existing bounded queues); a hidden chunk records the change and
  builds from current bytes when it is revealed. Hidden chunks never carry a
  stale mesh, because they carry no mesh at all.
- **Water** keeps its authoritative simulation and its worker-built meshes.
  Streamed chunk activation and water edits use the same queue: requests are
  coalesced per chunk, ordered nearest the player, and share the two-job
  terrain/water budget. Releasing a chunk drops queued work, and a finished job whose chunk is
  no longer resident is discarded without recording its revision as applied, so
  the surface is rebuilt correctly when the chunk returns. Propagation itself is
  unaffected by visibility.
- **Vegetation and trees** are rebuilt with the chunk. Harvested trees stay
  harvested because the tree marker lives in voxel data, not in the
  `MultiMesh`.
- **AO preference changes** only refresh chunks that currently have a mesh.

## 6. Saves and generation versions

Residency changes when geometry is built, never what a chunk contains. The save
format and `generation_version` handling are unchanged: unmodified chunks are
still regenerated from seed + version + settings, and modified chunks are still
stored as bytes. A save made at any draw distance loads at any other.

World-size presets changed in Round 6 (Small 64², Medium 128², Large 256², Huge
512²). Saves record their own `chunks_x` / `chunks_z`, so a world created before
the change keeps its original dimensions and reports `custom` through
`WorldConfig.preset_key_for()`.

## 7. Diagnostics

- `chunks` — total, rendered and collision chunk counts plus the draw distance.
- `draw_distance [key]` — show or change the distance.
- Debug overlay — rendered/total chunks and draw distance in metres.
- `VoxelWorld.chunk_streaming_state()` — the same counters for tests and tools.

## 8. Not implemented

- Data unloading or generation on demand; authoritative data stays fully
  resident, which is what keeps navigation, harvesting and saves simple.
- Vertical chunk sections; the world remains one 64-block column.
- Distance- or angle-based visual levels of detail inside the radius.

## Round 2 terrain worker lifecycle

Gameplay enables `VoxelWorld.async_terrain`. Direct callers retain synchronous
meshing unless they opt in. `TerrainJobs` owns deduplicated pending requests,
in-flight tasks and completed results. The centre and eight neighbour chunk
byte arrays are copied on the main thread. A terrain job emits plain arrays;
`ArrayMesh`, collision shapes, tree MultiMeshes and vegetation are created and
attached on the main thread. Static mesher tables are warmed before dispatch.

Each result carries its world epoch, residency ticket and all nine source
revisions. Edits and releases cannot apply older geometry over current bytes.
World clear and exit join tasks before destroying their owners. Ordinary steps
only join tasks already reported complete. Results count against the worker cap,
so application backpressure also bounds completed geometry memory.

The configurable `terrain_jobs.limit` defaults to two shared terrain/water jobs.
A pending wet surface reserves one slot when the limit exceeds one. Missing
collision near any player or NPC focus precedes visual requests. Collision is
prefetched two chunks around each focus. Player and villager movement checks the
swept horizontal footprint before `move_and_slide`; missing collision blocks that
physics movement and clears velocity until preparation completes. Destination
movement is gated after teleport or restored placement as well. The player HUD
shows a preparation prompt while movement waits; hotbar and UI controls retain
their existing behavior.

Collision-only results retain compatible arrays until reveal or collision
release, avoiding another voxel scan when that chunk becomes visible. The cache
is bounded by collision residency. Terrain application uses the stream budget;
individual engine resource calls can exceed the slice. Visual releases are
limited to two per region refresh and collision releases to one.

The final regression suite, focused worker runner, paced CPU benchmark and
windowed Compatibility benchmark results are recorded in `report.md`. Headless
CPU timings are processing costs, not rendered frame intervals; the windowed run
reports actual frame intervals but does not measure GPU upload or physics BVH
execution directly.

## Round 3 stabilization notes

Round 3 made no architectural change. It validated the existing asynchronous
architecture and added two small, measured fixes:

- **Bucketed dispatch ordering.** `_ordered_by_priority` replaces the per-frame
  `sort_custom` of the pending terrain queue with a single priority pass plus a
  bucket walk. A draw-distance change can queue several hundred chunks; the old
  comparator recomputed each priority on every comparison (up to ~96 ms on a
  Huge world at Very High). Priorities are small integers, so the bucketed pass
  produces the same order in linear time (worst observed ~1 ms).
- **Stale visual-queue pruning.** Entries of `_stream_queue` that fall beyond the
  draw radius during a sub-refresh focus move are dropped instead of being
  rebuilt for a surface the draw distance no longer shows. Collision and safety
  work are unaffected.

Per-frame slow-frame attribution was added to `PerfProfiler`: `frame_spikes`
(`FRAME_SPIKE_MS` / `MAX_FRAME_SPIKES`) keeps the sections, gauges and engine
monitors of any frame over 20 ms, bounded to 24 entries. New sections
`terrain_queue_wanted`, `terrain_queue_collect`, `terrain_queue_sort` and
`water_sort` split the queue cost that the draw-distance spike exposed.

Draw-distance transitions are handled by the existing region refresh: visual
release beyond `radius + 1`, collision release beyond `radius + 3`, nearest-first
queueing, and invalidation of in-flight results by residency ticket and chunk
revision. `set_draw_distance` itself measures ~0.6–2 ms; `apply_fog_range` loops
over all chunk nodes. An occasional spike during an explicit setting change is
acceptable and is not traded against traversal smoothness.

Collision safety, residency separation, worker lifecycle and save compatibility
are unchanged from Round 2. The regression suite ends at 3159 checks, 0
failures.
