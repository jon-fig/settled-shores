# Water system

Water uses existing chunk bytes. `SPRING` (13) is a stationary source; IDs
20–27 encode flowing levels 1–8. No voxel nodes or extra per-cell metadata are
allocated. Sources are non-solid, non-opaque and remain valid hydration targets.
NPC passability deliberately excludes water. Existing generation versions and
source placement are unchanged, preserving procedural hashes and old saves.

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
generated chunks remain omitted. No save migration or generator bump is needed.

## Rendering and movement

Water is a separate mesh per chunk with a shared-style shader, double-sided
transparency, world-coordinate animated coloration and level-dependent heights.
Equal-height internal faces are omitted, including across chunk boundaries.
Water-only edits rebuild water meshes; terrain and collision stay untouched.
There is no per-frame remeshing. Transparency uses ordinary alpha blending;
complex overlapping surfaces can exhibit sorting artifacts. Waves animate color,
not geometry. Downward flow uses full-height cells rather than a special waterfall
material.

`VoxelWorld.contains_water(point)` compares against the actual cell surface.
Player torso thresholds (0.85 m entering, 0.65 m leaving) provide hysteresis.
Swimming speed defaults to 3 m/s; vertical input speed is 3.5 m/s with gentle
upward drift and vertical drag. Space ascends, Ctrl descends. Holding Space at a
wall uses the existing jump velocity to assist shoreline exit. The camera toggles
a lightweight blue-green overlay. There is no oxygen or drowning mechanic.

NPCs cannot stand in or on water. Water resource search considers bank positions
up to three cells away and validates line of sight, including a surface sample.
Existing source-based drinking/refilling and LLM action validation remain shared.
Flowing water is not a hydration target in this milestone.

Snow uses an original deterministic pale blue/white 16-pixel tile generated into
an unused atlas slot with padded edges and mipmaps. Sand, stone, grass and mud
retain their existing tiles. `biome_map` still depicts original generation.

## Developer verification

- `water_info`: source/level at feet and swimming/camera state.
- `water_stats`: pending cells, last tick workload, budget and interval.
- `water_source X Y Z`: place a source; append `remove` to remove a cell.
- `biome_map`: export original procedural biome map.

Run the complete suite using the command in DEVELOPMENT.md. `test_water.gd`
covers propagation, limits, convergence, recession, interacting sources,
obstacles, queue budgets, collision separation, height queries and saved levels.
`water_capture.gd` captures seed 4242 water/snow and a stationary frame sample.

For manual gameplay review, load seed 4242, visit a lake, swim with Space/Ctrl,
submerge the camera and exit against a one-block bank. Create a source above a
flat floor near a chunk boundary, open its retaining wall, remove the source,
and save/reload during flow. Confirm recession and villagers refilling from dry
banks. Inspect snowy highlands and export `biome_map`.

## Limits and evidence

Baseline: 1,703 automated checks passed before integration. Final complete
suite: 1,728 checks, zero failures. Multi-seed climate checks also passed. Graphical captures
ran with the Compatibility renderer on an NVIDIA GTX 750 Ti at 1280×720.
A 120-frame stationary sample measured 16.30 ms/frame; this is not a traversal or
active-flow benchmark. Capture shutdown reported two retained GL textures.
An additional live physics check passed swimming entry, ascent, camera exit,
descent and re-submersion. Full manual swimming/shoreline feel and sustained large-flow performance require
owner review. No pressure, conservation, erosion, NPC swimming, oxygen, farming
or automatic infinite-source creation is implemented. Queue budgets bound cell
updates, not total mesh-build milliseconds; a tick affecting many chunks can
still cause a frame spike.

Ground items and bed footprints block flow writes; blocked cells are filtered
individually so they cannot reject unrelated changes in the same tick.
