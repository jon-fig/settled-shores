class_name FarmArt
extends RefCounted
## Shared meshes are local to the centre of a soil tile, with y=0 at its top.
## A chunk owns one MultiMesh for each visible stage and soil condition.

const LEAF := Color("#70833e")
const LIGHT_LEAF := Color("#91a14c")
const STEM := Color("#697b41")
const GOLD := Color("#d4a24a")
static var _meshes := {}
static var _material: StandardMaterial3D

static func material() -> Material:
	if _material == null:
		_material = StandardMaterial3D.new()
		_material.vertex_color_use_as_albedo = true
		_material.cull_mode = BaseMaterial3D.CULL_DISABLED
		_material.roughness = 1.0
	return _material

static func batches(plots: Dictionary) -> Dictionary:
	var grouped := {}
	for plot: Agriculture.Plot in plots.values():
		var transform := Transform3D(Basis.IDENTITY, Vector3(plot.cell) + Vector3(0.5, 1.003, 0.5))
		var soil := "moist" if plot.moisture > 0.0 else "dry"
		if not grouped.has(soil):
			grouped[soil] = []
		grouped[soil].append(transform)
		# A melon plot already renders its solid melon block through the chunk
		# mesh, so it needs no extra farm overlay batch.
		if plot.crop != "" and plot.crop != "melon":
			var key := "%s/%d" % [plot.crop, plot.stage()]
			if not grouped.has(key):
				grouped[key] = []
			transform.basis = Basis(Vector3.UP, float(posmod(plot.cell.x*7 + plot.cell.z*13, 11)) * TAU/11.0)
			grouped[key].append(transform)
	var result := {}
	for key: String in grouped:
		var batch := MultiMesh.new()
		batch.transform_format = MultiMesh.TRANSFORM_3D
		batch.mesh = mesh_for(key)
		batch.instance_count = grouped[key].size()
		for i in range(batch.instance_count):
			batch.set_instance_transform(i, grouped[key][i])
		result[key] = batch
	return result

static func mesh_for(key: String) -> Mesh:
	if _meshes.has(key):
		return _meshes[key]
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	if key in ["dry", "moist"]:
		_soil(surface, Color("#765039") if key == "dry" else Color("#49382d"))
	else:
		var parts := key.split("/")
		var stage := int(parts[1])
		var age := float(stage) / (int(Crops.TYPES[parts[0]].stages) - 1)
		if parts[0] == "wheat":
			_wheat(surface, age)
		elif parts[0] == "melon":
			_melon(surface, age)
		else:
			_broadleaf(surface, parts[0], age)
	_meshes[key] = surface.commit()
	return _meshes[key]

static func _soil(s: SurfaceTool, ink: Color) -> void:
	for i in range(4):
		var x := -0.49 + i * 0.245
		var row := [Vector2(x, 0.005), Vector2(x + 0.07, 0.042), Vector2(x + 0.15, 0.046), Vector2(x + 0.245, 0.005)]
		for j in range(3):
			var a := Vector3(row[j].x, row[j].y, -0.49)
			var b := Vector3(row[j+1].x, row[j+1].y, -0.49)
			var span := Vector3.BACK * 0.98
			FacetedMesh.triangle(s, a, b, a+span, ink)
			FacetedMesh.triangle(s, b, b+span, a+span, ink)

static func _leaf(s: SurfaceTool, base: Vector3, angle: float, reach: float, rise: float, width: float, ink: Color) -> void:
	var dir := Vector3(cos(angle), 0, sin(angle))
	var edge := dir.cross(Vector3.UP) * width
	var middle := base + dir * reach * 0.53 + Vector3.UP * rise * 0.75
	var tip := base + dir * reach + Vector3.UP * rise
	var rib := middle + Vector3.UP * width * 0.52
	for side: float in [-1.0, 1.0]:
		var wing := middle + edge * side
		var shade := ink if side < 0 else ink.lightened(0.09)
		FacetedMesh.triangle(s, base, wing, rib, shade)
		FacetedMesh.triangle(s, rib, wing, tip, shade)

