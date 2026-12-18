class_name ChunkNode
extends Node3D
## Scene representation of one chunk: a single MeshInstance3D plus a single
## StaticBody3D. There is never one node per block.
##
## Decorative vegetation is drawn with one MultiMeshInstance3D per plant type
## (created on demand), so even a densely decorated chunk costs a couple of draw
## calls and no collision bodies.

var chunk_pos: Vector2i
var water_instance: MeshInstance3D
var mesh_instance: MeshInstance3D
var static_body: StaticBody3D
var collision_shape: CollisionShape3D
var tree_body: StaticBody3D
var tree_collision: CollisionShape3D

var _farm_nodes := {}
var _vegetation_nodes: Dictionary = {}
var _tree_nodes: Dictionary = {}
var grass_instance: MultiMeshInstance3D
var _grass_core_count := 0
var _grass_total_count := 0

func _init(p_chunk_pos: Vector2i = Vector2i.ZERO) -> void:
	chunk_pos = p_chunk_pos
	name = "Chunk_%d_%d" % [chunk_pos.x, chunk_pos.y]

	water_instance = MeshInstance3D.new()
	water_instance.name = "Water"
	# Mesh vertices are in world coordinates and every chunk node sits at the
	# origin, so sort water by its actual AABB centre instead of node position.
	water_instance.sorting_use_aabb_center = true
	var water_material := ShaderMaterial.new()
	water_material.shader = preload("res://scripts/world/water.gdshader")
	water_material.set_shader_parameter("fog_start", GraphicsConfig.FOG_START)
	water_material.set_shader_parameter("fog_end", GraphicsConfig.FOG_END)
	water_material.set_shader_parameter("animation", GraphicsConfig.WATER_ANIMATION)
	water_instance.material_override = water_material
	water_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(water_instance)

	mesh_instance = MeshInstance3D.new()
	mesh_instance.name = "Mesh"
	add_child(mesh_instance)

	static_body = StaticBody3D.new()
	static_body.name = "Collision"
	static_body.collision_layer = 1
	static_body.collision_mask = 0
	add_child(static_body)

	collision_shape = CollisionShape3D.new()
	collision_shape.name = "Shape"
	static_body.add_child(collision_shape)

	tree_body = StaticBody3D.new()
	tree_body.name = "TreeCollision"
	tree_body.collision_layer = 1
	tree_body.collision_mask = 0
	add_child(tree_body)
	tree_collision = CollisionShape3D.new()
	tree_body.add_child(tree_collision)

## Swaps in freshly generated geometry. A null/empty mesh means "all air".
## [param faces] is the triangle list from the mesher; passing it avoids
## extracting the vertex data from the mesh again for the collision shape.
## Returns timing data so the world can report edit costs without extra clocks.
func set_geometry(mesh: ArrayMesh, material: Material, faces := PackedVector3Array()) -> Dictionary:
	var started := Time.get_ticks_usec()
	set_visual(mesh, material)
	var mesh_us := Time.get_ticks_usec() - started

	started = Time.get_ticks_usec()
	set_collision(faces, mesh)
	var collision_us := Time.get_ticks_usec() - started
	return {"mesh_us": mesh_us, "collision_us": collision_us}

## Terrain surface only. Kept separate from collision so a chunk can be hidden
## without changing what the player and villagers can stand on.
func set_visual(mesh: ArrayMesh, material: Material) -> void:
	mesh_instance.mesh = mesh
	mesh_instance.material_override = material

## Replaces only the terrain collision shape. Passing an empty face list falls
## back to the mesh when one exists, otherwise the chunk becomes non-solid.
func set_collision(faces := PackedVector3Array(), mesh: ArrayMesh = null, profile := false) -> Dictionary:
	var started := Time.get_ticks_usec() if profile else 0
	var replacement: Shape3D = null
	if faces.size() >= 3:
		var shape := ConcavePolygonShape3D.new()
		shape.set_faces(faces)
		replacement = shape
	elif mesh != null and mesh.get_surface_count() > 0:
		replacement = mesh.create_trimesh_shape()
	var build_us := Time.get_ticks_usec() - started if profile else 0
	started = Time.get_ticks_usec() if profile else 0
	collision_shape.shape = replacement
	return {"build_us": build_us, "attach_us": Time.get_ticks_usec() - started if profile else 0}

func has_visual() -> bool:
	return mesh_instance.mesh != null

func has_collision() -> bool:
	return collision_shape.shape != null

## Drops rendered surfaces while keeping the node and its collision available.
## Used by the visibility manager for chunks outside the draw distance.
func clear_visual() -> void:
	water_instance.mesh = null
	mesh_instance.mesh = null
	for node: MultiMeshInstance3D in _vegetation_nodes.values():
		node.multimesh = null
		node.visible = false
	for node: MultiMeshInstance3D in _tree_nodes.values():
		node.multimesh = null
		node.visible = false
	if grass_instance != null:
		grass_instance.multimesh = null
		grass_instance.visible = false
	_grass_core_count = 0
	_grass_total_count = 0
	visible = false

