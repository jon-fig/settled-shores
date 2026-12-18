# Meshing investigation

This records the Milestone 3.1 measurements and decision. See [architecture](ARCHITECTURE.md) for the current mesh pipeline and [performance notes](PERFORMANCE.md) for later measurements.

## Question

Would greedy meshing meaningfully reduce triangle counts, mesh generation time,
collision complexity, memory use and rendering overhead in Settled Shores?

The current mesher emits one quad for each visible block face, skips buried
blocks and decorations, bakes face brightness and a deterministic per-block tint
into vertex colours, and hands the same triangle list to the collision shape. It
was benchmarked before any changes.

## Method

`godot/tests/bench_mesh.gd` (manual, headless debug):

```bash
godot --headless --path godot --script res://tests/bench_mesh.gd
```

It uses a 4×4 chunk world, seed 2026, measures generation, builds every chunk
mesh, measures `ConcavePolygonShape3D.set_faces()`, counts visible quads and
triangles, estimates mesh/collision memory, and runs the same exposed faces
through a 2D greedy rectangle counter.

Two greedy counters are reported:

- **material only** — ignores the per-block tint; an upper bound.
- **4 tint buckets** — quantises the existing deterministic tint into four
  levels, which is what a merging mesher would have to do to avoid changing the
  art direction.

The counter is deliberately an investigation tool, not a production mesher.

## Measurements

The same geometry on this machine:

| Metric | Result |
|---|---|
| Visible quads | 17,468 |
| Triangles | 34,936 |
| Vertices | 104,808 |
| Mesh memory estimate | 4.00 MB |
| Collision memory estimate | 1.20 MB |
| Total geometry memory | 5.20 MB |
| Current mesher, all 16 chunks | 117–365 ms (7.3–22.8 ms/chunk) |
| Collision `set_faces`, all 16 chunks | 25–33 ms |
| Greedy counter runtime | 2.5–4.3 s |
| Greedy, material only | 3,580 quads (79.5% fewer) |
| Greedy, 4 tint buckets | 9,950 quads (43.0% fewer) |

Run-to-run variance on this development machine is large (background load,
debug GDScript); the ranges above come from repeated runs of the same build.
The baseline before the milestone measured 25.7 ms for an interior edit and
83.2 ms for a border edit; later runs of the unchanged edit path measured
12.7 ms and 21.7 ms. Treat those as machine variance, not a mesher speedup:
Milestone 3.1 did not modify `ChunkMesher`'s output or algorithm.

## Interpretation

- Greedy meshing would reduce triangles and memory substantially, especially if
  per-block tint were discarded. The 4-bucket result (43% fewer quads) is the
  realistic figure while preserving visible variation.
- The existing mesh layout is dominated by exposed top faces on a heightmap.
  Those are exactly the faces greedy meshing collapses, so the triangle win is
  real.
- Mesh generation time would not automatically improve. A GDScript greedy
  implementation must scan slices, compare keys, allocate rectangles and then
  emit vertices. The benchmark's rectangle counting alone took 2.5–4.3 s for the
  same world, far longer than the current 0.12–0.37 s mesh build. A production
  implementation could be optimised, but it would still be a substantial,
  risky rewrite in GDScript.
- Collision build cost (25–33 ms total) scales with the triangle list, so fewer
  triangles would help here. Rendering would also gain from fewer vertices, but
  the target GTX 750 Ti is already achieving 413–457 FPS at 1280×720 with three
  villagers and the current mesher, so rendering is not the current bottleneck.
- Per-block tint is part of Settled Shores' visual identity. Merging with tint
  buckets introduces visible banding on large surfaces. Merging without
  quantisation would only combine blocks whose tint hashes match exactly, which
  is rare in practice.

## Decision

Retain the existing face-culled mesher for Milestone 3.1. The evidence does not
justify combining a large greedy-meshing rewrite with a usability milestone:

- per-block tint is an incompatible visual property unless it is quantised;
- a GDScript merge pass is likely to be slower than the current build despite
  fewer output faces;
- collision and rendering changes would need their own benchmarks and
  regression coverage;
- the target GPU is not currently rendering-bound.

The investigation is reproducible with `bench_mesh.gd`; no production meshing
code was changed.

## Localized / incremental updates

Vertical section splitting (for example four 16-block-high mesh sections per
chunk) would reduce the area rebuilt on an edit. It would also multiply
`MeshInstance3D`, `CollisionShape3D` and draw-call counts, and it changes the
collision layout that the canopy regressions exercise. That is a separate major
change and was not combined with Milestone 3.1.

Instead, the existing per-chunk build is used by an incremental preparation
queue for world load/new-game rendering. It does not change edit behaviour or
mesh output; it only spreads the initial chunk commits across frames with a
5 ms budget and visible progress. See `docs/ARCHITECTURE.md` section 3b.
