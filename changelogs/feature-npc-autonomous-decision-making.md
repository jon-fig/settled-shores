# NPC Autonomous Decision-Making — Branch Changelog

This branch changelog begins at checkpoint `beef917`. Earlier branch history
remains available in Git. Commit references below identify the completed changes.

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
