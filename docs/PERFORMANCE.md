# Performance notes

These measurements are historical local samples, with their original version and workload. They are useful for comparing code paths and investigating regressions. Run the scripts in the [development guide](DEVELOPMENT.md) to measure a current build on your machine.

## Environment and measurement types

The principal graphical samples used Windows, an Intel i5-4590, 12 GB DDR3, an NVIDIA GTX 750 Ti, Godot Compatibility / OpenGL 3.3, and a 1280×720 window. The survival benchmark used a Medium 6×6 chunk world with seed 2026 and three villagers. Headless debug timings measure CPU work without a rendered frame; windowed samples include rendering and scheduling. V-Sync and FPS caps affect frame intervals, so comparisons need the same settings.

## Graphical frame samples

| Version and workload | FPS | Median | p95 | Longest |
| --- | ---: | ---: | ---: | ---: |
| Milestone 3.1 stationary spawn, run A | 456.5 | 2.04–2.11 ms across two runs | 3.32–4.24 ms across two runs | 17.47–33.44 ms across two runs |
| Milestone 3.1 stationary spawn, run B | 412.8 | See range above | See range above | See range above |
| Milestone 3.2 stationary sample | 475.2 | 1.92 ms | 3.17 ms | 29.04 ms |
| Game-feel branch stationary sample | 299.4 | 2.49 ms | 7.22 ms | 108.57 ms |
| Game-feel branch 40 scripted harvests | 301.9 | 2.26 ms | 5.85 ms | 179.49 ms |
| Milestone 4.2 stationary, Medium seed 2026 | 549.8 | 1.68 ms | 2.73 ms | 26.68 ms |
| Milestone 4.2 scripted edits and pickups | 522.8 | 1.60 ms | 2.72 ms | 85.83 ms |
| Milestone 5.2 two bed seekers and one gatherer, 120 frames | about 59.8 by median interval | 16.73 ms | 16.83 ms | 18.20 ms |

The 5.2 windowed suite sampled frame intervals under its test runner and may include the runner's scheduling or frame cap. It is not directly comparable to the earlier uncapped `bench_survival.gd` runs. The 4.2 worst scripted frame followed a synchronous edit/pickup call of 59.47 ms. Earlier 108–179 ms spikes did not recur in that run, and their exact cause remains unconfirmed. The 5.2 short sample cannot establish long-session worst-case frame time.

## Generation and preparation

The 4.2 headless benchmark measured full generation plus initial mesh and collision at 2.40 s Small, 5.25 s Medium and 9.48 s Large. Data-only Small generation was 1.58 s. Milestone 4.3 changed initial column writes, pond proximity lookup and canopy-sealing column caches while retaining versioned block hashes. Its local debug headless data-only samples fell from roughly 1.5/4.8/9.2 s to 0.3/1.1/2.0 s for Small/Medium/Large. Full generation plus mesh and collision fell from about 2.3/5.3/9.8 s to 1.1/1.6/3.0 s. Canopy sealing remained the largest generation phase.

For a 4×4 seed-2026 world, the later meshing sample found 19,132 visible quads, 137.52 ms mesh construction, 20.50 ms collision construction and 185.1 ms incremental preparation, with a 16.93 ms longest preparation step. An earlier 4×4 sample measured 17,468 quads, 117–365 ms mesh creation and 25–33 ms collision. After resource warm-up, incremental preparation of 16 chunks took 169 ms wall time with a 10.7 ms median and 15.9 ms longest step; an unwarmed first step reached 92.7 ms. These are separate samples and fixtures. The [meshing investigation](MESHING.md) records the greedy-meshing experiment and decision.

## Phase 2 water generation and meshing

A headless phase-2 sample on the development Linux host (Godot 4.7.2, no rendered frame) generated a 4×4 Small seed-4242 version-6 world five times. Median total generation was 404.24 ms (402.14–408.57 ms), of which the water phase was 29.93 ms (29.35–30.80 ms). Building the water mesh for all 16 chunks from the generated data took 145.67 ms median (144.01–148.55 ms) and produced 2,146 triangles. These are CPU data/mesh measurements, not frame times, and the windowed 5.2 sample above remains the latest graphical result. Water mesh construction is synchronous per affected chunk on edits; the simulation's 128-cell tick budget does not bound mesh milliseconds. The complete automated suite after phase 2 reported 1,881 checks and zero failures. No new GPU, VRAM or long-session frame benchmark was run.

