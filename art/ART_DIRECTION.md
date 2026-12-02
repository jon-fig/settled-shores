# Art direction

Good Blocks is **70% stylized low-poly fantasy and 30% cozy voxel**. Every new
material, model, prop, crop or character should read as one world: chunky carved
forms living in a block-built landscape, not two art styles glued together.

The reference sheets in `art/references/` are **concept references, not
production specifications**. Use them to keep decisions consistent in tone,
colour and proportion. Do not trace them literally, and do not treat any single
image as a required asset list.

| Reference | What it is authoritative for |
| --- | --- |
| `general/Good Blocks Visual Reference Guide.png` | Palette, style split, item and building vocabulary, scale |
| `general/Good Blocks Fantasy Style Reference Sheet.png` | Animals, farm and woodland props, crop growth stages |
| `characters/Cozy Voxel Fantasy Character Sheet.png` | Clothing, hair, accessories and silhouette variety across roles |
| `characters/Low-Poly Villager Character Reference Sheet.png` | Villager body construction, face and eye treatment, role outfits, held tools |
| `environment/Good Blocks_ Cozy Voxel Fantasy Reference Sheet.png` | Tools, stations, storage, furniture, small buildings, terrain and world props |

## The 70/30 rule

The world is voxel terrain. Characters, tools, props, foliage and furniture are
low-poly objects sitting on that landscape.

- **70% stylized low-poly fantasy.** Faceted, hand-carved forms with a few large
  planes. Readable from silhouette alone. Roles are legible at a glance: hat,
  apron, pack, staff, pauldron.
- **30% cozy voxel.** Blocky massing, visible cube structure in terrain, crops,
  storage and small buildings, and a calm, lived-in village feel.

Where they meet, voxel shapes should be *chunky and warm* rather than precise,
and low-poly shapes should stay *simple and rounded* rather than sharp. A
thatched roof made of a few big slabs and a low-poly cow with a blocky muzzle
belong to the same world.

## Palette and materials

Warm natural materials carry the palette; colour is muted and rich, never
saturated neon.

- **Wood**: ochre and honey planks, umber straps and posts, darker end grain.
- **Stone**: warm gray shaded toward mauve, not cold blue-gray.
- **Earth**: terracotta and brick red for roofs, clay and kilns; sand and straw
  for paths and thatch.
- **Fabric**: muted blue, dusty purple, olive and moss green, cream and off-white.
- **Accents**: gold, brass and warm orange for firelight, lanterns and trim.
- **Metal**: desaturated iron with a warm highlight; steel is a gray-blue accent,
  never chromed.

Keep large surfaces inside a narrow value range and let small accents carry the
contrast. Lighting is warm and directional from the upper left; shade the
underside of props rather than adding outlines.

## Silhouette and geometry

- One block is **1 m**; a villager is about **2 m / two blocks** tall. Keep that
  scale honest in new props.
- Prefer a few expressive planes over dense detail. If a shape is unreadable at
  walking distance, exaggerate it instead of adding polygons.
- Faces use a flat plane with dark, simple eyes; expressions come from mouth and
  brow changes, not detailed sculpting.
- Tools and held items use a diagonal grip, a short faceted shaft and a
  distinctively wide head so they read at inventory size.
- Every prop needs a clear top-down footprint: it must look deliberate when
  placed beside a wall or in a field.

## Performance-friendly by default

- Stay inside the existing material strategy: shared vertex-colour materials,
  cached meshes, `MultiMesh` for repeated vegetation and atlas regions for
  inventory icons.
- No per-asset runtime texture baking, no unique shader per prop, no
  high-polygon sculpts. New meshes should be cheap enough to instance dozens of
  times in a village.
- Reuse the item atlas and existing faceted primitives before introducing a new
  mesh format.

## Characters

The character references guide **clothing, hair, accessories and appearance**.
They are the source for role outfits (farmer, fisher, blacksmith, herbalist,
ranger, guard, elder, traveller), headwear, packs and held tools.

They must **not** change the existing NPC skeleton, rig, proportions or
animation architecture. `humanoid_geometry.gd` batches each pivot into one mesh;
`villager_appearance.gd` composes looks from hairstyle, facial hair, collar,
accessories and colours. New looks go through that same vocabulary. Animation
stays procedural and pose-based; no rigged or retargeted clips are added.

## Environment

Terrain stays voxel: grass, dirt, stone, cobble, sand, snow, logs and leaves with
a tiered tile set — 64 px detailed materials on Medium and High, the original
16 px sheet as the lightweight fallback on Low — and a broad variation set. The
low-poly layer adds crops in visible growth stages, farm animals, tools,
crafting stations, storage, furniture and small modular buildings. Buildings are
modular shells assembled from the same blocks and props, not unique set pieces.
Material tiers, material conventions, lighting principles and the performance
envelope are in [`docs/ART_DIRECTION.md`](../docs/ART_DIRECTION.md).

## Working rules

1. Read this file and open the relevant reference sheet before creating or
   modifying a visual asset.
2. Match an existing in-game asset for colour and proportion first; only take
   the reference as inspiration when nothing comparable exists.
3. Keep silhouettes readable at gameplay distance, and check the result in the
   Low and Medium graphics presets.
4. These references are development material. They stay out of exported builds
   (see the `.gdignore` in `art/references/`).
