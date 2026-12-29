# Settled Shores

[![CI](https://github.com/jon-fig/settled-shores/actions/workflows/headless-tests.yml/badge.svg?branch=main)](https://github.com/jon-fig/settled-shores/actions/workflows/headless-tests.yml)

Settled Shores is a lightweight voxel survival and settlement simulation built with Godot 4.8. Explore deterministic terrain, gather resources, craft equipment, build with blocks, and manage food, water and energy. Three autonomous villagers work, navigate, meet their needs, sleep through simulated nights and speak in world-space bubbles. Their default behavior is deterministic. External OpenAI-compatible models can optionally control individual villagers through the same task and communication interfaces.

## Play

Create a world from the main menu by choosing a size and optional seed. Small, Medium and Large worlds are finite 4×4, 6×6 and 8×8 chunk maps. Continue loads the single saved world. The initial village plateau includes a spring.

In survival, hold left click to harvest a visible log, open the inventory with **I**, and craft planks, sticks and tools. Hold left click to gather three loose stones from a cluster. Craft a pickaxe from three stone and two sticks to mine solid stone. Gather berries for food, refill a flask beside reachable water, and use the inventory to rest on firm ground. Four planks and two sticks make a bed. Place it on two supported, clear cells with right click, aim at it and press **E** to sleep. Bed sleep recovers energy over several in-game hours; press **E** or **Esc** to wake early. World time and villagers continue during sleep.

Talk to a villager with **E** when nearby. Their dialogue can assign gathering work and transfer supplies, and their replies appear as world-space speech bubbles. Press **T** to chat; Enter sends, Esc cancels, and player messages also enter the activity feed and shared communication stream. See the [gameplay guide](docs/GAMEPLAY.md) for inventory details, all controls, building and console commands.

### First survival session

1. Harvest a trunk block by holding left click until it breaks. Walk to the dropped log to collect it.
2. Press **I** and craft planks from a log. Make sticks from planks, then craft an axe or pickaxe in the same recipe book.
3. Select a tool with the hotbar numbers or mouse wheel. Hold left click to gather three loose stones from a cluster. Craft a pickaxe from three stone and two sticks to mine solid stone.
4. Harvest berries for food. Use a filled flask for hydration and refill the empty flask beside reachable water.
5. Make a bed from four planks and two sticks. Place it on a clear supported floor and use **E** to sleep when energy is low.

The HUD shows the three survival reserves, selected item and world time. The inventory has eight hotbar slots and sixteen backpack slots. Sprinting requires food, water and energy above the critical threshold. Villagers can gather nearby resources and meet their own needs without player orders.

## Features

- Seeded, versioned terrain with hills, trees, naturally contained lake basins, graded sandy shores, vegetation and exposed resources.
- Block editing, a wooden shelter template, block pickups and a 24 slot player inventory with an eight slot hotbar.
- Direct inventory crafting, equipment, timed gathering and food, water and energy reserves.
- Placeable beds with collision, persistence and simulated-time energy recovery. Villagers reserve beds or rest on the ground when needed, show animated `Zzz` while bed sleeping, and keep daily routine offsets.
- Wading and swimming villagers with a blended swim stroke, water-aware weighted navigation, refillable flasks from source or flowing water, craftable buckets and player-rowed boats with original models, a walkable deck, paddle animation and persistence.
- Renewable farming with four staged crops, a stone hoe, manual bucket watering, passive irrigation, data-driven growth calendars and villager gardening through the shared task executor. See [Agriculture](docs/AGRICULTURE.md).
- Simulated-time weather with biome-based rain, rain ambience and visuals, and rain-aware crop watering.
- Wild food and forageable plants including berries, coconuts, melons, apples, ferns and harvestable leaf shrubs. NPCs can gather nearby wild food and use it to meet survival needs.
- Deterministic villager controllers, bounded voxel pathfinding, resource searches, work and survival priorities, and recovery from leaving finite world bounds.
- Optional per-villager LLM controllers using Groq, NVIDIA NIM or a mock provider, with validated high-level actions, bounded observations and deterministic fallback.
- Unified speech events with local hearing, bounded perception inboxes, conversation records, camera-facing speech bubbles and **T**-key player chat.
- First person tool and consumption gestures, animated villagers, a modular HUD and a developer console.
- Versioned saves that preserve terrain edits, inventory, needs, villager tasks, beds and planted crops.

## Technology

Settled Shores uses the standard Godot **4.8.x** build, GDScript and the **Compatibility / OpenGL 3.3** renderer. Terrain is stored in 16×16×64 voxel chunks and rendered with a custom visible face mesher. World generation is deterministic and versioned. Villagers use a custom bounded grid pathfinder and validated task executor. The deterministic game needs no external service; external models are optional, explicitly enabled and never required to play.

## Install and run

Install the standard Godot 4.8.x build for Windows or Linux. The project requires an OpenGL 3.3 capable GPU. The Godot project lives in `godot/`; open `godot/project.godot` in the editor. From the repository root, launch it with the executable appropriate to your installation.

```text
godot --path godot
```

On Windows, use the full path to `Godot_v4.8-stable_win64.exe` if it is not on PATH. On Linux, the executable may be named `godot4` or another local name. A first run through the editor imports project assets. To import without a window, run `godot --headless --path godot --import` first.

## Essential controls

| Input | Action |
| --- | --- |
| WASD / mouse | Move / look |
| Space / Shift / Ctrl | Jump / sprint / crouch |
| I | Inventory, crafting and grounded rest |
| Left click / right click | Harvest / use or place selected item in survival |
| 1–8 / wheel | Select a hotbar slot |
| E | Sleep, talk to a villager, or step in and out of a boat (stand up, sit down, disembark) |
| T | Open player chat (Enter sends, Esc cancels) |
| Esc | Wake, close a menu or pause |
| F5 / F9 | Save / reload the world |
| Backtick | Developer console |

See [all controls](docs/GAMEPLAY.md#controls) for creative building, viewmodel and HUD shortcuts.

## Development

Run the project suite from the repository root after importing assets.

```text
godot --headless --path godot --script res://tests/run_tests.gd
```

The suite includes data tests and scene smoke tests. A focused LLM suite with mock-provider end-to-end coverage runs with `godot --headless --path godot --script res://tests/run_llm.gd`. The [development guide](docs/DEVELOPMENT.md) covers graphical verification, diagnostics, benchmarks and continuous integration. Pull requests targeting `main`, pushes to `main` and manual dispatches run the same suite in GitHub Actions using the Godot release pinned and checksum-verified by the workflow; no credentials are required. See [contributing](CONTRIBUTING.md) for the pull-request workflow. Measurements from earlier versions appear in [performance notes](docs/PERFORMANCE.md), with their original context.

## AI-assisted development

Settled Shores is developed with assistance from AI coding tools. Work is directed
by human-written specifications and reviewed by the maintainer, and gameplay
changes are checked in the running game. The repository ships an automated suite
of data tests and scene smoke tests (`godot --headless --path godot --script res://tests/run_tests.gd`)
that runs in GitHub Actions on every pull request. Automated tests reduce the
risk of regressions but do not replace human review, so contributors remain
responsible for reviewing and testing their own changes before opening a pull
request. Not every line has been manually reviewed, and this section makes no
claim about the proportion of code or artwork produced with or without AI
assistance. Asset history is recorded in the [provenance notes](docs/ASSET_PROVENANCE.md).

## Documentation

| Guide | Contents |
| --- | --- |
| [Gameplay](docs/GAMEPLAY.md) | Controls, survival, crafting, building, saves and console reference |
| [Agriculture](docs/AGRICULTURE.md) | Crops, soil, watering, villager farming, persistence and growth architecture |
| [Biomes](docs/BIOMES.md) | Version 7 climate, terrain, lake basins, sandy shores, debug map and compatibility |
| [Architecture](docs/ARCHITECTURE.md) | System responsibilities, world data, rendering, simulation and persistence |
| [NPC system](docs/NPC_SYSTEM.md) | Controllers, navigation, tasks, needs, routines and social events |
| [LLM integration](docs/LLM_INTEGRATION.md) | Optional model providers, configuration, perception, actions, scheduling and manual testing |
| [Development](docs/DEVELOPMENT.md) | Local workflow, tests, CI, debugging and project layout |
| [Developer testing](docs/DEVELOPER_TESTING.md) | Spectator camera, manual NPC control, the localhost agent bridge and its CLI |
| [Art direction](art/ART_DIRECTION.md) | Visual identity, palette, silhouette and character-reference rules |
| [Contributing](CONTRIBUTING.md) | Branches, pull requests, checks and asset/save requirements |
| [Asset provenance](docs/ASSET_PROVENANCE.md) | What the repository records about each committed image, and what is unresolved |
| [Performance](docs/PERFORMANCE.md) | Benchmarks, hardware, frame times and known costs |
| [Meshing investigation](docs/MESHING.md) | Meshing tradeoffs and measurements |
| [Streaming readiness](docs/STREAMING.md) | Existing support and prerequisites for future streaming |

## Current limitations

Worlds have a fixed size and one save slot. Terrain generation is synchronous, while mesh and collision preparation is sliced across frames. Villager searches have bounded budgets and can fail for distant or enclosed resources. Long-term survival is not consistent in every biome; Arid food and water access still need tuning, and Tropical 20-day survival has not been verified. Speech bubbles, player chat and conversation history are session state and reset on reload. External AI is optional and automated verification uses a mock provider; live provider compatibility must be confirmed manually. Controller assignments are session-only, and there is no off-screen conversation indicator yet. The [gameplay](docs/GAMEPLAY.md#limitations), [NPC](docs/NPC_SYSTEM.md#limits) and [performance](docs/PERFORMANCE.md) guides provide details.

## Future direction

The existing controller boundary can accept high level decisions from another controller while Godot retains navigation, collision, inventory and task validation. The same communication pipeline already accepts player, deterministic NPC and future controller speech, and nearby perception contexts are available without granting global knowledge. Runtime chunk streaming and further meshing work are possible future improvements. The [NPC](docs/NPC_SYSTEM.md#controller-boundary) and [streaming](docs/STREAMING.md) guides describe the relevant interfaces and prerequisites.
