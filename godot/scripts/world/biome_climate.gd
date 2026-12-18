class_name BiomeClimate
extends RefCounted
## World-coordinate climate fields. Independent of chunk traversal and RNG state.
## Normalized climate ranges use [temperature, moisture, elevation].
const DEFINITIONS := [
	{"id": "snowy_highlands", "min": Vector3(0, 0, 0.65), "max": Vector3(1, 1, 1), "color": Color("dce7ed"), "surface": Blocks.SNOW, "subsurface": Blocks.STONE, "trees": 0.012, "water": false, "conifer": true, "plant": Blocks.TALL_GRASS, "plant_chance": 0.02, "height_offset": 2.0, "roughness": 3.0, "stone_chance": 0.07, "shore": Blocks.GRAVEL},
	{"id": "desert", "min": Vector3(0.55, 0, 0), "max": Vector3(1, 0.44, 1), "color": Color("d9bc79"), "surface": Blocks.SAND, "subsurface": Blocks.SAND, "trees": 0.0, "water": false, "conifer": false, "plant": Blocks.TALL_GRASS, "plant_chance": 0.0, "height_offset": 0.0, "roughness": 1.5, "stone_chance": 0.005, "shore": Blocks.SAND},
	{"id": "wetlands", "min": Vector3(0, 0.58, 0), "max": Vector3(1, 1, 0.48), "color": Color("637d62"), "surface": Blocks.MUD, "subsurface": Blocks.DIRT, "trees": 0.01, "water": true, "conifer": false, "plant": Blocks.TALL_GRASS, "plant_chance": 0.18, "height_offset": -1.0, "roughness": 1.0, "stone_chance": 0.01, "shore": Blocks.MUD},
	{"id": "temperate_forest", "min": Vector3(0, 0.52, 0), "max": Vector3(1, 1, 1), "color": Color("367149"), "surface": Blocks.GRASS, "subsurface": Blocks.DIRT, "trees": 0.07, "water": true, "conifer": false, "plant": Blocks.BUSH, "plant_chance": 0.10, "height_offset": 0.5, "roughness": 2.5, "stone_chance": 0.03, "shore": Blocks.SAND},
	{"id": "plains", "min": Vector3.ZERO, "max": Vector3.ONE, "color": Color("95b96a"), "surface": Blocks.GRASS, "subsurface": Blocks.DIRT, "trees": 0.012, "water": true, "conifer": false, "plant": Blocks.FLOWER_YELLOW, "plant_chance": 0.04, "height_offset": 0.0, "roughness": 1.2, "stone_chance": 0.02, "shore": Blocks.SAND},
]
var _fields: Array[FastNoiseLite] = []

func _init(world_seed: int = 0) -> void:
	for salt: int in [1931, 4219, 7919]:
		var field := FastNoiseLite.new()
		field.seed = world_seed ^ salt
		field.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
		field.frequency = 0.025
		field.fractal_type = FastNoiseLite.FRACTAL_FBM
		field.fractal_octaves = 2
		_fields.append(field)

func sample(x: int, z: int) -> Vector3:
	return Vector3(_value(0, x, z), _value(1, x, z), _value(2, x, z))

func _value(index: int, x: int, z: int) -> float:
	return clampf(0.5 + _fields[index].get_noise_2d(x, z) * 0.95, 0.0, 1.0)

static func classify(climate: Vector3) -> int:
	for index in range(DEFINITIONS.size()):
		var low: Vector3 = DEFINITIONS[index].min
		var high: Vector3 = DEFINITIONS[index].max
		if climate.x >= low.x and climate.y >= low.y and climate.z >= low.z and climate.x <= high.x and climate.y <= high.y and climate.z <= high.z:
			return index
	return DEFINITIONS.size() - 1

## Ordered soft range masks blend terrain parameters continuously across the
## same climate thresholds used by classification. The fallback receives residue.
static func terrain_parameters(climate: Vector3) -> Vector2:
	var result := Vector2.ZERO
	var remaining := 1.0
	for definition: Dictionary in DEFINITIONS:
		var low: Vector3 = definition.min
		var high: Vector3 = definition.max
		var weight := 1.0
		for axis in range(3):
			if low[axis] > 0.0:
				weight *= smoothstep(low[axis] - 0.12, low[axis] + 0.12, climate[axis])
			if high[axis] < 1.0:
				weight *= 1.0 - smoothstep(high[axis] - 0.12, high[axis] + 0.12, climate[axis])
		weight *= remaining
		result += Vector2(float(definition.height_offset), float(definition.roughness)) * weight
		remaining -= weight
	return result