## Drops terrain and tree collision as well. Only done beyond the collision
## margin, never under the player or an active villager.
func clear_collision() -> void:
	collision_shape.shape = null
	tree_collision.shape = null

## Replaces the chunk's decorative vegetation. [param multimeshes] maps block
## ids to MultiMesh instances; types that are absent are hidden.
func set_vegetation(multimeshes: Dictionary, plant_material: Material) -> void:
	for block_id: int in _vegetation_nodes.keys():
		if multimeshes.has(block_id):
			continue
		var stale: MultiMeshInstance3D = _vegetation_nodes[block_id]
		stale.multimesh = null
		stale.visible = false

	for block_id: int in multimeshes.keys():
		var node: MultiMeshInstance3D = _vegetation_nodes.get(block_id)
		if node == null:
			node = MultiMeshInstance3D.new()
			node.name = "Vegetation_%d" % block_id
			node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			node.material_override = Vegetation.material_for(block_id) if block_id == Blocks.LOOSE_STONE else plant_material
			add_child(node)
			_vegetation_nodes[block_id] = node
		node.multimesh = multimeshes[block_id]
		node.visible = true
		if plant_material != null and block_id != Blocks.LOOSE_STONE:
			node.material_override = plant_material

func get_vegetation_node(block_id: int) -> MultiMeshInstance3D:
	return _vegetation_nodes.get(block_id)

func set_decorative_grass(data: Dictionary, material: Material) -> void:
	var total := int(data.get("count", 0))
	if total <= 0 or material == null:
		if grass_instance != null:
			grass_instance.multimesh = null
			grass_instance.visible = false
		_grass_core_count = 0
		_grass_total_count = 0
		return
	var mm := data.get("multimesh") as MultiMesh
	if mm == null:
		mm = GrassCover.multimesh_from_data(data)
	if mm == null:
		if grass_instance != null:
			grass_instance.multimesh = null
			grass_instance.visible = false
		_grass_core_count = 0
		_grass_total_count = 0
		return
	if grass_instance == null:
		grass_instance = MultiMeshInstance3D.new()
		grass_instance.name = "DecorativeGrass"
		grass_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(grass_instance)
	grass_instance.material_override = material
	grass_instance.multimesh = mm
	grass_instance.visible = true
	_grass_core_count = int(data.get("core_count", total))
	_grass_total_count = total

func get_decorative_grass_node() -> MultiMeshInstance3D:
	return grass_instance

func update_grass_lod(focus_xz: Vector2, max_distance: float) -> void:
	if grass_instance == null or grass_instance.multimesh == null or _grass_total_count <= 0:
		return
	if max_distance <= 0.0:
		grass_instance.visible = false
		return
	var center := Vector2(float(chunk_pos.x * WorldConfig.CHUNK_SIZE) + 8.0, float(chunk_pos.y * WorldConfig.CHUNK_SIZE) + 8.0)
	var dist := center.distance_to(focus_xz) - 11.5
	if dist > max_distance:
		grass_instance.visible = false
		return
	grass_instance.visible = true
	if dist > max_distance * 0.65 and _grass_core_count < _grass_total_count:
		grass_instance.multimesh.visible_instance_count = _grass_core_count
	else:
		grass_instance.multimesh.visible_instance_count = -1

## Replaces only the trunk collision shape. Collision-only chunks use this so a
## chunk that is never rendered creates no tree MultiMeshes at all.
func set_tree_collision(faces: PackedVector3Array) -> void:
	if faces.size() >= 3:
		var shape := ConcavePolygonShape3D.new()
		shape.set_faces(faces)
		tree_collision.shape = shape
	else:
		tree_collision.shape = null

func set_trees(multimeshes: Dictionary, faces: PackedVector3Array, update_collision := true) -> void:
	for key: String in _tree_nodes.keys():
		if multimeshes.has(key):
			continue
		_tree_nodes[key].multimesh = null
		_tree_nodes[key].visible = false
	for key: String in multimeshes:
		var node: MultiMeshInstance3D = _tree_nodes.get(key)
		if node == null:
			node = MultiMeshInstance3D.new()
			node.name = "Trees_%s" % key.replace(":", "_")
			add_child(node)
			_tree_nodes[key] = node
		node.multimesh = multimeshes[key]
		node.visible = true
	if update_collision:
		set_tree_collision(faces)

func clear_geometry() -> void:
	clear_visual()
	clear_collision()

func set_farm_batches(batches: Dictionary) -> void:
	for key: String in _farm_nodes.keys():
		if not batches.has(key):
			var old: MultiMeshInstance3D = _farm_nodes[key]
			remove_child(old)
			old.free()
			_farm_nodes.erase(key)
	for key: String in batches:
		var node: MultiMeshInstance3D = _farm_nodes.get(key)
		if node == null:
			node = MultiMeshInstance3D.new()
			node.material_override = FarmArt.material()
			node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			add_child(node)
			_farm_nodes[key] = node
		node.multimesh = batches[key]
