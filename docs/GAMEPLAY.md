# Gameplay

Settled Shores is a first-person voxel sandbox. See the [README](../README.md) for installation and the [developer guide](DEVELOPMENT.md) for test commands.

## Starting a world

Choose Small (64 × 64 blocks), Medium (128 × 128, the default), Large (256 × 256) or experimental Huge (512 × 512), optionally set a seed, then create a world. Island type is separate from size: Temperate, Highland, Tropical, Arid or Custom. Custom copies a base environment and exposes land coverage, terrain elevation, rocky terrain, tree cover, ground vegetation, stone abundance and inland water; reset returns every control to the base. Custom islands are advanced mode, and selecting a standard type never inherits a Custom edit. Continue loads the single saved world. A day lasts 20 real minutes by default. Ordinary gameplay interfaces and the Escape menu lock player input but do not stop the world. The developer console has separate explicit simulation pause commands. F5 saves and F9 reloads. The pause menu also saves and returns to the main menu.

In Pause → Settings, choose an Internal Resolution from 1280×720 up to 1920×1080, or Native to match the window. This controls the 3D render buffer only: borderless and fullscreen keep the display size, and windowed mode keeps its current window size. Higher settings supersample for cleaner edges; lower settings reduce 3D work for weaker hardware. The choice persists between sessions. Medium adds a moving cloud layer, moon and stars, gentle vegetation sway, contact shading in block corners, and a light distance haze. High increases fog density and shadow range. Low uses the basic sky and baseline lighting. Switch fog, clouds, vegetation sway, voxel AO or directional shadows individually on Medium and High. Low remembers these choices for the next time you switch back. AO changes update one visible chunk per frame. Preferences carry over between sessions.

Pause → **AI settings** optionally enables external-model control for individual villagers. Choose Groq or NVIDIA NIM, enter a model identifier, enable external requests and select villagers. Credentials are supplied outside the game with `GROQ_API_KEY` or `NVIDIA_API_KEY`; the page reports only whether a key is present. Villagers remain deterministic until selected, and the game is fully playable with AI disabled or offline. See the [LLM integration guide](LLM_INTEGRATION.md) for setup, limits and manual testing.

## Controls

| Input | Action |
| --- | --- |
| WASD / mouse | Move / look |
| Space / Shift / Ctrl | Jump / sprint / crouch |
| I | Inventory, crafting, supplies and grounded rest; select or hold a stack, then use **Drop 1** or **Drop stack** to place it on safe ground in front |
| 1–8 / wheel | Select one of eight hotbar slots |
| Hold left click | Harvest an aimed voxel or bed; hold on a furnace, campfire, torch or hearth to dismantle it |
| Right click | Use selected food or flask, refill a flask, fill/pour a bucket, water farmland with a filled bucket, plant seeds, or place a selected item |
| E | Sleep in an aimed bed, wake, talk to a nearby villager, or handle a boat: board, stand up, sit down, step off |
| T | Open player chat; Enter sends and Esc cancels |
| Esc | Wake, close inventory, dialogue or chat, or pause |
| B / R | Toggle creative structure preview / rotate it |
| V | Toggle first-person hand or tool |
| F1 / F3 | Toggle HUD / performance overlay |
| F5 / F9 | Save / reload world |
| H | Toggle help overlay |
| Backtick | Open or close developer console |

Developer console commands include `sim_pause`, `sim_resume`, `sim_status`, `fly [on|off]`, `fps [on|off]` and `coords [on|off]`. Simulation pause is explicit and independent of simulation speed; the console stays responsive, and resuming does not apply elapsed wall-clock time as a catch-up step. Flight preserves collisions; Space ascends, Ctrl descends, and WASD moves horizontally. Disabling flight restores gravity. The compact FPS and XYZ displays can be enabled independently and update four times per second. Bed sleep recovers about 12 energy per simulated hour, so a tired character normally sleeps for several in-game hours; the player wakes at full energy or immediately with E or Esc.

Controls use physical key codes registered in `godot/scripts/core/input_actions.gd`. The game also handles mouse buttons and wheel in the player and building scripts.

## Survival and gathering

