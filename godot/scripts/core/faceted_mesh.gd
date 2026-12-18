class_name FacetedMesh
extends RefCounted
## Small, vertex-coloured primitives for original batched plant and tool meshes.

static func triangle(surface: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, tint: Color) -> void:
	var normal := (c - a).cross(b - a).normalized()
	var light := normal.dot(Vector3(-0.55, 0.78, -0.36))
	var ink := tint.lightened(light * 0.18) if light > 0 else tint.darkened(-light * 0.27)
	for p: Vector3 in [a, b, c]:
		surface.set_normal(normal)
		surface.set_color(ink)
		surface.add_vertex(p)

## Join two horizontal polygons. Zero radius closes an end to a point.
static func ring(surface: SurfaceTool, a: Vector3, b: Vector3, ra: float, rb: float, color: Color, sides := 6) -> void:
	for i in range(sides):
		var t := TAU * i / sides
		var u := TAU * (i + 1) / sides
		var left := Vector3(cos(t), 0, sin(t))
		var right := Vector3(cos(u), 0, sin(u))
		if ra > 0:
			triangle(surface, a + left * ra, a + right * ra, b + left * rb, color)
		if rb > 0:
			triangle(surface, b + left * rb, a + right * ra, b + right * rb, color)

static func fruit(surface: SurfaceTool, at: Vector3, radius: float, height: float, ink: Color) -> void:
	var low := at - Vector3.UP * height * 0.24
	var high := at + Vector3.UP * height * 0.22
	ring(surface, at - Vector3.UP * height * 0.5, low, 0, radius * 0.85, ink)
	ring(surface, low, high, radius * 0.85, radius, ink)
	ring(surface, high, at + Vector3.UP * height * 0.5, radius, 0, ink)
