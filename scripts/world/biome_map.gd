class_name BiomeMap
extends RefCounted
## On-demand SVG export of cached generation data, with no terrain regeneration.
const Climate = preload("res://scripts/world/biome_climate.gd")
static func export_svg(data: Dictionary, spawn: Vector3, path: String) -> Error:
	if data.is_empty() or int(data.version) < 5:
		return ERR_UNAVAILABLE
	var width := int(data.width)
	var depth := int(data.depth)
	var lines := PackedStringArray()
	lines.append('<svg xmlns="http://www.w3.org/2000/svg" width="800" height="900" viewBox="0 0 %d %d">' % [width, depth + 25])
	lines.append('<rect width="100%" height="100%" fill="#18202b"/>')
	for z in range(depth):
		for x in range(width):
			var color: Color = Climate.DEFINITIONS[int(data.biomes[z * width + x])].color
			if data.water.has(Vector2i(x, z)):
				color = Color("398cce")
			lines.append('<rect x="%d" y="%d" width="1" height="1" fill="#%s"/>' % [x, z, color.to_html(false)])
	lines.append('<circle cx="%s" cy="%s" r="1.5" fill="white" stroke="black" stroke-width="0.5"/>' % [spawn.x, spawn.z])
	lines.append('<g font-family="monospace" font-size="2.5" fill="white"><text x="1" y="%d">Seed %d | white: spawn | blue: water</text>' % [depth + 4, int(data.seed)])
	for i in range(Climate.DEFINITIONS.size()):
		var definition: Dictionary = Climate.DEFINITIONS[i]
		lines.append('<text x="1" y="%d" fill="#%s">%s</text>' % [depth + 8 + i * 3, (definition.color as Color).to_html(false), definition.id])
	lines.append('</g></svg>')
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_string('\n'.join(lines))
	return OK
