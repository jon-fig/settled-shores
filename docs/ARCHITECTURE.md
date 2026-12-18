# Architecture

Authoritative voxel data drives rendering, collision, navigation, harvesting and placement. `VoxelWorld` owns runtime world edits. Player and villager actions use shared inventory, recipe and resource validation. See [gameplay](GAMEPLAY.md), [villagers](NPC_SYSTEM.md), [development](DEVELOPMENT.md), [performance](PERFORMANCE.md), [meshing](MESHING.md) and [streaming readiness](STREAMING.md) for deeper references.

## System map

| Responsibility | Primary code |
| --- | --- |
| Session, clock ticks and UI coordination | `godot/scripts/main.gd` |
| World data, edits, ray casting and persistence application | `godot/scripts/world/world.gd` |
| Versioned procedural generation | `godot/scripts/world/world_generator.gd` |
| Chunk data, mesh and scene collision | `godot/scripts/world/chunk.gd`, `chunk_mesher.gd`, `chunk_node.gd` |
| Furniture and occupancy | `godot/scripts/world/bed_sites.gd` |
| Persistent fire state, resident fire models and bounded local lights | `godot/scripts/processing/fire_state.gd`, `fire_sources.gd`, `fire_lighting.gd` |
| Furnace and campfire processing recipes, fuel and cooking | `godot/scripts/processing/processing_station.gd`, `processing_recipes.gd`, `campfire_cooking.gd` |
| Player movement, harvesting and building | `godot/scripts/player/player.gd`, `godot/scripts/building/building_tool.gd` |
| Needs, inventory and recipes | `godot/scripts/survival/` |
| Crop data, plot index, irrigation and shared farm actions | `godot/scripts/agriculture/` |
| Villager manager, executor, navigation and routines | `godot/scripts/npc/` |
| Optional LLM providers, observations, decisions and scheduling | `godot/scripts/llm/` |
| Speech, perception, conversations and bubble presentation | `godot/scripts/social/` |
| Audio buses, music schedule, ambience and gameplay effects | `godot/scripts/audio/` |
| HUD, inventory, dialogue and menu | `godot/scripts/ui/` |
| Developer console, structured dev API, manual NPC control and localhost bridge | `godot/scripts/dev/` |
| Reusable third-person follow camera | `godot/scripts/camera/third_person_camera.gd` |
| Save validation and file writes | `godot/scripts/world/save_manager.gd` |

## World data and rendering

Worlds contain 4×4, 8×8, 16×16 or 32×32 horizontal chunks (Small, Medium, Large and experimental Huge); a save records its own grid, so earlier sizes still load. Each chunk holds one byte per 16×16×64 voxel in a `PackedByteArray`. Coordinates map to chunk and local indexes through `WorldConfig`. Block definitions supply solidity, opacity, display data and atlas faces. Generator versions 6 and 7 add climate biomes, blended terrain, naturally contained low-ground lake basins, narrow sandy shores and biome-specific vegetation; version 6 closed lake edges with retaining banks, version 7 replaces them with graded basins, and every earlier version remains preserved and selectable for old saves. See [biomes](BIOMES.md). Version 11 is the current natural default: it adds the Arid palm-grove layout and the Custom preset's resolved settings without changing any other preset. Earlier generation versions retain their original deterministic terrain and vegetation for old saves; version 10's Arid output is pinned by hash in `godot/tests/test_round7_world.gd`. Generated block hashes are pinned in regression fixtures.

