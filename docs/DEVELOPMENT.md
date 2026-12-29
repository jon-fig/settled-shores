# Development

For settlement test worlds, the in-game developer console provides
`settlement_list`, `settlement_name SETTLEMENT_ID NAME...`, and
`settlement_assign VILLAGER_ID SETTLEMENT_ID`. These commands validate through
the world registry and persist with the next save. The LLM setup and diagnostics
are in [LLM integration](LLM_INTEGRATION.md).

Settled Shores uses the standard Godot 4.8.x build, GDScript and the Compatibility renderer. Open `godot/project.godot` as the Godot project or launch it with `godot --path godot`. On Windows, use the installed Godot executable path if `godot` is absent from PATH. Linux installations may expose `godot4`. No external service is needed for the deterministic simulation.

## Python tooling environment

Python is only used for auxiliary development tools, such as the developer
bridge client in `cli/`. Keep those tools isolated from the operating system's
Python installation with the repository-local `.venv-tools` environment. The
environment is ignored by Git and must not be committed.

Create it once from the repository root if it does not exist:

```text
python3 -m venv .venv-tools
```

Use the environment explicitly when running a Python tool:

```text
.venv-tools/bin/python cli/gb_dev.py ping
```

Alternatively, activate it for the current shell:

```text
source .venv-tools/bin/activate
python cli/gb_dev.py ping
```

Install any recurring Python dependencies into this environment only. Do not
install packages globally or bypass an externally managed Python environment.
If dependencies become recurring, record them in `requirements-tools.txt` and
install them with `.venv-tools/bin/python -m pip install -r requirements-tools.txt`.

The audio asset generator is one such tool. It needs NumPy, which is recorded in
that file:

```text
.venv-tools/bin/python -m pip install -r requirements-tools.txt
.venv-tools/bin/python cli/generate_audio.py --check
.venv-tools/bin/python cli/generate_audio.py
```

Generation is deterministic and only produces the procedural files named in
`godot/assets/audio/CREDITS.md`: ocean/night beds, birds, pickup effects and the
water/swimming placeholders. It never writes the credited third-party wind or
gameplay effects, and the two music tracks are supplied compositions. See the
[audio guide](AUDIO.md) before changing levels or scheduling.

## Run and verify

Focused navigation/adaptive-search checks:
`godot --headless --path godot --script res://tests/run_navigation_phase1.gd`.
See [navigation](NAVIGATION.md) for scheduler diagnostics and budget overrides.


The focused Round 3 fire-state checks can be run independently with
`godot --headless --path godot --script res://tests/run_fire_round3_tests.gd`.
Windowed Compatibility captures should use an ignored diagnostic directory;
do not commit screenshots, user saves or logs.

Round 4 cooking checks can be run without the full regression suite with
`godot --headless --path godot --script res://tests/run_cooking_round4.gd`. The
suite covers recipe transactions, meal restoration and campfire persistence.
The Round 5 windowed walkthrough uses GUI mouse/key events for processing
recipe selection, explicit fuel/ingredient routing, insertion and output
retrieval. Run it windowed at 1280×720 and fullscreen at 1366×768:

```text
godot --path godot --resolution 1280x720 --windowed --script res://tests/cooking_round4_capture.gd
godot --path godot --resolution 1366x768 --fullscreen --script res://tests/cooking_round4_capture.gd -- --capture-fullscreen
```

The harness also checks fire lighting and captures the held torch separately
from placed fire. It writes diagnostics to distinct ignored
`godot/.godot/round5/windowed/` and `godot/.godot/round5/fullscreen/` directories and leaves
the owner's normal save file untouched.

Import assets through the editor on first use or run:

```text
godot --headless --path godot --import
```

The primary suite runs data checks and scene smoke tests:

```text
godot --headless --path godot --script res://tests/run_tests.gd
```

The windowed form exercises the Compatibility renderer and graphical scene assertions. Use an OpenGL 3.3 capable machine and a visible desktop session:

```text
godot --path godot --resolution 1280x720 --windowed --script res://tests/run_tests.gd
```

