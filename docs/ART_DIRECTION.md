# Art direction: presentation

This document is the rendering companion to
[`art/ART_DIRECTION.md`](../art/ART_DIRECTION.md), which covers asset design
(models, props, characters, silhouettes). Read that file and the relevant sheet
in `art/references/` before creating a visual asset. This file records how the
world is *presented*: terrain material tiers, material conventions, lighting
principles, palette targets and the performance envelope.

The identity is unchanged: **70% stylized low-poly fantasy, 30% cozy voxel**.
Voxel terrain is the ground the whole game stands on; characters, tools, props
and vegetation are low-poly objects living on it.

## Palette targets

Muted and rich, never neon and never washed out. The reference sheets are the
tone source; these are the anchors the runtime already uses, and new work should
stay inside them.

| Family | Anchor | Use |
| --- | --- | --- |
| Grass | `#3f5827` base, `#293e1d` shade, `#547034` light, `#6e7338` dry blades | Tops, fringe on sides, dry tufts |
| Soil | `#523a27` base, `#35251a` shade, `#6b5037` light, `#7d6c55` pebbles | Dirt, farm soil, shores |
| Stone | `#65636b` base, `#4a484f` shade, `#807e86` light, `#35333a` cracks | Stone, cobble mortar, cliffs |
| Sand | `#c2b493` base, `#9f9274` shade, `#d8ccb0` light | Shores, lake beds |
| Snow | `#e9f0f7` base, `#b9c9db` shade | Snow fields, peaks |
| Wood | `#b78b52` boards, `#6b4a28` seams, `#543a21` bark, `#85653f` end grain | Planks, logs, furniture |
| Foliage | `#305632` base, `#223d26` shade, `#42683e` light | Leaves, bushes |
| Water | muted blue-green freshwater and deeper teal ocean; voxel atlas anchors `#1f7fae`, `#15597f`, `#62bcd4` | Springs, lakes, ocean |

The natural-world tone pass keeps grass, soil, stone and foliage in this darker
olive/earth range. Atlas tiles are painted as direct albedo values and then lit
by a strong sun, so they render noticeably brighter than the hex codes alone
suggest; tune with captures, not by reading the constants. Sand is a warmer
neutral beige; snow remains the brightest terrain material.
| Firelight | clay `#a85c44`, gold `#d8a95f`, chartreuse `#b9c463` | Lamps, embers, trim |

Keep large surfaces inside a narrow value range; let small accents carry the
contrast. Warm materials (wood, soil, sand, firelight) dominate the palette;
cool tones appear only in distance fog, shade and night.

## Terrain material tiers

Terrain textures come from one atlas (`godot/scripts/world/terrain_atlas.gd`), never
one texture per block. Resolution is a tier:

| Tier | Tile | Padding | Atlas | Where it is used |
| --- | ---: | ---: | ---: | --- |
| Legacy | 16 px | 8 px | 128 × 128 | Minimum preset |
| Detailed | 64 px | 32 px | 512 × 512 | Low and Medium presets |
| High | 128 px | 64 px | 1024 × 1024 | High preset |
| Ultra | 256 px | 128 px | 2048 × 2048 | Experimental Ultra preset |

Rules:

- **Half a tile of padding on every edge.** The padding is edge-replicated
  before mipmaps are generated, so a tile never blends into its neighbour. Keep
  that ratio if a new tier is added.
- **One sheet, one material, one surface per chunk.** Raising resolution must
  never add a draw call, a material instance or a per-block shader.
- **Normalised UVs are tier-invariant.** Because padding scales with the tile,
  a tile covers the same fraction of the atlas at every resolution. A tier
  switch rebinds one texture and rebuilds no chunk mesh.
- **Tile order is the atlas.** `TerrainAtlas` indices line up with
  `Blocks.Tile`; adding a material means appending to both, never reordering.
- **Artwork is painted with structure, not upscaled noise.** Each material has
  a deliberate pattern: grass tufts and dry blades, soil strata and pebbles,
  mottled stone with hairline cracks, cobble stones with mortar, sand ripples,
  snow pits, vertical bark ridges, plank seams and end-grain rings.
- **Buildability.** A 128 px or 256 px tier must only need a new
  `TIER_PIXELS` entry; UVs, padding, atlas size and material assignment all
  read the tier size.

## Material conventions

- Terrain and villagers share `StandardMaterial3D` instances with
  `vertex_color_use_as_albedo`; per-face brightness, ambient occlusion and the
  warm/cool face tint are baked into vertex colours by `ChunkMesher`.
- No per-block material instances, no per-prop shaders, no unique shader per
  tree. Vegetation uses the shared `MultiMesh` and plant shader; props reuse
  the item atlas and faceted primitives.