`ChunkMesher` emits visible solid faces, and `ChunkNode` owns the terrain mesh and matching trimesh collision. Water uses a separate non-colliding per-chunk mesh and queued cellular simulation; see [water system](WATER_SYSTEM.md). Boats are lightweight `Node3D` entities owned by `VoxelWorld` with their own kinematic controller and save entries; bucket transfers are atomic inventory-and-world operations in `WaterActions`. Decorative plants are authoritative block IDs but render as per-type `MultiMesh` cutouts without cube collision. Every chunk of a generated world always exists as authoritative data, but only chunks within the draw distance carry rendered geometry and collision: `VoxelWorld` releases surfaces beyond the radius, retains collision for a margin past it, and builds a bounded, nearest-first queue each physics frame. The initial loading pass covers only the region around spawn. See [chunk residency](STREAMING.md). The world prepares generated chunks incrementally with a progress overlay. Farmland and crops are voxel IDs; `Agriculture` keeps a sparse per-plot calendar/moisture index and uploads cropped `MultiMesh` batches for a couple of dirty chunks per frame, without touching terrain collision. Data generation itself is synchronous. A world edit validates the batch before writing, tracks modified chunks, rebuilds the affected mesh and collision, and updates a neighbor when an opacity change crosses a chunk boundary. Decoration-only edits rebuild vegetation without a cube mesh or collision update. `block_changed` invalidates affected villager paths. The [meshing investigation](MESHING.md) records why the face mesher remains in use.

Solid leaves have outward-facing collision triangles. Placement and teleport checks use the centered body footprint. Crouching changes the player capsule height and standing requires clearance. Physically enclosed positions can still require a terrain edit or `unstuck`.

### Canopy and collision rationale

Leaf blocks remain solid. On sloping ground, a canopy one block above the surface once left too little headroom for the 1.7 m player capsule. The generator spaces trunks and seals narrow gaps and shafts inside canopy volumes, including overhangs below the trunk level. A separate physics probe found that two leaf faces had reversed triangle winding, even though the double-sided material made them look correct. The cube table now emits outward-facing triangles on all six sides. Centered placement bounds prevent blocks from being inserted into the negative side of the player capsule. Regression tests cover overhangs, jumps, landings, crouching and all six faces. Generated terrain cannot guarantee an exit from every player-edited enclosure.

### Daylight and graphics

`VoxelWorld.update_daylight()` reads `SimulationClock` in one-game-minute buckets and shares one solar rotation between the procedural sky disk and the scene light. The Low preset uses a sky-only directional node for the basic solar and lunar discs. The scene uses one light-only `DirectionalLight3D` with daylight energy, warmer low-angle light and cool ambient fill after dark. The same clock drives villager routines and saves. Graphics changes refresh the current lighting bucket immediately, including while the tree is paused.

Low uses the existing unshaded terrain tint and baked villager colors. Medium and High shade shared per-world materials using existing voxel face normals and flat villager normals. Both use the Compatibility directional shadow atlas at 2048 pixels. Medium uses one orthogonal map out to 26 blocks. High uses two blended splits out to 44 blocks. Shadows fade before the distance limit and turn off as the sun nears the horizon. Terrain, including voxel tree trunks and canopies, casts via existing chunk meshes. Animated villager body parts cast while eyes, small plant cutouts, loose stones, pickups, labels and tools stay out of the shadow pass. Decorative plant cards use a shared daylight tint, and first-person tool rendering keeps its existing lighting.

Pause → Settings applies the preset and directional shadow override through `Main`. `GameSettings` stores both in `user://settings.cfg`, defaults to Medium with shadows on, and accepts older files that have neither key. Low always disables dynamic shadows and retains the toggle preference for when the player returns to Medium or High. The console's `visuals` command switches the sky background and disk independently of scene lighting.

## Navigation scheduling

Live NPC navigation shares a world-owned, resumable A* and discovery scheduler.
It advances once per rendered frame, independently of accelerated simulation,
and reads authoritative voxels. See [navigation](NAVIGATION.md) for adaptive
budgets, cancellation, invalidation, route reuse and failure semantics.
Transient navigation state is rebuilt after load and is never saved.

## Simulation and transactions