`godot/tests/run_tests.gd` calls the unit suites, then `godot/tests/smoke_test.gd` instantiates the main scene. For the optional LLM layer, `godot --headless --path godot --script res://tests/run_llm.gd` runs the focused unit and mock-provider scene suites without real API calls. Provider setup and manual verification are documented in the [LLM integration guide](LLM_INTEGRATION.md). The smoke path invokes survival, HUD, inventory, gameplay, communication and bed scene checks. Communication coverage includes player chat focus/submission/cancellation, input isolation, cooldowns, activity-feed delivery, bubble creation and expiry, distance hiding and actor removal. `godot/tests/run_social.gd` runs the focused social suite. `godot/tests/test_milestone43.gd` pins generation hashes and checks resource reachability and save compatibility. These script names are historical filenames; their checks remain part of the current suite.

## Continuous integration

GitHub Actions runs the same complete headless suite in `.github/workflows/headless-tests.yml`. The workflow runs on pull requests targeting `main` (including fork pull requests), pushes to `main`, and manual `workflow_dispatch`. Pushes to feature branches do not run it; open or update a pull request instead.

CI pins a standard Godot Linux x86_64 build in `.github/workflows/headless-tests.yml`, downloads it from the official `godotengine/godot-builds` release, verifies its SHA-512 checksum and prints the version. It then runs the documented import and suite commands with explicit timeouts. No GPU, display server, external AI provider or repository secret is needed; the suite uses deterministic controllers and the mock LLM provider.

```text
godot --headless --path godot --import
godot --headless --path godot --script res://tests/run_tests.gd
```

A nonzero Godot exit, a missing or non-passing test summary, a script/parse error in the test log, or an import error fails the job. The full logs are printed and also uploaded as the `godot-headless-logs` artifact for 14 days. The workflow check is named **Headless tests**. To make it required, a maintainer can add a branch protection rule or ruleset for `main` and select that check after it has appeared in a pull request run. Repository settings are not changed by the workflow.

The automated job covers data and scene smoke tests. Windowed renderer checks, graphical captures, interactive gameplay checks and hardware-specific benchmarks remain manual; see the commands below. A focus-only run of the LLM suite is also available but is not a separate CI job because the complete suite already exercises its mock-provider paths.

## Debug and benchmark scripts

