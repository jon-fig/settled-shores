# Villager system

Villagers have deterministic controllers and local execution. A controller chooses a high level intention. `VillagerTasks` validates it, and the engine handles pathfinding, timing, collisions, inventory and results. The [architecture guide](ARCHITECTURE.md) covers the world and save boundaries; the [gameplay guide](GAMEPLAY.md) covers player interaction.

## Definitions and manager

`NpcDefinition` supplies Ada, Milo and Tess with stable IDs, appearances and scripted dialogue. `VillagerModel` builds a rigid, faceted body and poses walking, working, eating, drinking, resting and bed sleep. `NpcManager` spawns, registers, removes and restores actors; limits the live population; and exposes `npcs`, `npc_info`, `npc_visit` and `npc_debug` through the developer console. Removed actors cannot keep a bed reservation because claims use weak references.

## Controller boundary

`VillageController` provides a small stocking routine and inherited seeded wandering. `NpcController` is the controller interface. Any controller can call `request_task()` with a structured dictionary and inspect the result, but the executor still validates the action and performs world changes. `LlmVillagerController` is optional and off by default; it asks the LLM service for a high-level intention and applies it through the same executor.

| Request | Arguments |
| --- | --- |
| `gather` | `resource` is `wood`, `stone` or `food`; optional `quantity` is 1–32 |
| `craft` | `recipe` is a defined output item ID; optional `quantity` is 1–32 batches |
| `move` | `destination` is a three-integer standing cell |
| `eat`, `drink`, `rest` | No arguments |

Only one task runs at a time and at most one ordinary job is suspended for a critical need. Requests return a pending acknowledgement or a failure reason. Terminal results include the action, status and, for gathering, committed quantity. A task has 90 seconds of active time and two target retries. Cancellation returns the units already collected. Resuming a job revalidates route, resource, equipment and inventory. Saved checkpoints retain committed progress and time budget; transient search and animation state restart after load.

## Developer control

`npc_control ID on` swaps one villager's controller for a `ManualController`
that never decides, so it stops choosing destinations, work or rest on its own.
The switch cancels any job already running through the normal executor (partial
gathering results are still reported) and sets `VillagerTasks.manual_control`, a
flag that suspends automatic need interruptions for that villager only — without
it, critical hunger or thirst could silently replace the developer's order.
Other villagers are unaffected.

`npc_action ID ACTION [ARGS]` builds a request dictionary, validates it with
`VillagerTasks.validate_request` and submits it with `Villager.request_task`, so
navigation, harvesting, crafting, eating, drinking and resting run through the
same mechanics, timing and failure paths as autonomous work. `npc_status ID`
reports controller, task, path state, swimming state, needs and the last failure;
`npc_cancel ID` cancels through the executor. `npc_control ID off` restores the
controller object that was active before manual control, preserving its internal
state.

Manual control is session state. It is not written to a save, a reload returns
everyone to their deterministic controller, and `NpcSpectator` follows a villager
without altering its behavior at all. See the
[developer testing guide](DEVELOPER_TESTING.md).

## Optional LLM controller

`NpcManager.llm` owns a disabled `LlmVillagerService`. The console commands `npc_controller ID llm|local`, `npc_llm_info ID`, `npc_llm_pause`, `npc_llm_resume` and `npc_llm_stats`, plus Pause → AI settings, switch one villager independently. Switching preserves identity, appearance, position, inventory, needs, active work and session memory. A pending response belongs to the old controller generation and is discarded. Loading a save returns everyone to deterministic control and starts no requests.

Observations include the actor's own needs, activity, inventory and equipment, nearby villagers, surface resources within eight blocks, nearby beds, received speech, recent outcomes and bounded remembered resource locations. Other inventories, underground resources and unrestricted world data are excluded. The existing eight-block hearing radius and perception inbox remain the only speech delivery path. Explicitly addressed speech is prioritised; undirected villager chatter does not start a decision, which prevents uncontrolled model-to-model conversation loops. A conversation may receive at most two replies from the same listener, with a 30 second per-speaker cooldown.

