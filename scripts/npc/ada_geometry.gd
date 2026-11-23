extends RefCounted
## Ada's rigid meshes, grouped by the existing animation pivots. Local -Z faces forward.

const SKIN := Color("#dca481")
const HAIR := Color("#4d3028")
const TUNIC := Color("#914e46")
const LINEN := Color("#dbbb88")
const LEATHER := Color("#643f30")
const PANTS := Color("#41494b")
const INK := Color("#342628")

static var _material: StandardMaterial3D

static func build(torso: Node3D, head: Node3D, arms: Array, legs: Array) -> Array[MeshInstance3D]:
	var cloth := _surface()
	_piece(cloth, Vector3(0, 0.10, 0), Vector3(0.45, 0.34, 0.29), Vector2(0.92, 0.76), TUNIC)
	_piece(cloth, Vector3(0, -0.17, 0), Vector3(0.45, 0.23, 0.32), Vector2(0.78, 1.04), TUNIC.darkened(0.09))
	_piece(cloth, Vector3(0, 0.249, 0), Vector3(0.43, 0.115, 0.32), Vector2(0.75, 1.0), LINEN)
	_piece(cloth, Vector3(0, 0.297, 0), Vector3(0.147, 0.12, 0.144), Vector2.ONE, SKIN)
	_piece(cloth, Vector3(0, -0.088, 0), Vector3(0.405, 0.080, 0.332), Vector2.ONE, LEATHER)
	_piece(cloth, Vector3(0, -0.087, -0.175), Vector3(0.087, 0.068, 0.032), Vector2.ONE, Color("#bc9660"))
	_piece(cloth, Vector3(-0.144, -0.143, -0.129), Vector3(0.125, 0.15, 0.095), Vector2(1.0, 0.84), LEATHER.lightened(0.13))
	var parts: Array[MeshInstance3D] = [_attach(torso, cloth, "AdaTunic")]

	var face := _surface()
	_piece(face, Vector3(0, 0.225, -0.015), Vector3(0.44, 0.40, 0.36), Vector2(0.88, 0.82), SKIN)
	_piece(face, Vector3(0, 0.233, -0.19), Vector3(0.062, 0.063, 0.067), Vector2(0.58, 1.0), SKIN.lightened(0.07))
	_piece(face, Vector3(0, 0.378, 0.018), Vector3(0.49, 0.178, 0.43), Vector2(0.72, 1.0), HAIR)
	_piece(face, Vector3(0, 0.23, 0.137), Vector3(0.433, 0.29, 0.24), Vector2(1.0, 0.84), HAIR)
	_piece(face, Vector3(-0.119, 0.34, -0.165), Vector3(0.243, 0.133, 0.125), Vector2(0.87, 0.57), HAIR.lightened(0.08), -0.31)
	_piece(face, Vector3(0.139, 0.28, -0.12), Vector3(0.103, 0.22, 0.132), Vector2(1.0, 0.61), HAIR, -0.22)
	for side: float in [-1.0, 1.0]:
		_piece(face, Vector3(side * 0.21, 0.208, -0.009), Vector3(0.082, 0.107, 0.107), Vector2(0.69, 0.82), SKIN)
		_piece(face, Vector3(side * 0.207, 0.159, -0.044), Vector3(0.032, 0.033, 0.03), Vector2.ONE, LINEN)
		_piece(face, Vector3(side * 0.087, 0.286, -0.195), Vector3(0.088, 0.023, 0.015), Vector2.ONE, HAIR, side * 0.10)
	_piece(face, Vector3(0.004, 0.153, -0.195), Vector3(0.074, 0.013, 0.020), Vector2.ONE, Color("#925c55"))
	for i in range(4):
		_piece(face, Vector3(0.025 + (i % 2) * 0.023, 0.123 - i * 0.073, 0.217 + i * 0.015),
			Vector3(0.117 - i * 0.014, 0.116, 0.114 - i * 0.011), Vector2(0.9, 0.73),
			LINEN if i == 3 else HAIR.lightened(0.06 * (i % 2)), 0.15)
	parts.append(_attach(head, face, "AdaHead"))

	var awake := _surface()
	var asleep := _surface()
	for side: float in [-1.0, 1.0]:
		var at := Vector3(side * 0.087, 0.246, -0.194)
		_piece(awake, at, Vector3(0.084, 0.061, 0.027), Vector2.ONE, Color("#fff1d8"))
		_piece(awake, at + Vector3(0.005, 0, -0.016), Vector3(0.041, 0.055, 0.017), Vector2.ONE, INK)
		_piece(awake, at + Vector3(-0.004, 0.012, -0.027), Vector3.ONE * 0.013, Vector2.ONE, Color.WHITE)
		_piece(asleep, at, Vector3(0.078, 0.013, 0.032), Vector2.ONE, INK, side * 0.15)
	parts.append(_attach(head, awake, "AdaOpenEyes"))
	parts.append(_attach(head, asleep, "AdaClosedEyes"))
	parts.back().hide()

	for arm: Node3D in arms:
		var sleeve := _surface()
		_piece(sleeve, Vector3(0, -0.124, 0), Vector3(0.17, 0.277, 0.181), Vector2(0.95, 0.75), TUNIC)
		_piece(sleeve, Vector3(0, -0.253, 0), Vector3(0.146, 0.071, 0.158), Vector2.ONE, LINEN)
		_piece(sleeve, Vector3(0, -0.337, 0), Vector3(0.127, 0.15, 0.141), Vector2(1.0, 0.80), SKIN)
		_piece(sleeve, Vector3(-0.008, -0.465, -0.022), Vector3(0.137, 0.15, 0.147), Vector2(0.87, 0.77), LEATHER)
		parts.append(_attach(arm, sleeve, "AdaSleeveAndGlove"))
	for leg: Node3D in legs:
		var boot := _surface()
		_piece(boot, Vector3(0, -0.155, 0), Vector3(0.222, 0.335, 0.222), Vector2(1.0, 0.72), PANTS)
		_piece(boot, Vector3(0, -0.309, 0), Vector3(0.194, 0.09, 0.204), Vector2.ONE, LINEN.darkened(0.23))
		_piece(boot, Vector3(0, -0.412, 0), Vector3(0.168, 0.19, 0.181), Vector2(0.97, 0.83), LEATHER)
		_piece(boot, Vector3(0, -0.499, -0.044), Vector3(0.196, 0.11, 0.278), Vector2(0.79, 1.0), LEATHER.lightened(0.10))
		_piece(boot, Vector3(0, -0.553, -0.044), Vector3(0.202, 0.038, 0.286), Vector2.ONE, INK)
		parts.append(_attach(leg, boot, "AdaTrouserAndBoot"))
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
		surface.set_color(color)
		surface.add_vertex(point)

