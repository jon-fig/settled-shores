# NPC navigation

Navigation reads authoritative voxel data, including water and structure
footprints. Rendering and collision residency never define the movement graph.
`VoxelNavigation.neighbours()` remains the shared graph for A*, resource floods,
and route validation.

## Search core

`VoxelNavigation.start_search(world, start, goal, nodes)` returns a
`NavigationSearch`. `advance(expansions)` preserves the binary heap, scores,
parents, closed cells and walkability cache between calls. Status is `searching`,
`found`, `unreachable`, `budget_exhausted`, `invalid`, `invalidated` or `cancelled`.
A budget-exhausted context can resume with `extend_allowance(nodes)`. The boundary
node's neighbours are expanded before suspension, so continuation does not lose
that frontier or repeat completed expansions. Heap ordering, weighted water
costs, Manhattan heuristic, snapping and cardinal movement rules are preserved.

`find_path()` is the synchronous compatibility wrapper over this same core.
Production NPC routes use queued searches. Remaining synchronous callers are
`WorldDiagnostics`, detached/data-only villager fixtures, and the explicit
`WanderController.has_safe_return()` diagnostic helper. Live wandering queues
its reverse-route check. Snapping and validating a returned route after a world
revision change remain synchronous, bounded operations. An unchanged revision
and matching actor start let a validated result be reused directly.

## Shared scheduler

Each world owns one `NavigationScheduler`, advanced from `VoxelWorld._process`.
The process-frame identifier prevents duplicate advancement; extra physics ticks
and simulation speeds 1/2/4/8/16 do not grant additional work. Explicit simulation
pause suspends it without accumulating debt. NPC task submission and polling
remain in simulation ticks.

`NavigationPolicy` defines a 16-unit aggregate frame allowance, one-unit round
robin quantum, 2,500 microsecond supplemental ceiling, and 32 admitted requests.
One A* unit expands at most one node. Resource discovery also participates: a
unit scans one bounded-height column or expands one flood cell. The ceiling is
checked between units, so it is a tuning target, not a hard frame-time guarantee.
Diagnostics report work units separately from resource-specific A* expansions.

The scheduler uses weighted round robin: urgent survival requests receive up
to four work units per turn, preventive requests two, and ordinary and idle
requests one each. Every queued request receives a turn; aging promotes a
waiting request one class after each eight frames, preventing indefinite
starvation. The task-selection layer adds gating without rejecting explicit
submissions: a need latched by survival thresholds suspends non-essential
active work, and a locally failed resource is deprioritized for the same
locality only while its failure cooldown is active.
Owners are weakly referenced. Cancellation removes queued work; actor teardown,
world clear, load and menu teardown cancel transient requests. Completed A*
frontiers and caches are released. Queues and frontiers are never serialized.

`move_to_cell()` in a live scene acknowledges an accepted request, which may
still be pending. `navigation_pending()` distinguishes waiting from walking;
`is_walking()` includes pending travel so executors do not finish prematurely.
The actor publishes route failure through its existing blocked state/signal.
Task active-time deadlines exclude bounded navigation waits, so accelerated
simulation cannot exhaust a task's deadline merely by polling the same queue.
Needs and the world clock continue advancing normally.

## Adaptive resource discovery