The shared scheduler allows one request at a time and enforces 12 requests and 12,000 tokens per minute by default, a configurable output reserve of 256 tokens and an optional session budget. Provider-reported usage is tracked separately from local estimates. Requests are event-driven, not per-frame: initial idle, task completion, directed speech, blocking and at most one idle reconsideration per configured interval (15 seconds by default). Any failure falls back to the deterministic controller. See the [LLM integration guide](LLM_INTEGRATION.md).

## Navigation and resource discovery

`VoxelNavigation` runs bounded grid A* over authoritative voxel cells, independent of rendered chunk meshes. It allows four cardinal moves, one-block step-ups and drops of up to three blocks, plus weighted water surface nodes: the passable cell above the topmost water block. Land costs 1.0, one- or two-deep water 1.5 and deeper water 3.0, with small entry and exit surcharges. Interaction positions still require real standing cells, so villagers finish gathering and hydration on dry ground. A normal query expands at most 1,500 nodes. World edits invalidate affected paths, and a motion watchdog permits bounded replanning before reporting a blocked route.

`Villager` executes those routes with buoyancy instead of gravity while in water, swims at 1.8 m/s, hops onto a one-block bank to exit, and resumes walking on the next land cell. No separate swimming tool or LLM instruction is required. Terrain edits that remove the crossing invalidate the route and trigger the existing bounded replan or a blocked result, rather than sinking or walking on water.

Buoyancy is a property of **being in water**, not of the swim pose. A short
probe from above the feet finds the topmost water block and counts the column
beneath it, so a villager that has sunk into a puddle still sees the surface and
is held there instead of falling to the bed and losing the water probe. The
navigation cost split is one- or two-deep water as wading and three or more as
swimming; `swimming` (the pose and pace) enters at depth three and exits at two,
with separate height thresholds, so a step-up cannot oscillate the state.
`swim_depth` is exposed for `npc_info` and tests.

A one-block rise is still climbed with a single step impulse, but the impulse is
applied only when the body is not already rising and at most once per 0.35 s.
Previously it was rewritten every tick, cancelling gravity and launching the
villager about two blocks up; in a one-deep crossing this happened 65 times.
Wading contact also enables the bank-exit impulse. For 0.70 s after that
impulse, buoyancy yields to gravity so the hop keeps its vertical arc instead
of being pressed back to the water surface. A bounded real-physics regression
crosses a one-block-deep channel and reaches a bank one block above its surface.
Water waypoints compare against the real water surface, so flowing levels below
the integer cell top are accepted. `npc_tick`, `npc_replans` and
`npc_stuck_strikes` are available in `profile report` for spike attribution.

`VillagerModel` blends an original prone stroke in and out with
`SWIM_BLEND` (0.22 per second of blend). While swimming the torso pitches
forward, the arms alternate a forward reach and a pull, and the legs kick; the
stroke speed follows movement speed. A swimmer that stops moving treads water
with a slow scull instead of freezing, and the pose blends back to walking on
leaving the water. The contact shadow is hidden while swimming. The sleep pose
and the swim pose both own the model's root transform; only one can be active,
so the render loop leaves that transform alone while the sleep blend is running
instead of dropping the bed anchor. No animation clip is used: the transforms
are procedural, so there is no state machine to desynchronise.

`water_phase3_smoke.gd` verifies a full route: a villager on dry land is given a
destination across a three-block-deep channel, walks to the water, enters it
voluntarily, crosses while the swim pose blends in and animates, climbs the far
bank, finishes at the goal at land height, stops swimming, blends back to
walking, and then replans when a block is placed across its return route. It
also checks that the swim state flips only twice (in and out) and that one- and
two-block channels are waded with zero step-jump impulses, no swim pose and no
vertical excursion above the water surface.

`ResourceSearch` explores at most 900 reachable standing cells, 12 per tick. It also scans up to 64 loaded surface columns per tick in an outward spiral of radius 32 (a 65×65 column area), tests accessible adjacent work sites and can probe eight routes at 256 nodes each. A search is tied to its starting cell and restarts from the villager's new cell if it moves. Harvesting checks reach, line of sight, tools, ownership and capacity at the work site.