The HUD shows satiety, hydration and energy from 0 to 100. Their baseline hourly costs are 1.6, 2.4 and 1.8 points in simulated time. Movement adds 0.45 energy per simulated hour and active harvesting adds 1.2 in place of that movement surcharge. Sprinting requires all three reserves above 12. Standing still on firm ground restores 6 energy per simulated hour through the inventory **Rest** action; movement interrupts it. Proper bed sleep recovers 12 energy per simulated hour.

Food and water restore their meters **gradually** over a few seconds. Eating and drinking keep their existing interaction, animation and sound; the points then drip in while the reserve keeps working normally. Until they arrive the meter draws a subtle secondary segment, and saving preserves the pending amount.

| Food | Satiety | Hydration | Delivery |
| --- | ---: | ---: | ---: |
| Wild berries | 4 | 3 | 5 s |
| Carrot | 8 | 3 | 6 s |
| Tomato | 6 | 7 | 6 s |
| Potato | 12 | 1 | 7 s |
| Coconut | 15 | 20 | 8 s |
| Wheat | 3 | 0 | 5 s |
| Full water flask | 0 | 30 | 4 s |

A full flask leaves its empty container and refills beside a reachable spring or pond. Restoration never passes 100: an item eaten at a nearly full meter restores only the headroom that is left. Wheat, potatoes, tomatoes and carrots remain plantable exactly as before.

Gathering and terrain work are sustained interactions. Hold left click until the action completes; releasing it, aiming at something else, walking out of reach, swapping the selected tool or opening a menu cancels the work with no reward. A compact bar below the crosshair shows the current action and its completion, and the block fracture effect keeps its existing stages.

| Action | Bare hands | Matching tool |
| --- | ---: | ---: |
| Berry gathering | 0.6 s | — |
| Harvesting a farmed crop | 0.8 s | — |
| Loose stick collection (reeds) | 0.5 s | — |
| Loose stone deposit | 0.7 s | — |
| Sand removal | 1.5 s | — |
| Dirt or grass removal | 2.0 s | — |
| Tree chopping | 10 s | Axe: 3.5 s |
| Stone mining | No yield | Pickaxe: 4 s |
| Cobblestone mining | No yield | Pickaxe: 3 s |
| Soil tilling | — | Hoe: 1.2 s |

Solid stone and cobblestone still refuse to yield anything without a pickaxe, so the opening progression is unchanged: reeds provide sticks and loose stone deposits provide stone by hand, and a hand-chopped trunk still provides the first log. Player harvests leave collectible ground items. Walking near a pile transfers as much as fits in the bag, and remaining piles persist through saves. Built and natural resources follow different recovery and NPC gathering rules. A completed action and a destroyed target cannot award the same resource twice.

## Inventory and crafting

The player bag has 24 real slots. Slots 0–7 form the hotbar. The inventory supports picking up, merging, swapping, splitting and transferring stacks with mouse or keyboard. Shift-click moves between the hotbar and backpack. Direct recipe crafting shows ingredients, missing quantities and batch output, and commits an atomic inventory exchange. Crafting is sustained as well: **Craft** runs a timer with its own progress meter inside the panel, about a second for simple recipes and 2.5–5 seconds for tools and equipment. Leaving the panel or losing the ingredients cancels the craft without spending anything, and every ingredient is debited only when the timer completes. The plank recipe yields four from one log, and sticks yield four from two planks. Stone axes and pickaxes each cost three stone and two sticks. A stone hoe costs two stone and two sticks. An empty bucket costs three planks; a wooden boat costs five planks. Harvesting tall grass and flowers supplies the first seeds and plantable food; see [Agriculture](AGRICULTURE.md). Villagers gather logs, craft planks and sticks, and collect exposed stone clusters to make their first pickaxe. Generation version 4 adds these clusters to new worlds. Depletion is saved as a block edit. Legacy crafting tables remain loadable but do not unlock recipes.

Craft a **Bed** from four planks and two sticks. Select it in the hotbar and right-click a solid floor. Both cells of the bed need support, clear headroom and room around actors. Aim at a nearby bed and press **E** to sleep. The screen darkens and energy recovers over simulated world time at about 12 points per in-game hour, so substantial recovery takes 5–8 hours. Changing simulation speed changes real sleeping time consistently. The player wakes automatically at full energy or immediately with **E** or **Esc**; removing the bed also wakes them safely. Hold left click to remove the bed, then collect its single pickup. A villager may already have reserved a shared bed.

