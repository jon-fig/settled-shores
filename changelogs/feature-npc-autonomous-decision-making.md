# NPC Autonomous Decision-Making — Branch Changelog

This branch changelog originally began at checkpoint `beef917`. Earlier
milestones are now backfilled below in recorded implementation order; the
checkpoint and subsequent entries are retained. Branch:
`feature/npc-autonomous-decision-making`.

Sources:

- `npc-food-behavior.md` (archived locally in logs/2026-12-16/npc-food-behavior.md): explicitly names
  the branch and update date 2026-12-16. Later rounds have no individual dates
  and are grouped under that archive rather than assigned invented dates.
- `30-days-npc.md` (archived locally in logs/2026-12-18/30-days-npc.md): dated archive folder
  2026-12-18, but no branch or report date in the text. Attribution follows the
  existing `beef917` checkpoint and its matching death/water/food campaign
  changes and Temperate result; the Git history confirms this branch lineage.

All benchmark/test results are historical. Repeated setup prose, intermediate
trial tables, reverted experiments, and provisional handoff claims are not
promoted to completed features.

## 2026-12-16 archive — Round 1: food and farm objective continuity

- `6c96dc0 Improve villager food and farm task continuity`: retain transient
  food/water/farm objectives, prefer mature crops for urgent hunger, retain
  the farm target through bucket refills, and protect critical ongoing work.
- `d683cf0 feat(npc): improve food and farm objective continuity`: rank mature
  plots ahead of dry/growing crops and empty plots while honoring a retained
  target. Correct food-knowledge retry signatures to use the actual memory
  categories, and forage a remembered edible source before blind discovery.
- Align refill stand selection with the authoritative bounded water scan and
  route to an alternative cardinal stand when necessary. Key files:
  `scripts/npc/villager_farming.gd`, `scripts/npc/villager_tasks.gd`, and focused
  survival coverage.
- Controlled traces prove harvest→eat execution and remembered-carrot recovery,
  but plots become empty after late harvests; these changes alone do not solve
  seed availability or sustained food production.
- `757be68 feat(audio): swap eating sfx` is the owner's intervening commit on
  this branch. It was preserved and is separate from the NPC behavior work.

## 2026-12-16 archive — Separate crop seeds and permanent campfire cooking

- Add `carrot_seeds`, `potato_seeds`, and `tomato_seeds`; edible produce no
  longer doubles as planting stock. Keep legacy `tomato_seed` plantable.
  Cultivated harvests retain three food units and return one seed plus a
  deterministic cell/world-seed-based chance of a second; wild crops yield
  food and at least one matching seed. Reuse existing seed artwork.
- Update item/crop/harvest mappings, planting prerequisites, inventory and NPC
  farming, LLM descriptions, and controlled starting seed stock. The seed-split
  comparison therefore includes a fixture-stock change, not behavior alone.
- Give campfires permanent fuel-free ignition while retaining furnace, hearth,
  and torch fuel rules. Block pickup while lit; water-bucket extinguishing
  returns an empty bucket atomically, enabling pickup and later relighting.
- Add deterministic nearby-station discovery, remembered interaction cells,
  bounded builder campfire craft/place work, and cooking candidates ahead of
  raw eating above critical reserves. Critical villagers can still eat raw
  food. Cooking waits for output and collects via `ProcessingStation.auto_service`.
- The focused baked-potato fixture completes placement, cooking, and eating.
  Matched three-day controlled runs record no autonomous campfire placement or
  cooking, so population-level cooking benefits are not demonstrated there.
- Areas touched: item/crop/harvest data and presentation, fire/station processing,
  player campfire interactions, `VillageController`, `VillagerTasks`, farming,
  and focused survival checks. No separate seed/campfire commit hash is stated
  by this portion of the archive.

## 2026-12-16 archive — Round 2A: tiered nutrition

- `860afbd feat(survival): rebalance tiered food satiety and hydration values`.
- Change `SurvivalBalance.NUTRITION` and its expected-value tests; retain
  restoration durations, survival drains, crop growth, navigation, generation,
  fixture stock, and decision logic for this isolation round.
- Satiety/hydration become: berries 8/5; wheat 6/0; tomato 14/10; carrot 18/4;
  potato 20/2; coconut 24/28; baked potato 34/2; bread 42/0;
  vegetable soup 48/25; hearty vegetable stew 75/30. Water stays 0/30.
- Key matched three-day result: below-urgent time falls 2,880.12→20.04
  villager-minutes, failed eats 60→17, and failed drinks 22→10, with balanced
  task accounting. Repeated discovery and empty plots remain follow-up work.

## 2026-12-16 archive — Round 2B: area-scoped search suppression and replanting

