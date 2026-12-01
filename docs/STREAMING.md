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
2. Build the chunk the player occupies and its immediate neighbours
   synchronously (`GUARANTEE_CHUNKS = 1`), so normal movement never steps into
   an unbuilt chunk.
3. Build queued chunks until the per-frame budget is spent. One chunk always
   completes, so a single build can exceed the nominal budget.
4. Hand each newly resident chunk with water to the bounded worker queue
   (`queue_water_rebuild`). `step_water_rebuilds` then dispatches nearest-first,
   keeps at most three jobs in flight and applies finished surfaces on the main
   thread, so activating a streamed chunk never pays for synchronous water
   geometry. A chunk with no water cells clears its surface without a snapshot.

The queue is bounded by the region size, never grows without a matching release,
and a chunk is only enqueued once because the queue and a pending set share the
same source.

`begin_preparation(near_chunks)` prepares only the initial 5×5 region around
spawn for a streaming session (`INITIAL_CHUNKS = 2`). The loading overlay
therefore measures a real, bounded amount of work; the rest of the radius fills
in while the player looks around.

## 4. Collision is not visibility

Collision is deliberately retained past the visual radius:

- A chunk keeps its collision for `COLLISION_MARGIN_CHUNKS + RELEASE_MARGIN_CHUNKS`
  (three) chunks beyond the draw distance.
- The player's own chunk and its neighbours are rebuilt synchronously each step.
- Villagers contribute extra focus points. `set_stream_focus(origin, extra)`
  keeps a one-chunk collision ring around each of them, so a villager working
  beyond the player's view still stands on solid ground. It builds collision
  only; those chunks are not rendered.

The player can never fall through a chunk whose mesh has not been built,
because a chunk inside the visual radius always has collision and the guarantee
ring is built before movement is processed.

## 5. Edits, water and vegetation

- **Edits** apply to voxel data first. A visible chunk rebuilds immediately (or
  through the existing bounded queues); a hidden chunk records the change and
  builds from current bytes when it is revealed. Hidden chunks never carry a
  stale mesh, because they carry no mesh at all.
- **Water** keeps its authoritative simulation and its worker-built meshes.
  Streamed chunk activation and water edits use the same queue: requests are
  coalesced per chunk, ordered nearest the player, and limited to three jobs in
  flight. Releasing a chunk drops queued work, and a finished job whose chunk is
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
- Off-thread terrain meshing; only water geometry has a worker path. Terrain
  meshing (about 10 ms per chunk on the development host) and the unbudgeted
  player guarantee ring are the remaining main-thread streaming costs.
- Distance- or angle-based visual levels of detail inside the radius.
