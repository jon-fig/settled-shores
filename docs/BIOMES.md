# Biome generation (version 7)

New worlds use three seeded FastNoiseLite simplex FBM fields (temperature,
moisture, elevation), frequency 0.025, two octaves, independent XOR seed salts
1931, 4219 and 7919. Samples normalize as clamp(0.5 + noise * 0.95, 0, 1).
Coordinates are global, independent of chunk order. Scales suit finite 64–128
block maps; no biome is forcibly placed. Small worlds with seeds 4242, 99,
2026 and 777 have all five climate classifications in automated checks.

Ordered definitions in `godot/scripts/world/biome_climate.gd` select the first matching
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
excluding the spawn clearing, desert and highlands. Version 6 kept the version 5
lake seeds, settled connected eligible low ground for up to three steps, and
built a retaining bank of the local shore material wherever a lake met lower
terrain. That removed the vertical water walls seen in version 5, but the
three-step limit made the walls the containment mechanism, and they read as
artificial.

Version 7 keeps the same seeds and replaces the wall with a real basin. Each
lake flood-fills its whole connected eligible low ground with no step limit,
stops at biome edges, the spawn clearing or ground at or above the water level,
and sets its surface to `min(rim + LAKE_MAX_BANK, WATER_LEVEL)` with
`LAKE_MAX_BANK` = 3. The outermost `LAKE_MAX_BANK` cells of shore are graded
outward by `LAKE_BANK_STEP` (1) per cell, so the bank is a short slope rather
than a face. Water is still supported by the bed, never by air, and a
non-water biome or the protected spawn clearing is never flooded. Sand/mud beds
and banks follow terrain. No excavation occurs; water depths vary with the bed.
Water retains the existing SPRING source ID, now non-solid with separate
rendering and bounded dynamic flow. See [water system](WATER_SYSTEM.md).
The village spring is still created by the existing gameplay setup.

A narrow deterministic sandy band is added to low banks in plains and temperate
forest only. Wetlands keep mud, deserts keep their sand, snowy highlands keep
snow and gravel, and the spawn clearing is excluded. The band is two cells wide
with coordinate-hash variation (0.72 adjacent, 0.34 at distance two), not a
uniform border. It is part of the same version 6 bump as the water correction.

Open the developer console and run `biome_map` to export `user://biome_map.svg`.
The returned path identifies the file. It shows cached biome regions, blue water,
white spawn, seed and legend. It depicts generation, not subsequent player edits.
Legacy worlds return an unavailable message. No per-frame climate sampling occurs.

Save format is unchanged. Generation version 7 is recorded in new saves; versions
1–6 keep their original algorithm and stay selectable, with missing metadata
defaulting to version 1. Existing saves are neither regenerated nor migrated:
a loaded world keeps the version recorded in its save data. Modified chunk bytes
and actor state still use the existing save/load path.

## Validation and limits

Run `godot --headless --path godot --script res://tests/biome_climate_smoke.gd`
for bounded climate, voxel determinism, transitions, multi-seed distribution,
water and SVG checks. Run the existing full suite for gameplay regressions.

Terrain offsets and roughness use ordered soft climate masks with a 0.12 transition
half-width. Highlands/ desert/ wetlands/ forest/ plains respectively use offsets
2/0/-1/0.5/0 and roughness 3/1.5/1/2.5/1.2. Definitions also configure supplemental
loose-stone probabilities 0.07/0.005/0.01/0.03/0.02 and shoreline materials.
Existing guaranteed starting deposits remain available. Vegetation uses existing assets rather than new reeds/cacti. Snow uses a dedicated procedural pale blue/white tile. Climate map colors are
not dynamic sky/fog palettes. These are remaining milestone limitations.

Version 7 is validated on seeds 4242, 99, 2026 and 777 for determinism, zero
exposed water columns, no unsupported water column, banks no taller than
`LAKE_MAX_BANK`, sandy bands only outside wetlands and snowy highlands, and an
unchanged protected spawn. The same checks confirm version 6 still reproduces
its taller banks and that versions 1–5 remain deterministic. `biome_map` still
exports the cached generation map and now reflects the version 7 basin.

