class_name LlmDecision
extends RefCounted
## Parses and validates a model decision before it can reach the task executor.
##
## This layer never changes the world. It only turns model text into a validated
## high-level intention that [VillagerTasks] still re-checks at execution time.

const ALLOWED_ACTIONS := ["gather", "craft", "move", "till", "plant", "water", "harvest", "fill_bucket", "tend_furnace", "tend_campfire", "return_home", "tend_hearth", "give_item", "drop_item", "eat", "drink", "rest", "speak", "inspect", "wait", "continue"]
const MAX_QUANTITY := 8
const MAX_BATCH := 4
const MAX_INTENT := 160
const MAX_TARGET := 32
const MAX_TEXT := SocialPipeline.MAX_SPEECH_LENGTH
const GENERAL_KEYS := ["action", "intent", "reply"]

static func evaluate(text: String, _actor_id: String) -> Dictionary:
	var clean := LlmProvider.extract_json(text)
	var json := JSON.new()
	if json.parse(clean) != OK:
		return _failure("The decision was not valid JSON.")
	if not json.data is Dictionary:
		return _failure("The decision must be one JSON object.")
	var raw: Dictionary = json.data
	if not raw.get("action") is String:
		return _failure("The decision is missing an action.")
	var action := String(raw.action).strip_edges().to_lower()
	if not ALLOWED_ACTIONS.has(action):
		return _failure("Unknown action \"%s\"." % action)

	var allowed := GENERAL_KEYS.duplicate()
	match action:
		"gather":
			allowed.append_array(["resource", "quantity"])
		"craft":
			allowed.append_array(["recipe", "quantity"])
		"move":
			allowed.append("destination")
		"till", "water", "harvest":
			allowed.append("soil")
		"plant":
			allowed.append_array(["soil", "crop"])
		"tend_furnace":
			allowed.append_array(["station", "recipe"])
		"tend_campfire":
			allowed.append_array(["fire", "recipe"])
		"drop_item":
			allowed.append_array(["item_id", "count", "reason"])
		"give_item":
			allowed.append_array(["target_villager", "item_id", "count", "requested_item", "reason"])
		"return_home":
			pass
		"tend_hearth":
			allowed.append("fire")
		"speak":
			allowed.append_array(["text", "target"])
		"inspect":
			allowed.append("target")
	for key: Variant in raw:
		if not key is String or not allowed.has(key):
			return _failure("Unknown decision field \"%s\"." % str(key))

	var intent := String(raw.get("intent", "")).strip_edges()
	if not _valid_text(intent, MAX_INTENT):
		return _failure("The intent must be short plain text.")
	var reply := String(raw.get("reply", "")).strip_edges()
	if reply != "" and not _valid_text(reply, MAX_TEXT):
		return _failure("The reply must be plain text under %d characters." % MAX_TEXT)

	var decision := {"action": action, "intent": intent, "reply": reply}
	var request := {}
	var target := ""
	match action:
		"gather":
			var resource := String(raw.get("resource", "")).strip_edges().to_lower()
			if not VillagerTasks.RESOURCES.has(resource):
				return _failure("Unknown gatherable resource.")
			var quantity: Variant = raw.get("quantity", 1)
			if not Items.whole(quantity, 1, MAX_QUANTITY):
				return _failure("Gather quantity must be a whole number from 1 to %d." % MAX_QUANTITY)
			request = {"action": "gather", "resource": resource, "quantity": int(quantity)}
		"craft":
			var recipe := String(raw.get("recipe", "")).strip_edges()
			if not Recipes.DEFINITIONS.has(recipe):
				return _failure("Unknown recipe.")
			var batches: Variant = raw.get("quantity", 1)
			if not Items.whole(batches, 1, MAX_BATCH):
				return _failure("Craft quantity must be a whole number from 1 to %d." % MAX_BATCH)
			request = {"action": "craft", "recipe": recipe, "quantity": int(batches)}
		"move":
			var destination: Variant = raw.get("destination", null)
			if not destination is Array or (destination as Array).size() != 3:
				return _failure("Move needs a three-integer destination.")
			var cells: Array[int] = []
			for axis: Variant in (destination as Array):
				if not Items.whole(axis, 0, 65535):
					return _failure("Move coordinates must be whole numbers inside the world.")
				cells.append(int(axis))
			request = {"action": "move", "destination": cells}
		"till", "plant", "water", "harvest":
			request = {"action": action, "soil": raw.get("soil")}
			if action == "plant":
				request.crop = raw.get("crop")
			var error := VillagerTasks.validate_request(request)
			if error != "":
				return _failure(error)
		"eat", "drink", "rest", "fill_bucket":
			request = {"action": action}
		"return_home":
			request = {"action": "return_home"}
			var home_error := VillagerTasks.validate_request(request)
			if home_error != "":
				return _failure(home_error)
		"tend_hearth":
			request = {"action": "tend_hearth"}
			if raw.has("fire"):
				request["fire"] = raw.fire
			var hearth_error := VillagerTasks.validate_request(request)
			if hearth_error != "":
				return _failure(hearth_error)
		"tend_furnace":
			request = {"action": "tend_furnace"}
			if raw.has("station"):
				request["station"] = raw.station
			if raw.has("recipe"):
				request["recipe"] = String(raw.recipe)
			var station_error := VillagerTasks.validate_request(request)
			if station_error != "":
				return _failure(station_error)
		"tend_campfire":
			request = {"action": "tend_campfire"}
			if raw.has("fire"):
				request["fire"] = raw.fire
			if raw.has("recipe"):
				request["recipe"] = String(raw.recipe)
			var fire_error := VillagerTasks.validate_request(request)
			if fire_error != "":
				return _failure(fire_error)
		"drop_item":
			var item_id := String(raw.get("item_id", ""))
			var amount: Variant = raw.get("count", 1)
			var reason := String(raw.get("reason", ""))
			if not Items.DEFINITIONS.has(item_id) or not Items.whole(amount, 1, 32768) or not _valid_text(reason, MAX_INTENT):
				return _failure("Choose a known item, positive whole count, and short plain reason.")
			request = {"action": "drop_item", "item_id": item_id, "count": int(amount), "reason": reason}
		"give_item":
			var target_villager := String(raw.get("target_villager", "")).strip_edges()
			var item_id := String(raw.get("item_id", "")).strip_edges()
			var amount: Variant = raw.get("count", 1)
			if target_villager == "" or target_villager.length() > MAX_TARGET or _has_control(target_villager):
				return _failure("Give item needs a valid target villager ID.")
			if NpcDefinition.canonical_id(target_villager) == NpcDefinition.canonical_id(_actor_id):
				return _failure("A villager cannot give an item to itself.")
			if not Items.DEFINITIONS.has(item_id) or not Items.whole(amount, 1, 32):
				return _failure("Choose a known item and a count from 1 to 32.")
			var requested_item := String(raw.get("requested_item", "")).strip_edges()
			if requested_item != "" and (not Items.DEFINITIONS.has(requested_item) or requested_item == item_id):
				return _failure("The requested trade item is invalid.")
			var reason := String(raw.get("reason", "")).strip_edges()
			if not _valid_text(reason, MAX_INTENT):
				return _failure("The trade reason must be short plain text.")
			decision["target_villager"] = NpcDefinition.canonical_id(target_villager)
			decision["item_id"] = item_id
			decision["count"] = int(amount)
			decision["requested_item"] = requested_item
			decision["reason"] = reason
			request = {
				"action": "give_item", "target_villager": NpcDefinition.canonical_id(target_villager),
				"item_id": item_id, "count": int(amount), "requested_item": requested_item, "trade_reason": reason,
			}
			var trade_error := VillagerTasks.validate_request(request)
			if trade_error != "":
				return _failure(trade_error)
		"speak":
			var speech := String(raw.get("text", "")).strip_edges()
			if speech == "" or not _valid_text(speech, MAX_TEXT):
				return _failure("Speak needs plain text under %d characters." % MAX_TEXT)
			target = String(raw.get("target", "")).strip_edges()
			if target != "" and (target.length() > MAX_TARGET or _has_control(target)):
				return _failure("The speech target is invalid.")
			decision["text"] = speech
		"inspect":
			target = String(raw.get("target", "")).strip_edges()
			if target.length() > MAX_TARGET or _has_control(target):
				return _failure("The inspection target is invalid.")
		"wait", "continue":
			pass

	decision["target"] = target
	return {
		"ok": true, "error": "", "action": action, "decision": decision,
		"request": request, "reply": reply, "intent": intent, "target": target,
	}

static func _valid_text(value: String, limit: int) -> bool:
	return value.length() <= limit and not _has_control(value)

static func _has_control(value: String) -> bool:
	for index in range(value.length()):
		var code := value.unicode_at(index)
		if code < 32 or (code >= 127 and code <= 159):
			return true
	return false

static func _failure(message: String) -> Dictionary:
	return {
		"ok": false, "error": message, "action": "", "decision": {},
		"request": {}, "reply": "", "intent": "", "target": "",
	}