## Phase 3 profiling and water meshing

Phase 3 adds `godot/scripts/world/perf_profiler.gd`, an opt-in profiler that is off by
default. When enabled it aggregates, per section, a sample count, total, average
and worst sample, keeps named gauges (pending water cells, dirty chunks) and
appends any operation slower than `SPIKE_MS` (8 ms) to a bounded spike log. The
developer console command is `profile on`, `profile off`, `profile reset` and
`profile report`; nothing is printed per frame. Recorded sections are
`water_tick`, `water_mesh`, `terrain_mesh`, `collision`, `chunk_rebuild`, `edit`,
`preparation`, `pathfinding` and `boat`.

Headless samples below use a Small 4×4 seed-4242 version-7 world on the
development Linux host (Godot 4.7.2, no rendered frame). They are CPU
measurements of data and mesh construction, not frame times, and nothing here
was measured on the owner's Windows/GTX 750 Ti machine.

| Workload | Measurement |
| --- | --- |
| Edit beside a lake, 48 single-block edits | `edit` average 8.94–9.26 ms, worst 36.25 ms |
| Chunk rebuild during those edits, 10 samples | average 19.09–19.88 ms, worst 23.59 ms |
| Terrain mesh, 10 samples | average 12.22–12.98 ms, worst 15.44 ms |
| Water mesh, 10 samples | average 4.20–4.39 ms, worst 7.66 ms |
| Collision mesh, 10 samples | average 2.46–2.62 ms, worst 3.38 ms |
| 311-cell water wave (six removed lake cells) | 12 ticks, 105 ms total, 8.7 ms per tick |

The edit path is the confirmed bottleneck: an interior edit that touches one
chunk costs roughly 9 ms on average and up to 36 ms, and the terrain mesh build
dominates that cost. Chunk rebuilds at ~20 ms are the worst single operation
recorded; a border edit that rebuilds two chunks approaches 40 ms. The water wave
spends most of its 8.7 ms per tick in the batched water write and the water-mesh
rebuild it triggers, not in the per-cell rule (which is a handful of dictionary
reads); the 128-cell cap bounds cells per tick, not milliseconds.

Two corrections were made from this evidence. `WaterMesh` was rewritten with
static face tables, direct index arithmetic and cached neighbour chunk arrays,
and `Chunk.has_water()` lets a chunk with no water skip water meshing entirely.
On one fixture (a fully water-covered 12×12 chunk with 1,152 vertices) the old
mesher measured 4.53 ms mean and the new one 1.87 ms mean for byte-identical
vertices, a 2.4× reduction in that specific build. Chunks without water now skip
water meshing altogether, which removes work that previously ran for every
rebuilt chunk in a world where most chunks are dry. No other optimisation was
claimed.

No attempt was made to thread mesh construction or to defer nonessential
rebuilds. Godot's main-thread mesh and physics-server calls are the constraint,
and the phase 3 scope did not include an asynchronous rebuild pipeline. The
remaining known cost is therefore synchronous terrain mesh building on edits,
including edits made while water is flowing.

## Editing and navigation

The Milestone 4.3 headless edit profiler measured 12.7–16.1 ms for interior edits, including 9.2–11.0 ms mesh build and 3.3–5.0 ms collision. Border edits across two chunks took 22.9–24.3 ms, with 16.9–18.1 ms mesh build and 5.8–6.2 ms collision. Decoration-only edits rebuilt vegetation in 0.9–1.1 ms. Pickups measured 0.1–0.3 ms. Earlier runs reported wider edit ranges of 12–26 ms interior and 22–83 ms border, illustrating local variance. Mesh and collision changes remain synchronous on terrain edits.

For a 6×6 world and 120 goals at radius 11, bounded NPC path planning measured 2.3 ms median and 3.3 ms average after heap and walkability-cache changes; the earlier average was 7.4 ms. A three-villager headless run over 600 physics ticks measured about 2.3–2.9 ms average physics/process CPU. Resource scans and bed route probes also run on the main thread. Bed discovery bounds each actor to a 24-block radius, 16 approaches and 256 A* nodes per approach, with one route probe per physics tick. The short 5.2 concurrent sample showed no large spike; heavy simultaneous surface searches remain a possible source of latency.

