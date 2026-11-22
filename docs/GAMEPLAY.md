# Gameplay

Good Blocks is a first-person voxel sandbox. See the [README](../README.md) for installation and the [developer guide](DEVELOPMENT.md) for test commands.

## Starting a world

Choose Small (4×4 chunks), Medium (6×6) or Large (8×8), optionally set a seed, then create a world. Continue loads the single saved world. A day lasts 20 real minutes by default. Pausing, inventory, dialogue and console input suspend simulation. F5 saves and F9 reloads. The pause menu also saves and returns to the main menu.

## Controls

| Input | Action |
| --- | --- |
| WASD / mouse | Move / look |
| Space / Shift / Ctrl | Jump / sprint / crouch |
| I | Inventory, crafting, supplies and grounded rest |
| 1–8 / wheel | Select one of eight hotbar slots |
| Hold left click | Harvest aimed voxel or bed in survival |
| Right click | Use selected food or flask, refill a flask, or place a selected item |
| E | Sleep in an aimed bed, wake, talk to a nearby villager or close dialogue |
| Esc | Wake, close inventory or dialogue, or pause |
| B / R | Toggle creative structure preview / rotate it |
| V | Toggle first-person hand or tool |
| F1 / F3 | Toggle HUD / performance overlay |
| F5 / F9 | Save / reload world |
| H | Toggle help overlay |
| Backtick | Open or close developer console |

Developer console commands include `fly [on|off]`, `fps [on|off]` and `coords [on|off]`. Flight preserves collisions; Space ascends, Ctrl descends, and WASD moves horizontally. Disabling flight restores gravity. The compact FPS and XYZ displays can be enabled independently and update four times per second. Bed sleep restores energy over time and lasts 25 seconds before automatically waking; E or Esc can wake the player sooner.

Controls use physical key codes registered in `scripts/core/input_actions.gd`. The game also handles mouse buttons and wheel in the player and building scripts.

## Survival and gathering

The HUD shows satiety, hydration and energy from 0 to 100. Their baseline hourly costs are 1.6, 2.4 and 1.8 points in simulated time. Movement adds 0.45 energy per simulated hour and active harvesting adds 1.2 in place of that movement surcharge. Sprinting requires all three reserves above 12. Berries restore 45 satiety. A full water flask restores 55 hydration and leaves an empty flask, which can be refilled beside a reachable spring or pond. Standing still on firm ground for three real seconds restores 60 energy through the inventory **Rest** action. Movement interrupts it.

Hold left click on a visible block to work until it breaks. Logs come from trunks; a pickaxe is required for stone. A faster matching tool reduces the work time. Player harvests leave collectible ground items. Walking near a pile transfers as much as fits in the bag, and remaining piles persist through saves. Built and natural resources follow different recovery and NPC gathering rules.

## Inventory and crafting

The player bag has 24 real slots. Slots 0–7 form the hotbar. The inventory supports picking up, merging, swapping, splitting and transferring stacks with mouse or keyboard. Shift-click moves between the hotbar and backpack. Direct recipe crafting shows ingredients, missing quantities and batch output, and commits an atomic inventory exchange. The plank recipe yields four from one log, and sticks yield four from two planks. Wooden and stone tools use planks or stone plus sticks. Legacy crafting tables remain loadable but do not unlock recipes.

Craft a **Bed** from four planks and two sticks. Select it in the hotbar and right-click a solid floor. Both cells of the bed need support, clear headroom and room around actors. Aim at a nearby bed and press **E** to sleep. The screen darkens and energy recovers at 3.6 points per real second for a 25-second sleep; press **E** or **Esc** to wake early. Hold left click to remove the bed, then collect its single pickup. A villager may already have reserved a shared bed.

## Building and interaction

Right-click places a selected survival block and spends one item. Paid placements can return an item when harvested. The developer console can enable free terrain placement. In creative mode, left click breaks and right click places the selected block. **B** previews the wooden shelter template and **R** rotates it. Terrain and furniture placement reject occupied space. Walk near a villager and press **E** to open dialogue. Dialogue can assign gathering work, cancel a task, collect a log or give berries. Aim at a bed to interact with it before nearby villager dialogue.

## Developer console

Press backtick. Enter submits a command, Up and Down browse command history, and output follows new lines unless you scroll up. The console pauses simulation and blocks movement and building input. Arguments are validated by a command registry. Use `help` or `help COMMAND` for usage. The table follows `scripts/dev/dev_console.gd`.

| Command | Purpose |
| --- | --- |
| `help [COMMAND]` | List commands or inspect one command |
| `time [set HH:MM]` | Show or set the current day’s clock |
| `day_length [SECONDS]` | Show or change seconds per day |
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
| `viewmodel on\|off` | Toggle the held model |
| `npcs` | List active villagers and IDs |
| `npc_info ID` | Inspect position, path, task, needs, routine and bed state |
| `npc_debug on\|off` | Toggle navigation diagnostics |
| `npc_visit ID` | Teleport near an existing villager |
| `npc_spawn` | Spawn a villager near the player |
| `visuals on\|off` | Toggle optional sky and sun |
| `save` / `load` | Save / reload the world |
| `clear` | Clear console output |

The console also accepts a leading slash for command names. Teleports validate bounds and collision; `unstuck` reports failure when no safe nearby location exists.

## Saves and settings

World data lives at `user://saves/world_save.json`, with a `.bak` previous-save copy. The loader regenerates unedited terrain using the saved seed and generation version, then applies edited chunks and restores player and villager state. Save format 4 includes ordered player slots, pickups, needs, tasks and placed beds with orientation. Bed reservations and social event history are rebuilt or cleared on reload. Older save formats remain supported. Machine preferences such as display mode, V-Sync and HUD visibility live in `user://settings.cfg`.

## Limitations

The map is finite and has one save slot. Water is static. The shelter is the only structure template. Distant or enclosed resources may be beyond a villager’s search budget, and physically enclosed villagers may require a terrain edit. Bed search is bounded; a villager can use grounded rest when a reachable bed is unavailable. Speech and perception records are session state, and hearing uses distance without sound occlusion.
