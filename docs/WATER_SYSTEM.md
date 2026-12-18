# Water system

Water uses existing chunk bytes. `SPRING` (13) is a stationary source; IDs
20–27 encode flowing levels 1–8. No voxel nodes or extra per-cell metadata are
allocated. Sources are non-solid, non-opaque and remain valid hydration targets.
Flowing water is also non-solid and is now a valid hydration target for players
and villagers. NPC passability still excludes water for *standing*, but the
navigation graph has separate weighted water nodes (see below).

## Generated lake filling (version 6)

Root cause of the reported abrupt water walls on seed 4242: version 5 placed
water only in climate-eligible columns (`water = true` biomes) whose surface was
below the fixed surface level, kept only cells with at least two eligible
neighbors, and never adjusted the surrounding terrain. Lakes therefore ended at
biome boundaries, at the spawn exclusion ring and across single-cell gaps, with
water columns standing above lower, dry terrain. Inspection of seed 4242 (small
world) found 188 such exposed boundary columns. These were voxel data, not a
rendering artifact.

Version 6 generation keeps the version 5 lake seeds and then:

1. Settles connected eligible low ground into each basin for at most
   `SETTLE_STEPS` (3) horizontal steps, so single-cell gaps and ragged edges
   fill without letting a pond creep across a biome.
2. Builds a retaining bank of the local biome's shore material from every lake
   edge up to the water base. Water can no longer hang above open air. The
   protected spawn clearing is never filled.
3. Leaves non-water biomes dry. Deserts keep sand banks, wetlands keep mud,
   snowy highlands keep snow and gravel.

The same seed now reports zero exposed boundary columns. The pass is
deterministic, bounded, only runs during world generation, and does not touch
generated lakes at runtime (no queued simulation cells). Later source edits and
buckets use the normal cellular simulation.

## Generated lake basins (version 7)

The version 6 banks closed every gap, but the step limit was the actual defect:
`SETTLE_STEPS` stopped the flood fill after three horizontal steps, so a long
low shelf kept its water only because a wall was built along the cut. Owner
testing reported those walls as steep and artificial, which they were.

Version 7 keeps the version 6 lake seeds and changes only how a basin is closed:

1. Flood-fill the whole connected eligible low ground from each lake seed, with
   no step limit, stopping at the biome boundary, the protected spawn clearing or
   terrain that is already at or above the water level.
2. Set the surface of that basin to `min(rim + LAKE_MAX_BANK, WATER_LEVEL)`, where
   `rim` is the lowest neighbouring non-eligible or high cell and
   `LAKE_MAX_BANK` is 3. A basin therefore never rises more than three blocks
   above its own rim.
3. Grade the last `LAKE_MAX_BANK` cells of shoreline outward using
   `LAKE_BANK_STEP` (1) per cell, so the transition from lake bed to bank is a
   short slope instead of a vertical face.

Containment still comes from the terrain: every lake cell is supported by the bed
below it, and the shore is closed by graded ground rather than a wall. Shore
material, sandy bands, wetland mud, snow, deserts and the spawn clearing are
unchanged from version 6. The pass is deterministic and bounded by the basin
size. Measured on Small worlds, version 7 reports zero exposed water columns on
seeds 4242, 99, 2026 and 777 and raises fewer shore columns than version 6 on
every measured seed, with a tallest bank of at most `LAKE_MAX_BANK`.

Generation version 7 is recorded in new saves. Versions 1–6 keep their original
algorithm and are still selectable, so existing saves are neither regenerated
nor migrated; a loaded world keeps the version recorded in its save data.

## Simulation

`WaterSimulation` uses read/bounds/batched-write callbacks. Terrain edits enqueue
the edited cell and six neighbors with dictionary deduplication. Each 0.1-second
tick processes at most 128 cells (both values configurable). Sources never decay
or arise from flow. Unsupported flow decays until empty. Work stops when the
queue empties. Coordinates are bounded to the finite world, and consumed queue
entries compact. The tick keeps its remainder between calls and reports whether
it changed anything, so a partial tick does not lose time; `pending_count()`
exposes the queue depth for the profiler and the HUD.

Propagation rules, which are what phase 3 corrected:

- Water above supplies the level of *that* water, not a fixed level 8. A column
  falling off a ledge therefore lands thin instead of flooding a lower area at
  full strength, which is what kept the horizontal reach bounded.
- A cell may accept horizontal flow when the neighbour's level minus one is
  higher than its own. Solid terrain underneath the receiving cell is **not**
  required; that requirement was the cause of water refusing to spill over a
  lip into an adjacent pit. Support is still enforced by the decay rule: a cell
  with no water below, no water above and no water beside it drains away, so
  suspended water cannot persist.