## Terrain diagnostics and constraints

`godot/tests/world_diagnostics.gd` reads chunk arrays to report elevation, surface materials, ponds, exposed stone, vegetation and reachable resources. On representative Small, Medium and Large seeds, wood, stone, berries and usable water were reachable from spawn within bounded A*. Some ponds 19–21.5 blocks from spawn remained beyond a villager's 900-cell local flood. The world generator's version-1 through version-3 block hashes remain regression fixtures. Runtime chunk streaming is not implemented; [streaming readiness](STREAMING.md) describes prerequisites.

## Water stabilization rebuild queue

Runtime gameplay now queues and deduplicates dirty terrain chunks while voxel
data remains authoritative. Mesh creation, render assignment and collision-shape
replacement stay on the main thread. One chunk is always allowed to complete;
additional work stops once the 5 ms slice is consumed. An individual chunk can
therefore still exceed the nominal budget.

Fresh headless measurements on the development host used 30 toggles at one
cell. The clean pre-change snapshot averaged 27.54 ms per interior edit
(30.11 ms worst) and 49.49 ms per border edit (51.16 ms worst). With gameplay
deferral enabled, submission averaged 0.029 ms interior (0.035 ms p95,
0.089 ms worst) and 0.034 ms at a border (0.049 ms p95, 0.111 ms worst).
The edits coalesced to one and two pending chunks; settling cost 27.518 ms and
50.913 ms respectively. This improves input latency and repeated-edit
coalescing, not the cost of one mesh build. No claim is made that historical
400 ms rendered spikes are eliminated.

## Water-only rebuild queue and worker builds

The same headless scene was measured before and after: 90 alternating pour /
remove edits at a lake cell on a chunk border of a Small 4×4 seed-4242 world,
with the water simulation ticking between edits. The immediate water-only mesh
rebuild was added to the profiler as `water_mesh`; worker construction is
`water_mesh_build` and the queue is exposed as `water_pending_chunks`,
`max_water_pending` and `water_active_builds`.

| Workload | Before | After |
| --- | --- | --- |
| Edit submission | 29.49 ms avg, 30.12 ms p95, 32.92 ms worst | 0.11 ms avg, 0.13 ms p95, 0.87 ms worst |
| Water tick | 17.45 ms avg, 31.90 ms worst | 0.11 ms avg, 0.21 ms worst |
| Water mesh construction | synchronous, unprofiled in this path | worker 26.41 ms avg, 28.60 ms worst |
| Water mesh application | synchronous in the edit | main thread 0.16 ms avg, 0.80 ms worst |

The new taper pass adds roughly 3 ms to a lake chunk build on this host (23.22 ms
median for the old mesher versus 26.13 ms median for the new one on the same
fixture) and is skipped when a chunk has no weak flow. Results are built from a
snapshot of the chunk and all eight neighbours, and are applied only while every
recorded revision still matches. All numbers are CPU measurements on the
development host.

A windowed Compatibility / OpenGL 3.3 run on the same host (GTX 750 Ti) of the
waterfall/pool capture scene measured 16.7 ms/frame over 120 frames on a wide
water view, with no noticeable change from the transparency-mode switch.

## Round 1 streaming: async water, shared tree scan, collision-only chunks

Headless CPU measurement of one gameplay physics frame per step
(`godot/tests/bench_streaming_round1.gd`), 4.3 m/s walking at the medium draw
distance, seed `4242 + chunks * 17`, version 11. Each step is
`step_streaming(4.0)` followed by `step_water_rebuilds(3.0)`, matching
`main.gd`'s order with `defer_runtime_rebuilds` and `defer_water_rebuilds` on.
Profiling was enabled for both runs. These are main-thread processing costs, not
rendered frame intervals.