## Resource processing

World generation version 14 adds natural cobblestone deposits: small coherent patches of cobblestone on exposed rock and slopes, always at least 11 blocks from the spawn and never overlapping existing structures or beds. Cobblestone still mines to nothing, but a pickaxe harvests cobblestone blocks like stone. Crafting is an alternative: 2 stone → 1 cobblestone.

Craft a **Furnace** from 8 cobblestones (5 s). Furnaces are placed like paid furniture, but instead of becoming an item on removal they are recoverable: removing a furnace restores its inventory contents (wood logs, fuel sticks/planks/logs/charcoal and output charcoal) plus the furnace itself as ground pickups. A station occupies its footprint so beds, players and other structures reject that cell.

The furnace interface opens with **E** while aiming at a furnace. It shows a recipe selector, ingredient stacks, fuel, output and status. Drag an item from your bag directly into the ingredient or fuel slots; the target outline turns green when the transfer is valid and red when it is not. Drop onto **Ingredients** or **Furnace fuel** deliberately: a log dragged to ingredients is never auto-routed to fuel. Drag station stacks, including completed output, back onto a player inventory slot. Ordinary dragging moves as much of the stack as fits; **Alt-drag** moves one item. Closing the panel or cancelling a drag leaves inventory unchanged. The **Insert** and **Take** controls remain available as an alternative. Campfires use the same cooking panel for ingredients and completed food, without a fuel slot; settlement hearths currently do not expose a processing interface. Close the campfire panel to refuel or light the fire with the existing controls. Fuel is spent only for a cycle that has all required ingredients and output room: missing input or a full output keeps fuel unconsumed, and interrupted progress resumes when the requirement returns.

Hold left click on a placed furnace, campfire, torch, settlement hearth or bed to dismantle it. Keep the target in view until the progress action completes; releasing the button, moving away or losing the target cancels the action. The item and stored processing contents appear as ground pickups. A furnace containing ingredients, fuel or output preserves every unconsumed stack; already used fuel and ingredients are not refunded. Campfire food and ingredients are recovered, and a hearth returns its structure and remaining fuel. Collect nearby drops if the ground-drop limit prevents safe removal. Terrain beneath supported structures is protected: dismantle the structure before removing its support block.

Fuel values: stick 3 s, plank 6 s, log 18 s, charcoal 40 s. One charcoal is made from one log in 8 s. A cycle needs one log in input and one fuel unit; the cycle consumes the log and the fuel, then produces one charcoal. Existing charcoal behavior and fuel values are unchanged.

Villagers can tend a furnace: a villager carrying logs and fuel near a furnace deposits them into the station, and a villager near a finished charcoal output collects it. See [NPC system](NPC_SYSTEM.md).

Prepared foods use the same furnace processing system. Baked potato uses 1
potato (10 s); bread uses 3 wheat (15 s). Vegetable soup uses 1 carrot,
1 tomato, 1 filled water bucket and 1 wooden bowl (20 s); hearty vegetable
stew uses 2 potatoes, 1 carrot, 1 tomato, 1 filled water bucket and 1 wooden
bowl (25 s). Soup and stew return the empty bucket when processing completes.
Craft 2 wooden bowls from 2 planks (2 s); bowls stack to 16. The bowl is
consumed during cooking and returned atomically when the meal is eaten. If the
inventory cannot fit the returned bowl, eating is refused and the meal stays
in place.

| Prepared food | Satiety | Hydration | Delivery |
| --- | ---: | ---: | ---: |
| Baked potato | 20 | 1 | 8 s |
| Bread | 25 | 0 | 10 s |
| Vegetable soup | 28 | 18 | 10 s |
| Hearty vegetable stew | 55 | 22 | 14 s |

