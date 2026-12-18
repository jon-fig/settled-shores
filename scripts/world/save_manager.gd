class_name SaveManager
extends RefCounted
## Save format and file IO. All state application lives in VoxelWorld.
##
## Format: JSON, one file in user://saves/. Only chunks whose blocks changed are
## stored (as base64 PackedByteArrays); everything else is regenerated from the
## seed on load, which keeps saves small.
##
## Writes go to "<path>.tmp" first and the previous save is kept as "<path>.bak",
## so a crash mid-save cannot destroy a valid save.

const FORMAT_VERSION := WorldConfig.SAVE_VERSION

static func build_payload(
	world_seed: int,
	chunks_x: int,
	chunks_z: int,
	spawn: Vector3,
	player_position: Vector3,
	player_look: Vector2,
	chunks: Dictionary,
	generation_version := WorldGenerator.GENERATION_VERSION
) -> Dictionary:
	var entries := {}
	for chunk_pos: Vector2i in chunks.keys():
		var chunk: Chunk = chunks[chunk_pos]
		if not chunk.modified:
			continue
		entries["%d,%d" % [chunk_pos.x, chunk_pos.y]] = Marshalls.raw_to_base64(chunk.blocks)

	return {
		"game": "Settled Shores",
		"format_version": FORMAT_VERSION,
		"generation_version": generation_version,
		"saved_at": Time.get_datetime_string_from_system(true),
		"seed": world_seed,
		"chunks_x": chunks_x,
		"chunks_z": chunks_z,
		"chunk_size": WorldConfig.CHUNK_SIZE,
		"height": WorldConfig.WORLD_HEIGHT,
		"spawn": [spawn.x, spawn.y, spawn.z],
		"player": {
			"position": [player_position.x, player_position.y, player_position.z],
			"look": [player_look.x, player_look.y],
		},
		"chunks": entries,
	}

## Returns "" on success or a human readable error message.
static func write_payload(payload: Dictionary, path: String = WorldConfig.SAVE_PATH) -> String:
	var validation_error := validate_payload(payload)
	if validation_error != "":
		return "current world cannot be saved: %s" % validation_error
	var directory := path.get_base_dir()
	if directory != "" and not DirAccess.dir_exists_absolute(directory):
		var dir_error := DirAccess.make_dir_recursive_absolute(directory)
		if dir_error != OK:
			return "could not create save folder (%s)" % error_string(dir_error)

	var temp_path := path + ".tmp"
	var file := FileAccess.open(temp_path, FileAccess.WRITE)
	if file == null:
		return "could not open temporary save (%s)" % error_string(FileAccess.get_open_error())
	file.store_string(JSON.stringify(payload, "\t", true, true))
	file.flush()
	var write_error := file.get_error()
	file.close()
	if write_error != OK:
		DirAccess.remove_absolute(temp_path)
		return "could not finish writing temporary save (%s)" % error_string(write_error)

	var backup_path := path + ".bak"
	if FileAccess.file_exists(path):
		if FileAccess.file_exists(backup_path):
			DirAccess.remove_absolute(backup_path)
		var backup_error := DirAccess.rename_absolute(path, backup_path)
		if backup_error != OK:
			return "could not back up the previous save (%s)" % error_string(backup_error)

	var finalize_error := DirAccess.rename_absolute(temp_path, path)
	if finalize_error != OK:
		if FileAccess.file_exists(backup_path):
			DirAccess.rename_absolute(backup_path, path)
		return "could not finalize the save file (%s)" % error_string(finalize_error)
	return ""

## Reads and validates a save file. A valid backup is used if the primary is
## missing or damaged; neither file is changed during recovery.
static func load_file(path: String = WorldConfig.SAVE_PATH) -> Dictionary:
	var primary := _load_single_file(path)
	if primary.ok:
		return primary
	var backup_path := path + ".bak"
	if FileAccess.file_exists(backup_path):
		var backup := _load_single_file(backup_path)
		if backup.ok:
			backup["recovered"] = true
			backup["warning"] = "primary save could not load (%s); recovered previous save from backup" % primary.error
			return backup
		return {"ok": false, "error": "%s; backup also failed (%s)" % [primary.error, backup.error], "data": {}}
	return primary

static func has_save_file(path: String = WorldConfig.SAVE_PATH) -> bool:
	return FileAccess.file_exists(path) or FileAccess.file_exists(path + ".bak")

