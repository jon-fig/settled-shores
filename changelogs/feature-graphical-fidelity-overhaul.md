# Graphical Fidelity Overhaul — Branch Changelog

Branch: `feature/graphical-fidelity-overhaul` (explicitly named in the source).
Source: `graphics_overhaul.md` (archived locally in logs/undated/graphics_overhaul.md).
All milestone dates are **Undated**: the dated video filename is reference
material, not an implementation date. Rounds are ordered as recorded. Results
below are historical and were not rerun during this backfill.

## Undated — Round 1: scalable terrain atlas and lighting

- Start from `129ade3`; the next round identifies this checkpoint as `1aba310`.
- Introduce `scripts/world/terrain_atlas.gd` with 16 px legacy and 64 px detailed
  tiles, replicated half-tile padding, mipmaps, deterministic artwork, and
  tier-invariant UVs. Rebind the shared texture on quality changes without
  rebuilding chunk meshes or introducing per-block materials.
- Delegate `Blocks` UV/layout logic to the atlas; retune face brightness,
  warm/cool tints, nonlinear ambient occlusion, and contact shading.
- Centralize environmental presentation values in `GraphicsConfig`; retune
  sunlight, ambient fill, exposure, and fog while preserving daylight timing.
- Persist `texture_quality` with tolerant legacy settings. Round 1 exposes
  Low/Medium/High; Ultra is a later milestone, not implemented here.
- Main files: `terrain_atlas.gd`, `blocks.gd`, `chunk_mesher.gd`,
  `graphics_config.gd`, `world.gd`, settings/Main, and art/performance guides.
- Recorded benchmark: detailed atlas generation roughly 77–82 ms; terrain
  mesh output/cost stayed within run variation. In-game visuals and GPU
  performance were unverified in Round 1.

## Undated — Round 2: grass cover, macro variation, and quality tiers

- Add chunk-local decorative grass through `grass_cover.gd` and its shared
  opaque wind shader: five-blade, 15-triangle tufts, deterministic transforms,
  biome/patch density, distance detail reduction, and nested quality positions.
  Keep voxel edits, beds, worker snapshots, stale results, and chunk release
  synchronized with grass instance ownership.
- Add `terrain_macro.gd` variation and terrain UV variation to reduce repeated
  ground patterns; refine cached tree trunks, canopies, conifers, and palms.
- Extend the procedural atlas to 128 px High and experimental 256 px Ultra,
  with a versioned disk cache. Expose Minimum/Low/Medium/High/Ultra and separate
  texture/vegetation overrides while retaining the established rendering path.
- Main files: graphics/settings/Main/pause UI and
  `scripts/world/{grass_cover,terrain_macro,terrain_jobs,terrain_atlas,trees,
  vegetation,chunk_node,chunk_mesher,world}.gd` plus the grass shader.
- Recorded cold atlas generation was about 113/443/1,736 ms for 64/128/256 px;
  cached reload was 2/7/20 ms. Estimated texture memory with mipmaps was
  1.3/5.3/21.3 MiB. These are isolated CPU/storage figures, not GPU FPS claims.
- Limited Medium windowed captures were inspected; representative GPU cost,
  shimmer, traversal, and appearance across presets remained unverified.

## Undated — Round 3: natural environment refinement

- Start at `464968e`; final implementation commit:
  `ad038df feat(graphics): refine natural environments`.
- Expand grass tufts from 15 to 24 opaque triangles, lighten root/palette
  shading, and raise High density 0.80→0.88 and Ultra 1.00→1.10. Preserve
  Low/Medium counts and the existing worker, batching, and edit lifecycle.
- Improve snow with blue-grey drift/ridge detail, a cache-version bump, and
  a snow-only 0.83 vertex-colour multiplier. Leave sand and global exposure
  unchanged; same-seed captures show more readable snow detail.
- Refine the existing chunk-water shader with crossing ripples, view-angle
  coloration, and sparse highlights. Make fragment motion honor the existing
  animation toggle without changing water simulation or swimming.
- Investigate crouch flicker with stationary/edge/posture probes. No player-code
  root cause was established and no movement fix was made; the owner deferred
  the symptom associated with 30 FPS recording.
- Main files: `chunk_mesher.gd`, `grass_cover.gd`, `grass_cover.gdshader`,
  `terrain_atlas.gd`, `water.gdshader`, and focused graphics/posture checks.
- Isolated terrain build remained about 409 ms versus 413 ms. Ultra grass
  geometry rose about 77%; GPU cost requires separate measurement. Recorded
  Compatibility captures rendered snow/grass/water; teardown leaks remained.

## Undated — Round 4: large-world saves, tools, and tree diversity

- Fix Large/Huge saves rejected by an obsolete 12×12 limit. Derive validation
  from `WorldConfig.MAX_SAVED_CHUNKS_PER_AXIS` (32); validate writes before
  replacement, flush/check temporary data, and recover from a valid `.bak`.
  Main Menu Continue recognizes backup availability and reports recovery.
- Verify disposable Small/Medium/Large/Huge round trips restore world edits,
  inventory, player pose, clock, and NPC count without modifying owner saves.
- Centralize per-item presentation in `Viewmodel.ITEM_PRESENTATION`; adjust
  axe/pickaxe/hoe/bucket framing and give the hoe a transverse blade/socket.
- Add deterministic independent tree width/depth/height variation while keeping
  locations, yields, cached geometry, markers, and trunk collision intact.
- Main files: `world_config.gd`, `save_manager.gd`, Main/menu, `tool_model.gd`,
  `viewmodel.gd`, `trees.gd`, and persistence/agriculture/scene coverage.
- Recorded final full suite: **3,346 checks, 0 failures**. Save and tool captures
  were verified; representative GPU traversal and the crouch symptom remained
  outside the verified scope. Existing shutdown leaks were still reported.