`SimulationClock` advances on every gameplay physics tick unless an explicit developer simulation pause is active. Opening an ordinary in-world interface or the Escape menu only locks player input; it does not pause the SceneTree or world. `sim_pause`, `sim_resume` and `sim_status` control the separate simulation state, independently of `sim_speed`; skipped paused ticks accumulate no delta. The default day lasts 1,200 real seconds. `SurvivalState` tracks satiety, hydration and energy. Baseline simulated hourly drain is 1.6, 2.4 and 1.8 points respectively; movement and work add energy cost. Food and water use inventory transactions. Grounded rest recovers 6 energy per simulated hour. Bed sleep recovers 12 per simulated hour, so substantial recovery takes several in-game hours; changing `day_seconds` changes real sleep time consistently and explicitly paused ticks grant no recovery. The player wakes automatically at full energy or manually. Villagers use the same rates and add routine-aware waking. `Main` advances every actor's needs once from the elapsed clock minutes, so there is no second real-time sleep timer. The HUD reads live state and refreshes slow values periodically. Developer flight and FPS/coordinate displays are temporary session state, not save data.

`Inventory.exchange()` validates debits, credits, stack limits and final capacity before committing. Player inventory has 24 ordered slots, eight in the hotbar. NPC inventories retain their separate capacity and equipped tool. `Recipes` uses the same transaction path for direct crafting. Paid block placement uses a transaction around the world edit. The gameplay guide describes the user-facing rules.

### Timed survival actions

`TimedAction` is the shared timing core for sustained interactions: action type, target, configurable duration, elapsed time, normalized progress and a single completion that cannot be replayed. `HarvestAction`, `CraftAction` and `FarmWork` add their own validation and then call the existing atomic transaction exactly once, on the completing tick, so a cancelled or interrupted action spends and awards nothing. Player and villager work drive the same classes from their own tick deltas, which keeps behaviour identical at any frame rate. All durations, tool effectiveness values and nutritional amounts live in `godot/scripts/survival/survival_balance.gd`.

`SurvivalState.recover()` still debits the consumed item atomically, but now queues the nutrition instead of adding it at once. `tick_restoration()` delivers the queued points from real elapsed seconds for every actor, caps each item at the remaining headroom and is serialized in the actor's `pending` field. The field is optional, so saves written before this round load with an empty queue. The HUD draws a compact action bar under the crosshair and a pending segment on each survival meter; it only reads state. A player harvest creates a collectible ground pile, while an NPC credits its bag.

`BedSites` indexes two-cell bed footprints and builds a low collision body and box-mesh visual. Placement checks support, air, headroom, pickups and actor clearance. Terrain edits cannot obstruct or undermine a bed. Reservations belong to live actors through weak references. Removing a bed emits one removal signal so the player and resting villagers wake and release stale claims immediately. The [NPC guide](NPC_SYSTEM.md) covers bed selection, route budgets and release rules. The player sleeps beside a bed with a camera and HUD indication. Villagers blend their existing model into an oriented sleeping pose while their collision body stays at the approach cell, and a lightweight `Zzz` label marks genuine bed sleep.

## Resource processing stations

Furnaces and campfire cook surfaces are registered stations, not voxels:
`godot/scripts/processing/` owns the recipe table, fuel table, station state and
registries. A station has a multi-stack ingredient inventory, a fuel inventory
(furnaces only), a multi-stack output inventory, selected and locked recipe
IDs, processing progress and a completed cycle count. Recipes declare all
inputs, outputs and compatible station types. Inputs remain available until a
cycle completes; the station validates every required ingredient and enough
output capacity before committing the single inventory transaction. Missing
ingredients or output room pause the cycle without spending furnace fuel.
Explicitly switching recipes resets progress. The older one-input charcoal
recipe uses the same schema and retains its original fuel values and duration.

`Main` advances furnaces and campfire cooking with simulation-scaled time, so
processing runs independent of the interface and resident visuals. A campfire
station points at its existing persistent `FireState`; cooking advances only
while it burns and never owns or consumes fuel separately. The normal fire tick
continues burning while cooking is active. Furnace and campfire panels share
validated deposit/withdraw methods. Dragging from the bag into the ingredients
or fuel area calls the same station deposit transaction as Insert; dragging a
station stack back to a bag slot uses an atomic explicit-slot inventory
transfer. Every drop revalidates the current stack, station and target
capacity, so a processing tick or NPC transfer during a drag cannot duplicate
or erase items. Alt-drag transfers one item; ordinary drag transfers up to the
whole source stack and destination capacity. The selection-based Insert/Take
controls remain available. Dismantling recovers all station stacks through
ground pickups and refuses removal if drops cannot safely fit.