static func _wheat(s: SurfaceTool, age: float) -> void:
	for i in range(2 + roundi(age * 3)):
		var angle := i * 2.4
		var dir := Vector3(cos(angle), 0, sin(angle))
		var base := dir * (0.11 + i * 0.023)
		var height := (0.09 + 0.50 * age) * (1.0 - 0.05 * i)
		var ear := base + Vector3.UP * height + dir * 0.045
		var straw := STEM.lerp(GOLD, smoothstep(0.45, 1.0, age))
		FacetedMesh.ring(s, base, ear, 0.017, 0.012, straw, 4)
		for j in range(2):
			_leaf(s, base.lerp(ear, j*0.29), angle + j*PI, 0.09 + age*0.13, 0.14 + age*0.10, 0.027, straw)
		if age > 0.6:
			var husk := LIGHT_LEAF.lerp(GOLD, smoothstep(0.6, 1.0, age))
			for j in range(4):
				var grain := ear + Vector3.UP * j*0.047 + dir * (0.022 if j%2 else -0.022)
				FacetedMesh.fruit(s, grain, 0.035, 0.097, husk)

static func _melon(s: SurfaceTool, age: float) -> void:
	FacetedMesh.ring(s, Vector3.ZERO, Vector3.UP * (0.05 + age * 0.10), 0.03, 0.02, STEM, 5)
	for i in range(4):
		var angle := i * PI * 0.5 + 0.4
		_leaf(s, Vector3.ZERO, angle, 0.16 + age * 0.10, 0.08 + age * 0.05, 0.09, LIGHT_LEAF if i % 2 == 0 else LEAF)
	if age >= 0.6:
		var fruit := 0.10 + age * 0.12
		FacetedMesh.fruit(s, Vector3.UP * 0.12, fruit, fruit * 1.5, Color("#4f6f3c") if age < 1.0 else Color("#5e7f44"))

static func _broadleaf(s: SurfaceTool, crop: String, age: float) -> void:
	var tomato := crop == "tomato"
	var root_crop := crop == "carrot"
	var height := 0.075 + age * (0.67 if tomato else 0.31)
	var top := Vector3.UP * height
	FacetedMesh.ring(s, Vector3.ZERO, top, 0.018 + age*0.014, 0.011, STEM)
	for i in range(2 + roundi(age * 5)):
		var angle := i * 2.4 + 0.32
		var base := top * (0.30 + 0.10 * (i % 6))
		var length := (0.095 + age*0.23) * (1.0 - 0.05 * (i % 4))
		_leaf(s, base, angle, length, length * (0.84 if root_crop else 0.34),
			length * (0.13 if root_crop else 0.32), LIGHT_LEAF if i%2 else LEAF)
		if root_crop and age > 0.2:
			var mid := base + Vector3(cos(angle), 0.72, sin(angle)) * length * 0.5
			_leaf(s, mid, angle+0.62, length*0.48, length*0.36, length*0.09, LEAF)
	if age < 0.6:
		return
	var ripe := age >= 1.0
	for i in range(3 if ripe else 2):
		var dir := Vector3(cos(i*2.4), 0, sin(i*2.4))
		if tomato:
			var stem := top * (0.69 + 0.08 * i)
			var end := stem + dir * (0.14 + i*0.03) - Vector3.UP * 0.045
			FacetedMesh.ring(s, end, stem, 0.011, 0.017, STEM, 4)
			FacetedMesh.fruit(s, end - Vector3.UP*0.064, 0.091 if ripe else 0.054, 0.16 if ripe else 0.10, Color("#bd503b") if ripe else Color("#82904a"))
			_leaf(s, end, i*2.4, 0.066, -0.025, 0.018, STEM)
		elif root_crop:
			FacetedMesh.fruit(s, dir*0.11 + Vector3.UP*0.048, 0.085 if ripe else 0.046, 0.20, Color("#d0803e"))
		else:
			if ripe:
				FacetedMesh.fruit(s, dir*0.14 + Vector3.UP*0.05, 0.089, 0.118, Color("#b79563"))
			var flower := top + dir*0.065
			for petal in range(4):
				_leaf(s, flower, petal*PI/2, 0.060, 0.021, 0.023, Color("#e7dec7"))
			FacetedMesh.fruit(s, flower, 0.022, 0.034, GOLD)
