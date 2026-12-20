# Agriculture and Weather — Branch Changelog

Branch `feature/agriculture-and-weather` · Checkpointed 2026-12-19

## Weather, ambience and farmland — `da48ff5`

- Schedule rain by biome and simulated minutes. Advance weather on calendar jumps and save the rain state and timers. The dev console accepts `rain`, `rain on` and `rain off`.
- Add camera-local rain particles, overcast sky and fog, and generated rain and lake ambience loops. Headless sessions skip rain particles.
- Restore 30 moisture units per farm tick on eligible soil during rain. Villagers skip routine watering while rain is active.

## Melons, ferns and villager foraging — `5f467a3`

- Add melon block 49, rind and stripe atlas tiles, farm growth visuals, item icons and held-item support. Farmers plant melon seeds and harvest three slices and one to two seeds. Wild melons take eight seconds to break and yield three to five slices with a 50% seed chance.
- Generator v15 adds clusters of up to two melons, with base chances of 1.2% in tropical and 0.1% in temperate before vegetation scaling. Arid excludes them. World edits and farm save validation distinguish wild melons from crops on farmland.
- Lower the berry allocation factor from 0.65 to 0.58 and yield from eight to four. Increase the fern scatter cutoff from 0.30 to 0.55 times vegetation, extend eligible tropical habitat and enlarge the fern mesh to seven fronds. Ferns can drop wheat seed and apples.
- Add apples (10 satiety) and melon slices (16 satiety and 12 hydration). Extend resource knowledge, LLM observations and prompts, and the consumables dev command for the new foods.
- Hungry villagers with no meal or remembered source check berries, melon, apple, carrot, potato and tomato in order before applying area backoff. Wild searches skip melons on farmland.

## Verification

The implementation pass recorded 562 focused survival checks and 211 LLM checks with zero failures. Godot import and whitespace checks passed. Windowed appearance and audio playback remain unverified.

## Melon harvest timing — `850d69f`

- Reduced bare-hand melon break time from eight seconds to five and updated the survival check.

## Inland ferns, leaf shrubs and harvest tuning — `4fc8c25`

- Generator v16 also rolls for sparse inland ferns on suitable plains, forest and wetland ground. Reeds still require a bank. Earlier generator versions retain their original placement. On medium Temperate seed 3297930436 the natural fern count rose from zero to 45.
- Generator v17 turns 35% of eligible shrub placements in plains, temperate forest and wetlands into harvestable leaf blocks. On the same seed the leaf count rose from zero to four. Windowed captures confirmed both a fern and a leaf block.
- Breaking leaves gives a 0.5% bonus apple chance. Fern harvest time increased from 0.2 to 0.6 seconds and wheat seed chance fell from 60% to 50%. The fern's bonus apple chance is 15%.

## Final agriculture, weather and survival wrap-up — 2026-12-19

### Parts 1–3

- Part 1 audited farmland moisture, crop growth, irrigation and watering, NPC farming choices, world-generation vegetation, item/block registration, save handling, and the existing audio/sky/day-night hooks. Rain was integrated through simulated-time weather state, with rain-aware farm watering and audiovisual feedback; headless sessions omit the particle effect.
- Part 2 added wild-food discovery for deterministic villagers and tuned biome vegetation and food availability. NPCs can find and gather berries, coconuts, melons, apples, ferns and wild crops; food searches exclude farm-grown melon blocks. Ferns and leaf shrubs were made visible in-world and harvestable, with leaves receiving a 0.5% apple drop chance.
- Part 3 and the overnight campaign finalized the following balance and behavior values: generator v18 lowers Tropical melon cluster chance from 0.012 to **0.004** (maximum two blocks); Temperate berry allocation is **0.54**; Highland berry allocation v20 is **2.20**. Arid NPC food fallback includes coconuts. A finite-world bounds guard returns villagers to a last safe position and cancels stale tasks. Task timeout pausing now applies only while a real rest task is sleeping or grounded. Water stand selection searches walkable interaction stands within the existing **3-cell** refill radius. Empty-handed food discovery begins at **45 satiety**.

### Overnight verification findings

- **Highland:** 20-day Attempt 4 passed with all three villagers alive and above the final satiety/hydration thresholds.
- **Temperate:** 20-day Attempt 3 at berry allocation 0.54 passed. Attempt 4 at 0.48 did not, so 0.54 remains the recorded passing setting.
- **Arid:** results remain inconsistent. Iteration 13 kept all three alive and had no failed drink tasks, but Ada ended at 16.32 satiety, below target. Iteration 14 had Tess die of dehydration on Day 12 and Milo finish at zero satiety. Wider water stand selection reduced repeated terminal invalidations, but reliable long-term food and water access is not established.
- **Open follow-ups:** Arid survival consistency and Tropical 20-day verification remain untested or unresolved. The overnight campaign paused after Arid iteration 14; no Tropical run was made.

Verification for the wrap-up: Godot headless import passed; `tests/run_llm.gd` passed **211/211**; `git diff --check` passed. Focused survival checks during the final tuning iterations passed **603/603** before this wrap-up validation.

## CI expectation refresh — 2026-12-20

- Update crop registry and `crop_list` checks for the fifth crop, melon.
- Update terrain atlas UV checks to use its rectangular 4×5 sheet dimensions, preserving the actual legacy stone tile coordinates and validating padding independently on both axes.
- Full headless suite: **5,085 checks, 0 failures**; Godot import and `git diff --check` passed.