The two searches answer different questions. The **column spiral** decides whether a matching resource exists in the area and where its work sites are. The **walkable flood** only supplies reachable standing cells. Round 5 corrected a reporting defect caused by conflating them: in a Huge forest with plenty of trees but no berries in range, the flood hit its 900-cell limit and the result was reported as `SEARCH_BUDGET_EXHAUSTED` — "No reachable resource in the search area" — even though the area scan had completed with zero candidates. The result was conclusive and is now `RESOURCE_NOT_FOUND`. A blocked path probe also no longer abandons the remaining columns of that tick; it moves on to the next candidate, so one unreachable tree cannot consume all eight probes.

Diagnostic results distinguish `RESOURCE_NOT_FOUND` (area fully scanned, no match), `RESOURCE_UNREACHABLE` (matches found, none with a valid approach route), `NO_VALID_INTERACTION_POSITION` and `SEARCH_BUDGET_EXHAUSTED`. Only the last means the search was inconclusive, and its message says the area was not fully checked. Every result carries origin, resource, candidates, explored cells, area-completion and truncation flags, resource and path probes, and the last rejection. `npc_info ID` shows the full result plus a compact `Last search:` line with `area_complete` and `budget_exhausted`, so a budget shortfall is never presented as proof that no resource exists. Equipment, changed targets and blocked routes have separate result details.

## Inventory exchange

Aim at a villager, press E to talk, then choose **Trade items…** in the dialogue window. The conversation closes and a two-column window opens: your inventory on the left, the villager's on the right. Click a slot to select it, set the quantity, then use **Give →** (you to villager) or **← Request** (villager to you). Esc or the Close button ends the exchange. The window uses the ordinary HUD theme, slots and item icons and fits 1366×768.

Transfers call `Inventory.transfer`, which plans both sides before publishing either change: the source must hold the full quantity, the destination must have space within its stack limits, and neither side is modified if either check fails. The selected quantity and source side are revalidated against the live inventory at the moment of transfer, the window refreshes when either inventory changes (for example an NPC task consuming a stack), and it closes if the villager is freed or leaves the 3.4 m interaction range. Give is enabled only for a player-side selection; Request is enabled only for a villager-side selection. Give feedback names the player as giver; Request feedback names the villager as giver. No movement reservation is held during exchange: villagers continue their normal needs and tasks, and the panel closes if its target walks away. A conversation temporarily uses the existing interacting state, preventing that villager from moving until the conversation ends; the rest of the world continues. There is no acceptance roll and no currency: for this initial utility the policy is permissive, and it is centralised in the transfer call so a future economy can replace it. The interface is available with deterministic controllers and never requires an LLM provider or network access.

## Survival and daily routine

Needs latch below 35. A reserve at 12 or below can interrupt ordinary work. Moderate needs wait for work. A failed need action backs off for 30 seconds. The latch releases once the reserve plus its pending gradual restoration rises above the low threshold, and an actor never starts a second action for a reserve that is already restoring food. One real meal therefore ends the hunt and the villager returns to work instead of emptying the bag. Critical hunger can harvest berries during a meal task, and drinking can refill an empty flask at a reachable source or flowing water, including a bank across a swimmable lake. Grounded rest needs floor contact and recovers 6 energy per simulated hour, completing at 80 energy.

Villagers use the player's timed actions rather than instantaneous equivalents. `HarvestAction` covers gathering and mining, `FarmWork`/`VillagerFarming` cover the farm strokes, and `CraftAction` covers crafting; the executor advances them with its own tick delta, revalidates the target, tool and inventory before completion, and commits the reward once. A villager can therefore never collect a resource an instant earlier than a player would, and two villagers competing for one block cannot both be paid. Food and water use the same `SurvivalBalance` values and the same gradual restoration, delivered by the session loop.

`DailyRoutine` offsets phase boundaries by up to 30 minutes per actor using a stable ID hash. Morning and daytime leave idle villagers available for ordinary activity. Evening favors rest at 50 energy or below; night favors it at 72 or below. Urgent survival needs can interrupt the routine, including critical thirst or hunger during bed sleep. Time of day does not cancel an active job.