The in-game console opens with backtick. `help` lists registered commands, `sim_pause` and `sim_resume` explicitly pause or resume world progression, and `sim_status` reports pause state and speed. Ordinary interfaces, including the Escape menu and console, do not pause simulation. `npc_info ID` shows task and routine context, `sleep [ID]` shows sleep phase/recovery/simulated hours, `speech` lists recent speech and active bubbles, and `say TEXT...` publishes a player test line. `npc_visit ID` moves to a villager, and `edit_stats` reports recent edit costs. The complete command reference is in [gameplay](GAMEPLAY.md#developer-console).

Villager observation and scripting tools live in
[developer testing](DEVELOPER_TESTING.md): `npc_list`, `npc_status`, `npc_actions`,
`npc_action`, `npc_cancel`, `npc_control`, `spectate`, `spectate_orbit`,
`screenshot` and `dev_bridge`. They share one implementation
(`godot/scripts/dev/dev_api.gd`) with a localhost JSON bridge that an external coding
agent can drive through `cli/gb_dev.py`, so no keyboard or mouse automation is
needed.

The `fly [on|off]` developer command enables collision-preserving free flight. WASD moves horizontally, Space ascends and Ctrl descends; gravity returns when flight is disabled. `fps [on|off]` and `coords [on|off]` independently show a small upper-left FPS/XYZ display. These display toggles and flight state are temporary and are not written to world saves. Bed sleep recovers about 12 energy per simulated hour (grounded rest 6); a typical tired character sleeps for several in-game hours and wakes at full energy or on request. `day_length` changes both real sleep time and recovery consistently.

| Command | Purpose |
| --- | --- |
| `godot --headless --path godot --script res://tests/bench_worlds.gd` | World generation and preparation phases |
| `godot --headless --path godot --script res://tests/bench_natural_world.gd` | Version 9 data generation and initial mesh/collision cost |
| `godot --headless --path godot --script res://tests/bench_mesh.gd` | Visible-face mesh and collision cost |
| `godot --headless --path godot --script res://tests/bench_graphics_round1.gd` | Terrain atlas build and mesh cost |
| `godot --headless --path godot --script res://tests/bench_edits.gd` | Interior and border edit costs |
| `godot --headless --path godot --script res://tests/bench_npcs.gd` | NPC workload |
| `godot --headless --path godot --script res://tests/world_diagnostics.gd` | Read-only terrain and reachability JSON |
| `godot --path godot --resolution 1280x720 --script res://tests/bench_survival.gd` | Windowed gameplay frame sample |
| `godot --path godot --resolution 1280x720 --script res://tests/communication_capture.gd` | Windowed sleep, Zzz, speech-bubble and chat captures plus frame timing |
| `godot --path godot --resolution 1366x768 --windowed --script res://tests/round5_bench.gd -- PLAN.json` | Windowed frame-time benchmark (static/walk/sprint/fly, any preset, world size and draw distance) |
| `godot --path godot --resolution 1366x768 --windowed --script res://tests/round5_capture.gd -- PLAN.json` | Reproducible before/after screenshots from fixed seeds, cameras, times and presets |

### Round 5 benchmark and capture harness

Both harnesses take a JSON plan after `--` and write their results under the
ignored `godot/.godot/` tree. A benchmark plan:

```json
{"seed": 4242, "size": "large", "preset": "medium",
 "draw_distance": "medium", "scenario": "walk", "seconds": 20,
 "warmup": 6, "fps_limit": 0,
 "out": "res://.godot/round5_benchmarks/walk.json"}
```

`scenario` is `static`, `walk`, `sprint` or `fly`. Movement is a straight,
terrain-following traverse along +X at a fixed speed, so every run covers the
same ground. `warmup` seconds are discarded before recording. The JSON output
contains per-frame milliseconds plus average/median/p95/p99/max, frames over
33.3 ms and 50 ms, draw calls, primitives, peak video memory and object count.
GPU utilization, VRAM temperature and system CPU are not visible to Godot; the
local driver `godot/.godot/round5_bench.py` samples them with `nvidia-smi` and
`/proc/stat` for the duration of a run (it is a temporary local tool and is not
committed). Record the actual adapter name printed in every result: headless
timings never establish graphical performance.

A capture plan lists shots with a fixed seed, size, preset, clock time and
camera:

```json
{"seed": 1111, "size": "medium", "preset": "medium",
 "shots": [{"label": "grass-midday", "time": "12:00", "x": 72, "z": 60,
            "yaw": 0, "pitch": -8, "hide_tools": true}]}
```

Optional shot keys: `height` (metres above the surface), `item`, `hide_npcs`,
`hide_tools`, `draw_distance`, `pose` (`crouch`) and `stream_frames`. Every
capture also writes `capture_log.json` with the exact camera transform, clock
label, preset and world size, so a comparison can be repeated.

`godot/tests/run_llm.gd` runs the focused LLM suite: provider parsing/redaction, observation restrictions, personalities, decision validation, scheduling, controller switching, stale responses, speech gating, save/load, offline fallback and mock gather/chat integration. It uses no network. `godot/tests/world_diagnostics.gd` accepts `-- SEED PRESET VERSION` for one case. Other manual helpers include `bench_terrain_variety.gd`, `polish_capture.gd`, `terrain_capture.gd` and `communication_capture.gd`. The capture scripts write images under `godot/.godot/`. Benchmarks are measurements, not pass/fail gates. See [performance notes](PERFORMANCE.md) for recorded hardware and results.

## Project layout

Commands in this guide run from the repository root. Godot uses `godot/` as
its resource root: `res://scripts/`, `res://assets/`, `res://scenes/`, and
`res://tests/` retain their existing meanings inside the project.

| Path | Responsibility |
| --- | --- |
| `godot/project.godot`, `godot/scenes/` | Project configuration and main, world, player and villager scenes |
| `godot/scripts/core/` | Configuration and input bindings |
| `godot/scripts/world/` | Blocks, chunks, generator, renderer, furniture, clock and persistence |
| `godot/scripts/player/`, `godot/scripts/building/` | Movement, viewmodel and placement |
| `godot/scripts/survival/` | Inventory, recipes, needs and harvesting |
| `godot/scripts/processing/` | Furnace and campfire recipes, fuel, cooking and persistent fire |
| `godot/scripts/npc/`, `godot/scripts/social/` | NPC tasks, controllers, navigation, events and perception |
| `godot/scripts/llm/` | Optional external-model providers, observations, decisions, scheduling and controller |
| `godot/scripts/camera/` | Reusable third-person follow camera (spectator now, player later) |
| `godot/scripts/ui/`, `godot/scripts/dev/` | Gameplay UI, console, developer API, manual NPC control and localhost bridge |
| `godot/assets/`, `godot/icon.svg` | Runtime artwork, audio and application icon |
| `godot/.godot/` | Ignored Godot import/editor cache |
| `cli/` | Repository-local Python development tools |
| `agents/` | Local investigation helpers outside the Godot resource root |
| `changelogs/`, `docs/` | Tracked technical history and development guides |
| `art/` | Art direction and development reference sheets (excluded from builds) |
| `godot/tests/` | Automated suites, smoke checks, diagnostics and benchmarks |

Voxel data is authoritative for terrain, collision and navigation. New gameplay work should use existing inventory transactions and world edit APIs so failed operations cannot leave partial state. Existing save formats and generation versions have regression coverage. The [architecture guide](ARCHITECTURE.md) explains these contracts, and the [NPC guide](NPC_SYSTEM.md) describes the controller boundary.

### External investigation scripts

Local helpers under `agents/` stay outside `res://`. If a local
`agents/search_investigation/survival_run.gd` is present, launch it from the
repository root with `godot --headless --path godot --script
../agents/search_investigation/survival_run.gd -- ...`; keep its internal
`res://scripts/`, `res://scenes/`, and `res://tests/` paths unchanged. Replace
old `res://agents/...` filesystem output paths with
`../changelogs/logs/<date>/...`, or an absolute local archive path. Such helpers
and their output are not included in the game project; do not copy archived
records back into the tracked runtime tree.

## Natural-world generation

Every launch creates version 11 finite islands; no flag is needed.
World generation version is 14 as of this round: version-gated natural
cobblestone deposits are added without changing legacy worlds, which keep
their original generation behaviour and remain loadable. The ordinary
command is `mangohud godot --path godot -- --dev-bridge`. `--island-prototype` is
accepted as a no-op alias. All sessions use the single `user://saves/world_save.json`
slot. Round 1 prototype saves (version 8) fail to load with a clear message;
existing version 7 saves keep their original terrain. Versions 9 and 10 keep
their original vegetation, including the pre-Round-7 Arid palm scatter, so
untouched chunks of an existing world regenerate exactly as before.

The creation menu offers Temperate, Highland, Tropical, Arid and Custom island
types. A standard type selects a coherent, immutable terrain, climate, woodland,
vegetation and freshwater profile. Settings are stored with the save and
reapplied on load. Saves without generation settings, with an incompatible
settings format or with out-of-range values are rejected instead of regenerating
terrain from guessed values. See [biomes](BIOMES.md#version-9-natural-worlds-default)
for the generation contract.

### Custom islands

Custom starts from a deep copy of one base environment (Temperate, Tropical,
Arid or Highland) and exposes six bounded controls plus the inland-water choice.
Every range is narrower than the raw 0..1 schema and is clamped by
`GenerationSettings.clamp_custom()` before generation, so no slider combination
can request an unplayable island or an unreasonable generation cost.

| Control | Setting | Safe range | Neutral value |
| --- | --- | --- | --- |
| Land coverage | `land_coverage` | 0.30–0.85 | base preset |
| Terrain elevation | `relief` | 0.00–0.70 | base preset |
| Rocky terrain | `mountains` | 0.00–0.70 | base preset |
| Tree cover | `forest` | 0.05–0.75 | base preset |
| Ground vegetation | `vegetation` | 0.05–1.00 | base preset |
| Stone abundance | `resources` | 0.00–1.00 | 0.50 |
| Inland water | `water` | `none`…`mixed` | base preset |

`resources` is a multiplier around the standard outcrop count: 0.5 is exactly
the original scatter, 0.0 keeps 20% and 1.0 keeps 180%. Standard presets and
pre-Round-7 saves therefore keep their original stone. "Reset to base defaults"
restores every control from the selected base environment, including its biome
palette (Arid stays desert-only, so a Custom desert island still uses the Arid
palm-grove layout).

Custom settings are resolved values, not slider positions: the save stores the
full dictionary plus `custom_base`, so loading an island never depends on the
current preset table. Selecting a standard type returns a fresh copy of that
preset and never reads the Custom dictionary, so edits cannot leak between
worlds. Settings format 4 adds `resources` and `custom_base`; format 3 saves are
still accepted and normalise to the neutral multiplier.

Focused checks:

```text
godot --headless --path godot --script res://tests/run_round7_tests.gd
```

Recommended review seeds with the balanced default: 7777, 4242, 2026 and 31337.
Visual review: `godot --path godot --resolution 1280x720 --windowed --script
res://tests/natural_world_capture.gd` writes menu, elevated and walking-height
frames to the ignored `godot/.godot/natural_world/` directory. Quantitative terrain
measurements: `godot --headless --path godot --script
res://tests/terrain_report_v8.gd -- 7777 4`. Headless generation and preparation
cost: `godot --headless --path godot --script res://tests/bench_natural_world.gd`.
Round 7 world-scale, preparation and traversal numbers:
`godot --headless --path godot --script res://tests/bench_round7_worlds.gd`.
Preset balance and resource reachability:
`godot --headless --path godot --script res://tests/bench_world_balance.gd`.

## Terrain textures and graphics presets

Terrain materials come from one tiered atlas (`godot/scripts/world/terrain_atlas.gd`).
Minimum renders the 16 px legacy tier; Low and Medium use 64 px, High uses
128 px, and Ultra uses experimental 256 px tiles. `user://settings.cfg` stores
`texture_quality` (`auto`, `legacy`, `standard`, `high`, `ultra`); `auto` follows
the graphics preset. Either way it is one
texture, one material and one surface per chunk, and normalised UVs are
identical at every tier, so a quality change rebinds one texture and rebuilds no
chunk mesh. Material rules and tiers are in [art direction](ART_DIRECTION.md);
costs are in [performance notes](PERFORMANCE.md#round-1-graphical-foundation-measured).
Measure with `godot --headless --path godot --script
res://tests/bench_graphics_round1.gd`.

## World scale and draw distance

New worlds use one of four size presets. Medium is the default.

| Preset | Playable blocks | Chunks |
| --- | ---: | ---: |
| Small | 64 × 64 | 4 × 4 |
| Medium | 128 × 128 | 8 × 8 |
| Large | 256 × 256 | 16 × 16 |
| Huge (experimental) | 512 × 512 | 32 × 32 |

Huge is exposed but remains experimental: its data generation is quadratic in
area and measured 22.9 s on the development host for 32 × 32, before any meshes
or collision. See [performance notes](PERFORMANCE.md#round-7-world-scale-measured).
Preset dimensions are stored in the save, so changing the table never alters an
existing world; a superseded grid loads as `custom`.

Only chunks inside the draw distance carry a mesh, vegetation, water surface and
collision. Voxel data for the whole island always exists, so saves, navigation,
harvesting and villagers never depend on what the camera can see.

| Draw distance | Rendered radius | Blocks |
| --- | ---: | ---: |
| Low | 3 chunks | 48 |
| Medium (default) | 6 chunks | 96 |
| High | 9 chunks | 144 |
| Very High | 12 chunks | 192 |

Depth fog covers 52% to 95% of the rendered radius (Round 7 moved the start in
from 45% so nearby terrain is clearer), which still hides the boundary before
geometry ends.

Collision is kept three chunks beyond the visible radius, and villagers keep
their own local collision ring outside the view. The setting lives in
`user://settings.cfg` (Graphics page of the pause menu), never in a world save,
and changing it does not regenerate terrain. See [chunk residency](STREAMING.md).

Focused checks for this layer:

```text
godot --headless --path godot --script res://tests/run_round6_tests.gd
```

Developer console: `chunks` reports total, rendered and collision chunk counts,
and `draw_distance [low|medium|high|very_high]` changes the distance live.

## Survival balance and timed actions

All survival pacing lives in `godot/scripts/survival/survival_balance.gd`: harvest
durations and tool effectiveness, crafting durations, farm strokes and the
nutrition table with each item's gradual restoration period. Change a value
there rather than in the player, villager or interface code.

`godot/scripts/survival/timed_action.gd` is the shared timing core. New sustained
interactions should extend it (or wrap it) and perform their atomic transaction
only when `advance_timed()` returns `completed`, after revalidating the target.
Player actions run from `BuildingTool._physics_process`; villager actions run from
`VillagerTasks.tick`. Never add a second real-time timer for the same action.

Focused checks for this layer:

```text
godot --headless --path godot --script res://tests/run_tests.gd
```

The relevant suites are `godot/tests/test_survival.gd` and
`godot/tests/test_survival_actions.gd`; the scene-level pacing is covered by
`godot/tests/survival_smoke.gd`, `godot/tests/hud_smoke.gd`, `godot/tests/farm_smoke.gd` and
`godot/tests/bed_smoke.gd`.
