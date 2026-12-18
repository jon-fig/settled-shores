# NPC Survival and Animations — Branch Changelog

Branch: `feature/npc-survival-and-animations`.
Sources:

- `npc-survival.md` (archived locally in logs/undated/npc-survival.md): no branch/date is stated;
  matched to this branch through commit subjects `1f55874` and `728c43b` in Git
  and their position before the resource-search starting commit `7103885`.
- `npc-resource-search.md` (archived locally in logs/2026-12-10/npc-resource-search.md): explicit branch
  and date, 2026-12-10.
- `npc-navigation.md` (archived locally in logs/undated/npc-navigation.md): explicit branch, but no
  milestone dates. Its phases remain **Undated**, ordered by recorded ancestry.

All verification and benchmarks are historical. This backfill runs no tests.

## Undated — Hungry gardeners and authoritative action presentation

- `1f55874 fix(npc): allow hungry gardeners to harvest mature crops; observe flowing water`:
  remove the meal-inventory requirement for mature-crop harvesting in
  `VillageController`; recognize flowing water in LLM resource observations.
  At this stage hungry gardeners still defer tilling, planting, and watering.
- `728c43b feat(npc): align action presentation with authoritative task states`:
  show bucket filling as water work and active eating/drinking as their own
  visual activities through `VillagerTasks.visual_activity()`.
- Preserve procedural `VillagerModel` animation and interruption cleanup;
  gestures never consume items or complete tasks. No rig or external animation
  system was introduced. The source reports 4,530 passing checks but no new
  windowed animation verification.

## 2026-12-10 — Resource-search diagnostics and budget investigation

- Start at `7103885`. Add optional `budgets` injection and work counters to
  `scripts/npc/resource_search.gd`; retain the production defaults. This work
  is later checkpointed as `9dc659a` before Phase 1.
- Establish that 256-node probes produce 35 false negatives in 384 matched
  cases; fixed 1,024-node probes remove all observed false negatives. Multiple
  synchronous probes in one tick cause large stalls, so raising a budget alone
  is insufficient. A wider search radius adds cost without solving the core
  route-scheduling problem.
- Diagnose controller retry churn, truncated flood versus genuinely missing
  interaction positions, and omitted modern-food/structured-failure fields in
  LLM context. These are findings and future scope at this milestone, not
  implemented memory, observation, or budget-default changes.
- Retain the distinction between flowing-water drinking and full-source-only
  bucket collection. Longer survival is not established by the short runs.

## Undated — Phase 1: resumable navigation and adaptive discovery

- `9dc659a`: checkpoint configurable resource-search budgets and diagnostics.
- `587443d`: introduce `NavigationSearch` and a world-owned
  `NavigationScheduler`; the synchronous compatibility wrapper uses the same
  resumable A* core and movement graph.
- `981f6a9`: schedule adaptive resource/movement searches and reuse validated
  routes. Continue the same frontier from 512→1,024 A* nodes and 900→1,800 flood
  cells; share eight candidate probes across stages and retain radius 32.
- Bound aggregate work to 16 units per rendered frame, with a 2.5 ms
  supplemental ceiling and 32 admitted requests. Add cancellation, world/edit
  invalidation, weak-owner cleanup, and explicit failure facts.
- `01fb3c4`: add navigation coverage and `nav_stats`/`npc_info` diagnostics.
- `2b5f8bb`: preserve first-come bed reservations during queued approaches;
  migrate live waits to asynchronous routes. Farms, beds, ordinary movement,
  and wandering use the shared scheduling path where practical.
- `a12697a`: document the architecture. Primary files are
  `scripts/npc/{navigation_search,navigation_scheduler,navigation_policy,
  resource_search,voxel_navigation,villager,villager_tasks,villager_rest}.gd`
  and world scheduler integration.
- Key result: zero false negatives in the matched 384-case adaptive matrix
  versus 35 originally. Windowed scheduled navigation measured about 3 ms
  maximum per frame versus 126.7 ms unscheduled, trading completion latency
  for smoother frames. The time ceiling is a target, not a hard guarantee.
