# Developer testing

Developer tooling for observing villagers, driving one of them by hand and
letting an external coding agent talk to a running game without keyboard or
mouse automation. Everything here is a developer feature: it is not part of the
world simulation API, it never enters a save, and villagers themselves have no
access to any of it.

| Layer | Code | Purpose |
| --- | --- | --- |
| Console commands | `godot/scripts/dev/dev_console.gd`, `godot/scripts/dev/console_registry.gd` | Validated text commands, shared by humans and agents |
| Shared operations | `godot/scripts/dev/dev_api.gd` | One implementation behind the console text and the JSON replies |
| Manual control | `godot/scripts/dev/npc_manual_control.gd` | Suspends one villager's decisions and restores them later |
| Spectator camera | `godot/scripts/dev/npc_spectator.gd`, `godot/scripts/camera/third_person_camera.gd` | Third-person follow view of a villager |
| External bridge | `godot/scripts/dev/dev_bridge.gd` | Localhost JSON socket with token authentication |
| CLI | `cli/gb_dev.py` | Dependency-free Python client for that socket |

## Console commands

Open the console with the backtick key. Commands only parse text and call
registered handlers; nothing evaluates GDScript, shell commands or user code.

| Command | Meaning |
| --- | --- |
| `npc_list` | List villagers with ID, state, controller and manual-control flag |
| `npc_status ID` | Controller, task, path, needs, swimming state and last failure |
| `npc_actions` | List the actions `npc_action` accepts and their arguments |
| `npc_action ID ACTION [ARGS]` | Dispatch one validated action to a villager |
| `npc_cancel ID` | Cancel the villager's current action through the executor |
| `npc_control ID on\|off` | Take manual control, or hand the villager back |
| `spectate ID\|off\|stop` | Follow a villager, or return to the player camera |
| `spectate shuffle [seconds]` | Cycle living villagers (default 18 real seconds) |
| `spectate_orbit YAW PITCH [DISTANCE]` | Aim the spectator camera without the mouse |
| `screenshot [PATH]` | Save the rendered frame under `godot/.godot/dev_screenshots` |
| `dev_bridge [on\|off\|status]` | Control the localhost agent bridge |
| `items [GROUP]` | List registered item identifiers, optionally by group |
| `give ITEM_ID [QUANTITY]` | Add a registered item to the player inventory |
| `give_all GROUP [QUANTITY]` | Add every item in a group, reporting what did not fit |

Existing commands such as `npcs`, `npc_info`, `profile`, `water_stats` and
`boats` are unchanged.

### Item grants

Item commands read the authoritative registry in `Items.DEFINITIONS`; there is no
second item table in the console, so a newly registered definition is listable
and grantable immediately. A **group** names one or more categories:

| Group | Categories | Default `give_all` quantity |
| --- | --- | ---: |
| `tools` | `tool` | 1 |
| `consumables` | `food`, `drink` | 8 |
| `materials` | `material` | 16 |
| `all` | every registered item | 1 |

Every raw category (`seed`, `block`, `boat`, `bucket`, `container`, `furniture`,
`station`) is also accepted as a group name.

```
items                     # every identifier with its category and stack limit
items tools
items consumables
give stone_axe 1
give food 20              # the berry stack id is `food`
give_all tools            # one of each tool
give_all materials 4
give_all consumables      # eight of each
```

Quantities must be whole numbers from 1 to 2048. A grant is atomic: if the
inventory cannot hold the whole amount, nothing is added and the command says so.
`give_all` applies each item separately and reports exactly which items were
added and which were refused (normally `Inventory is full.`). Items arrive
through the same `Inventory.add` path as gameplay pickups, so stack limits,
selected slots, notifications and UI updates behave identically.

### Villager exchange