| Scenario | Metric | Before | After |
| --- | --- | ---: | ---: |
| Medium (128²) walk, 1,786 steps | mean / p99 / peak | 0.74 / 35.09 / 38.27 ms | 0.30 / 13.10 / 15.15 ms |
| Large (256²) walk, 3,572 steps | mean / p99 / peak | 1.33 / 33.72 / 39.05 ms | 0.61 / 13.51 / 15.32 ms |
| Huge (512²) walk, 7,144 steps | mean / p99 / peak | 1.37 / 32.91 / 38.21 ms | 0.66 / 13.11 / 15.18 ms |
| Large teleport | p99 / peak | 39.18 / 172.28 ms | 15.14 / 56.17 ms |
| Large villager walk | p99 / peak | 31.07 / 91.19 ms | 13.46 / 55.16 ms |
| Large stationary control | p99 / peak | 35.27 / 37.05 ms | 15.10 / 15.11 ms |

Per-chunk attribution changed as follows on the Medium walk:

| Stage | Before | After |
| --- | ---: | ---: |
| Synchronous water on the main thread | 13.73 ms avg, 19.48 ms worst | 0 ms (worker build 14.99 ms avg off-thread) |
| Water result application | counted in the above | 0.08 ms avg, 0.11 ms worst |
| Tree markers, visuals and collision | part of the rebuild | 0.33 / 0.01 / 0.02 ms avg |
| Whole chunk rebuild | 32.97 ms avg, 37.51 ms worst | 12.02 ms avg, 14.23 ms worst |

Remaining costs are unchanged and are not claimed solved: terrain meshing is
still synchronous (about 10 ms per chunk), a focus jump's guarantee ring builds
up to nine chunks in one step (32–45 ms), and villager collision rings are
unbudgeted (33–61 ms worst in the villager scenarios). Collision-only chunks now
skip tree MultiMeshes, vegetation and water, and measure 10–11 ms each, almost
all of it the synchronous terrain mesher.

## NPC water movement and frame spikes

A one-block-deep crossing with one villager produced 65 `STEP_JUMP_VELOCITY`
impulses and a peak upward velocity of 8 m/s before the fix; after decoupling
buoyancy from the swim state it produced zero impulses, stayed within 0.02 m of
the surface and arrived normally. A headless stress scene with three villagers
crossing shallow water while a nearby water cell was toggled every 60 frames
measured:

| Section | Before jump fix | After jump fix |
| --- | --- | --- |
| Frame interval | 16.35 ms avg, 22.05 ms p95, 37.54 ms worst | 16.34 ms avg, 21.29 ms p95, 34.20 ms worst |
| Pathfinding | 3 samples, 3.13 ms avg, 3.22 ms worst | 3 samples, 3.44 ms avg, 3.57 ms worst |
| Water tick | 199 samples, 13.21 ms avg, 37.04 ms worst | 199 samples, 12.94 ms avg, 33.66 ms worst |
| Water mesh main-thread application | 480 samples, 4.78 ms avg, 12.59 ms worst | 480 samples, 4.72 ms avg, 12.22 ms worst |

The reported ~300 ms gameplay spike was **not reproduced** in this headless
scene. Repeated A* was not the bottleneck: only three bounded searches ran and
none were replans. The dominant sampled cost was the water simulation tick and
the synchronous edits it issued while water was being toggled. The profiler now
also records `npc_tick` and counts `npc_replans` / `npc_stuck_strikes`, so a
future gameplay spike can be attributed without guessing. Sustained water edits
coalesce per chunk and the queue drains; a 30-cycle, four-chunk regression test
verifies the backlog is bounded and no stale result survives.

## Agriculture and observation speed

Headless measurements on the development host, using synthetic plots planted
through `world.set_block` and 100 growth steps of 15 calendar minutes with
`flush_visuals(2)` after each step:

| Plots | Average step | Worst step | Save rows | Save validation |
| ---: | ---: | ---: | ---: | --- |
| 25 | 0.084 ms | 0.129 ms | 25 | ok |
| 100 | 0.202 ms | 0.354 ms | 100 | ok |
| 500 | 0.212 ms | 0.318 ms | 500 | ok |

The 500-plot case stays near the 100-plot case because growth settles a rotating
slice of at most 64 plots per bucket instead of scanning every plot. A developer
calendar jump explicitly settles every plot once, which is bounded by the plot
count and not a per-frame path.

A headless session with three villagers and 120 physics frames per speed
measured:

| Speed | Frame average | Frame worst | `simulation` average / worst | Steps |
| ---: | ---: | ---: | ---: | ---: |
| 1x | 16.61 ms | 20.83 ms | 0.11 / 0.27 ms | 1 |
| 4x | 16.65 ms | 23.05 ms | 4.72 / 22.01 ms | 4 |
| 16x | 16.71 ms | 35.03 ms | 8.07 / 30.41 ms | 16 |

The 7 ms observation budget stops a multiplier early when a step exceeds it;
16x was still reached in this sample. No rendered frame-time claim is made from
these headless numbers. Windowed captures of crop stages and first-person tools
were reviewed on Compatibility/OpenGL; see `output.md`.

## Round 6 world scale and residency

Headless measurements on the development Linux host (Godot 4.7.2, no rendered
frame) using `godot/tests/bench_natural_world.gd`, version 9 balanced settings. These
are data-generation and initial mesh/collision timings, not frame times.

| World | Chunks | Data generation | Notes |
| --- | ---: | ---: | --- |
| Small 64×64 | 4 × 4 | 262.4 ms | 22 natural trees |
| Medium 128×128 | 8 × 8 | 1,103.9 ms | 85 trees; 0.50–0.52 land coverage |
| Large 256×256 | 16 × 16 | not measured | quadratic extrapolation ≈4.4 s |
| Huge 512×512 | 32 × 32 | not measured | quadratic extrapolation ≈17.7 s |

Data generation is quadratic in area because every column is resolved. Memory
for authoritative bytes is 16 KiB per chunk: 1 MiB at Medium and 16 MiB at Huge,
before edits.

Initial mesh plus collision for a complete 4 × 4 world measured 824.7 ms. That
full build is no longer the startup path: a streaming session prepares a 5 × 5
chunk region around spawn (at most 25 chunks) and builds the rest of the draw
radius from a bounded queue while the player looks around. The saving is
proportional to the unused area, but the per-chunk build cost (tens of
milliseconds, dominated by terrain meshing) is unchanged.

Frame-time behaviour of streaming and the visual result of the fog boundary were
**not** measured or reviewed in a windowed session. Per-frame budget work is
bounded by one chunk minimum per step plus a 4 ms slice, and the queue is
bounded by the rendered region, but no graphical sample exists for this round.

## Round 7 world scale (measured)

Headless measurements on the development Linux host (Godot 4.7.2, Compatibility
renderer, no rendered frame) using `godot/tests/bench_round7_worlds.gd`, version 11
balanced settings, seed `4242 + 17 × chunks`. These are data-generation, mesh
and streaming-step CPU costs, never rendered frame times.

### Data generation

| World | Chunks | Blocks | Data generation | Per chunk | Trees |
| --- | ---: | ---: | ---: | ---: | ---: |
| Small | 4 × 4 | 4,096 | 264.9 ms | 16.6 ms | 24 |
| Medium | 8 × 8 | 16,384 | 1,049.4 ms | 16.4 ms | 94 |
| Large | 16 × 16 | 65,536 | 4,896–4,926 ms | 19.1 ms | 454 |
| Huge | 32 × 32 | 262,144 | 20,006–22,892 ms | 19.5–22.4 ms | 1,796 |

Tree planting dominates every size: 11.7–13.9 s of the Huge pass, 2.8 s of the
Large pass and 0.55 s of Medium. Heightmap, column writes, water and ground
vegetation scale roughly linearly with area. The earlier Round 6 extrapolation
of 17.7 s for Huge was optimistic; the measured value is 20–23 s depending on
host noise. Huge remains experimental and is not comparable to Medium or Large
as a supported workload.

### Initial preparation

Full mesh, collision, tree and vegetation construction for every chunk:

| World | Chunks | Mesh + collision | Per chunk |
| --- | ---: | ---: | ---: |
| Small | 16 | 551.7 ms | 34.5 ms |
| Medium | 64 | 1,969.4 ms | 30.8 ms |
| Large | 256 | 7,444.9 ms | 29.1 ms |

Huge was not built: at the measured per-chunk cost its 1,024 chunks would need
about 30 s after the 20 s data pass. The startup path does not build every
chunk; it prepares a 5 × 5 region around spawn and streams the rest.

### Large-island traversal

256 × 256 island, Medium draw distance (6 chunks, 96 blocks), one streamer step
per frame at simulated 4.3 m/s walking for 1,717 frames:

| Metric | Value |
| --- | ---: |
| Mean step | 2.79 ms |
| Median step | 0.00 ms |
| p95 | 26.80 ms |
| p99 | 35.09 ms |
| Peak | 39.85 ms |
| Resident chunks | 64 / 256 |
| Collision-held chunks | 100 |
| Pending mesh work at end | 0 |
| Static memory while traversing | 101.9 MiB |
| Static memory after teardown | 58.7 MiB |

Most frames are free because the needed region is already resident. The spikes
are single new chunks entering the radius: **one chunk construction costs roughly
25–40 ms**, which is far above the nominal 4 ms streaming slice. The 4 ms budget
bounds how much queued work a step starts; it does not bound a frame that has to
finish one chunk. Removing that stall needs off-thread meshing or deferred
collision, which Round 7 explicitly does not undertake.

The same measurement with the earlier synthetic one-block-per-frame walk (about
60 blocks/s, roughly 14× walking speed) produced p95 70 ms and a queue that
never drained, confirming that the streamer is not designed for teleport-speed
traversal. Teleporting the focus across the island cost 268 ms once, because the
entire new region is queued and one chunk is built immediately.

## Round 2 terrain worker instrumentation

Gameplay terrain geometry now uses immutable nine-chunk snapshots with a shared
terrain/water concurrency limit of two. The stream step applies at most two
results and stops after its time slice; expensive indivisible engine calls may
still exceed that slice. Collision readiness gates actor and boat movement.

Profiler sections distinguish `terrain_snapshot`, `terrain_worker`,
`terrain_apply`, `terrain_collision_apply`, `terrain_mesh_construct_assign`, and
`terrain_apply_step`. Additional sections separate `terrain_queue`,
`terrain_shape_construct`, `terrain_shape_attach`, `terrain_mesh_construct`, and
`terrain_mesh_attach`. The complete step section includes region bookkeeping, collection,
application and dispatch, so it is the complete main-thread terrain step rather
than a pure application timer. Collision construction and mesh assignment are
CPU proxies; neither measures deferred physics BVH work or GPU execution.

Gauges expose terrain pending, active and ready counts, stale results, failures,
resident chunks and cumulative snapshot microseconds. `collision_readiness_waits`
counts denied movement checks. The implementation uses readiness gating and has
no emergency synchronous streaming build path; initial preparation and explicit
large-budget test/tool drains remain separate from ordinary traversal.

Reproduce the paced CPU comparison with
`godot --headless --path godot --script res://tests/bench_streaming_round2.gd`
and repeat with `-- --sync` for the synchronous terrain control. Seeds, world
sizes, draw distance and movement speed match Round 1. Both modes are paced at
60 steps per second and report queue drain latency, pending work, simulated time
and wall time. `-- --jobs=1` and `-- --jobs=3` select worker alternatives;
`-- --quick` is a short harness smoke check, not a traversal comparison.
The stress phase adds simultaneous NPC focus crossings, repeated in-flight
edits, rapid focus changes and world replacement.

For rendered frame intervals run
`godot --path godot --rendering-method gl_compatibility --resolution 1280x720 --script res://tests/bench_streaming_frames.gd`
and repeat with `-- --sync`. The runner fixes Medium graphics and draw distance,
disables VSync, caps pacing at 60 fps, keeps three live villagers, and records
20 seconds of diagonal player movement after initial preparation. It reports
median, p95, p99, maximum, threshold counts, queue peak and static memory.
These intervals include rendering and scheduling overhead; the section timers
remain CPU measurements. Loading is excluded. The harness fixes the 60 fps cap
after the main scene applies its saved settings and changes diagonal when
natural terrain blocks a route, so the sampled window keeps moving. The measured
results and limitations are recorded in `report.md`.

## Round 3 final validation

Round 3 changed almost no code. It validated the asynchronous streaming
architecture on the target hardware (Intel i5-4590, GTX 750 Ti, ~12 GB RAM,
Linux, Godot Compatibility renderer, 1280×720, VSync off, 60 fps cap) and
documented the remaining limits. All numbers below are as reported by the
Round 3 investigation; headless CPU timings are processing costs, windowed
numbers are frame intervals.

### Draw-distance transition spike