- Terrain is double-sided because internal faces are already culled by the
  mesher and back-face culling leaves hairline sky slivers at block corners.
- Terrain uses linear filtering with mipmaps: the padded atlas keeps material
  boundaries distinct while oblique ground views remain stable in motion.

## Lighting principles

- One warm directional sun from the upper right, cool ambient fill in shade, and
  an amber shift at sunrise and sunset. The sun and the sky disk rotate
  together with `SimulationClock`, so lighting never contradicts the time.
- **Direct light is the dominant daytime term.** The midday ambient fill is
  0.25 and sun energy is 0.94 (`GraphicsConfig.AMBIENT_MIDDAY_ENERGY`,
  `SUN_MIDDAY_ENERGY`). Shadow opacity is 0.70, leaving detail visible on the
  darker terrain atlas.
- **The sun's arc is capped at 62° elevation**, not the zenith
  (`SUN_PEAK_ELEVATION_DEGREES`). At a true 90° noon every shadow falls directly
  under its caster; the capped arc keeps tree and terrain shadows visible
  through the middle of the day.
- **Shadow bias stays small.** `shadow_bias = 0.04` and
  `shadow_normal_bias = 0.7` keep contact shadows attached to their casters.
  Larger values removed acne by pushing shadows off tree bases entirely.
- **Unshaded vegetation and viewmodels compute their own light.** Grass blades,
  plant cards and the first-person viewmodel never pay for a lit MultiMesh.
  Grass uses each blade's horizontal normal against the sun direction
  (`sun_direction`), a root-to-tip shade ramp and a slight desaturation; plants
  use the same idea with a fixed base gradient; the viewmodel receives
  `VoxelWorld.held_item_light()`. All three therefore dim with shade and night
  instead of glowing at full albedo. Tune them in `GraphicsConfig`:
  `GRASS_ROOT_SHADE`, `GRASS_FACING_FLOOR`, `GRASS_SATURATION`,
  `GRASS_BRIGHTNESS`, `PLANT_ROOT_SHADE`, `HELD_LIGHT_SUN`,
  `HELD_LIGHT_FLOOR`.
- Daylight carries the contrast; ambient fill stays weaker than the sun so
  voxel faces keep their own light/dark structure.
- Night is recognizably dark, with a cool moonlit floor that keeps terrain
  silhouettes, nearby objects and gameplay interactions readable. Night is never
  as bright as dusk.
- Shadows fade before the draw-distance limit and switch off as the sun nears
  the horizon. Terrain and tree canopies cast; eyes, small plants, loose
  stones, pickups, labels and held tools do not.
- Depth fog follows the draw distance and hides the rendered boundary; it tints
  the sky at the horizon instead of flattening the whole scene.
- Held tools receive the same world lighting as the world around them; they must
  not look like a separately lit overlay.
- **Presets keep their lighting roles.** Minimum and Low stay unshaded (no sun,
  no shadows, no voxel AO) for accessibility; Medium and above are per-pixel
  lit. High and Ultra add two shadow cascades and longer shadow distance
  (52 m and 64 m) and switch the terrain atlas to 128 px and 256 px tiles.

## Shading rules for voxel terrain

- **Directional face brightness** is baked per face: tops brightest, then the
  sunward side, then the opposite side, then undersides. Undersides stay above
  roughly two thirds of top brightness so dirt never turns black.
- **Baked ambient occlusion** shades face corners from the two adjacent cells
  and their diagonal, four levels deep. Shallow contact stays light; only
  enclosed corners fall into deeper shade.
- **Contact shading** darkens the two top corners an adjoining higher block
  touches, so stacked blocks read as touching rather than floating.
- **Material variation** comes from the artwork plus deterministic per-block
  tint and an alternate tile; no random per-pixel noise on top.
- **Biome tinting** multiplies the atlas, so a material's own pattern must stay
  readable through a tint shift.

## Performance envelope

The reference machine is an i5-4590, GTX 750 Ti (2 GB), 12 GB RAM, Linux,
Compatibility renderer, 60 FPS target.

- One shared terrain atlas (legacy 64 KiB, detailed 1 MiB before mips),
  one terrain material, one draw call and one collision shape per rendered
  chunk.
- No screen-space effects, no Forward+, no per-block shaders, no new
  shadow-casting passes for small props.
- Raising fidelity must be measurable: record the atlas build cost, mesh cost,
  draw calls and frame times before and after, and keep steady-state
  performance within roughly 10% of the previous round at equal settings.
- Higher presets may cost more, but the cost has to be measured and documented,
  never hidden.