static func _load_single_file(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {"ok": false, "error": "no save file found", "data": {}}

	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {
			"ok": false,
			"error": "could not open the save file (%s)" % error_string(FileAccess.get_open_error()),
			"data": {},
		}
	var text := file.get_as_text()
	file.close()

	var json := JSON.new()
	if json.parse(text) != OK:
		return {
			"ok": false,
			"error": "save file is not valid JSON (line %d: %s)" % [json.get_error_line(), json.get_error_message()],
			"data": {},
		}

	var parsed: Variant = json.data
	if typeof(parsed) != TYPE_DICTIONARY:
		return {"ok": false, "error": "save file is not valid JSON", "data": {}}

	var payload: Dictionary = parsed
	var validation_error := validate_payload(payload)
	if validation_error != "":
		return {"ok": false, "error": validation_error, "data": {}}
	return {"ok": true, "error": "", "data": payload}

## Checks structure and compatibility without touching any world state.
static func validate_payload(payload: Dictionary) -> String:
	if not payload.has("format_version"):
		return "save file is missing its format version"
	if not Items.whole(payload.format_version, 1, 2147483647):
		return "save file has an invalid format version"
	var version := int(payload["format_version"])
	if version > FORMAT_VERSION:
		return "save file uses format version %d, this build supports up to %d" % [version, FORMAT_VERSION]
	if payload.has("generation_version") and not Items.whole(payload.generation_version, 1, WorldGenerator.NATURAL_VERSION):
		return "unsupported world-generation version"
	if int(payload.get("generation_version", 1)) == WorldGenerator.RETIRED_PROTOTYPE_VERSION:
		return "Round 1 prototype world is incompatible with this build"
	if payload.has("generation_settings"):
		var settings_error := GenerationSettings.validate(payload["generation_settings"])
		if settings_error != "":
			return settings_error
	if int(payload.get("generation_version", 1)) >= WorldGenerator.V9_NATURAL_VERSION and not payload.has("generation_settings"):
		return "natural world save is missing its generation settings"

	for key: String in ["seed", "chunks_x", "chunks_z", "chunks"]:
		if not payload.has(key):
			return "save file is missing '%s'" % key
	if typeof(payload["chunks"]) != TYPE_DICTIONARY:
		return "save chunk data is malformed"
	if not Items.whole(payload.chunks_x, 1, WorldConfig.MAX_SAVED_CHUNKS_PER_AXIS) or not Items.whole(payload.chunks_z, 1, WorldConfig.MAX_SAVED_CHUNKS_PER_AXIS):
		return "save file has invalid world dimensions (expected 1–%d chunks per axis; got %s × %s)" % [
			WorldConfig.MAX_SAVED_CHUNKS_PER_AXIS, str(payload.chunks_x), str(payload.chunks_z),
		]
	if not Items.whole(payload.seed, -9007199254740991, 9007199254740991):
		return "invalid world seed"
	if payload.has("spawn") and not _valid_vector(payload.spawn, 3):
		return "invalid world spawn"
	if payload.has("spawn"):
		var p: Array = payload.spawn
		if p[0] < 0 or p[0] >= int(payload.chunks_x) * WorldConfig.CHUNK_SIZE or p[2] < 0 or p[2] >= int(payload.chunks_z) * WorldConfig.CHUNK_SIZE or p[1] < 0 or p[1] >= WorldConfig.WORLD_HEIGHT:
			return "saved spawn outside world"
	var boat_ids := {}
	var boats: Variant = payload.get("boats", [])
	if not boats is Array or (boats as Array).size() > 32:
		return "invalid saved boats"
	for entry: Variant in boats:
		if not entry is Dictionary or not entry.get("id") is String or String(entry.id).strip_edges() == "":
			return "invalid saved boat entry"
		var identity := String(entry.id).strip_edges()
		if boat_ids.has(identity):
			return "duplicate saved boat"
		boat_ids[identity] = true
		if not _valid_vector(entry.get("position"), 3) or not _valid_vector([entry.get("heading")], 1):
			return "invalid saved boat transform"
		var at: Array = entry.position
		if at[0] < 0 or at[0] >= int(payload.chunks_x) * WorldConfig.CHUNK_SIZE or at[2] < 0 or at[2] >= int(payload.chunks_z) * WorldConfig.CHUNK_SIZE or at[1] < 0 or at[1] >= WorldConfig.WORLD_HEIGHT:
			return "saved boat outside world"
	var player: Variant = payload.get("player", {})
	if not player is Dictionary:
		return "invalid saved player"
	if player.has("aboard_boat"):
		var attachment: Variant = player.aboard_boat
		if not attachment is String or (attachment != "" and not boat_ids.has(attachment)):
			return "invalid saved boat attachment"
	# Optional since it was added after the first boat saves; older payloads omit
	# it and load as seated.
	if player.has("aboard_standing") and not player.aboard_standing is bool:
		return "invalid saved boat standing state"
	if player.has("position") and not _valid_vector(player.position, 3):
		return "invalid player position"
	if player.has("look") and not _valid_vector(player.look, 2):
		return "invalid player look"
	if player.has("hotbar"):
		var hotbar: Variant = player.hotbar
		if not hotbar is Array or hotbar.size() != Inventory.HOTBAR_SIZE:
			return "invalid saved hotbar"
		var assigned := {}
		for id: Variant in hotbar:
			if not id is String or (id != "" and (not Items.DEFINITIONS.has(id) or assigned.has(id))):
				return "invalid saved hotbar item"
			if id != "":
				assigned[id] = true
	if version >= 3:
		var clock_error := SimulationClock.new().restore(payload.get("clock"))
		if clock_error != "":
			return clock_error
		if player.get("mode") not in ["creative", "survival"] or not player.get("crouched") is bool:
			return "invalid player mode or posture"
		var saved_actor: Variant = player.get("survival")
		var saved_bag: Variant = saved_actor.get("inventory") if saved_actor is Dictionary else null
		if not saved_bag is Dictionary or (version >= 4 and not saved_bag.has("slots")) or (version == 3 and not saved_bag.has("stacks")):
			return "invalid saved player inventory format"
		var actor_error := SurvivalState.new(Inventory.PLAYER_CAPACITY).restore(saved_actor, player.get("hotbar", []))
		if actor_error != "":
			return actor_error
	if version >= 3 or payload.has("placed_resources"):
		var protected_cells: Variant = payload.get("placed_resources")
		if not protected_cells is Array:
			return "invalid protected resources"
		var seen := {}
		for p: Variant in protected_cells:
			if not _valid_vector(p, 3):
				return "invalid protected resource coordinate"
			if not Items.whole(p[0], 0, int(payload.chunks_x) * WorldConfig.CHUNK_SIZE - 1) or not Items.whole(p[1], 0, WorldConfig.WORLD_HEIGHT - 1) or not Items.whole(p[2], 0, int(payload.chunks_z) * WorldConfig.CHUNK_SIZE - 1):
				return "protected resource outside world"
			var cell := Vector3i(int(p[0]), int(p[1]), int(p[2]))
			if seen.has(cell):
				return "duplicate protected resource"
			seen[cell] = true
		var paid: Variant = payload.get("paid_resources", [])
		if not paid is Array:
			return "invalid paid resources"
		for coords: Variant in paid:
			if not _valid_vector(coords, 3) or coords[0] != floorf(coords[0]) or coords[1] != floorf(coords[1]) or coords[2] != floorf(coords[2]):
				return "invalid paid resource coordinate"
			var cell := Vector3i(int(coords[0]), int(coords[1]), int(coords[2]))
			if not seen.erase(cell):
				return "paid resource must match a unique protected resource"
	elif payload.get("paid_resources", []) != []:
		return "paid resources require protected resources"

	if payload.has("chunk_size") and not Items.whole(payload.chunk_size, WorldConfig.CHUNK_SIZE, WorldConfig.CHUNK_SIZE):
		return "incompatible saved chunk size"
	if payload.has("height") and not Items.whole(payload.height, WorldConfig.WORLD_HEIGHT, WorldConfig.WORLD_HEIGHT):
		return "incompatible saved world height"
	if payload.has("npcs"):
		var npc_error := validate_npcs(payload["npcs"], version >= 3)
		if npc_error != "":
			return npc_error
	var fire_error := FireSources.validate_saved(payload.get("campfires", []), int(payload.chunks_x), int(payload.chunks_z))
	if fire_error != "":
		return fire_error
	var settlement_error := SettlementRegistry.validate_fire_associations(payload.get("settlements", []), payload.get("campfires", []))
	if settlement_error != "":
		return settlement_error
	var membership_error := SettlementRegistry.validate_members(payload.get("settlements", []), payload.get("npcs", []))
	if membership_error != "":
		return membership_error
	var knowledge_error := SettlementKnowledge.validate_saved(payload.get("settlement_knowledge", {}))
	if knowledge_error != "":
		return knowledge_error
	return ""

static func _valid_vector(value: Variant, length: int) -> bool:
	if not value is Array or value.size() != length:
		return false
	for n: Variant in value:
		if not (n is float or n is int) or not is_finite(float(n)):
			return false
	return true

## Validates the optional villager list without trusting any field.
## Version 1 saves have no list at all and are still accepted.
static func validate_npcs(entries: Variant, require_survival := false) -> String:
	if typeof(entries) != TYPE_ARRAY:
		return "save villager list is malformed"
	var seen := {}
	for raw: Variant in entries:
		if typeof(raw) != TYPE_DICTIONARY:
			return "save contains a malformed villager"
		var entry: Dictionary = raw
		if require_survival or entry.has("survival"):
			var error := SurvivalState.new().restore(entry.get("survival"))
			if error != "":
				return error
		if require_survival or entry.has("tasks"):
			var error := VillagerTasks.validate_checkpoint(entry.get("tasks"))
			if error != "":
				return error
		if not entry.get("id") is String:
			return "a saved villager has an invalid id"
		var npc_id := NpcDefinition.canonical_id(String(entry.id).strip_edges())
		if npc_id == "":
			return "a saved villager is missing its id"
		if seen.has(npc_id):
			return "save contains duplicate villager id '%s'" % npc_id
		seen[npc_id] = true
		if entry.has("name") and typeof(entry["name"]) != TYPE_STRING:
			return "villager '%s' has an invalid name" % npc_id
		if entry.has("is_dead") and typeof(entry["is_dead"]) != TYPE_BOOL:
			return "villager '%s' has an invalid death state" % npc_id
		if entry.has("death_controller_mode") and String(entry["death_controller_mode"]) not in ["llm", "deterministic"]:
			return "villager '%s' has an invalid death controller" % npc_id
		if bool(entry.get("is_dead", false)):
			if not entry.get("death_cause", "") is String or String(entry.get("death_cause", "")).strip_edges() == "":
				return "villager '%s' has an invalid death cause" % npc_id
			for key: String in ["death_started_minutes", "death_expires_minutes"]:
				var value: Variant = entry.get(key, null)
				if not (value is int or value is float) or not is_finite(float(value)) or float(value) < 0.0:
					return "villager '%s' has invalid body persistence time" % npc_id
			if float(entry.death_expires_minutes) < float(entry.death_started_minutes):
				return "villager '%s' has an invalid body expiry time" % npc_id
		if entry.has("appearance") and typeof(entry["appearance"]) != TYPE_DICTIONARY:
			return "villager '%s' has an invalid appearance" % npc_id
		if entry.has("resource_memory"):
			var memory_error := ResourceMemory.validate_saved(entry.resource_memory)
			if memory_error != "":
				return "villager '%s' has invalid resource memory" % npc_id
		var position: Variant = entry.get("position", null)
		if typeof(position) != TYPE_ARRAY or (position as Array).size() < 3:
			return "villager '%s' has an invalid position" % npc_id
		for value: Variant in (position as Array).slice(0, 3):
			if typeof(value) != TYPE_FLOAT and typeof(value) != TYPE_INT:
				return "villager '%s' has a non-numeric position" % npc_id
			if not is_finite(float(value)):
				return "villager '%s' has a non-finite position" % npc_id
	return ""

## Decodes base64 chunk payloads. Returns {ok, error, chunks: {Vector2i: PackedByteArray}}.
static func decode_chunks(payload: Dictionary) -> Dictionary:
	var decoded := {}
	var expected := WorldConfig.chunk_byte_size()
	var chunks: Dictionary = payload["chunks"]

	for key: String in chunks.keys():
		var parts := String(key).split(",")
		if parts.size() != 2 or not parts[0].is_valid_int() or not parts[1].is_valid_int():
			return {"ok": false, "error": "save contains a malformed chunk key '%s'" % key, "chunks": {}}
		var chunk_pos := Vector2i(int(parts[0]), int(parts[1]))
		if not chunks[key] is String or decoded.has(chunk_pos):
			return {"ok": false, "error": "invalid saved chunk", "chunks": {}}
		var raw := Marshalls.base64_to_raw(chunks[key])
		if raw.size() != expected:
			return {
				"ok": false,
				"error": "save chunk %s has %d bytes, expected %d" % [key, raw.size(), expected],
				"chunks": {},
			}
		for id in raw:
			if not Blocks.is_valid(id):
				return {"ok": false, "error": "unknown saved voxel", "chunks": {}}
		decoded[chunk_pos] = raw

	return {"ok": true, "error": "", "chunks": decoded}