No FPS measurements or graphical gameplay validation have been performed. Water
can reach finite world edges. The neighbor filter reduces isolated pools but does
not perform connected-component pruning. Full NPC route coverage for every seed
is not guaranteed. Future agriculture and wildlife can consume cached climate
and biome data without changing controller or rendering architecture.

## Version 9 natural worlds (default)

Version 9 is the ordinary new-world generator; `--island-prototype` is an
ignored compatibility alias and there is no separate prototype save. It chooses
a world-level palette before local placement, then shapes one finite island
inside the existing 4×4, 6×6, 8×8 or experimental 12×12 chunk map. Automatic
selection only uses plains and temperate forest; wetlands, desert and snowy
highlands require an explicit allowed-biome list or a suitable preset. Snow is
a highlands climate region above sea level + 6, never an automatic consequence
of a tall temperate hill.

The heightmap separates base elevation, broad low-frequency relief (bounded to
14 blocks at maximum slider), small-scale surface variation, optional mountain
regions, a wide coastal shelf and inland water. Mountain coverage zero adds no
height at all, and a deterministic slope pass caps adjacent land steps at two
blocks (three with mountains). The dry spawn core is roughly 16×16 blocks and
blends into the surrounding lowlands. River, lake, mixed and none controls
select one deliberate inland feature with a coast outlet or contained banks.
Woodland comes from a low-frequency forest field with clearing gaps; ground
cover uses meadow, patch and flower fields so open ground stays open. A starter
grove and the spawn stone deposit keep early resources reachable.

Version 9 settings are stored in new saves with settings format 2. Round 1
prototype saves (generation version 8, settings format 1) and version 8 saves
without settings are rejected clearly rather than regenerated. Version 7 saves
keep their original climate-map algorithm. See
[development](DEVELOPMENT.md#natural-world-generation) for launch and capture
commands and `godot/tests/test_generation_v8.gd` for the focused regression contract.

## Round 7: Arid palms and the Custom preset (version 11)

Versions 9 and 10 stay frozen: an existing save keeps regenerating its original
terrain and vegetation, including the old sparse Arid palm scatter. Version 11
is the default for new worlds and makes exactly two generation changes.

**Arid palms.** The permanent fix for resource-starved deserts replaces the
0.5%-per-column water-edge scatter with a grove layout driven entirely by
position hashes:

- coastal groves inside three blocks of the ocean (2.0% base chance),
- clusters within four blocks of inland water (3.0%),
- occasional isolated inland palms (0.22%),
- a low-frequency grove field that groups the palms into stands,
- one guaranteed three-palm starter grove 10–17 blocks from spawn.

Palm spacing is four blocks instead of the oak spacing of five, because palms
have no ground-level canopy. Only the desert identity uses this layout
(`GenerationSettings.is_arid()`), so Temperate, Tropical and Highland are
byte-identical to version 10 at the same seed and settings — pinned by
`godot/tests/test_round7_world.gd`. On the representative small seeds the result is
9–13 palms on roughly 2,100 land cells (under 0.7% coverage), with reachable
wood 12–19 blocks from spawn; medium islands get 38–42. Open sand remains the
dominant surface.

**Custom islands.** A Custom world stores its fully resolved settings plus a
`custom_base` field. Settings format 4 adds `resources` and `custom_base`; the
neutral `resources` value 0.5 reproduces the original 8–24 outcrops exactly at
every world size, which is why standard presets do not change. Format 3 saves
load as before and normalise to the neutral value.

Safe Custom ranges and their rationale are documented in
[development](DEVELOPMENT.md#custom-islands). The generator still accepts any
0..1 value from a hand-edited save and clamps it, so a malformed file can never
produce a world outside the tested envelope.

## Local wetlands (version 13)

New worlds use a local wetland cover around gently sloping freshwater banks.
Temperate defaults to Occasional, Tropical to Common, and Arid and Highland to
Off. Custom can override the base with Off, Occasional or Common. The control
is disabled for ocean-only worlds and its selection is retained when inland
water is restored.

Low-frequency patches convert suitable ground to mud within three cells of
freshwater above ocean level, at most one block above or below its surface.
The spawn clearing and steep slopes are excluded. Wetland cover guides sparse
willows and ground plants without replacing the climate map or carving water.
The original Wetlands climate remains available in explicit biome palettes.

Settings format 5 stores the resolved wetlands choice. Saves restore that
choice through the normal world generation settings path.