`VillagerRest` ranks beds within 24 blocks, preferring the last successful bed. It considers up to 16 approach routes, one probe per physics tick, with a 256-node A* budget per route. A changed bed registry refreshes an active search, including a villager already using grounded fallback; a moved villager also refreshes its origin. `BedSites` allows one live actor to reserve each shared bed. A villager walks to a valid adjacent cell, enters the sleep pose and recovers about 12 energy per simulated hour. Bed sleep normally lasts 5–8 in-game hours. A normal sleeper wakes at full energy; a maintenance rest may wake at 88 once morning or daytime has arrived. Changing the world clock's day length changes real sleep duration consistently, and pausing grants no recovery. Cancellation, dialogue, interruption, failed travel, actor removal and bed removal clear the claim. When beds are occupied or unreachable, grounded rest remains available at half the bed rate. `npc_info ID` exposes energy, need threshold and eligibility, search origin/radius, nearby bed availability, sleep phase, recovery rate, simulated hours slept, reservation, rejection reason, last rest result and suspended job. High energy can mean a bed is known but not currently needed. Preferences persist; live reservations are reconstructed after load.

## Sleeping presentation

`VillagerModel` blends the existing rigid body into an oriented lying pose anchored to the reserved bed. The anchor stays at the mattress height for the whole blend — the idle-frame animation does not rewrite the model's origin while the pose is active, so a sleeper cannot sink into the floor or ride above the quilt. The pose is aligned with the pillow end, lies along the mattress for every cardinal bed orientation, and blends back to standing on waking, interruption or bed removal. Only villagers genuinely in `sleeping` phase in a reserved bed display the small camera-facing `Zzz` label. The label pulses gently and hides immediately on waking; grounded rest never shows it. The presentation is a single lightweight label per actor, not a new animation loop.

## Audio presentation

Villagers are audible through the same session audio boundary as the player.
`AudioDirector.bind_npcs()` follows `NpcManager` spawns and removals; walking
uses the surface-specific footstep keys and cadence rule, while
`VillagerTasks.work_sound` reports swings, impacts, farming strokes, crafting
and successful eating or drinking. Actor effects use a separate three-voice
pool, fade from full volume within 4 m to silence at 8 m, and never steal one
of the player's effect voices. A paused or fast-forwarded world emits none, and
a missing director, manager or asset leaves villagers silent. Audio is
presentation only: no task, path, transaction or save depends on it.

## Social events and speech

`WorldEventBus` stores a bounded stream of schema-validated events with actor IDs, simulation timestamps, priority and serializable metadata. `NpcManager.speak()` validates speaker, optional target, text and cooldown. The player, deterministic villagers and a future controller all publish through the same `SocialPipeline`; player speech uses the reserved `player` actor ID and the same speech event type. Nearby villagers hear within eight blocks. Directed speech identifies its target and other nearby listeners can overhear. Each actor has a bounded, expiring perception inbox. `ConversationLedger` records short-lived directed exchanges. `AttentionPolicy` classifies observations, but receiving speech does not autonomously change a task. An explicit social action can continue, respond, suspend or resume through the task executor. Dialogue lines are scripted.

`SpeechBubbleLayer` is the shared presentation consumer for speech events. It shows at most eight pooled camera-facing bubbles, replaces a speaker's previous line, hides speakers beyond 20 blocks, and retires bubbles on expiry or actor removal. The player's bubble is lifted behind the first-person camera; a compact HUD `You: ...` line provides immediate local confirmation until a third-person player model exists. The activity feed is the persistent textual record. `get_social_context()` returns an actor's nearby, unexpired pending events and current task for a future controller without global map knowledge. Chat input rejects empty or overlong messages and enforces a one-second player cooldown; text is stored and displayed as plain data, never parsed as commands or rich text.

## Agriculture

Villagers till, plant, water and harvest through the same validated task
executor used by player actions and the developer bridge. `VillagerTasks`
accepts `till`, `plant`, `water`, `harvest` and `fill_bucket`; `VillagerFarming`
resolves a soil cell, claims a plot, equips the hoe or bucket, navigates to a
reachable adjacent work cell and calls `FarmActions.perform`. Reservations use
weak references and are released when a task ends or an actor is removed. Two
villagers cannot claim the same plot at once. Deterministic gardening is bounded
to four local plots and eight village-wide, avoids waiting beside immature crops
and prefers planting material already carried. LLM controllers expose the same
actions with compact farm observations (nearby plots, maturity, moisture,
irrigation, tillable cells, materials and tools). See [Agriculture](AGRICULTURE.md).

## Furnace tending

