# Development

Good Blocks uses the standard Godot 4.7.x build, GDScript and the Compatibility renderer. Open the repository root as a Godot project or launch it with `godot --path .`. On Windows, use the installed Godot executable path if `godot` is absent from PATH. Linux installations may expose `godot4`. No external service is needed for the deterministic simulation.

## Run and verify

Import assets through the editor on first use or run:

```text
godot --headless --path . --import
```

The primary suite runs data checks and scene smoke tests:

```text
godot --headless --path . --script res://tests/run_tests.gd
```

The windowed form exercises the Compatibility renderer and graphical scene assertions. Use an OpenGL 3.3 capable machine and a visible desktop session:

```text
godot --path . --resolution 1280x720 --windowed --script res://tests/run_tests.gd
```

`tests/run_tests.gd` calls the unit suites, then `tests/smoke_test.gd` instantiates the main scene. For the optional LLM layer, `godot --headless --path . --script res://tests/run_llm.gd` runs the focused unit and mock-provider scene suites without real API calls. Provider setup and manual verification are documented in the [LLM integration guide](LLM_INTEGRATION.md). The smoke path invokes survival, HUD, inventory, gameplay, communication and bed scene checks. Communication coverage includes player chat focus/submission/cancellation, input isolation, cooldowns, activity-feed delivery, bubble creation and expiry, distance hiding and actor removal. `tests/run_social.gd` runs the focused social suite. `tests/test_milestone43.gd` pins generation hashes and checks resource reachability and save compatibility. These script names are historical filenames; their checks remain part of the current suite.

## Continuous integration

GitHub Actions runs the same complete headless suite in `.github/workflows/headless-tests.yml`. The workflow runs on pull requests targeting `main` (including fork pull requests), pushes to `main`, and manual `workflow_dispatch`. Pushes to feature branches do not run it; open or update a pull request instead.

CI pins the standard Godot **4.7.2** Linux x86_64 build, downloads it from the official `godotengine/godot-builds` release, verifies its SHA-512 checksum and prints the version. It then runs the documented import and suite commands with explicit timeouts. No GPU, display server, external AI provider or repository secret is needed; the suite uses deterministic controllers and the mock LLM provider.

```text
godot --headless --path . --import
godot --headless --path . --script res://tests/run_tests.gd
```

A nonzero Godot exit, a missing or non-passing test summary, a script/parse error in the test log, or an import error fails the job. The full logs are printed and also uploaded as the `godot-headless-logs` artifact for 14 days. The workflow check is named **Headless tests**. To make it required, a maintainer can add a branch protection rule or ruleset for `main` and select that check after it has appeared in a pull request run. Repository settings are not changed by the workflow.

The automated job covers data and scene smoke tests. Windowed renderer checks, graphical captures, interactive gameplay checks and hardware-specific benchmarks remain manual; see the commands below. A focus-only run of the LLM suite is also available but is not a separate CI job because the complete suite already exercises its mock-provider paths.

## Debug and benchmark scripts

