# Villager system

Villagers have deterministic controllers and local execution. A controller chooses a high level intention. `VillagerTasks` validates it, and the engine handles pathfinding, timing, collisions, inventory and results. The [architecture guide](ARCHITECTURE.md) covers the world and save boundaries; the [gameplay guide](GAMEPLAY.md) covers player interaction.

## Definitions and manager

`NpcDefinition` supplies Ada, Milo and Tess with stable IDs, appearances and scripted dialogue. `VillagerModel` builds a rigid, pixel-skinned body and poses walking, working, eating, drinking, resting and bed sleep. `NpcManager` spawns, registers, removes and restores actors; limits the live population; and exposes `npcs`, `npc_info`, `npc_visit` and `npc_debug` through the developer console. Removed actors cannot keep a bed reservation because claims use weak references.

## Controller boundary

`VillageController` provides a small stocking routine and inherited seeded wandering. `NpcController` is the controller interface. A future controller can call `request_task()` with a structured dictionary and inspect the result, but the executor still validates the action and performs world changes. No external model, generated dialogue or API connection is implemented.

| Request | Arguments |
| --- | --- |
| `gather` | `resource` is `wood`, `stone` or `food`; optional `quantity` is 1–32 |
| `craft` | `recipe` is a defined output item ID; optional `quantity` is 1–32 batches |
| `move` | `destination` is a three-integer standing cell |
| `eat`, `drink`, `rest` | No arguments |

Only one task runs at a time and at most one ordinary job is suspended for a critical need. Requests return a pending acknowledgement or a failure reason. Terminal results include the action, status and, for gathering, committed quantity. A task has 90 seconds of active time and two target retries. Cancellation returns the units already collected. Resuming a job revalidates route, resource, equipment and inventory. Saved checkpoints retain committed progress and time budget; transient search and animation state restart after load.

## Navigation and resource discovery

`VoxelNavigation` runs bounded grid A* over authoritative voxel cells, independent of rendered chunk meshes. It allows four cardinal moves, one-block step-ups and drops of up to three blocks. A normal query expands at most 1,500 nodes. World edits invalidate affected paths, and a motion watchdog permits bounded replanning before reporting a blocked route.

`ResourceSearch` explores at most 900 reachable standing cells, 12 per tick. It also scans up to 64 loaded surface columns per tick in an outward spiral of radius 32, tests accessible adjacent work sites and can probe eight routes at 256 nodes each. A search is tied to its starting cell and restarts from the villager's new cell if it moves. Harvesting checks reach, line of sight, tools, ownership and capacity at the work site. Diagnostic results distinguish `SEARCH_BUDGET_EXHAUSTED`, inaccessible candidates, missing interaction positions and other search failures, and include origin, resource, candidates, explored cells, resource probes, path probes, and the last rejection. Equipment, changed targets and blocked routes have separate result details. `npc_info ID` shows the last task result and search diagnostics.

## Survival and daily routine

Needs latch below 35 and release at 65. A reserve at 12 or below can interrupt ordinary work. Moderate needs wait for work. A failed need action backs off for 30 seconds. Critical hunger can harvest berries during a meal task, and drinking can refill an empty flask at reachable water. Grounded rest needs floor contact and restores 60 energy after three real seconds.

`DailyRoutine` offsets phase boundaries by up to 30 minutes per actor using a stable ID hash. Morning and daytime leave idle villagers available for ordinary activity. Evening favors rest at 50 energy or below; night favors it at 72 or below. Urgent survival needs can interrupt the routine, including critical thirst or hunger during bed sleep. Time of day does not cancel an active job.

`VillagerRest` ranks beds within 24 blocks, preferring the last successful bed. It considers up to 16 approach routes, one probe per physics tick, with a 256-node A* budget per route. A changed bed registry refreshes an active search, including a villager already using grounded fallback; a moved villager also refreshes its origin. `BedSites` allows one live actor to reserve each shared bed. A villager walks to a valid adjacent cell, enters the sleep pose, restores energy at 3.6 points per real second and sleeps at least 25 seconds before waking. Cancellation, dialogue, interruption, failed travel, actor removal and bed removal also clear the claim. When beds are occupied or unreachable, grounded rest remains available. `npc_info ID` exposes energy, need threshold and eligibility, search origin/radius, nearby bed availability, sleep phase, reservation, rejection reason, last rest result and suspended job. High energy can mean a bed is known but not currently needed. Preferences persist; live reservations are reconstructed after load.

## Social events and speech

`WorldEventBus` stores a bounded stream of schema-validated events with actor IDs, simulation timestamps, priority and serializable metadata. `NpcManager.speak()` validates speaker, optional target, text and cooldown. Nearby villagers hear within eight blocks. Directed speech identifies its target and other nearby listeners can overhear. Each actor has a bounded, expiring perception inbox. `ConversationLedger` records short-lived directed exchanges. `AttentionPolicy` classifies observations, but receiving speech does not autonomously change a task. An explicit social action can continue, respond, suspend or resume through the task executor. Dialogue lines are scripted.

## Limits

Wandering candidates are accepted only when bounded navigation finds routes both to the candidate and back to the villager's origin. This filters one-way ledges and drops during ordinary wandering. Resource and bed searches use fixed budgets, so distant, disconnected or enclosed sites may fail. A physically enclosed villager may need a terrain edit. Bed preference grants no ownership. Hearing uses distance without wall occlusion. Social history, inboxes and conversations reset on reload. Future AI decisions can use these structured observations while Godot remains responsible for execution and validation.
