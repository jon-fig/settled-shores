# Biome generation (version 5)

New worlds use three seeded FastNoiseLite simplex FBM fields (temperature,
moisture, elevation), frequency 0.025, two octaves, independent XOR seed salts
1931, 4219 and 7919. Samples normalize as clamp(0.5 + noise * 0.95, 0, 1).
Coordinates are global, independent of chunk order. Scales suit finite 64–128
block maps; no biome is forcibly placed. Small worlds with seeds 4242, 99,
2026 and 777 have all five climate classifications in automated checks.

Ordered definitions in `scripts/world/biome_climate.gd` select the first matching
inclusive climate range. Highlands have elevation >= 0.65; desert temperature
>= 0.55 and moisture <= 0.44; wetlands moisture >= 0.58 and elevation <= 0.48;
forest moisture >= 0.52; plains are the fallback. Definitions configure surface,
subsurface, tree probability, conifer shape, supplemental plants and water eligibility.
Their colors supply the debug map legend. Add definitions before the fallback;
classification does not need new branches. Climate ranges and placement properties
must be versioned when changing existing saved terrain.

Elevation is continuous: 13 + elevation * 15 + blended offset + fine noise * blended roughness, blended smoothly
to the existing level-18 spawn plateau. Discrete biome classification never changes
height. Plains and forest reuse grass/dirt; desert uses sand; highlands use snow
above stone and tall conical trees; wetlands use mud and dense grass. Trees retain
existing log/leaf IDs, spacing, canopy sealing and batched rendering. Mud harvests
as dirt; snow can be cleared without introducing another inventory resource.

Water fills eligible low ground up to generator constant `WATER_LEVEL` (19),
excluding the spawn clearing, desert and highlands. Candidates need at least two
eligible neighbors. Sand/mud beds and banks follow terrain. No excavation occurs;
water depths vary with the bed. Water remains the existing solid SPRING voxel,
so hydration and movement semantics remain unchanged. This is not fluid simulation.
The village spring is still created by the existing gameplay setup.

Open the developer console and run `biome_map` to export `user://biome_map.svg`.
The returned path identifies the file. It shows cached biome regions, blue water,
white spawn, seed and legend. It depicts generation, not subsequent player edits.
Legacy worlds return an unavailable message. No per-frame climate sampling occurs.

Save format is unchanged. Generation version 5 is recorded in new saves; old
versions 1–4 retain their algorithm, with missing metadata defaulting to version 1.
Modified chunk bytes and actor state still use the existing save/load path.

## Validation and limits

Run `godot --headless --path . --script res://tests/biome_climate_smoke.gd`
for bounded climate, voxel determinism, transitions, multi-seed distribution,
water and SVG checks. Run the existing full suite for gameplay regressions.

Terrain offsets and roughness use ordered soft climate masks with a 0.12 transition
half-width. Highlands/ desert/ wetlands/ forest/ plains respectively use offsets
2/0/-1/0.5/0 and roughness 3/1.5/1/2.5/1.2. Definitions also configure supplemental
loose-stone probabilities 0.07/0.005/0.01/0.03/0.02 and shoreline materials.
Existing guaranteed starting deposits remain available. Vegetation uses existing assets rather than new reeds/cacti. Snow reuses the
stone atlas tile with a pale tint and needs visual review. Climate map colors are
not dynamic sky/fog palettes. These are remaining milestone limitations.

No FPS measurements or graphical gameplay validation have been performed. Water
can reach finite world edges. The neighbor filter reduces isolated pools but does
not perform connected-component pruning. Full NPC route coverage for every seed
is not guaranteed. Future agriculture and wildlife can consume cached climate
and biome data without changing controller or rendering architecture.
