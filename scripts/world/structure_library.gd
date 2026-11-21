class_name StructureLibrary
extends RefCounted
## Structure templates represented as block data (never as scene nodes).
##
## A template is a list of {"offset": Vector3i, "block": int} entries whose
## offsets are centred on X/Z and start at y = 0. Rotation is a free 90 degree
## step; templates keep a symmetric footprint so rotated copies still fit.

const SHELTER_ID := "shelter"
const MAX_ROTATION := 3

static var _templates: Dictionary = {}

static func template_ids() -> Array:
	_ensure_templates()
	return _templates.keys()

static func has_template(template_id: String) -> bool:
	_ensure_templates()
	return _templates.has(template_id)

static func display_name(template_id: String) -> String:
	_ensure_templates()
	if not _templates.has(template_id):
		return "Unknown Structure"
	return String(_templates[template_id]["name"])

static func get_size(template_id: String) -> Vector3i:
	_ensure_templates()
	if not _templates.has(template_id):
		return Vector3i.ZERO
	return _templates[template_id]["size"]

## Returns rotated block entries for a template, in world-offset space.
static func get_blocks(template_id: String, rotation := 0) -> Array[Dictionary]:
	_ensure_templates()
	var result: Array[Dictionary] = []
	if not _templates.has(template_id):
		return result
	var base: Array = _templates[template_id]["blocks"]
	for entry: Dictionary in base:
		result.append({
			"offset": rotate_offset(entry["offset"], rotation),
			"block": entry["block"],
		})
	return result

## Bounding box of a template in offset space, used for placement validation
## and for the preview. Rotated templates return their rotated bounds.
static func get_bounds(template_id: String, rotation := 0) -> AABB:
	var blocks := get_blocks(template_id, rotation)
	if blocks.is_empty():
		return AABB()
	var min_offset: Vector3i = blocks[0]["offset"]
	var max_offset: Vector3i = blocks[0]["offset"]
	for entry: Dictionary in blocks:
		var offset: Vector3i = entry["offset"]
		min_offset = Vector3i(
			mini(min_offset.x, offset.x), mini(min_offset.y, offset.y), mini(min_offset.z, offset.z)
		)
		max_offset = Vector3i(
			maxi(max_offset.x, offset.x), maxi(max_offset.y, offset.y), maxi(max_offset.z, offset.z)
		)
	return AABB(Vector3(min_offset), Vector3(max_offset - min_offset + Vector3i.ONE))

static func rotate_offset(offset: Vector3i, rotation: int) -> Vector3i:
	var rotated := offset
	for _step in range(posmod(rotation, 4)):
		rotated = Vector3i(rotated.z, rotated.y, -rotated.x)
	return rotated

static func _ensure_templates() -> void:
	if not _templates.is_empty():
		return
	_templates[SHELTER_ID] = _define_shelter()

## A 5 x 5 wooden hut: plank floor and roof, wood corner posts, plank walls and
## a two-block doorway on the +Z side.
static func _define_shelter() -> Dictionary:
	var blocks: Array = []
	var radius := 2

	for x in range(-radius, radius + 1):
		for z in range(-radius, radius + 1):
			blocks.append({"offset": Vector3i(x, 0, z), "block": Blocks.PLANKS})

	for y in range(1, 4):
		for x in range(-radius, radius + 1):
			for z in range(-radius, radius + 1):
				var on_edge := absi(x) == radius or absi(z) == radius
				if not on_edge:
					continue
				if x == 0 and z == radius and y <= 2:
					continue # doorway
				var block_id := Blocks.PLANKS
				if absi(x) == radius and absi(z) == radius:
					block_id = Blocks.WOOD
				blocks.append({"offset": Vector3i(x, y, z), "block": block_id})

	for x in range(-radius, radius + 1):
		for z in range(-radius, radius + 1):
			blocks.append({"offset": Vector3i(x, 4, z), "block": Blocks.PLANKS})

	return {
		"id": SHELTER_ID,
		"name": "Wooden Shelter",
		"size": Vector3i(5, 5, 5),
		"blocks": blocks,
	}