- Downward flow is unlimited within the world height and keeps the supplied
  level until it meets the bed, where the remaining level spreads sideways.

Phase 3 regression cases cover a shelf beside a four-block pit (75 water cells
in the pit), excavating under an established flow, full recession after the
source is removed, flow across a chunk border, two sources competing for one
cell, and a single source's bounded reach.

Generated lakes start with no queued updates. Saving stores modified chunk bytes
through the existing save format. Loading queues water and changed cells in saved
chunks, including removed-source positions, to resume pending flow. Unmodified
generated chunks remain omitted. See `test_water.gd` and
`test_water_phase2.gd`.

## Rendering

Water is a separate mesh per chunk with a shader, double-sided transparency and
world-coordinate animated coloration. `WaterMesh.height(id)` still maps a flow
level to a fraction of a block for gameplay queries (swimming, boats, the
`water_cell` command); the mesher derives its own drawing height from that value:

- A cell with water directly above it reads as a full block. A falling column
  therefore draws one continuous side face from the lip to the floor instead of
  a short half-height shelf per level. The flow level in voxel data is unchanged,
  so reach after landing and attenuation still follow the simulation rules.
- Every top corner takes a single height averaged from the up-to-four columns
  touching that corner, including columns in neighbouring chunks. Each column
  contributes its nearest water surface one layer above, level or below, so a
  cascade down terrain steps reads as a slope instead of a staircase. Flat lakes
  stay flat, and adjacent tiles share the exact same corner so no triangular
  seam opens between them. Drops larger than one block remain waterfalls: a cell
  with water above keeps layer-only corners so its full-height face is never
  pulled down by a lower neighbour.

Water-to-water faces are omitted: shared corner heights already form a
continuous surface, so no vertical step is drawn between two flow cells. Faces
are still omitted against solid blocks, including across chunk boundaries.
A weak flow that stops on supported dry ground tapers the corner touching that
ground down to a shallow tongue; springs, flat lakes, upstream seams and
falling curtains keep their full corners. The taper reads neighbour bytes, so
two chunks sharing a corner derive the same height.

The shader keeps ordinary alpha blending (`depth_draw_opaque`) and disables
shadow casting. The previous `depth_draw_always` attempt wrote depth from a
nearer face before farther faces were drawn, which cut off parts of overlapping
waterfalls and occluded later transparent objects without guaranteeing correct
compositing. Water instances now sort by their real AABB centre, so chunk meshes
order back-to-front; blending still shows submerged terrain and overlapping
sheets. Godot has no order-independent transparency on the Compatibility
renderer, so extreme interpenetrating faces can still show order artifacts.

Water faces carry the true quad normal, not the axis-aligned box normal, so
stream crests follow the downhill direction and turn with a bend. Flat bodies
keep a full-amplitude crossed-wave sway; flowing water mixes in a directional
crest; falling curtains carry downward streaks and a small foam accent confined
to the foot of a real curtain (`UV.x`). Low corners read as shallow water and are
a little lighter. Waves animate color, not geometry, and there is no special
waterfall material. `water_stats` reports water chunk, triangle and pending
rebuild counts.

## Rebuild queue and worker builds

Voxel edits remain authoritative and immediate. A water-only edit queues one
rebuild per chunk, coalescing repeated requests; terrain and collision are not
rebuilt for it. During gameplay `main.gd` enables `defer_water_rebuilds` next to
`defer_runtime_rebuilds`; unit-test worlds stay synchronous. `_physics_process`
steps the queue with a 3 ms default budget, applying at least one finished
surface per step.

Streamed chunk activation uses this same queue: a chunk that becomes resident
with water asks for a worker rebuild instead of building the surface inline.
Requests are dispatched nearest the player, at most three jobs are in flight at
once, and a chunk with no water cells clears its surface without a snapshot.
Releasing a chunk removes queued work; an in-flight result for a released chunk
is discarded and does not mark the revision as applied, so the surface is
rebuilt when the chunk is revealed again.

Construction runs on `WorkerThreadPool` from a snapshot containing the chunk and
all eight neighbours used for shared corners, plus their revisions and the world
generation. Only `ArrayMesh` creation and scene assignment happen on the main
thread. A completed result is applied only when every recorded revision still
matches and the world generation is unchanged; otherwise it is discarded and a
fresh snapshot is queued. Cancelling or replacing a world waits for in-flight
jobs before dropping them, so no stale surface can land on a different world.
`profile report` records worker construction in `water_mesh_build`, main-thread
application in `water_mesh`, and queue depth gauges in `water_pending_chunks`,
`max_water_pending` and `water_active_builds`.