- Recorded full suite: **4,579 checks, 0 failures**. Multi-day sustainability
  and persistent resource knowledge were deferred.

## Undated — Phase 2: memory, settlement knowledge, and recovery

- Phase 2 is subsequently identified as commit `4e97ed9`.
- Add bounded personal `ResourceMemory`, settlement-owned `SettlementKnowledge`,
  transient `FailureMemory`, and shared `ResourceKinds` categories. Validate
  remembered candidates through the scheduled authoritative route/interaction
  path before ordinary discovery, with at most four remembered attempts.
- Add preventive need selection, weighted navigation priorities, and compact
  LLM resource knowledge and structured task outcomes.
- Classify authoritative log-yielding blocks, including `NATURAL_TRUNK`, as
  wood; remove communal knowledge for settlements absent after save loading.
  Keep route failure separate from confirmed resource depletion.
- Recorded full suite: **4,635 checks, 0 failures**. The short natural survival
  run was capped at 0.6 days, so it is not a completed survival comparison.

## Undated — Phase 3A: metrics and classification coverage

- `0bd3b6b feat(npc): add phase 3 verification metrics` (identified as the next
  phase's base). Add bounded scalar counters for personal/shared attempts,
  validation, remembered routes/interactions, fallbacks, and avoided discovery.
- Give all authoritative item-yielding harvest rules a shared material category
  and observation label; preserve yields, navigation, and survival constants.
- Extend the local benchmark runner with correctly sized wall-time ceilings,
  task events, needs/activity sampling, settlement and memory metrics.
- Complete four matched one-day runs. Personal memory avoids repeat discovery;
  second-member communal use and post-reload interaction still require later
  fixtures. Recorded full suite: **4,689 checks, 0 failures**.

## Undated — Phase 3B: terminal task outcomes and bounded memory reconsideration

- `faff582321f37e1450e343414f91473bc91fb39d`
  (`fix(npc): stabilize resource memory and survival task recovery`).
- Emit terminal cancellation when urgent needs replace maintenance rest,
  preserve the separate rest result as `interrupted`, and guard the restored
  task dictionary during replacement.
- Reconsider unavailable remembered entries after a bounded 240 simulated
  minutes. Preserve active targets, pending navigation, and timed interactions.
- Verify repeated personal refill, another settlement member's shared refill,
  post-reload communal use, resource removal, priority service, and mocked LLM
  failure recovery through the real executor.
- Correct benchmark task-ID accounting and activity denominators. Experimental
  larger flood budgets did not resolve real occluded targets; none was adopted.
- Recorded full suite: **4,710 checks, 0 failures**. Three-day controlled and
  Temperate runs still deplete needs; successful memory fixtures do not prove
  settlement sustainability.

## Undated — Phase 3C: home arrival and hungry crop maintenance

- `d2b56d0 fix(npc): stabilize home returns and crop upkeep` (confirmed in Git).
- Prevent no-op home returns and immediate wandering after arrival; use a shared
  two-cell arrival radius around the hearth stand and replan only when farther
  away. Retain useful village work while suppressing the wandering fallback.
- Allow hungry gardeners to harvest, water growing crops, and refill buckets;
  defer new tilling/planting until food is available. Add stale-memory counters
  separating removed, changed, and player-placed targets.
- Verify a legitimate ten-task crop fixture through two harvests and shared
  memory/save-reload behavior. Exact failed stone approaches were occluded by
  loose stone above the target; interaction and navigation rules stay intact.
- Key controlled result: completed home returns fall 151→20 and failed returns
  9→0, while crop maintenance resumes. The natural three-day Temperate run has
  fewer failures but still includes a villager at zero hydration with depleted
  food; the controlled group still runs out of food.
- Recorded full suite: **4,720 checks, 0 failures**. Renderer/ObjectDB/RID
  shutdown warnings remain distinct from passing assertions. This milestone
  stabilizes task execution without claiming sustainable autonomous survival.
