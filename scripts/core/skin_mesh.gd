extends RefCounted
## Pixel skin net shared by the villagers and the camera arm.
## Top and bottom sit above the side strip (left, front, right, back).

const FACE_SHADE := [0.84, 0.88, 1.0, 0.69, 0.92, 0.96]

static func box(size: Vector3, pixels: Vector3i, origin: Vector2i, sheet: Vector2i) -> ArrayMesh:
	var w := pixels.x
	var h := pixels.y
	var d := pixels.z
	# The model faces -Z. Rects follow the mesher's +X, -X, +Y, -Y, +Z, -Z order.
	var rects := [
		Rect2i(d + w, d, d, h), Rect2i(0, d, d, h),
		Rect2i(d, 0, w, d), Rect2i(d + w, 0, w, d),
		Rect2i(d + w + d, d, w, h), Rect2i(d, d, w, h),
	]
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in range(6):
		var face: Dictionary = ChunkMesher.FACES[i]
		var rect: Rect2i = rects[i]
		var color := Color.WHITE.darkened(1.0 - float(FACE_SHADE[i]))
		for index: int in ChunkMesher.QUAD_ORDER:
			var corner: Vector3 = face.corners[index]
			var uv := ChunkMesher.face_uv(corner, face.normal)
			surface.set_uv((Vector2(origin + rect.position) + uv * Vector2(rect.size)) / Vector2(sheet))
			surface.set_color(color)
			surface.set_normal(Vector3(face.normal))
			surface.add_vertex((corner - Vector3.ONE * 0.5) * size)
	return surface.commit()