The version 6 bank correction removed the visible vertical water sheets at
generated shores. Runtime flow can still expose a face at the leading edge of a
flowing cell; that face is a real cell boundary, not a mesh defect. Water-only
edits rebuild water meshes through the bounded queue described above; terrain
and collision stay untouched. A weak-flow tip is the one runtime case where the
leading face is intentionally lowered rather than removed.

`VoxelWorld.contains_water(point)` compares against the actual cell surface.
Player torso thresholds (0.85 m entering, 0.65 m leaving) provide hysteresis.
Swimming speed defaults to 3 m/s; vertical input speed is 3.5 m/s with gentle
upward drift and vertical drag. Space ascends, Ctrl descends. Holding Space at a
wall uses the jump velocity to assist shoreline exit. The camera toggles a
lightweight blue-green overlay. There is no oxygen or drowning mechanic.

## Hydration

`HarvestAction.refill` accepts any water block, so both full sources and all
eight flowing levels refill an empty flask. Refilling never removes or changes
the water cell. Player and villager interactions use the same function and the
same reach validation. Villager spring searches also match flowing water, and
their hydration route may cross water and finish on a dry bank.

## NPC swimming and navigation

`VoxelNavigation` still requires a real standing cell for interaction positions,
but path search now includes water surface nodes: the passable cell directly
above the topmost water block, with headroom. Traversal costs are:

| Movement | Cost |
| --- | ---: |
| Ordinary land | 1.0 |
| One- or two-deep water (wading) | 1.5 |
| Three-plus-deep water (swimming) | 3.0 |
| Step up | 1.3 |
| Water entry / exit surcharge | 0.5 / 1.2 |

`Villager` applies buoyancy while in water, paces at 1.8 m/s, hops out onto a
one-block bank, and replans when a terrain edit invalidates the route. The
existing `move_to_cell` intention is used by deterministic and LLM controllers,
so neither needs a swimming tool. Pathfinding stays bounded and cached per
query. No drowning, oxygen, diving, underwater gathering or NPC boat operation
is implemented.

## Buckets

Recipes (available in the normal inventory, no workbench or metalworking):

| Item | Cost |
| --- | --- |
| Empty bucket | 3 planks |
| Wooden boat | 5 planks |

Both bucket states are separate item IDs (`bucket_empty`, `bucket_water`), are
non-stackable, and use original atlas artwork. `WaterActions` validates and
performs both transfers atomically with `Inventory.exchange_with_edit`:

- **Fill:** aim at a full source within reach. The source cell is removed and the
  empty bucket becomes a water bucket. Flowing water is rejected, preventing
  source duplication from flow.
- **Pour:** aim at a clear, reachable, non-solid cell. It becomes a `SPRING`, the
  water bucket becomes empty, and the simulation update is queued. Solid
  terrain, beds, ground items, existing sources and failed edits leave the
  filled bucket intact.

The APIs are `WaterActions.fill_bucket`, `WaterActions.place_bucket` and
`WaterActions.find_source`, suitable for future irrigation, ponds and NPC water
transport. Those systems are not implemented.

Ground items do not dam flow: simulation water may occupy a cell holding a drop,
so pickups left on a ledge cannot hold open a dry pocket. Other block placement
still refuses those cells, and beds remain dry for both player edits and flow.

## Boats

A boat costs 5 planks. It is a lightweight `Node3D` entity (`Boat`) with an
original box-art hull, interior floor, two seats and two animated paddles. It is
placed on open water with right click and the boat item selected. Placement
requires two clear cells above supported water, a 3×3 clear footprint, enough
water cells, no bed/item/other boat, and two clear hull cells. Invalid placement
does not consume the boat.

Controls are one context-sensitive key. **W/S** row forward and reverse and
**A/D** steer while seated. Aim at an unoccupied boat and press **E** to board.
While seated, **E** stands the player up on the deck. While standing aboard, **E**
returns to the oars when aiming at the boat and steps off when aiming elsewhere.
The HUD prompt shows which of the three actions **E** will perform. To recover a
boat, hold left click on it until it breaks down; it becomes a `boat` ground
item. An occupied boat cannot be recovered.

