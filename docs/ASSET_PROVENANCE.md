# Asset provenance

This document inventories the image assets committed to this repository and
records what the repository itself establishes about them. It is deliberately
narrow: it lists facts that the Git history or the documentation can support and
marks everything else as unresolved. It is not a legal opinion and does not
prove originality.

## How to read this document

- **Repository evidence** means a commit in this repository, a file the project
  documentation already describes, or an import setting stored next to the
  asset.
- **Unresolved** means the repository does not record the answer. Those items
  would need the owner's confirmation before any licence could be relied on.
- No entry here claims a generation tool, a prompt, an author or a licence unless
  the repository records it. None of the assets carry an embedded copyright
  header, metadata author field or third-party attribution file.

## Image assets

Runtime image assets live under `godot/assets/` plus the project icon. Every one of
them enters the project as a Godot texture; nothing is downloaded at runtime.
Development-only reference sheets live under `art/` and are excluded from the
build (see below).

| File | Kind | First committed | What the repository records |
| --- | --- | --- | --- |
| `godot/assets/blocks/terrain.png` | Block atlas, legacy tier | `17348a4`, 2026-11-22 | Added in the commit that coordinates terrain, character and first-person atlases. `docs/ARCHITECTURE.md` describes it as 16 px tiles inside 32 px padded cells; it remains the lightweight Low fallback. |
| `godot/assets/blocks/plants.png` | Vegetation atlas | `17348a4`, 2026-11-22 | Same commit. Documented as the crossed-card vegetation atlas for blossoms and berry bushes. |
| `godot/assets/blocks/fractures.png` | Block break overlay | `17348a4`, 2026-11-22 | Same commit. Small overlay texture (209 bytes). |
| `godot/assets/characters/villagers.png` | Villager atlas | `17348a4`, 2026-11-22 | Same commit. Villagers are described as flat-shaded, textured bodies built from the project's own model code. |
| `godot/assets/characters/first_person.png` | First-person arm atlas | `17348a4`, 2026-11-22 | Same commit. Used by the first-person viewmodel. |
| `godot/assets/characters/contact.png` | Contact shadow sprite | `17348a4`, 2026-11-22 | Same commit. A 131-byte soft shadow sprite. |
| `godot/assets/items/supplies.png` | Item atlas | `17348a4`, 2026-11-22 | Same commit. Supplies and consumable item art. |
| `godot/assets/items/tools.png` | Item atlas | `17348a4`, 2026-11-22 | Same commit. Tool item art. |
| `godot/assets/items/family.svg` | Hand-authored item atlas | `1bc2083`, 2026-11-23 | Added by the commit that built the shared fantasy item atlas and the faceted stone tool family. `docs/ARCHITECTURE.md` gives explicit authoring rules: transparent 64 × 64 cells, six columns per row, light from the upper left, ochre wood, umber straps, warm grey stone, three-quarter view for materials, diagonal grip for tools. That description reads as hand-authored vector art. |
| `godot/icon.svg` | Application icon | Godot project directory (formerly repository root) | A 411-byte SVG. The repository does not record when or how it was produced. |

Each asset is tracked together with its Godot `.import` sidecar (ten in total),
so the import settings are part of the repository. The sidecars record texture
compression and mipmap options only; they contain no author or licence metadata.

`godot/assets/items/family.svg` was extended in the agriculture milestone with seed and
crop cells and two bucket states, following the same documented cell grid and
palette rules.

The 64 px terrain atlas of the graphical-fidelity milestone is **not a committed
image asset**. It is painted at startup by project code
(`godot/scripts/world/terrain_atlas.gd`) from the palette documented in
`docs/ART_DIRECTION.md`, with no external texture, tool or traced reference:
value fields, blades, strata, cracks, cobble and plank seams are all written by
that GDScript. The legacy 16 px sheet above remains the Low fallback. If a
future higher-resolution tier is committed as an image instead, its origin must
be recorded here first. Crop growth stages, farmland overlays, the stone hoe and the
first-person bucket are generated as low-poly meshes by project code
(`godot/scripts/agriculture/farm_art.gd`, `godot/scripts/player/tool_model.gd`); no external
mesh files or new image assets were added for them.