Aim at a campfire and press **F** to open its cooking panel. It supports baked
potato, soup and stew and has no separate fuel slot. Cooking requires an
actively burning fire, uses its existing fuel and pauses with progress
preserved when extinguished or depleted. Fuel continues to burn during
cooking and while the panel is closed. Furnace and campfire use the same
multi-ingredient processing transactions; changing a selected recipe resets
partial progress, and ingredients are consumed only when a cycle completes.
Dismantling a campfire also recovers its stored cooking ingredients and
finished meals. The panel reports a completed meal ready to take when a cycle
has finished and the next batch lacks ingredients. Villagers can request a supported cooking recipe and collect
its products through their bounded tending action, but do not schedule cooking
autonomously.

## Campfires and torches

Craft a **Campfire** from 4 cobblestones and 3 logs (5 s). It is placed on
solid, dry ground with clear space above and starts unlit with 180 simulation
seconds of stored fuel. Aim at it and hold **E** for 2 seconds to ignite it;
press **E** to extinguish a burning campfire. Extinguishing preserves its
remaining fuel. Add one stick (8 s), plank (20 s), log (60 s) or charcoal
(90 s) with right-click while aiming at it. Its total stored and burning fuel
cannot exceed 360 seconds. Fuel exhaustion leaves the campfire in place and
unlit. Dismantling returns a spent campfire that can be placed again but has no
construction fuel.

Craft a **Torch** from 1 stick and 1 charcoal (2 s). Fresh torches stack; lit
and used torches keep their own remaining burn time (300 seconds when fresh).
Hold **E** while aiming at a burning campfire or active furnace to light one.
Changing hotbar slots extinguishes the held torch and saves its remaining fuel.
Press **E** to extinguish it manually. A lit held torch can transfer its flame
to a placed torch, consuming the held instance and combining its remaining
fuel with the placed torch's fuel, up to 300 seconds. Torches can be placed on
clear supported ground; wall mounting is not included. Recovering a placed
torch preserves its remaining lifetime. Fully depleted torches become spent
items. Fire continues burning with simulation speed even when its chunk visual
is unloaded; pausing stops it. Local fire lights are limited to four nearby
sources, and inactive furnaces do not glow. Fire does not spread or damage the
world.

## Speech bubbles and player chat

Villagers show a short world-space speech bubble above their head when they speak in dialogue. Bubbles face the camera, fade after a readable duration and hide when the speaker is more than 20 blocks away. Sleeping villagers in beds show a small animated `Zzz`; grounded rest does not. The activity feed on the right remains the persistent textual record.

Press **T** during normal play to open chat. The input line takes focus, normal editing keys work, **Enter** sends and **Esc** cancels. Messages are limited to 200 characters and a one-second sending cooldown prevents accidental spam. Sent text is published through the same communication pipeline as villager speech, appears in the activity feed as `Player: "..."`, and is available to nearby villagers. Because the player is currently first-person without a visible body, a compact `You: ...` confirmation appears above the hotbar while the underlying player bubble sits out of view behind the camera. Deterministic villagers do not generate automatic replies. A villager explicitly switched to the optional LLM controller may reply and then perform a validated activity, within the same hearing radius and one-second player cooldown.

## Building and interaction

Right-click places a selected survival block and spends one item. Paid placements can return an item when harvested. The developer console can enable free terrain placement. In creative mode, left click breaks and right click places the selected block. **B** previews the wooden shelter template and **R** rotates it. Terrain and furniture placement reject occupied space. Walk near a villager and press **E** to open dialogue. Dialogue can assign gathering work, cancel a task, collect a log or give berries. Aim at a bed to interact with it before nearby villager dialogue.

## Developer console

Press backtick. Enter submits a command, Up and Down browse command history, and output follows new lines unless you scroll up. The console blocks movement and building input while ordinary world simulation continues. Use `sim_pause` and `sim_resume` to pause or resume authoritative simulation; `sim_status` reports its state and speed. Arguments are validated by a command registry. Use `help` or `help COMMAND` for usage. The table follows `godot/scripts/dev/dev_console.gd`.