Video analysis (MangoHud overlay, 1280×720 @ 30 fps capture) showed spike
clusters at draw-distance changes (329–338 ms maximum frames, sustained ~10 fps
during one expansion). Attribution isolated the cost to per-frame priority
re-sort of the pending queue via `sort_custom`, recomputing priorities for every
comparison (up to 96 ms/frame on Huge/Very High). Water sorting measured
negligible and was left unchanged.

After the bucket-sort fix (`_ordered_by_priority`), the Huge/Very High
transition moved from p95 ~165 ms with 42 frames over 33 ms to p95 ~19–23 ms
with 0–1 frames over 33 ms; `terrain_queue_sort` worst fell from ~95.7 ms to
~0.96 ms. `set_draw_distance` itself measures ~0.6–2 ms.

### Extended graphical benchmarks

Windowed harness (`godot/tests/bench_streaming_round3_frames.gd`) covered walk,
sprint, fly, idle, villagers off-screen, teleport, transition and soak scenarios
at 60–180 s on Medium/Medium, Large/Medium, Large/Very High, Huge/Medium and
Huge/Very High. Headline: no uncontrolled memory or queue growth; pending
queues drain to zero; static memory stabilizes at ~191–291 MiB by world size and
VRAM at 35–97 MiB; revisits release and rebuild.

### Remaining outliers

Frames of 33–96 ms occur equally in the idle scenario with no streaming work,
physics at or below ~10 ms and GDScript under 1 ms. These are attributed to
environmental/engine activity, not streaming, and are documented as unresolved
rather than explained.

### Collision and lifecycle verification

Continuous traversal, rapid movement, developer flight, teleportation, villagers
outside the draw distance, terrain edits with pending jobs, water updates during
load/release, harvesting with geometry pending, draw-distance changes with
workers active, and save/load during streaming were exercised. No player or
villager fell through missing collision; outdated worker results could not
overwrite newer terrain state; released chunks were not resurrected; collision-only
chunks allocated no visual resources; pending work drained on teardown; no
deadlock or uncontrolled queue growth was observed.

### Memory and resource lifecycle

Sustained traversal and revisits stabilized; repeated world creation/teardown
released resources. No leak was classified beyond normal caching and allocator
behaviour and the intentionally resident authoritative voxel data.

### Regression result

Complete suite: 3159 checks, 0 failures. Focused Round 3 runner: 35 checks,
0 failures. Import passes.

### Recommendation

No further parameter tuning is justified by the measurements. Keep the two-worker
default and the existing budgets. The branch is considered merge-ready subject
to the developer's final manual verification.

## Round 1 graphical foundation (measured)

Reference host: Intel i5-4590, GTX 750 Ti 2 GB, 12 GB RAM, Linux, Godot 4.7.2
Compatibility renderer. CPU-side costs were measured headlessly, so they are
processing costs rather than frame intervals:

```text
godot --headless --path godot --script res://tests/bench_graphics_round1.gd
```

Conditions: seed 2026, 4 x 4 chunks (Medium world), Medium graphics preset,
three runs each.

| Measurement | Before (16 px atlas) | After (64 px atlas) |
| --- | ---: | ---: |
| Terrain mesh build, 16 chunks | 202.5 / 201.1 / 211.5 ms | 201.1 / 207.6 / 213.2 ms |
| Per-chunk mesh build | 12.57 - 13.22 ms | 12.57 - 13.33 ms |
| Visible faces | 18 638 | 18 638 |
| Collision vertices | 111 828 | 111 828 |
| Atlas build, one time per process | 1.2 ms | 76.9 / 79.4 / 82.2 ms |
| Atlas memory before mipmaps | 64 KiB | 1024 KiB |
| Atlas memory with mip chain | 85 KiB | 1365 KiB |

The mesher cost and geometry volume are unchanged: the same faces, vertices and
collision triangles are produced, and the extra work is confined to the one-time
atlas paint and the larger texture. Terrain draw calls, materials, chunk meshes,
collision shapes and vegetation batching are untouched, so steady-state
rendering should be limited to the texture sampling cost of a 64 px tile set.
The Low preset builds the legacy atlas in 1.2 ms and rebinds it.

Not measured: FPS, frametime percentiles, frames over 33.3 ms, GPU VRAM and draw
call counts. Those need a windowed run on the reference hardware, which this
headless environment cannot provide; see the Round 1 report limitations.
