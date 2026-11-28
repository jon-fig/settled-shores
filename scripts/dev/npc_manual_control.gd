class_name NpcManualControl
extends RefCounted
## Temporary developer control over individual villagers.
##
## Enabling replaces the villager's decision layer with [ManualController], which
## requests nothing. The executor stays authoritative: every action still goes
## through [method Villager.request_task] and [VillagerTasks], so movement,
## pathfinding, harvesting, inventory transactions and failure reporting are the
## ordinary gameplay ones. Disabling puts the previous controller back.
##
## This is session state only. It is deliberately absent from saves: a load
## recreates villagers with their normal deterministic controller.

const CONTROLLER_ID := "manual"

## Controller that never decides anything; the developer drives the actor.
class ManualController extends NpcController:
	func controller_id() -> String:
		return CONTROLLER_ID

## Villager ID -> the controller that was active before manual control began.
var _previous: Dictionary = {}

func is_controlled(npc_id: String) -> bool:
	return _previous.has(npc_id)

func controlled_ids() -> Array[String]:
	var ids: Array[String] = []
	for key: Variant in _previous.keys():
		ids.append(String(key))
	ids.sort()
	return ids

## Suspends autonomous decisions for one villager. Returns {ok, error, cancelled}.
func enable(villager: Villager) -> Dictionary:
	if villager == null or not is_instance_valid(villager):
		return {"ok": false, "error": "Unknown villager ID.", "cancelled": null}
	if is_controlled(villager.npc_id):
		return {"ok": true, "error": "", "cancelled": null, "already": true}
	var cancelled: Variant = null
	# An autonomous job would keep running behind the developer's back, so it is
	# cancelled through the normal executor and its partial result is reported.
	if not villager.tasks.current.is_empty():
		cancelled = villager.cancel_task()
	_previous[villager.npc_id] = villager.controller
	villager.tasks.manual_control = true
	villager.set_controller(ManualController.new())
	return {"ok": true, "error": "", "cancelled": cancelled}

## Returns one villager to its previous controller. Returns {ok, error}.
func disable(villager: Villager) -> Dictionary:
	if villager == null or not is_instance_valid(villager):
		return {"ok": false, "error": "Unknown villager ID."}
	if not is_controlled(villager.npc_id):
		return {"ok": true, "error": "", "already": true}
	var previous: NpcController = _previous.get(villager.npc_id)
	_previous.erase(villager.npc_id)
	villager.tasks.manual_control = false
	villager.set_controller(previous)
	return {"ok": true, "error": ""}

## Drops tracking for an actor that was removed or replaced.
func forget(npc_id: String) -> void:
	_previous.erase(npc_id)

func clear() -> void:
	_previous.clear()

## Restores every tracked villager before a session teardown or reload.
func restore_all(manager: NpcManager) -> void:
	if manager == null or not is_instance_valid(manager):
		clear()
		return
	for npc_id: String in controlled_ids():
		var villager: Villager = manager.get_by_id(npc_id)
		if villager != null and is_instance_valid(villager):
			disable(villager)
	clear()

## Report for `npc_status`.
func status(villager: Villager) -> Dictionary:
	var manual := villager != null and is_instance_valid(villager) and is_controlled(villager.npc_id)
	return {
		"manual": manual,
		"previous_controller": _controller_name(_previous.get(villager.npc_id)) if manual else "",
		"active_controller": _controller_name(villager.controller) if villager != null and is_instance_valid(villager) else "",
	}

static func _controller_name(controller: Variant) -> String:
	if controller == null or not (controller is NpcController):
		return "none"
	return (controller as NpcController).controller_id()