The in-game console opens with backtick. `help` lists registered commands, `npc_info ID` shows task and routine context, `sleep [ID]` shows sleep phase/recovery/simulated hours, `speech` lists recent speech and active bubbles, and `say TEXT...` publishes a player test line. `npc_visit ID` moves to a villager, and `edit_stats` reports recent edit costs. The complete command reference is in [gameplay](GAMEPLAY.md#developer-console).

Villager observation and scripting tools live in
[developer testing](DEVELOPER_TESTING.md): `npc_list`, `npc_status`, `npc_actions`,
`npc_action`, `npc_cancel`, `npc_control`, `spectate`, `spectate_orbit`,
`screenshot` and `dev_bridge`. They share one implementation
(`scripts/dev/dev_api.gd`) with a localhost JSON bridge that an external coding
agent can drive through `cli/gb_dev.py`, so no keyboard or mouse automation is
needed.

The `fly [on|off]` developer command enables collision-preserving free flight. WASD moves horizontally, Space ascends and Ctrl descends; gravity returns when flight is disabled. `fps [on|off]` and `coords [on|off]` independently show a small upper-left FPS/XYZ display. These display toggles and flight state are temporary and are not written to world saves. Bed sleep recovers about 12 energy per simulated hour (grounded rest 6); a typical tired character sleeps for several in-game hours and wakes at full energy or on request. `day_length` changes both real sleep time and recovery consistently.

| Command | Purpose |
| --- | --- |
| `godot --headless --path . --script res://tests/bench_worlds.gd` | World generation and preparation phases |
| `godot --headless --path . --script res://tests/bench_natural_world.gd` | Version 9 data generation and initial mesh/collision cost |
| `godot --headless --path . --script res://tests/bench_mesh.gd` | Visible-face mesh and collision cost |
| `godot --headless --path . --script res://tests/bench_edits.gd` | Interior and border edit costs |
| `godot --headless --path . --script res://tests/bench_npcs.gd` | NPC workload |
| `godot --headless --path . --script res://tests/world_diagnostics.gd` | Read-only terrain and reachability JSON |
| `godot --path . --resolution 1280x720 --script res://tests/bench_survival.gd` | Windowed gameplay frame sample |
| `godot --path . --resolution 1280x720 --script res://tests/communication_capture.gd` | Windowed sleep, Zzz, speech-bubble and chat captures plus frame timing |

`tests/run_llm.gd` runs the focused LLM suite: provider parsing/redaction, observation restrictions, personalities, decision validation, scheduling, controller switching, stale responses, speech gating, save/load, offline fallback and mock gather/chat integration. It uses no network. `tests/world_diagnostics.gd` accepts `-- SEED PRESET VERSION` for one case. Other manual helpers include `bench_terrain_variety.gd`, `polish_capture.gd`, `terrain_capture.gd` and `communication_capture.gd`. The capture scripts write images under `.godot/`. Benchmarks are measurements, not pass/fail gates. See [performance notes](PERFORMANCE.md) for recorded hardware and results.

## Project layout

| Path | Responsibility |
| --- | --- |
| `project.godot`, `scenes/` | Project configuration and main, world, player and villager scenes |
| `scripts/core/` | Configuration and input bindings |
| `scripts/world/` | Blocks, chunks, generator, renderer, furniture, clock and persistence |
| `scripts/player/`, `scripts/building/` | Movement, viewmodel and placement |
| `scripts/survival/` | Inventory, recipes, needs and harvesting |
| `scripts/npc/`, `scripts/social/` | NPC tasks, controllers, navigation, events and perception |
| `scripts/llm/` | Optional external-model providers, observations, decisions, scheduling and controller |
| `scripts/camera/` | Reusable third-person follow camera (spectator now, player later) |
| `scripts/ui/`, `scripts/dev/` | Gameplay UI, console, developer API, manual NPC control and localhost bridge |
| `cli/` | Dependency-free Python client for the developer bridge |
| `art/` | Art direction and development reference sheets (excluded from builds) |
| `tests/` | Automated suites, smoke checks, diagnostics and benchmarks |

Voxel data is authoritative for terrain, collision and navigation. New gameplay work should use existing inventory transactions and world edit APIs so failed operations cannot leave partial state. Existing save formats and generation versions have regression coverage. The [architecture guide](ARCHITECTURE.md) explains these contracts, and the [NPC guide](NPC_SYSTEM.md) describes the controller boundary.

## Natural-world generation

Every launch creates version 9 finite islands; no flag is needed. The ordinary
command is `mangohud godot --path . -- --dev-bridge`. `--island-prototype` is
accepted as a no-op alias. All sessions use the single `user://saves/world_save.json`
slot. Round 1 prototype saves (version 8) fail to load with a clear message;
existing version 7 saves keep their original terrain.

The creation menu offers Temperate, Highland, Tropical and Arid island types.
Each selects a coherent internal terrain, climate, woodland, vegetation and
freshwater profile; individual generator controls remain available to developer
tooling rather than the normal player menu. Settings are stored with the save
and reapplied on load. Saves without generation settings, with an incompatible
settings format or with out-of-range values are rejected instead of regenerating
terrain from guessed values. See [biomes](BIOMES.md#version-9-natural-worlds-default)
for the generation contract.

Recommended review seeds with the balanced default: 7777, 4242, 2026 and 31337.
Visual review: `godot --path . --resolution 1280x720 --windowed --script
res://tests/natural_world_capture.gd` writes menu, elevated and walking-height
frames to the ignored `.godot/natural_world/` directory. Quantitative terrain
measurements: `godot --headless --path . --script
res://tests/terrain_report_v8.gd -- 7777 4`. Headless generation and preparation
cost: `godot --headless --path . --script res://tests/bench_natural_world.gd`.

## World scale and draw distance

New worlds use one of four size presets. Medium is the default.

| Preset | Playable blocks | Chunks |
| --- | ---: | ---: |
| Small | 64 × 64 | 4 × 4 |
| Medium | 128 × 128 | 8 × 8 |
| Large | 256 × 256 | 16 × 16 |
| Huge (experimental) | 512 × 512 | 32 × 32 |

Huge is exposed but its data generation is quadratic (measured at roughly 18 s
on the development host for 32 × 32). See [performance notes](PERFORMANCE.md).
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

Collision is kept three chunks beyond the visible radius, and villagers keep
their own local collision ring outside the view. The setting lives in
`user://settings.cfg` (Graphics page of the pause menu), never in a world save,
and changing it does not regenerate terrain. See [chunk residency](STREAMING.md).

Focused checks for this layer:

```text
godot --headless --path . --script res://tests/run_round6_tests.gd
```

Developer console: `chunks` reports total, rendered and collision chunk counts,
and `draw_distance [low|medium|high|very_high]` changes the distance live.