| Command | Purpose |
| --- | --- |
| `help [COMMAND]` | List commands or inspect one command |
| `time [set HH:MM]` | Show or set the current day’s clock |
| `day_length [SECONDS]` | Show or change seconds per day |
| `sim_pause` / `sim_resume` / `sim_status` | Explicitly pause, resume or inspect world simulation |
| `mode survival\|creative` | Legacy mode selector |
| `terrain_mode [on\|off]` | Show or toggle free terrain editing |
| `display [windowed\|fullscreen\|borderless]` | Show or change display mode |
| `pos` | Show player position |
| `tp x y z` | Teleport using three space-separated numbers |
| `unstuck` | Search for a safe nearby position |
| `spawn` | Return to world spawn |
| `fps` | Show FPS, cap and V-Sync |
| `vsync on\|off` | Set V-Sync |
| `fps_limit N` | Set FPS cap; 0 uncaps it |
| `chunks` / `seed` | Show world dimensions / seed |
| `edit_stats` | Show recent edit timings |
| `profile on\|off\|reset\|report` | Enable, disable, reset or print the performance profiler (off by default) |
| `viewmodel on\|off` | Toggle the held model |
| `npcs` | List active villagers and IDs |
| `nav_stats` | Inspect the shared navigation queue and recent CPU workload |
| `npc_info ID` | Inspect position, path, task, needs, routine and bed state |
| `sleep [ID]` | Show player or villager sleep phase, recovery rate and simulated hours slept |
| `say TEXT...` | Publish a test speech event from the player |
| `speech [COUNT]` | List recent speech events and active bubble count |
| `npc_debug on\|off` | Toggle navigation diagnostics |
| `npc_visit ID` | Teleport near an existing villager |
| `npc_spawn` | Spawn a villager near the player |
| `npc_controller ID llm\|local` | Switch one villager's decision controller |
| `npc_llm_info ID` | Inspect the latest LLM observation, decision, validation and usage |
| `npc_llm_pause` / `npc_llm_resume` | Stop or resume new external AI requests |
| `npc_llm_stats` | Show request, token and queue statistics |
| `npc_list` | List villagers with state, controller and manual-control flag |
| `npc_status ID` | Show controller, task, path, needs, swim state and last failure |
| `npc_actions` | List the actions `npc_action` accepts |
| `npc_action ID ACTION [ARGS]` | Dispatch one validated action through the normal executor |
| `npc_cancel ID` | Cancel that villager's current action |
| `npc_control ID on\|off` | Take temporary manual control, or hand the villager back |
| `spectate ID\|off` | Follow a villager with the third-person spectator camera |
| `spectate_orbit YAW PITCH [DISTANCE]` | Aim that camera without the mouse |
| `screenshot [PATH]` | Save a frame under `godot/.godot/dev_screenshots` (windowed runs only) |
| `dev_bridge [on\|off\|status]` | Enable the localhost JSON bridge for external agents |
| `visuals on\|off` | Toggle the procedural sky and sun disk |
| `save` / `load` | Save / reload the world |
| `clear` | Clear console output |

The console also accepts a leading slash for command names. Teleports validate bounds and collision; `unstuck` reports failure when no safe nearby location exists.

Villager observation and scripting (`npc_list`, `npc_status`, `npc_action`, `npc_control`, `spectate`, the bridge and its Python client) are covered in the [developer testing guide](DEVELOPER_TESTING.md). Manual control and spectating are session state and are never written to a save.

## Saves and settings

World data lives at `user://saves/world_save.json`, with a `.bak` previous-save copy. The loader regenerates unedited terrain using the saved seed and generation version, then applies edited chunks and restores player and villager state. Save format 4 includes ordered player slots, pickups, needs, tasks and placed beds with orientation. Bed reservations and social event history are rebuilt or cleared on reload. Older save formats remain supported. Machine preferences such as display mode, internal resolution, V-Sync, HUD visibility and AI provider/model/budget settings live in `user://settings.cfg`. Credentials do not. Controller assignments and model memory are session state: loading a save returns every villager to deterministic control and starts no external requests.

## Limitations