Standing aboard is real collision, not a camera trick. The hull carries an
`AnimatableBody3D` deck plate on the world collision layer, and the player's
capsule is re-enabled when standing and disabled again when seated. The plate is
deliberately **not** `sync_to_physics`: that handed the transform to the physics
server, which reset the plate to the world origin and let the player fall
through the hull. A plain kinematic body follows the boat and supports the
capsule at `DECK_TOP` (0.24) above the hull floor.

Movement is a kinematic controller: acceleration 4.5, max forward speed 6.5,
reverse 2.2, turn rate 1.5. The hull checks its centre, bow and the cell above
for solid terrain before moving, and stops when the water under it is removed.
Buoyancy tracks the local water surface by a small lerp, with no rigid-body
fluid simulation. Paddles row while moving and return to idle when stationary;
turning offsets the two oars. Dismounting prefers safe land (deck, bank and one
step up) and falls back to open water.

Buoyancy does not depend on occupancy or throttle. A boat with nobody at the
oars runs `track_surface()` from its own physics step, and a boat someone is
standing in sets `seated = false`, so it keeps tracking the surface while the
player walks around inside it. Previously the surface update sat behind the
rowing path, so an idle or dismounted boat stopped tracking and could sink.
Removing the water under a boat leaves it stranded (`is_floating()` false,
speed zero) rather than sinking through the terrain, and an unoccupied stranded
boat is still recoverable.

Boats are saved as `{id, position, heading}` entries under the optional `boats`
key. `player.aboard_boat` records attachment and the optional
`player.aboard_standing` records whether the save was made on the deck. Loading
restores boats before actors; if the saved boat is missing or occupied, the
player is restored at the saved safe position instead of being left attached to
an invalid entity. A reload frees every boat entity, so `_restore_actors()` clears
the player's stale attachment first; without that the stale reference made
`board_boat()` fail silently and left a reloaded player unattached. Save format
version stays 4 because all new fields are optional and older saves load without
boat or bucket data.

## Sandy shorelines

Version 6 also converts a narrow, deterministic band of low banks in plains and
temperate forest to sand. The band is two cells wide, uses coordinate hashing
(0.72 chance adjacent, 0.34 at distance two), and only replaces grass or dirt at
or below the water level. Wetlands keep mud, deserts retain their existing sand,
snowy highlands keep snow and gravel, and the spawn clearing is excluded. This
is generation-time only and part of the same version bump as the water fix.

## Developer verification

- `water_info`: source/level at feet and swimming/camera state.
- `water_stats`: pending cells, tick workload, budget, interval and water mesh
  chunk/triangle counts.
- `water_cell X Y Z`: inspect one cell's ID, water state, level and surface.
- `water_source X Y Z [remove]`: place a source; append `remove` to remove a cell.
- `boats`: list boat IDs, positions, headings and occupancy.
- `profile on|off|reset|report`: enable, disable, reset or print the performance
  profiler. It is disabled by default. `report` prints aggregated per-section
  averages and worst samples, gauges (pending water cells, dirty chunks) and the
  bounded spike log.
- `biome_map`: export the cached version-6 generation map.
- `npc_debug on|off`: draw villager routes, including water segments.

Run the complete suite using `godot --headless --path godot --script
res://tests/run_tests.gd`. The phase 2 suite covers supported lake edges,
determinism across seeds 4242, 99, 2026 and 777, spawn protection, sandy bands,
biome preservation, source/flowing hydration, buckets, swimming routes, boat
placement/movement/recovery, water meshing boundaries and persistence.
`test_water_phase3.gd` adds propagation after excavation, recession, version 7
basins measured against version 6, profiler behaviour, hull geometry, unoccupied
flotation and swim state. `water_phase3_smoke.gd` drives the real player through
boarding, standing, rowing, dismounting and two save/load cycles, then walks a
villager across a three-deep channel end to end. `test_water_surface.gd` checks
the falling curtain reaches the block above, shared corner heights on a sloping
stream, a flat lake and a one-block cascade, a deep drop that stays a waterfall,
the absence of internal water faces, and full-height corners across a chunk
intersection.

## Limits and evidence

The current suite runs **2,320 checks, zero failures**. A synthetic, fully
covered 16×16 chunk builds its water mesh in about 6.7 ms mean over 100 headless
builds; that is CPU mesh construction, not a rendered frame, and no new gameplay
frame benchmark was run.