- `a296d35867ffa1244331f78d5fa1c5e7f73e5458`
  (`feat(npc): add need-search retry suppression and farm replant continuity`).
- Scope failed need discovery to a stable 96-tile area and center-anchored
  knowledge signature. Back off conclusive food absence for 720 simulated
  minutes and budget-exhausted water discovery for 480; new knowledge or stock,
  crop maturity, significant relocation, and expiry allow reconsideration.
- Prioritize empty settlement plots when seeds are carried and preserve cooking
  output collection and lit-campfire pickup guards.
- Key matched result: failed eats 17→5, failed drinks 10→6, and below-urgent
  time 20.04→0 villager-minutes. All three finish above 40 satiety/10 hydration;
  all three plots are planted and task accounting balances.
- Recorded final full suite: **4,821 checks, 0 failures**. This is a three-day
  controlled milestone, not evidence of indefinite natural-world survival.

## 2026-12-16 archive — Round 3: recording, utility crafting, and LLM trading

- `7590cb43961fd11c5fa24d815aab042538827b94`
  (`feat(npc): add timestamped activity logger, utility crafting, and LLM trading`).
- Add opt-in `--activity-log <path>` with incremental JSONL flushes and
  millisecond elapsed time, UTC ISO time, sim day/minute, actor/controller,
  event type, exact text, and metadata. Logging also works with deterministic
  villagers and requires no model/API key.
- Record feed/dialogue, decision summaries, task outcomes, urgent alerts, and
  craft/cook/harvest/trade milestones through the existing event pipeline.
- Expose torch, wooden bowl, empty bucket, and campfire recipes through shared
  authoritative NPC crafting. Add LLM-only `give_item` gifts/atomic barter,
  approach/proximity checks, capacity validation, and activity announcements;
  deterministic villagers can receive but do not initiate unsolicited trades.
- Main areas: `scripts/social/activity_event_logger.gd`, Main/event integration,
  LLM prompts/validation, NPC crafting/task execution, and survival/LLM checks.
- Recorded focused survival **403/403**, LLM **194/194**; live provider quality
  is not established by the mock-only checks.


## `beef917` — Survival checkpoint

`feat(survival): add real death, npc state log, water backoff, and food balance`

- Add lethal dehydration, accelerated hydration drain at zero satiety, player
  needs freezing, and creative-mode needs freezing.
- Add villager collapse, persistent bodies, death loot, player death overlay,
  critical need warnings, and the opt-in `--npc-state-log` JSONL recorder.
- Improve long-approach task handling, water target validation, vertical water
  scanning, and source backoff after blocked approaches.
- Preserve the wheat-seed fallback, restored tall-grass seed availability, and
  eight-food berry yield from the survival campaign.
- The checkpoint includes the passing Temperate Attempt 4: all three villagers
  survived 30 days and finished above the campaign's food and water thresholds.


### 2026-12-18 archive — Death, approach fixes, and natural survival campaign

- Real death supersedes the earlier benchmark-only simultaneous `0/0` rule:
  hydration reaching zero is lethal; zero satiety accelerates hydration drain
  1.5×. Dead villagers stop work, collapse with closed eyes, leave bodies for
  360 simulated minutes, drop inventory, and emit death events. Player death
  offers Main Menu return rather than automatic reload.
- `--npc-state-log` adds one compact, flushed JSONL snapshot stream containing
  needs, alive/controller state, position, task, and inventory. The local runner
  uses real death state and stops a full wipe early.
- Align supported runner speeds with gameplay `world.sim_speed=16` and
  `Engine.time_scale=1`. Replace fixed 90-second approach allowances with
  bounded route-based extensions up to 360 seconds for gather/drink/move;
  back off a timed-out remembered water source for 120 simulated minutes.
- Widen the bounded water pre-scan from ±2 to ±4 around the eye so valid
  lower sources reach the authoritative range/raycast check. Later extend the
  120-minute source backoff to blocked/invalidated water approaches and retire
  the stale personal source. Do not relax reach or navigation budgets.
- Make first unseeded farming prefer wheat while still using carried seeds.
  Raise berry yield to eight; increase round-5 meadow allowance to 0.30 and
  berry/shrub cutoffs to 0.65/0.72. Final crop/flower cutoffs 0.88/0.90 restore
  a 10% tall-grass band for seed discovery. Permit desert sand food vegetation
  and increase its vegetation factor 0.15→0.60.
- Extend local benchmark outputs with deaths, inventory/state, crop/craft
  outcomes, and viable-food Day-25 early stopping. Count open task IDs,
  including suspended work, to reconcile task outcomes; an earlier 25-day run
  still had an unresolved activity-time denominator discrepancy.
