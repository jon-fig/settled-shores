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

## Simulation

`WaterSimulation` uses read/bounds/batched-write callbacks. Terrain edits enqueue
the edited cell and six neighbors with dictionary deduplication. Each 0.1-second
tick processes at most 128 cells (both values configurable). Water above supplies
level 8; horizontally adjacent water supplies its level minus one when supported
by solid terrain or the finite world floor. Sources never decay or arise from
flow. Unsupported flow decays until empty. Work stops when the queue empties.
Coordinates are bounded to the finite world, and consumed queue entries compact.

Generated lakes start with no queued updates. Saving stores modified chunk bytes
through the existing save format. Loading queues water and changed cells in saved
chunks, including removed-source positions, to resume pending flow. Unmodified
generated chunks remain omitted. See `test_water.gd` and
`test_water_phase2.gd`.

## Rendering

Water is a separate mesh per chunk with a shader, double-sided transparency,
world-coordinate animated coloration and level-dependent heights. Equal-height
internal faces are omitted, including across chunk boundaries. The shader keeps
partial alpha with a small ripple term and disables shadow casting; it still uses
ordinary alpha blending, so overlapping transparent surfaces can exhibit sorting
artifacts. Waves animate color, not geometry, and there is no special waterfall
material. `water_stats` reports water chunk and triangle counts.

The version 6 bank correction removed the visible vertical water sheets at
generated shores. Runtime flow can still expose a face at the leading edge of a
flowing cell; that face is a real cell boundary, not a mesh defect. Water-only
edits rebuild water meshes; terrain and collision stay untouched. There is no
per-frame remeshing.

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

## Boats

A boat costs 5 planks. It is a lightweight `Node3D` entity (`Boat`) with an
original box-art hull, interior floor, two seats and two animated paddles. It is
placed on open water with right click and the boat item selected. Placement
requires two clear cells above supported water, a 3×3 clear footprint, enough
water cells, no bed/item/other boat, and two clear hull cells. Invalid placement
does not consume the boat.

Controls: **W/S** row forward and reverse, **A/D** steer, **E** step off. Aim at
an unoccupied boat and press **E** to board. To recover a boat, hold left click
on it until it breaks down; it becomes a `boat` ground item. An occupied boat
cannot be recovered.

Movement is a kinematic controller: acceleration 4.5, max forward speed 6.5,
reverse 2.2, turn rate 1.5. The hull checks its centre, bow and the cell above
for solid terrain before moving, and stops when the water under it is removed.
Buoyancy tracks the local water surface by a small lerp, with no rigid-body
fluid simulation. Paddles row while moving and return to idle when stationary;
turning offsets the two oars. Dismounting prefers safe land (deck, bank and one
step up) and falls back to open water.

Boats are saved as `{id, position, heading}` entries under the optional `boats`
key. `player.aboard_boat` records attachment. Loading restores boats before
actors; if the saved boat is missing or occupied, the player is restored at the
saved safe position instead of being left attached to an invalid entity. Save
format version stays 4 because all new fields are optional and older saves load
without boat or bucket data.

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
- `biome_map`: export the cached version-6 generation map.
- `npc_debug on|off`: draw villager routes, including water segments.

Run the complete suite using `godot --headless --path . --script
res://tests/run_tests.gd`. The phase 2 suite covers supported lake edges,
determinism across seeds 4242, 99, 2026 and 777, spawn protection, sandy bands,
biome preservation, source/flowing hydration, buckets, swimming routes, boat
placement/movement/recovery, water meshing boundaries and persistence.

## Limits and evidence

Full automated suite after phase 2: **1,881 checks, zero failures**. The previous
milestone's stationary 120-frame sample measured 16.30 ms/frame; no new frame
benchmark was run in this phase, so no speedup is claimed. Water mesh rebuilding
still happens synchronously inside a water edit; the cell budget bounds
simulation work, not mesh-build milliseconds. Ordinary alpha blending limits
sorting of overlapping transparent surfaces. Boat movement is not naval physics
and has no currents, damage, cargo, fishing, passengers or NPC operation. No new
resource-leak change was made; see `output.md` for the retained-texture
investigation.

Manual review on seed 4242 should confirm the former vertical lake walls are now
banks, refill a flask from flowing and source water, cross a lake as a villager,
fill/pour a bucket, and place, row, dismount and recover a boat.
