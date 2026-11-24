extends RefCounted
## Rigid character meshes, grouped by the existing animation pivots. Local -Z faces forward.

const SKIN := Color("#dca481")
const HAIR := Color("#4d3028")
const TUNIC := Color("#914e46")
const LINEN := Color("#dbbb88")
const LEATHER := Color("#643f30")
const PANTS := Color("#41494b")
const INK := Color("#342628")

static var _material: StandardMaterial3D

static func build(torso: Node3D, head: Node3D, arms: Array, legs: Array, look: Dictionary) -> Array[MeshInstance3D]:
	var skin_color := Color(look.get("skin", SKIN))
	var hair_color := Color(look.get("hair", HAIR))
	var tunic_color := Color(look.get("tunic", TUNIC))
	var cloth_color := Color(look.get("cloth", LINEN))
	var leather_color := Color(look.get("leather", LEATHER))
	var pants_color := Color(look.get("pants", PANTS))
	var hair_style: String = look.get("hair_style", "braid")
	var cloth := _surface()
	_piece(cloth, Vector3(0, 0.10, 0), Vector3(0.45, 0.34, 0.29), Vector2(0.92, 0.76), tunic_color)
	_piece(cloth, Vector3(0, -0.17, 0), Vector3(0.45, 0.23, 0.32), Vector2(0.78, 1.04), tunic_color.darkened(0.09))
	_piece(cloth, Vector3(0, 0.249, 0), Vector3(0.43, 0.115, 0.32) if look.get("collar") != "open" else Vector3(0.25, 0.065, 0.31), Vector2(0.75, 1.0), cloth_color)
	_piece(cloth, Vector3(0, 0.297, 0), Vector3(0.147, 0.12, 0.144), Vector2.ONE, skin_color)
	_piece(cloth, Vector3(0, -0.088, 0), Vector3(0.405, 0.080, 0.332), Vector2.ONE, leather_color)
	_piece(cloth, Vector3(0, -0.087, -0.175), Vector3(float(look.get("buckle_width", 0.087)), 0.068, 0.032), Vector2.ONE, Color(look.get("metal", "#bc9660")))
	_piece(cloth, Vector3(-0.144, -0.143, -0.129), Vector3(0.125, 0.15, 0.095), Vector2(1.0, 0.84), leather_color.lightened(0.13))
	if look.get("strap", false):
		_piece(cloth, Vector3(0, 0.066, -0.147), Vector3(0.057, 0.37, 0.036), Vector2.ONE, leather_color, -0.55)
	if look.get("collar") == "high":
		_piece(cloth, Vector3(0, 0.283, -0.044), Vector3(0.30, 0.103, 0.25), Vector2(0.83, 1.0), cloth_color)
	var parts: Array[MeshInstance3D] = [_attach(torso, cloth, "Tunic")]

	var face := _surface()
	_piece(face, Vector3(0, 0.225, -0.015), Vector3(0.44, 0.40, 0.36), Vector2(0.88, 0.82), skin_color)
	_piece(face, Vector3(0, 0.233, -0.19), Vector3(0.062, 0.063, 0.067), Vector2(0.58, 1.0), skin_color.lightened(0.07))
	_piece(face, Vector3(0, 0.378, 0.018), Vector3(0.49, 0.178, 0.43), Vector2(0.72, 1.0), hair_color)
	_piece(face, Vector3(0, 0.23, 0.137), Vector3(0.433, 0.29, 0.24), Vector2(1.0, 0.84), hair_color)
	match hair_style:
		"short":
			_piece(face, Vector3(-0.040, 0.365, -0.152), Vector3(0.35, 0.092, 0.14), Vector2(0.74, 0.85), hair_color, -0.10)
		"parted":
			for side: float in [-1.0, 1.0]:
				_piece(face, Vector3(side * 0.118, 0.32, -0.14), Vector3(0.20, 0.15, 0.11), Vector2(0.9, 0.69), hair_color, side * -0.27)
		_:
			_piece(face, Vector3(-0.119, 0.34, -0.165), Vector3(0.243, 0.133, 0.125), Vector2(0.87, 0.57), hair_color.lightened(0.08), -0.31)
			_piece(face, Vector3(0.139, 0.28, -0.12), Vector3(0.103, 0.22, 0.132), Vector2(1.0, 0.61), hair_color, -0.22)
	match hair_style:
		"bun":
			_piece(face, Vector3(0, 0.36, 0.247), Vector3(0.23, 0.20, 0.19), Vector2(0.83, 0.82), hair_color)
		"long", "tied":
			var width := 0.33 if hair_style == "long" else 0.15
			_piece(face, Vector3(0, 0.064, 0.217), Vector3(width, 0.32, 0.15), Vector2(0.94, 0.62), hair_color, 0.10)
			if hair_style == "tied":
				_piece(face, Vector3(0, 0.183, 0.235), Vector3(0.158, 0.043, 0.16), Vector2.ONE, cloth_color)
	for side: float in [-1.0, 1.0]:
		_piece(face, Vector3(side * 0.21, 0.208, -0.009), Vector3(0.082, 0.107, 0.107), Vector2(0.69, 0.82), skin_color)
		_piece(face, Vector3(side * 0.207, 0.159, -0.044), Vector3(0.032, 0.033, 0.03), Vector2.ONE, cloth_color)
		_piece(face, Vector3(side * 0.087, 0.286, -0.195), Vector3(0.088, 0.023, 0.015), Vector2.ONE, hair_color, side * float(look.get("brow_angle", 0.10)))
	_piece(face, Vector3(0.004, 0.153, -0.195), Vector3(0.074, 0.013, 0.020), Vector2.ONE, Color("#925c55"))
	for i in range(4 if hair_style == "braid" else 0):
		_piece(face, Vector3(0.025 + (i % 2) * 0.023, 0.123 - i * 0.073, 0.217 + i * 0.015),
			Vector3(0.117 - i * 0.014, 0.116, 0.114 - i * 0.011), Vector2(0.9, 0.73),
			cloth_color if i == 3 else hair_color.lightened(0.06 * (i % 2)), 0.15)
	match look.get("facial_hair", ""):
		"full", "short":
			# The upper edge sits below the mouth. Side tufts frame the
			# cheeks and connect the beard to the hair above the ears.
			var depth := 0.137 if look.facial_hair == "full" else 0.085
			_piece(face, Vector3(0, 0.138 - depth * 0.5, -0.141),
				Vector3(0.336, depth, 0.175), Vector2(0.94, 0.56), hair_color)
			for side: float in [-1.0, 1.0]:
				_piece(face, Vector3(side * 0.154, 0.147, -0.12),
					Vector3(0.105, 0.145, 0.147), Vector2(0.72, 0.89), hair_color, side * 0.30)
			_piece(face, Vector3(0, 0.088, -0.218),
				Vector3(0.14, 0.076, 0.045), Vector2(0.83, 0.62), hair_color.lightened(0.09))
		"mustache":
			for side: float in [-1.0, 1.0]:
				_piece(face, Vector3(side * 0.041, 0.181, -0.208), Vector3(0.094, 0.034, 0.038), Vector2.ONE, hair_color, -side * 0.17)
	parts.append(_attach(head, face, "Face"))

	var awake := _surface()
	var asleep := _surface()
	for side: float in [-1.0, 1.0]:
		var at := Vector3(side * 0.087, 0.246, -0.194)
		_piece(awake, at, Vector3(0.084, 0.061, 0.027), Vector2.ONE, Color("#fff1d8"))
		_piece(awake, at + Vector3(0.005, 0, -0.016), Vector3(0.041, 0.055, 0.017), Vector2.ONE, INK)
		_piece(awake, at + Vector3(-0.004, 0.012, -0.027), Vector3.ONE * 0.013, Vector2.ONE, Color.WHITE)
		_piece(asleep, at, Vector3(0.078, 0.013, 0.032), Vector2.ONE, INK, side * 0.15)
	parts.append(_attach(head, awake, "OpenEyes"))
	parts.append(_attach(head, asleep, "ClosedEyes"))
	parts.back().hide()

	for arm: Node3D in arms:
		var sleeve := _surface()
		_piece(sleeve, Vector3(0, -0.124, 0), Vector3(0.17, 0.277, 0.181), Vector2(0.95, 0.75), tunic_color)
		_piece(sleeve, Vector3(0, -0.253, 0), Vector3(0.146, float(look.get("cuff_depth", 0.071)), 0.158), Vector2.ONE, cloth_color)
		_piece(sleeve, Vector3(0, -0.337, 0), Vector3(0.127, 0.15, 0.141), Vector2(1.0, 0.80), skin_color)
		_piece(sleeve, Vector3(-0.008, -0.465, -0.022), Vector3(0.137, 0.15, 0.147), Vector2(0.87, 0.77), skin_color if look.get("bare_hands", false) else leather_color)
		parts.append(_attach(arm, sleeve, "SleeveAndGlove"))
	for leg: Node3D in legs:
		var boot := _surface()
		_piece(boot, Vector3(0, -0.155, 0), Vector3(0.222, 0.335, 0.222), Vector2(1.0, 0.72), pants_color)
		_piece(boot, Vector3(0, -0.309, 0), Vector3(0.194, float(look.get("boot_cuff", 0.09)), 0.204), Vector2.ONE, cloth_color.darkened(0.23))
		_piece(boot, Vector3(0, -0.412, 0), Vector3(0.168, 0.19, 0.181), Vector2(0.97, 0.83), leather_color)
		_piece(boot, Vector3(0, -0.499, -0.044), Vector3(0.196, 0.11, 0.278), Vector2(0.79, 1.0), leather_color.lightened(0.10))
		_piece(boot, Vector3(0, -0.553, -0.044), Vector3(0.202, 0.038, 0.286), Vector2.ONE, INK)
		parts.append(_attach(leg, boot, "TrouserAndBoot"))
	return parts