Furnaces, campfires, torches and settlement hearths require solid dry support.
The supporting terrain cell is reserved while the structure exists, so a
player or villager terrain edit cannot leave a supported object suspended.
Remove the structure first; its recoverable state is then emitted as ground
pickups. Bed footprints use the same terrain-edit protection.
Furnace rows keep the optional station payload, now including recipe selection
and multiple stacks; campfire cooking is an optional payload associated with
the fire cell. Earlier single-input furnace rows default to automatic recipe
selection, and saves without campfire cooking continue to load unchanged.
Natural cobblestone deposits are gated behind world generation version 14.

## Persistent fire

Campfires and placed torches live in `FireSources`, separate from voxel data
and from their chunk-resident models. `FireState` owns ignited state, remaining
burn and stored fuel; `Main` advances it once per simulation tick, including
when its visual chunk is unloaded. Campfires start unlit with 180 seconds of
fuel, while placed torches carry their individual remaining lifetime. Fire
payloads are optional in format-4 saves, and their terrain support and object
overlaps are checked before a save replaces the session.

`FireLighting` maintains a pool capped at four shadowless OmniLights. It favors
the held torch and selects only resident nearby sources, with sticky selection
to avoid boundary swapping. Furnace light follows useful active processing;
the furnace retains its existing burn time while blocked or out of fuel.
Models use cached low-poly geometry and simple flame animation; fire simulation
does not depend on either models or lights.

## Save and load

`SaveManager` writes JSON to `user://saves/world_save.json` through a temporary file and retains the previous file as `.bak`. The save records seed, dimensions, generation version, modified chunks, player state, villager checkpoints, world clock, ground pickups and placed resource provenance. Unmodified terrain regenerates from the recorded seed and generation version. Bed records add anchor and orientation; supporting chunks are included for validation. Live bed reservations and animation phases are reconstructed from pending intentions. A load wakes the player and revalidates NPC tasks. Social history and perception inboxes are session state.

Current save format 4 stores the player's ordered slots and selected hotbar index. Format 3 hotbar assignments migrate to slots. Formats 1 and 2 still load, with legacy defaults where fields were absent. World-generation version is independent of save format. Validation runs before applying a loaded world, and restored actor positions are checked against edited terrain. Processing recipe IDs, station compatibility, quantities and progress are validated before replacing live state; campfire cooking is rebound to its restored fire. Sleeping states are reconstructed from saved tasks and survival reserves; a load clears live reservations, sleep poses and chat/bubble history, so no stale claim or invalid pose survives it.

## Communication and presentation

`SocialPipeline` validates speaker identity, text, targets and cooldowns before publishing a speech event on `WorldEventBus`. Player chat, scripted villager dialogue and future controllers share this single path. `SpeechBubbleLayer` consumes published speech events for camera-facing world-space bubbles; the activity feed consumes the same events for its persistent text history. Neither presentation layer can change a task, move an actor or execute a command. Bubbles are pooled, bounded to eight active speakers, follow their live actor and hide beyond 20 blocks. Player speech is delivered to villagers inside the normal hearing radius, and each actor's bounded `PerceptionInbox` remains the controller-facing perception window.

## Optional external AI

`LlmVillagerService` is owned by `NpcManager` and starts disabled. All villagers therefore remain deterministic after every spawn and every save load. A player can switch one villager at a time from the console or Pause → AI settings. The controller asks the service for a decision; the service builds a bounded semantic observation, dispatches a single OpenAI-compatible request through an asynchronous `HTTPRequest`, validates the returned JSON and stores the intention. The controller applies it on an unpaused gameplay tick through `VillagerTasks` or `SocialPipeline`, so A* navigation, harvesting, crafting, inventory transactions, speech and survival priorities remain authoritative.

