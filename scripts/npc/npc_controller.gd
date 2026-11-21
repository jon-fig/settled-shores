class_name NpcController
extends RefCounted
## Interchangeable villager decision layer.
##
## A controller decides *intentions* (walk here, stop) and nothing else. The
## [Villager] validates and executes them with physics. This keeps a future
## scripted or LLM controller from bypassing world validation and means movement
## never needs a per-step model request.
##
## Implementations override [method update] and may override the lifecycle hooks.

## Called every rendered frame while the villager is not interacting.
func update(_npc: Node, _delta: float) -> void:
	pass

## Called when the controller is attached. [param seed_value] makes decisions
## reproducible; [param home_cell] anchors wandering to the spawn area.
func setup(_seed_value: int, _home_cell: Vector3i) -> void:
	pass

## Stable identifier used by `npc_info` and save diagnostics.
func controller_id() -> String:
	return "base"

func on_path_failed(_npc: Node, _reason: String) -> void:
	pass

func on_interaction_finished(_npc: Node) -> void:
	pass
