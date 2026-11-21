class_name AttentionPolicy
extends RefCounted
## Deterministic, scripted attention classification. It only labels an event;
## it must never mutate tasks directly. A planner uses the label to decide
## whether to continue, answer, or explicitly suspend work.

const INFORMATIONAL := "informational"
const CONVERSATIONAL := "conversational"
const IMPORTANT := "important"

func classify(event: Dictionary, directed_at_me := false) -> String:
	match String(event.get("type", "")):
		WorldEvent.TYPE_SPEECH:
			return CONVERSATIONAL if directed_at_me else INFORMATIONAL
		WorldEvent.TYPE_TASK_FAILED:
			return IMPORTANT
		WorldEvent.TYPE_NEED_CHANGED:
			var band := String((event.get("metadata", {}) as Dictionary).get("band", ""))
			return IMPORTANT if band == "critical" else INFORMATIONAL
	var priority := float(event.get("priority", 0.0))
	if priority >= 0.85:
		return IMPORTANT
	if priority >= 0.5:
		return CONVERSATIONAL
	return INFORMATIONAL