Aim at a villager, press **E**, then choose **Trade items…** in the dialogue
window. Select a slot, set the quantity, and use **Give →** or **← Request**.
Esc closes the window. The exchange is described in
[NPC system](NPC_SYSTEM.md#inventory-exchange); it needs no LLM provider.

### Actions

| Action | Arguments |
| --- | --- |
| `move` | `x y z` standing cell |
| `gather` | `wood`, `stone` or `food`, optional quantity 1–32 |
| `craft` | a defined recipe ID, optional batch count |
| `eat`, `drink`, `rest` | no arguments |

Requests are built and then validated by `VillagerTasks.validate_request`, the
same function the deterministic and LLM controllers use, and executed by
`Villager.request_task`. Nothing teleports a villager or edits an inventory
directly: navigation, harvesting, crafting, eating, drinking and resting all run
through the ordinary game mechanics and can fail for the ordinary reasons
(no reachable resource, missing tool, full inventory, unreachable destination).

### Agriculture and simulation commands

| Command | Meaning |
| --- | --- |
| `farm_info X Y Z` | Inspect soil, crop, stage, moisture and maturity (accepts a crop cell too) |
| `farm_stats` | Read plot, planted, mature, moist and farming-task counts without advancing growth |
| `crop_list` | List crop durations, stages, yields and planting items |
| `sim_speed status\|reset\|1\|2\|4\|8\|16` | Observe a bounded accelerated simulation; reset returns to 1x |
| `time_advance 6h\|1d\|3d` | Advance the calendar and settle crop growth once, without simulating NPC movement |

Acceleration runs whole fixed steps per frame under a 7 ms budget; it is capped
at 16x and is refused while an external LLM controller is active or has pending
requests. The player's movement and survival depletion are suspended while
observing, then restored at 1x. `time_advance` leaves real-time observation
clocks, NPC movement, survival and LLM request scheduling unchanged; it only
updates the calendar, daylight and moisture-dependent crop growth. All five
commands are allowlisted on the authenticated bridge and exposed by `cli/gb_dev.py`
as `crops`, `farm-stats`, `farm-info`, `speed` and `advance`.

### Manual control

`npc_control ID on` cancels any job in progress, swaps the villager's decision
layer for a controller that never decides, and marks the executor so automatic
need interruptions cannot replace the developer's work. The previous controller
is kept and restored by `npc_control ID off`. Others villagers are untouched.
Manual control is session state: a reload or a new session returns everyone to
their normal controller.

## Spectator camera

`spectate vlg_1` switches to a third-person camera that follows that villager.
The player keeps standing still with input frozen, and the villager keeps
walking, working and sleeping exactly as before.

The bottom-left survival card shows the followed villager's name, live needs,
current task and compact food/tool summary. The player hotbar, control hints,
interaction prompt, reticle and followed villager's nametag are hidden. The
clock stays visible; FPS/XYZ toggles remain under manual control.

`spectate shuffle` cycles living villagers every 18 real seconds, or use
`spectate shuffle 10` for a ten-second interval. Working villagers get first
choice within each round, but idle villagers still get a turn. Dead villagers
are skipped. `spectate off`, `spectate stop`, Escape and session reset restore
the player HUD and nametags; selecting an explicit ID ends automatic cycling.

- Close the console to take mouse control: move the mouse to orbit, use the
  wheel to zoom. Escape (or `spectate off`) returns to the player camera.
- `spectate_orbit YAW PITCH [DISTANCE]` sets the same values without a mouse,
  which is what the external CLI uses.
- Smoothing is frame-rate independent and the boom shortens in front of terrain,
  so the lens does not end up inside a hill. The camera also lifts out of the
  ground at steep pitches.
- Removing the followed villager ends manual spectate; shuffle instead selects
  another living villager, or stops when none remain. Reloading the world ends
  either mode and restores the player camera.
- `ThirdPersonCamera` only knows about `Node3D` targets and a world for collision
  avoidance, so a first-person/third-person player toggle can reuse it later.

## External bridge

The bridge is **off by default**. Start the game with either:

```text
godot --path godot -- --dev-bridge
godot --path godot -- --dev-bridge --dev-bridge-port=9091
```

or type `dev_bridge on` in the console. It listens on `127.0.0.1` only (default
port 9080), accepts at most two connections, drops idle sockets after two
minutes and refuses request lines over 8 KiB.

### Authentication and allowlist

Starting the bridge mints a random 32-hex-character session token and writes it
to `godot/.godot/dev_bridge_token` (inside the ignored cache). Every request must carry
that token; a wrong or missing token is rejected. The token disappears when the
bridge stops.

Only commands listed in `DevBridge.ALLOWED_COMMANDS` may be issued. That list
covers inspection, NPC control, spectating, the profiler and screenshots, and
deliberately excludes `save`, `load`, `dev_bridge`, `mode`, `npc_spawn` and
`help`. Anything else — including commands added to the console later — is
refused until it is added on purpose.

### Protocol

One JSON object per line in, one JSON object per line out.

```json
{"token": "<session token>", "command": "npc_status vlg_1", "request_id": "1"}
```

```json
{"ok": true, "command": "npc_status", "output": "...", "data": {"npc": {"id": "vlg_1", "...": "..."}}, "request_id": "1"}
```

Without `data`, the reply mirrors the console's text in `output`. Structured
`data` is attached for `npc_list`, `npc_status`, `npc_actions`, `npc_action`,
`npc_control`, `npc_cancel`, `spectate`, `spectate_orbit` and `screenshot`.

Two operations skip command parsing:

| Request | Reply |
| --- | --- |
| `{"token": "...", "op": "ping"}` | `{"ok": true, "pong": true, "protocol": 1, "session": "..."}` |
| `{"token": "...", "op": "status"}` | Bridge status plus a read-only game snapshot with villagers, spectator and manual-control state |
| `{"token": "...", "op": "screenshot", "path": "..."}` | Capture result |

### Screenshots

Screenshots are written **only** into `godot/.godot/dev_screenshots/`, which Git
ignores (repository-relative filesystem path). In-game screenshot arguments
still use the project-relative `.godot/dev_screenshots/` form. Any other path
is refused, including `res://`, absolute paths and
`../` traversal. In headless Godot no frame is rendered, so the command reports
that plainly instead of writing a blank image.

## CLI workflow

`cli/gb_dev.py` uses only the Python standard library. The token is read from
`godot/.godot/dev_bridge_token` unless `--token` is given.

```text
python3 cli/gb_dev.py ping
python3 cli/gb_dev.py info
python3 cli/gb_dev.py npcs
python3 cli/gb_dev.py spectate vlg_1
python3 cli/gb_dev.py control vlg_1 on
python3 cli/gb_dev.py action vlg_1 gather wood 2
python3 cli/gb_dev.py wait vlg_1 --timeout 90
python3 cli/gb_dev.py status vlg_1
python3 cli/gb_dev.py screenshot
python3 cli/gb_dev.py spectate off
```

A complete agent loop, from a cold start:

1. Launch the game with `--dev-bridge` and wait for the window to show a world.
2. `python3 cli/gb_dev.py ping` — confirm the token and port.
3. `python3 cli/gb_dev.py npcs` — read IDs and current states.
4. `python3 cli/gb_dev.py spectate vlg_1` — follow the villager.
5. `python3 cli/gb_dev.py control vlg_1 on` — stop its own decision making.
6. `python3 cli/gb_dev.py action vlg_1 gather wood 2` — dispatch work.
7. `python3 cli/gb_dev.py wait vlg_1 --timeout 90` — bounded wait; returns the
   final status and the villager's `last_result`, or a timeout object.
8. `python3 cli/gb_dev.py status vlg_1` and `... screenshot` — inspect the result
   and, in a windowed run, capture the frame.
9. `python3 cli/gb_dev.py control vlg_1 off` then `... spectate off` — hand the
   villager and the view back.

Every command prints one JSON object and exits non-zero when `ok` is false, so
an agent can branch on `ok`, `error` and `timed_out` without parsing prose.

## Limits

- The bridge is a local developer socket, not a remote API. It has no TLS, no
  multi-user model and no rate limiting beyond connection count, line size and
  the idle timeout.
- `wait` polls `npc_status` from the CLI; the game never blocks a frame on it.
  The bounded timeout is the CLI's, not the engine's.
- Screenshot capture requires a windowed run; headless runs return an error.
- Manual control and spectating are session state and are never saved, so a
  reload silently ends both.
- The suite covers the bridge over a real localhost socket, but automated tests
  cannot verify visual camera framing, mouse feel or a real screenshot. Those
  stay manual.