## Development reference sheets

`art/references/` holds five concept sheets supplied by the owner. They are
development material for art direction only and are never loaded by the game:
the directory contains a `.gdignore`, so Godot neither imports them nor scans
them in the editor, and an export therefore cannot pick them up.

| File | Content |
| --- | --- |
| `art/references/general/Good Blocks Visual Reference Guide.png` | Style split, palette, item, building and scale guide |
| `art/references/general/Good Blocks Fantasy Style Reference Sheet.png` | Animals, crops and crafting/utility props |
| `art/references/characters/Cozy Voxel Fantasy Character Sheet.png` | Character outfits across roles |
| `art/references/characters/Low-Poly Villager Character Reference Sheet.png` | Villager construction, faces, role kits |
| `art/references/environment/Good Blocks_ Cozy Voxel Fantasy Reference Sheet.png` | Tools, stations, furniture, buildings, terrain props |

What the repository records about them, per the owner:

- They were **AI-generated using ChatGPT** and supplied by the owner as concept
  references.
- They are **references, not production specifications**, and no runtime asset
  was derived from them in this milestone. `art/ART_DIRECTION.md` states how
  they may be used.

They are not covered by any licence statement and are not part of the shipped
art. No provenance is implied for the runtime atlases above from this entry.

## Geometry, animation and audio

- All models are built in code: the boat, paddles, blocks, tools, beds, drops
  and villagers are composed from `BoxMesh`, `CylinderMesh` and similar
  primitives inside GDScript. No external mesh file (`.glb`, `.obj`, `.fbx`,
  `.blend`) is present in the repository.
- Villager animation is procedural (`godot/scripts/npc/villager_model.gd`); there are
  no animation clips or rig files.
- Audio assets are committed under `godot/assets/audio/`. The two music tracks
  were composed by the owner and rendered with TimGM6mb sampled instruments;
  ocean and night beds, bird calls, pickup effects, and the water/swimming
  placeholders are synthesized by `cli/generate_audio.py`. Wind, footsteps,
  impacts, swings, eating, drinking, block placement, tilling and planting are
  third-party assets. The detailed per-file record in
  `godot/assets/audio/CREDITS.md` is the provenance source of truth, including the
  unresolved soundfont question for the music.
- No font files are committed; text uses the engine's default font.

## Third-party software

- The engine is Godot 4.7.x, distributed under the MIT licence by the Godot
  Foundation. It is installed by the developer and is not vendored into this
  repository.
- `tools/` is ignored and holds local engine downloads used for testing.
- GDScript code in `godot/scripts/` is the project's own work according to the commit
  history. The read-only publication audit found no extracted proprietary assets
  or unauthorised third-party source code; that finding is not proof of legal
  originality.

## Unresolved questions

These are open and are not answered by the repository:

1. **Creation method of the PNG atlases.** The repository records what each
   atlas is for, not how the pixels were produced. Whether they were drawn by
   hand, generated with an image tool, or both, is not recorded.
2. **Creation method of `godot/icon.svg`.** Same as above; the file has no history
   beyond its presence in the repository.
3. **Authorship of individual atlases.** Commits are authored by a single
   repository identity. Whether any artwork was produced by another person or
   tool and then committed is not recorded.
4. **Licence of the artwork.** No asset carries a licence statement. The
   recommended project licence (MIT) would cover the repository as a whole only
   if the owner holds the necessary rights to the artwork.
5. **Colour and shape references.** Earlier commit messages and documentation
   describe the art direction in general terms. No external art is referenced
   by path, and no third-party texture pack is present.
6. **Effect of the AI-generated reference sheets on the runtime art.** The
   owner records that `art/references/` was produced with ChatGPT and used as
   direction. Whether any PNG atlas was produced with the same tool, or only
   inspired by those sheets, is still not recorded and needs the owner's
   confirmation before a licence can rely on it.

## Recommendation

Before committing a licence file, confirm items 1–4 above with the owner. If any
asset was produced with a tool whose output terms restrict commercial use or
require attribution, that restriction applies to the repository regardless of
the project licence.
