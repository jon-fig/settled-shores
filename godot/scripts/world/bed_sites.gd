class_name BedSites
extends RefCounted
## A bounded index of two-cell beds. Reservations belong to live actors.

signal removed(cell: Vector3i)

const LIMIT := 128
const HEIGHT := 0.48
const DIRECTIONS := [Vector3i.BACK, Vector3i.RIGHT, Vector3i.FORWARD, Vector3i.LEFT]
const NONE := Vector3i(-1, -1, -1)

var entries := {}
var footprint := {}
var revision := 0

static func bounds(cell: Vector3i, facing: int) -> AABB:
	var other: Vector3i = cell + DIRECTIONS[facing]
	return AABB(Vector3(cell.min(other)), Vector3(abs(other.x - cell.x) + 1, HEIGHT, abs(other.z - cell.z) + 1))

func can_place(world: Node, cell: Vector3i, facing: int) -> bool:
	if facing < 0 or facing >= DIRECTIONS.size() or entries.size() >= LIMIT:
		return false
	for part: Vector3i in [cell, cell + DIRECTIONS[facing]]:
		if not world.is_inside(part + Vector3i.UP) or not world.is_inside(part + Vector3i.DOWN):
			return false
		if footprint.has(part) or world.drops.has(part) or world.get_block(part) != Blocks.AIR:
			return false
		if world.stations != null and world.stations.footprint.has(part):
			return false
		if world.get_block(part + Vector3i.UP) != Blocks.AIR or not Blocks.is_solid(world.get_block(part + Vector3i.DOWN)):
			return false
	return true

func place(world: Node, cell: Vector3i, facing: int) -> bool:
	if not can_place(world, cell, facing):
		return false
	var area := bounds(cell, facing)
	var body := StaticBody3D.new()
	body.position = area.get_center()
	var shape := BoxShape3D.new()
	shape.size = area.size
	var collider := CollisionShape3D.new()
	collider.shape = shape
	body.add_child(collider)
	var model := Node3D.new()
	model.position = Vector3(cell) + Vector3(0.5, 0, 0.5) - body.position
	model.rotation.y = facing * PI * 0.5
	body.add_child(model)
	_piece(model, Vector3(0, 0.17, 0.5), Vector3(0.96, 0.24, 1.96), Color("#845735"))
	_piece(model, Vector3(0, 0.34, 0.5), Vector3(0.9, 0.18, 1.88), Color("#d5b98d"))
	_piece(model, Vector3(0, 0.41, 0.76), Vector3(0.91, 0.14, 1.33), Color("#397d73"))
	_piece(model, Vector3(0, 0.45, -0.18), Vector3(0.74, 0.06, 0.43), Color("#f4e6c9"))
	for x: float in [-0.37, 0.37]:
		for z: float in [-0.35, 1.35]:
			_piece(model, Vector3(x, 0.06, z), Vector3(0.17, 0.12, 0.17), Color("#6b452f"))
	world.add_child(body)
	entries[cell] = {"facing": facing, "body": body, "owner": null}
	revision += 1
	footprint[cell] = cell
	footprint[cell + DIRECTIONS[facing]] = cell
	return true

static func _piece(parent: Node3D, at: Vector3, size: Vector3, color: Color) -> void:
	var box := BoxMesh.new()
	box.size = size
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = 1.0
	box.material = material
	var piece := MeshInstance3D.new()
	piece.mesh = box
	piece.position = at
	parent.add_child(piece)

func owner(cell: Vector3i) -> Node:
	var reference: WeakRef = entries.get(cell, {}).get("owner")
	var actor := reference.get_ref() as Node if reference != null else null
	return null if actor == null or actor.is_queued_for_deletion() or not actor.is_inside_tree() else actor

func reserve(cell: Vector3i, actor: Node) -> bool:
	if not entries.has(cell) or owner(cell) != null:
		return false
	entries[cell].owner = weakref(actor)
	return true

func release(cell: Vector3i, actor: Node) -> void:
	if owner(cell) == actor:
		entries[cell].owner = null

func remove(cell: Vector3i) -> void:
	var entry: Dictionary = entries[cell]
	footprint.erase(cell + DIRECTIONS[entry.facing])
	footprint.erase(cell)
	entries.erase(cell)
	revision += 1
	entry.body.hide()
	entry.body.collision_layer = 0
	entry.body.queue_free()
	removed.emit(cell)

func clear() -> void:
	for cell: Vector3i in entries.keys():
		remove(cell)

func stands(world: Node, bed: Vector3i) -> Array[Vector3i]:
	var result: Array[Vector3i] = []
	var direction: Vector3i = DIRECTIONS[entries[bed].facing]
	var side := Vector3i(direction.z, 0, -direction.x)
	for candidate: Vector3i in [bed + side, bed - side, bed + direction + side, bed + direction - side, bed - direction, bed + direction * 2]:
		if world.is_walkable(candidate):
			result.append(candidate)
	return result

static func validate_saved(payload: Dictionary, chunks: Dictionary) -> String:
	var rows: Variant = payload.get("beds", [])
	if not rows is Array or rows.size() > LIMIT:
		return "Invalid beds."
	var occupied := {}
	for row: Variant in rows:
		if not row is Array or row.size() != 4 or not Items.whole(row[3], 0, 3):
			return "Invalid bed record."
		if not Items.whole(row[0], 0, int(payload.chunks_x) * WorldConfig.CHUNK_SIZE - 1) or not Items.whole(row[2], 0, int(payload.chunks_z) * WorldConfig.CHUNK_SIZE - 1) or not Items.whole(row[1], 1, WorldConfig.WORLD_HEIGHT - 2):
			return "Invalid bed position."
		var cell := Vector3i(row[0], row[1], row[2])
		for part: Vector3i in [cell, cell + DIRECTIONS[int(row[3])]]:
			var blocks: PackedByteArray = chunks.get(WorldConfig.world_to_chunk(part), PackedByteArray())
			if blocks.is_empty() or occupied.has(part):
				return "Missing bed terrain or overlapping beds."
			var feet := WorldConfig.chunk_index(WorldConfig.local_from_world(part))
			var layer := WorldConfig.CHUNK_SIZE * WorldConfig.CHUNK_SIZE
			if blocks[feet] != Blocks.AIR or blocks[feet + layer] != Blocks.AIR or not Blocks.is_solid(blocks[feet - layer]):
				return "Bed intersects terrain or lacks support."
			occupied[part] = true
	var drops: Variant = payload.get("ground_items", [])
	if drops is Array:
		for row: Variant in drops:
			if row is Array and row.size() >= 3 and Items.whole(row[0], 0, 65535) and Items.whole(row[1], 0, 65535) and Items.whole(row[2], 0, 65535):
				if occupied.has(Vector3i(row[0], row[1], row[2])):
					return "Ground item intersects bed."
	return ""