static func _surface() -> SurfaceTool:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	return surface

static func _attach(parent: Node3D, surface: SurfaceTool, label: String) -> MeshInstance3D:
	if _material == null:
		_material = StandardMaterial3D.new()
		_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_material.vertex_color_use_as_albedo = true
		_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	var part := MeshInstance3D.new()
	part.name = label
	part.mesh = surface.commit()
	part.material_override = _material
	if label in ["OpenEyes", "ClosedEyes"]:
		part.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(part)
	return part

## Beveled octagonal rings with independent shoulder and hem widths.
static func _piece(surface: SurfaceTool, center: Vector3, size: Vector3, taper: Vector2, tint: Color, tilt := 0.0) -> void:
	var outline := [Vector2(-0.68, -1), Vector2(0.68, -1), Vector2(1, -0.65),
		Vector2(1, 0.65), Vector2(0.68, 1), Vector2(-0.68, 1),
		Vector2(-1, 0.65), Vector2(-1, -0.65)]
	var vertices: Array[Vector3] = []
	var basis := Basis(Vector3.BACK, tilt)
	for ring: Vector2 in [Vector2(-0.5, taper.y * 0.83), Vector2(-0.33, taper.y),
		Vector2(0.32, taper.x), Vector2(0.5, taper.x * 0.82)]:
		for corner: Vector2 in outline:
			vertices.append(center + basis * Vector3(corner.x * size.x * ring.y * 0.5,
				ring.x * size.y, corner.y * size.z * (0.92 if absf(ring.x) == 0.5 else 1.0) * 0.5))
	for layer in range(3):
		for i in range(8):
			var a := layer * 8 + i
			var b := layer * 8 + (i + 1) % 8
			_triangle(surface, vertices[a], vertices[b], vertices[b + 8], tint)
			_triangle(surface, vertices[a], vertices[b + 8], vertices[a + 8], tint)
	for i in range(1, 7):
		_triangle(surface, vertices[0], vertices[i + 1], vertices[i], tint)
		_triangle(surface, vertices[24], vertices[24 + i], vertices[25 + i], tint)