Default allowances are 512 A* nodes, eight total candidate probes, 900 flood
cells and radius 32. A truncated probe resumes up to 1,024 nodes. An unfinished
flood can continue to 1,800 cells when absence has not already been established.
The flood retains its frontier up to that final ceiling from the beginning.
There are at most 8,192 A* expansions, 1,800 visited flood cells and 4,225 surface
columns in a default search. Search-local candidate/column sets are bounded by
those limits and the world's fixed height. Ordinary search discovery records
locations in the Phase 2 memory (see [Resource memory](#resource-memory)).

The original outward spiral and deterministic interaction ordering are retained.
Equivalent stand destinations are deduplicated. Each resource gets one approach
probe; alternative untested stands remain explicitly unresolved in diagnostics.
A failed first approach does not establish that all other approaches are
unreachable. This conservative policy retains the original matrix's successful
candidate selection without adding a costly global sort.

A bounded presence scan down each surface column proves actual absence,
including for stone, without treating a truncated flood as exhaustive. It does
not expose buried resources as harvestable. The surface discovery and flood
still require existing eligibility, reach and interaction rules. Buckets require
full sources; drinking and flask refilling accept eligible flowing water.

Budget overrides remain available through the third `ResourceSearch` constructor
argument. Explicit `probe_nodes` or `limit` disables automatic extension for that
budget unless `extended_nodes` or `extended_flood` is also supplied. Radius and
candidate overrides support the investigation harness. Live tasks attach the
search with `schedule_with(world.navigation, actor)`; direct diagnostic `step()`
calls advance up to 128 work units and are not the live frame scheduling path.

Successful probes return their route. Successful floods reconstruct a route
from flood parents. The executor reuses it only with a compatible actor position
and world revision, validating all edges again if the revision changed.

## Resource memory

`ResourceMemory` (`godot/scripts/npc/resource_memory.gd`) is a bounded, per-villager
memory of useful resource locations. Entries are keyed by cell, so a repeated
discovery updates the existing entry in place. Bounds are 64 total entries and
10 per category; eviction prefers unavailable, failure-prone and older
entries. Candidates are distance-bounded and ordered by usefulness: available
entries score above unavailable ones, then distance, then failure counts.
Unavailable entries are temporarily omitted for 240 simulation minutes after
their last unavailability check, then become candidates again so regrowth or a
world change can be discovered without repeating stale checks on every task.

Every use revalidates the live voxel data: the block must still match the
category, placed (built) cells are never targets, and the remembered
interaction position is only a hint — a fresh walkable stand is derived when
the stored stand no longer qualifies. Stale or vanished targets invalidate the
memory entry (personal and settlement) and count as one task retry before
discovery runs again. A route or stand failure keeps the entry (failure count
grows) instead of blacklisting the location; budget exhaustion is recorded
inconclusive and never marks absence.

Memory-assisted tasks flow through the same approach/work pipeline as
search-found work. Memory discovery is gated: it does not run when the task
already has a valid target, when navigation is underway, when a search is
pending, or when a timed interaction is in progress. Exhausted memory simply
falls back to ordinary `ResourceSearch` on the next tick.

## Shared settlement knowledge

`SettlementKnowledge` (`godot/scripts/settlement/settlement_knowledge.gd`) owns
bounded `ResourceMemory` directories per settlement, addressed by the
authoritative settlement identity from the `SettlementRegistry`. Membership is
never copied: a villager asks for its current home settlement on each search,
so leaving removes access immediately and joining grants access to the existing
directory. Individual navigation failure (`mark_failure`) is not shared as a
negative fact; only depletion (`mark_unavailable`) or a successful harvest
updates communal availability. Settlement removal erases its directory, and
world clear/reload starts empty. Save data carries the directories as optional
rows.

## Failure memory

`FailureMemory` (`godot/scripts/npc/failure_memory.gd`) scopes cooldowns to
action + resource + a 16-block locality bucket, so a failed objective near one
area does not disable the same objective across the island. Cooldowns grow with
consecutive failures under unchanged circumstances
(`base * 2^(count-1)`, capped at 720 minutes) and reset on success, `clear()` or
new relevant knowledge. Budget-exhausted searches are inconclusive: they get
a shorter cooldown and never mark the resource absent. `CANCELLED` is never a
failure. Records are transient and are not serialized.

## Failure and invalidation

`RESOURCE_NOT_FOUND` requires proven absence in the defined discovery scope.
`NO_VALID_INTERACTION_POSITION` and `RESOURCE_UNREACHABLE` require complete
relevant discovery and route/stand exploration. Unfinished flood exploration,
unattempted alternatives or truncated probes yield `SEARCH_BUDGET_EXHAUSTED`.
Cancellation and world invalidation have separate codes.

Diagnostics preserve existing fields and add stage, expanded nodes, independent
surface/flood completion, unresolved/unreachable paths, unattempted stands and
elapsed search time. Elapsed time includes scheduling delay and is not CPU cost.
`nav_stats` shows queue size, peak queue size, recent work and CPU time, and
cancellation/invalidation counts. `npc_info ID` includes current search details.

A* subscribes to authoritative block changes intersecting its explored/start/goal
bounds, including neighbour, headroom and drop margins. Resource searches watch
scanned columns and explored flood bounds. Unrelated distant edits leave searches
intact. This intentionally conservative invalidation may discard useful progress
when nearby water or terrain changes; it never continues with stale walkability.
World epochs invalidate detached searches across clear/load. Active movement
retains the existing route invalidation and bounded replanning/watchdog rules.

## Integration and verification

Beds retain their 24-block discovery radius and 16 approach-probe ceiling, with
512→1,024-node queued approaches. A chosen bed is reserved immediately (so
racing requesters keep the original first-come semantics) and released if its
queued route fails.
Farming uses an explicit 512→1,024-node approach policy. Home, settlement,
furnace, campfire, ordinary movement and replanning retain the 1,500-node limit.
Alternative bed, farm and station approaches survive asynchronous rejection.
Deterministic and mock LLM controllers continue using the same task executor.

Run `godot --headless --path godot --script res://tests/run_navigation_phase1.gd`
for focused navigation, survival, farming and water checks. The full suite also
runs live movement, bed, farm, water, structure, save/load and mock LLM checks.
Investigation and matched benchmark harnesses/data remain local under
`agents/search_investigation/`; Phase 1 measurements and reproduction commands
are recorded in the ignored root `report.md`.