`VillagerTasks` accepts `tend_furnace` with an optional `station` cell. The
villager finds the nearest station within 24 blocks, walks to a valid
interaction cell, then tops up the station input (wood logs), adds fuel from
its own carried fuel items and collects finished charcoal when the output has
room. NPC service uses the same validated station transfers as the player
interface, so an NPC can never fill a slot the player already filled and can
never award output that has no room. LLM controllers expose the same action
with furnace observations (nearby stations, station state and carried
materials). See [ARCHITECTURE](ARCHITECTURE.md).

## Limits

Wandering candidates are accepted only when bounded navigation finds routes both to the candidate and back to the villager's origin. This filters one-way ledges and drops during ordinary wandering. Resource and bed searches use fixed budgets, so distant, disconnected or enclosed sites may fail. A physically enclosed villager may need a terrain edit. Swimming is surface-only: there is no diving, underwater gathering, oxygen or drowning, and villagers do not operate boats. A swimmer that cannot find a shoreline exit reports a blocked route instead of circling indefinitely. Bed preference grants no ownership. Hearing and bubble visibility use distance without wall occlusion. Speech bubbles are presentation only: they are capped, nearby-only and not an off-screen conversation indicator. Social history, inboxes, conversations and bubbles reset on reload. LLM controller assignment and model memory are session state; AI provider/model/budget preferences are machine settings. Live Groq/NVIDIA compatibility is not covered by automated tests, which use the mock provider. External decisions use structured observations while Godot remains responsible for execution and validation.

The eight authored looks live in `scripts/npc/villager_appearance.gd`, keyed by `vlg_1` through `vlg_8`. Add a look by combining a hairstyle, optional facial hair, collar and waist or shoulder accessories with independent skin, hair, fabric, leather and metal colors. Build and height multipliers adjust the visual proportions around the shared pivots. `humanoid_geometry.gd` batches each pivot's geometry into one mesh and uses one shared vertex-color material. Open and closed eye meshes share the head pivot and switch on the existing sleep signal. Unlisted IDs use the same geometry with colors from their saved appearance.

Console commands such as `npc_info vlg_1` and `npc_visit vlg_1` accept canonical IDs and longer legacy aliases. Loading normalizes legacy numeric IDs before checking uniqueness. A saved Fern at slot eight restores as Leo. The old ID strings still seed wandering and routine offsets for those identities.

## Campfire tending

`VillagerTasks` accepts bounded `tend_campfire` requests. It navigates to a
nearby campfire, adds one compatible carried fuel item when there is room, and
ignites it when it has fuel but is out. The LLM observation reports up to two
nearby campfires with burning and fuel state; the optional action parser
exposes the same validated request. Villagers do not schedule fire maintenance
automatically, and torch-lighting actions remain player-facing in this round.

With a supported `recipe` field, `tend_furnace` and `tend_campfire` use the
same validated station transfers to deposit carried ingredients, select that
recipe and collect completed outputs or returned containers. The action reports
missing ingredients or unavailable campfire heat. Villagers recognize prepared
foods through the shared nutrition and gradual-restoration system, prefer a
meal that better addresses their current needs, and atomically recover a wooden
bowl when eating soup or stew. The LLM prompt and bounded observations expose
available recipes and nearby station state; state changes do not increase the
request schedule. Cooking remains an explicit task request rather than an
autonomous multi-step plan or persistent job.

## Swimming alignment

Buoyancy and navigation keep the authoritative collision body at the water
surface. The rendered model receives a blended 0.85 m downward offset and a
0.45 rad forward pitch, placing the torso and arm strokes in the water with only
the head just above it. A smaller offset left an upright villager hovering over
the lake. Both offsets are visual-only and do not change collision, shoreline
exits, the shared skeleton or model proportions.

## Settlement home membership

A settlement registry records each settlement's id, name, hearth cell, radius
and member villager ids. A villager may be a member of at most one
settlement; `world.assign_villager_home(villager_id, settlement_id)` assigns
membership and the assignment persists in the save data.

Villagers with a home settlement walk back to a reachable cell near the
hearth when their energy drops below the shared `HOME_RETURN_ENERGY`
threshold or when night begins. Rest prefers an accessible, unoccupied bed
within the home settlement radius; without one the villager rests at its
current location.