static func _triangle(surface: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, tint: Color) -> void:
	var normal := (c - a).cross(b - a).normalized()
	var light := normal.dot(Vector3(-0.55, 0.73, -0.42))
	var color := tint.lightened(light * 0.17) if light > 0 else tint.darkened(-light * 0.28)
	for point: Vector3 in [a, b, c]:
		surface.set_normal(normal)
		surface.set_color(color)
		surface.add_vertex(point)


static func forearm() -> ArrayMesh:
	var surface := _surface()
	_piece(surface, Vector3(0, 0.12, 0), Vector3(0.218, 0.46, 0.21), Vector2(1.08, 0.78), Color("#697858"))
	_piece(surface, Vector3(0, -0.115, 0), Vector3(0.189, 0.084, 0.19), Vector2.ONE, LINEN)
	_piece(surface, Vector3(0, -0.177, 0), Vector3(0.16, 0.09, 0.151), Vector2(0.88, 1.0), SKIN)
	_piece(surface, Vector3(0, -0.272, 0), Vector3(0.215, 0.185, 0.18), Vector2(0.82, 1.0), SKIN)
	var mesh := surface.commit()
	# The first-person arm points down local -Z.
	var oriented := SurfaceTool.new()
	oriented.begin(Mesh.PRIMITIVE_TRIANGLES)
	oriented.append_from(mesh, 0, Transform3D(Basis(Vector3.RIGHT, PI * 0.5), Vector3.ZERO))
	return oriented.commit()

static func thumb() -> ArrayMesh:
	var surface := _surface()
	_piece(surface, Vector3.ZERO, Vector3(0.072, 0.088, 0.098), Vector2(0.78, 1.0), SKIN, -0.28)
	return surface.commit()