Groq and NVIDIA NIM share the request, response, error and redaction implementation. Only the endpoint and credential variable differ. A deterministic mock provider covers automated tests and never uses HTTP. Credentials come from `GROQ_API_KEY` or `NVIDIA_API_KEY`, with an optional per-user `user://llm.cfg`; they are never written to settings, saves, inspector history or console output.

`LlmScheduler` enforces one in-flight request globally, request/token-per-minute budgets, an optional session budget, request timeouts and bounded retries. `LlmObservationBuilder` exposes only the actor's own inventory, nearby villagers, surface resources in a small radius, perceived speech and bounded memory. Controller generations, actor registration and world identity reject stale responses after switching, removal, reload or regeneration. Disabled AI, missing credentials, timeouts, malformed output and provider errors fall back to deterministic behavior. See the [LLM integration guide](LLM_INTEGRATION.md).

## Audio

`AudioDirector` is one session-level node created by `Main`. It owns the `Music`,
`Ambience` and `SFX` buses (all routed into `Master`), a single music player, the
`MusicScheduler` timing state machine, a bounded pool of eight player effect
voices and a separate three-voice actor pool.
`MusicScheduler` plays one theme at a time: randomized 60–180 second silences,
8-second fades and complete compositions. Day/night changes, derived from the
same solar elevation as the sky, only choose the next theme; they never
interrupt the current track. `AmbienceController` layers wind, water proximity,
intermittent daytime birdsong and a night bed independently of music. Footsteps
read the block under the player and follow movement cadence; harvesting,
collection and consumption call `Player.play_sfx()`, which is null-safe outside
a session. Villager footsteps and task work sounds reach the same director
through `bind_npcs()` and the `VillagerTasks.work_sound` signal. They are
distance-attenuated, cannot take a player voice, and remain presentation-only.
Teardown detaches the director before the world is freed, so no track or loop
survives a load. Volumes persist in `user://settings.cfg` and apply live
from Pause → Settings. See [audio](AUDIO.md) for behaviour and asset provenance.

## Boundaries and debugging

The developer console is a player UI with a registry of explicit, validated commands. It calls ordinary gameplay APIs and cannot execute arbitrary scripts. NPC controllers receive structured task requests and results through `VillagerTasks`; movement, collision, inventory and world edits remain engine controlled. The social system can deliver observations without automatically changing work. Alternative deterministic or external controllers use this same boundary and cannot bypass world validation.

Settlement identity is held in `SettlementRegistry`, separately from the
`FireSources` ignition/fuel state and visual residency. Saves validate the
one-to-one hearth association and unique membership before applying data;
older payloads without settlement records remain valid. The registry owns
stable IDs and member references, while home destinations and hearth visuals
are resolved from authoritative world cells.

Developer tooling sits on the same boundary. `DevApi` holds the structured operations behind the console text, so `npc_action` and its external equivalent build a request dictionary and submit it to `Villager.request_task`; they never teleport an actor or edit an inventory. `NpcManualControl` swaps one villager's decision layer for a controller that requests nothing, cancels its in-flight job through the executor and marks `VillagerTasks.manual_control` so automatic need interruptions stay suspended; disabling restores the previous controller object. `NpcSpectator` owns a generic `ThirdPersonCamera` that follows any `Node3D` and shortens its boom in front of authoritative voxel data, and it restores the player camera when the target is removed or the world reloads.

`DevBridge` is a localhost-only, opt-in socket that reuses the console's registry and `DevApi`. It requires a per-session token, accepts only commands in an explicit allowlist, caps request size and connection count, and writes only into the ignored `godot/.godot/dev_screenshots` directory. Spectating, manual control, the bridge and its token are session state: they are absent from saves and are cleared on teardown or reload, so a save can never restore developer control.

