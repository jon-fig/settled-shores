class_name TerrainMacro
extends RefCounted
## Deterministic, thread-safe world-space spatial fields shared by terrain
## meshing and decorative vegetation.
##
## Using one shared world-space macro color field ensures that large-scale
## terrain color variations (to break up 64x64 / 128x128 tile repetition) match
## the decorative grass blades growing out of those exact blocks.

const BIOME_SNOWY := 0
const BIOME_DESERT := 1
const BIOME_WETLANDS := 2
const BIOME_FOREST := 3
const BIOME_PLAINS := 4

static func hash01(x: int, z: int, salt: int) -> float:
	var h: int = x * 374761393 ^ z * 668265263 ^ salt * 1442695041
	h = (h ^ (h >> 13)) * 1274126177
	h = h ^ (h >> 16)
	return float(h & 0x7FFFFFFF) / float(0x7FFFFFFF)

static func smooth_noise(x: float, z: float, freq: float, salt: int) -> float:
	var sx := x * freq
	var sz := z * freq
	var ix := floori(sx)
	var iz := floori(sz)
	var tx := sx - float(ix)
	var tz := sz - float(iz)
	tx = tx * tx * (3.0 - 2.0 * tx)
	tz = tz * tz * (3.0 - 2.0 * tz)
	var a := hash01(ix, iz, salt)
	var b := hash01(ix + 1, iz, salt)
	var c := hash01(ix, iz + 1, salt)
	var d := hash01(ix + 1, iz + 1, salt)
	return lerpf(lerpf(a, b, tx), lerpf(c, d, tx), tz)

static func fbm2(x: float, z: float, freq: float, salt: int) -> float:
	var n0 := smooth_noise(x, z, freq, salt)
	var n1 := smooth_noise(x, z, freq * 2.13, salt + 97)
	return n0 * 0.67 + n1 * 0.33

## Smooth macro tint for grass top faces and grass blades. Shifts gently between
## warm meadow olive and deep cool moss across 8-20 block rolling patches while
## keeping top brightness safely above side faces.
static func grass_tint(world_x: float, world_z: float) -> Color:
	var warm := fbm2(world_x, world_z, 0.058, 0x51A7)
	var shade := smooth_noise(world_x, world_z, 0.135, 0x9C3E)
	var cool_moss := Color(0.97, 1.01, 0.97)
	var warm_meadow := Color(1.06, 1.02, 0.91)
	var tint := cool_moss.lerp(warm_meadow, warm)
	var value := 0.985 + shade * 0.050
	return Color(tint.r * value, tint.g * value, tint.b * value)

## Subtle macro color modulation for terrain top/organic surfaces to break up
## texture tiling without creating noisy block-to-block contrast.
static func surface_tint(block_id: int, world_x: float, world_z: float, is_top: bool) -> Color:
	if block_id == Blocks.GRASS:
		if is_top:
			return grass_tint(world_x, world_z)
		return Color.WHITE
	if block_id == Blocks.LEAVES:
		var canopy := fbm2(world_x, world_z, 0.09, 0x2F41)
		return Color(0.93 + canopy * 0.12, 0.95 + canopy * 0.09, 0.91 + canopy * 0.08)
	if block_id in [Blocks.DIRT, Blocks.MUD, Blocks.SAND, Blocks.STONE, Blocks.GRAVEL, Blocks.SNOW]:
		var macro := fbm2(world_x, world_z, 0.065, 0x7D1B)
		var v := 0.96 + macro * 0.08
		return Color(v, v, v)
	return Color.WHITE

## Multi-scale density field [0..1] for organic meadow clustering and clearings.
static func grass_density_field(world_x: float, world_z: float) -> float:
	var meadow := fbm2(world_x, world_z, 0.062, 0x3A91)
	var clump := smooth_noise(world_x, world_z, 0.21, 0x6E4D)
	return clampf(meadow * 0.68 + clump * 0.32, 0.0, 1.0)

## Clump height modulation [0..1] for patches of taller vs shorter grass.
static func grass_height_field(world_x: float, world_z: float) -> float:
	return fbm2(world_x, world_z, 0.11, 0xB419)