The map is finite and has one save slot. Water flows in bounded local updates and placed or removed water persists; there are no currents or tides. The shelter is the only structure template. Distant or enclosed resources may be beyond a villager’s search budget, and physically enclosed villagers may require a terrain edit. Bed search is bounded; a villager can use grounded rest, at half the bed recovery rate, when a reachable bed is unavailable. Speech, bubble presentation and perception records are session state; speech bubbles show at most a small nearby set and are not an off-screen conversation indicator. Hearing and bubble visibility use distance without wall occlusion. The player has no third-person body model yet, so their own bubble is not normally visible in first person. External AI is optional and automated checks use a mock provider; live Groq and NVIDIA NIM compatibility requires manual configuration and testing. LLM perception scans surface resources in a small radius and does not expose hidden terrain.

## Water

Water is non-solid. Swim with Space to ascend and Ctrl to descend; holding Space
against a shoreline assists exit. Submerging the camera applies an underwater
tint. There is no oxygen limit. Refill flasks beside any reachable source or
flowing water. Villagers can wade and swim across suitable water and use dry
banks for hydration. Flowing water spreads over ledges into lower ground and
drains when its source is removed, so digging beside a lake is safe: the water
seeks its own level and settles.

### Boats

Select the wooden boat item and right-click supported open water to place one.
Walk close and press **E** to board; you sit at the oars with **W/S** to row and
**A/D** to steer. One key covers the rest of the interaction, and the HUD label
says which one it is:

- Seated, **E** stands you up on the deck.
- Standing aboard, **E** while aiming at the boat sits you back down.
- Standing aboard, **E** aimed elsewhere steps you off onto the nearest safe
  ground, or into the water when the banks are blocked.

You can walk around the deck while standing. The boat keeps floating whether or
not anyone is in it, and it stays floating after you step off. A boat over
removed water is stranded rather than sunk, and can still be recovered by holding
left click on it when unoccupied. Saving while seated or standing aboard restores
that state, and the boat is never duplicated by a reload.

An empty bucket fills from a full source with right click and pours a source
onto a clear reachable cell. Flowing water refills flasks but cannot fill a
bucket. A boat is placed on open water with right click; **W/S** row, **A/D**
steer and **E** steps off. Press **E** while aiming at an unoccupied boat to
board it. Hold left click on a boat to recover it as an item. Placed boats and
both bucket states survive saves.

Developer commands `water_info`, `water_stats`, `water_cell X Y Z`,
`water_source X Y Z [remove]` and `boats` support controlled tests; see [water
system](WATER_SYSTEM.md). Farming inspection uses `farm_info X Y Z`,
`farm_stats`, `crop_list`, `sim_speed` and `time_advance`; see
[Agriculture](AGRICULTURE.md) and [developer testing](DEVELOPER_TESTING.md).

Walking or jumping beyond a boat's deck automatically releases its interaction
state in place. No extra E press is required and leaving physically never pulls
the player back toward the hull. Paddle strokes stop when rowing input ends or
the player stands up, even while the boat is still coasting.

## Settlement hearths and registry

A settlement is a permanent hearth. The `settlement_hearth` item (recipe:
12 cobblestone, 6 logs, 8 craft seconds) is placed on clear ground with the
building tool; the hearth registers a fire source of kind `hearth` with 360
seconds of initial stored fuel and a 900 second fuel capacity. Hearths start
unlit and use the shared fire state, so fuel, ignition and extinguishing work
like any other fire source.

The registry (`world.settlements`) stores each settlement id, name, hearth
cell and radius 24, plus member villager ids. Assign a villager with
`world.assign_villager_home(villager_id, settlement_id)`. A villager may have
at most one home settlement. Villagers with a home walk back near the hearth
when their energy drops below `SurvivalBalance.HOME_RETURN_ENERGY` or during
the evening/night routine; urgent critical needs take priority and cancel the
walk.

For a simple in-game setup, open the developer console with **`** and use
`settlement_list` to find the generated ID, `settlement_name ID NAME...` to
name it, and `settlement_assign VILLAGER_ID SETTLEMENT_ID` to assign a home.
The hearth prompt displays the settlement name. Right-click a valid fuel item
while aiming at a campfire or hearth to refuel it; **E** lights or extinguishes
the hearth. Hearth cooking is deferred; ordinary campfires retain the cooking
panel.

Removing a hearth with `world.remove_settlement_hearth(cell)` recovers the
remaining hearth fuel as wood items and clears the settlement and any home
memberships.