`EditProfiler` records mesh, collision, vegetation and pickup costs. `WorldDiagnostics` reads authoritative chunks to report terrain and accessibility without changing them. Tests exercise generation versions, save compatibility, navigation, player physics, HUD, interactions, NPC work and social behavior. The [development guide](DEVELOPMENT.md) lists commands. Historical measurements and bottlenecks live in [performance notes](PERFORMANCE.md).

## Item and terrain artwork

Author inventory art in transparent 64 ? 64 cells in `godot/assets/items/family.svg`, with six columns per row. Keep silhouettes clear at 24 px. Light the upper-left facets, use ochre wood and umber straps, and shade warm gray stone toward mauve. Use a three-quarter view for materials and a diagonal grip for tools. The last two cells contain shovel and hoe studies for future use. Register playable cells in the tool model's ordered cell list.

Both equipment attachments use the same cached mesh. The 0.48-unit shaft has seven sides, with the grip near its lower end. A tilted collar binds a faceted head to the shaft. The inventory, hotbar and dropped items share cached atlas regions. Each pile uses one unshaded billboard at 0.0075 world units per art pixel. Animate its sprite offset to keep its collection position fixed.

Terrain textures come from a tiered atlas (`godot/scripts/world/terrain_atlas.gd`): 64 px tiles inside 128 px padded cells on Medium and High, and the original 16 px tiles inside 32 px cells as the Low fallback. One sheet, one material and one surface per chunk at every tier. Keep variation broad enough to read at walking distance. Use the crossed-card vegetation atlas for blossoms and berry bushes, and a shared low-poly cluster for attached stone deposits.

## Environmental presentation

VoxelWorld samples SimulationClock once per displayed game minute. Sun elevation drives the sky gradient, twilight warmth, ambient light, vegetation tint, and exponential distance fog. The enhanced sky shader uses the sunlight direction for its solar disc and the opposite direction for the moon. Stars use a direction-space grid. Clouds scroll a seamless 256-pixel noise texture above the horizon. Coverage and speed are shader uniforms. The Compatibility renderer uses ordinary environment fog and the existing tonemapper.

Plant cards share a world-local shader material across MultiMesh batches. Instance position sets the phase and local vertex height weights displacement. Stone deposits use their existing material. Villagers already receive the world-local vertex-color material at setup, including per-pixel light on Medium and High.

ChunkMesher copies opaque occupancy into a padded chunk volume for AO. Each face corner samples the two adjacent cells and their diagonal in the plane outside the face. Two occupied sides produce maximum shading. Otherwise the three samples sum to a level from zero to three. Each level reduces brightness by 5.5 percent. Asymmetric faces choose the interpolation diagonal from opposite corner sums. Opacity changes at a chunk corner also invalidate the diagonal chunk. AO preference changes queue visible terrain through the worker scheduler in gameplay; synchronous direct callers retain the incremental surface refresh path.

## Runtime terrain rebuild scheduling

Gameplay coalesces runtime edits and streaming requests in `TerrainJobs`. Voxel
writes, water activation and navigation invalidation commit immediately. Workers
compute geometry from copied neighbourhoods; matching mesh and collision are
applied on the main thread after revision and residency validation. At most two
ready results apply per stream step within its time slice. A frame with no ready
result does not wait. Individual engine calls can exceed the slice. Dirty
collision retains physical residency but blocks actor movement until replaced.
Saving reads authoritative bytes while geometry is pending. World replacement
and full rebuilds join workers and cancel their queued results. Water-only
changes continue to rebuild only the separate surface. Direct synchronous worlds
retain the legacy runtime rebuild queue.

### Terrain worker ownership

Gameplay terrain streaming uses `TerrainJobs` to compute geometry from copied
chunk neighbourhoods. Workers never access live world bytes or create meshes,
scene nodes or physics shapes. `VoxelWorld` validates source revisions and
residency before main-thread application. Terrain and water share a configurable
two-job budget; direct deterministic callers retain synchronous meshing. See
[streaming](STREAMING.md) for lifecycle and collision readiness details.