Full automated suite after phase 3: **2,043 checks, zero failures** (see
`output.md` for the exact final count). The previous milestone's stationary
120-frame sample measured 16.30 ms/frame; no new graphical frame benchmark was
run in this phase, so no frame-time speedup is claimed. The water mesher was
rewritten in phase 3: on one fixture of a fully covered 12×12 chunk it produced
the same 1,152 vertices in 1.87 ms mean instead of 4.53 ms, but that is CPU mesh
construction, not a rendered frame. Water mesh rebuilding still happens
synchronously inside a water edit; the cell budget bounds simulation work, not
mesh-build milliseconds. Ordinary alpha blending limits sorting of overlapping
transparent surfaces. Boat movement is not naval physics and has no currents,
damage, cargo, fishing, passengers or NPC operation.

Manual review on seed 4242 should confirm the former vertical lake walls are now
graded banks, refill a flask from flowing and source water, cross a lake as a
villager, fill/pour a bucket, and place, row, stand up, sit down, dismount and
recover a boat. None of those visual checks were performed in this milestone:
the work ran headless, so no rendered frame or frame-time measurement exists for
water, boats or swimming.

## Stabilization update

Runtime flow now distinguishes supported lateral spreading from vertical
descent. Sources supported by terrain or their lake column can spill over an
edge, and flowing water on solid ground can spread horizontally. Unsupported
falling flow keeps its incoming level and descends without creating a new
horizontal sheet at every height. It reaches and spreads across a lower basin
floor while retaining bounded horizontal attenuation.

Standing boat attachment is checked against boat-local deck bounds after real
player motion. Walking, jumping, falling or swimming beyond a small rail
tolerance releases the occupant in place and never teleports the player back.
Paddle animation follows seated occupancy and current rowing input rather than
residual hull speed, so coasting can continue while the paddles return to rest.

## Agriculture irrigation

Farmland within three horizontal blocks and one vertical block of source or
appropriate flowing water is irrigated through `Agriculture.blocks_changed()`,
which is driven by the same authoritative `set_blocks()` path as water flow.
Irrigation never creates a source and watering farmland with a water bucket
consumes the bucket without placing a water voxel. See [agriculture](AGRICULTURE.md).

## Rendering and performance handoff

`test_water_surface.gd` now also checks tapered weak-flow tips, that a full
spring edge stays flat, and that two chunks sharing a tapered corner derive the
same height. `test_water_rebuild.gd` covers coalescing, water-only edits not
queuing terrain, the corner-neighbour set, stale worker results, world
replacement and the profiler sections. Real per-face normals, curtain joins,
spring-beside-tip corners and sustained-edit backlogs are also covered. The
required headless run reports **2,403 checks, zero failures** after import.

A headless CPU benchmark repeated 90 pour/toggle edits at a lake cell on a chunk
border in a 4×4 seed-4242 world. Before the queue, edit submission averaged
29.49 ms (p95 30.12 ms, worst 32.92 ms) and the water tick averaged 17.45 ms
(worst 31.90 ms); the immediate water-only mesh path was not profiled. After the
change, edit submission averaged 0.11 ms (p95 0.13 ms, worst 0.87 ms), the water
tick averaged 0.11 ms (worst 0.21 ms), worker construction averaged 26.41 ms
(worst 28.60 ms) off-thread and main-thread application averaged 0.16 ms (worst
0.80 ms). These are CPU timings on the development host, not rendered frames.
The same build measured 23.22 ms median for the old mesher and 26.13 ms median
for the new one on one lake chunk, so the taper corner pass costs about 3 ms
there; the large win is removing that cost and the full water rebuild from the
edit path.

`godot/tests/water_sort_capture.gd` builds a repeatable waterfall/pool/second-sheet
scene with a chunk boundary through the overlap, captures a 24-view orbit sweep
and six time-separated frames into the ignored `.godot` cache. A windowed run on
Compatibility/OpenGL 3.3 (GTX 750 Ti) measured 16.7 ms/frame on the wide water
view; a pixel comparison of two motion frames 0.4 s apart changed about 17% of
the image, confirming visible animation. Orbit, lake-shore and overlap frames
were inspected: the restored blending shows layered sheets and submerged
terrain, with no repeated near-face cut-off. Flow direction in motion and the
owner's gameplay sessions still need a human review.

## Round 2 shared worker capacity

Terrain and water now share `VoxelWorld.terrain_jobs.limit`, defaulting to two
CPU jobs total. This supersedes the earlier water-only three-job dispatch cap.
Completed terrain results still count against capacity until applied. Pending
terrain reserves a slot in water dispatch, and pending water reserves a slot in
terrain dispatch; single-worker mode alternates progress. Water queue revisions,
residency rejection and eventual resident-surface rebuilding remain unchanged.
See [streaming](STREAMING.md) and [performance](PERFORMANCE.md) for lifecycle,
profiling and benchmark commands.