- Final serial Temperate result: three survivors at Day 30, ending
  satiety/hydration Ada **47.44/67.84**, Milo **59.97/75.45**, Tess **43.97/75.66**;
  **360/19 completed/failed eats**, **99/0 drinks**, **26 wheat harvests**,
  **26 wheat seeds** remaining, and balanced task accounting. Wall duration
  was **1,589.97 s** at world speed 16. There were no task timeouts, but no
  campfire placement/cooking; success here relies on wild food and farming.
- Highland reaches the Day-25 stall stop with all three alive but zero satiety.
  Arid's best serial attempt leaves one survivor at zero satiety; its final
  attempt wipes from blocked water approaches. Neither preset passes. These
  presets were not rerun on the final Temperate tuning, so cross-preset
  sustainability is unproven. Interrupted parallel runs are excluded from
  clean benchmark claims; exit 143 alone does not establish CPU causation.
- The final campaign records **440 focused survival checks, 0 failures**.
  These changes were local during the archive and later captured in `beef917`;
  benchmark scripts/output were not implementation commit contents.

## Inventory drops and hearth icon — Completed commits

The work previously described as uncommitted was organized into these commits:

- `fe60749` — `fix(ui): map hearth icon to existing atlas artwork`:
  remove the extra atlas entry that mapped the hearth onto a transparent cell;
  check hearth, campfire, and furnace icon content.
- `effba48` — `feat(inventory): add safe single-item and stack drops for players`:
  add inventory **Drop 1** and **Drop stack** buttons and a shared bounded world
  drop transaction that preserves items on failure and torch burn-time metadata.
- `77ba58e` — `feat(llm): add validated item dropping with activity logging`:
  expose `drop_item` to LLM villagers, reject deterministic initiation, validate
  inventory counts at execution, and record drops through activity/state logs.

Verification for this group: headless import passed; focused survival
**455 checks, 0 failures**; LLM **211 checks, 0 failures**; diff check passed.
The survival harness reported five ObjectDB instances leaked at teardown.
Graphical layout and appearance were not manually verified.

## Changelog and local log conventions

- Track commit-level technical history in this branch changelog.
- Ignore the repository-root `logs/` directory; use dated subfolders such as
  `logs/2026-12-18/` for new simulation outputs, JSONL traces, and investigations.
- Add the conventions to `AGENTS.md`. Existing `agents/` files remain in place.
- This update changes documentation and ignore rules only. Prior test results
  above are historical; no gameplay changes or new test runs are included.

## Archive location update — Documentation backfill

- The earlier local-log convention entry above records the original root
  `logs/` setup. Raw archives now live under gitignored `changelogs/logs/`;
  use dated subfolders there for new investigation logs and simulation outputs.
- Backfill the archived audio, graphics, rebranding, and NPC survival/navigation
  milestones into separate branch changelogs; retain the two local source references above
  for the autonomous-decision history.
- The dated-folder labels identify archive provenance where no date appears in
  the source text. No tests, simulations, or gameplay changes were made for
  this documentation-only backfill.

## 2026-12-18 — Move the Godot project into `godot/`

- Move all 617 tracked project files with `git mv`: runtime `assets/`, `scenes/`,
  `scripts/`, `tests/`, `project.godot`, `icon.svg`, and its import sidecar now
  live under `godot/`. Preserve script UIDs and import sidecars. Move the
  ignored `.godot/` cache on disk to `godot/.godot/`.
- Keep existing `res://` resource paths unchanged. The moved runtime, scenes,
  assets, and test logic are unchanged; only test-header launch examples use
  the new repository-root command form.
- Update CI, README, contributor/agent guidance, and development guides to use
  `godot --path godot` and the new filesystem paths. Repository-root `art/`,
  `docs/`, `cli/`, `agents/`, and `changelogs/` remain outside the project.
- Update the Python bridge client's token lookup to
  `godot/.godot/dev_bridge_token` and anchor the audio generator at
  `godot/assets/audio/` relative to the repository. Update ignore rules for
  the moved cache and diagnostic screenshots.
- Document external investigation scripts using `--script ../agents/...`
  rather than `res://agents/...`, with outputs outside the resource root.
  No local `agents/search_investigation/survival_run.gd` was present to update;
  its external launch pattern was documented rather than exercised.
- Verification: `godot --headless --path godot --import` exited 0 with no
  broken resource/script errors. `godot --headless --path godot --script
  res://tests/run_llm.gd` exited 0 with **211 checks, 0 failures**, including
  scene-level mock integration. Godot reported four ObjectDB instances and two
  resources still in use at shutdown after the passing summary. No long
  regression suite or simulation ran. `git diff --check` passed.
- Local archive files under `changelogs/logs/` and `report.md` remain unchanged
  and excluded from the commit. Historical changelog paths above describe the
  layout at their original milestones.
