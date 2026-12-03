class_name GraphicsConfig
extends RefCounted
## Centralized presentation tuning for the natural-world overhaul.
##
## Gameplay never reads these values. Terrain and vegetation use the Compatibility
## renderer's shared materials; fog distance, ocean waves and wind are the only
## new animated systems, so their constants live here instead of being scattered
## through world edits and per-prop shaders.

# --- Lighting ---------------------------------------------------------------
## Direct light is the dominant daytime term; the ambient fill is deliberately
## weak and cool so a shaded face is clearly dimmer than a sunlit one. Round 5
## lowered the fill from 0.34 and raised the sun from 0.70, because an almost
## equal split made every face look uniformly lit.
const SUN_MIDDAY_ENERGY := 0.94
const SUN_SUNSET_ENERGY := 0.36
const SUN_SHADOW_OPACITY := 0.70
const AMBIENT_MIDDAY_ENERGY := 0.25
const AMBIENT_TWILIGHT_ENERGY := 0.28
const AMBIENT_NIGHT_ENERGY := 0.24
## The simulated sun climbs to this elevation instead of passing through the
## zenith. At a true 90 degree noon every shadow falls directly under its
## caster and the landscape reads flat; a capped arc keeps tree and terrain
## shadows visible through the middle of the day.
const SUN_PEAK_ELEVATION_DEGREES := 62.0
const SHADOW_DISTANCE_MEDIUM := 34.0
const SHADOW_DISTANCE_HIGH := 52.0
const SHADOW_DISTANCE_ULTRA := 64.0
const SHADOW_BLEND_SPLITS := 0.18
const TONEMAP_EXPOSURE := 0.84

## Ambient fill for the three lighting moods. Shade stays cool so sunlit faces
## keep their warmth, twilight shifts amber for sunset and night keeps a cool
## moonlit fill above the old floor so silhouettes stay readable.
const AMBIENT_SHADE_COLOR := Color("7488a8")
const AMBIENT_DAY_COLOR := Color("c2cfdf")
const AMBIENT_TWILIGHT_COLOR := Color("e0a884")
const AMBIENT_NIGHT_COLOR := Color("5c6f96")

# --- Atmospheric fog --------------------------------------------------------
## Godot's Compatibility fog is exponential; these two distances drive the
## shader-side fog on ocean and water surfaces and document the intended range
## for a future draw-distance setting. FOG_*_DENSITY drive the scene environment.
const FOG_START := 36.0
const FOG_END := 520.0
const FOG_DENSITY_MEDIUM := 0.0022
const FOG_DENSITY_HIGH := 0.0030
const FOG_DENSITY_ULTRA := 0.0028
const FOG_DENSITY_NIGHT := 0.0036
const FOG_DAY_COLOR := Color("9bb9c6")

# --- Terrain textures -------------------------------------------------------
## Terrain atlas resolution is a tier, not a constant (see TerrainAtlas). The
## stored preference chooses a tier explicitly; `auto` follows the graphics
## preset (Minimum=16 px, Low/Medium=64 px, High=128 px, Ultra=256 px).
const TEXTURE_QUALITY_AUTO := "auto"
const TEXTURE_QUALITY_LEGACY := "legacy"
const TEXTURE_QUALITY_STANDARD := "standard"
const TEXTURE_QUALITY_HIGH := "high"
const TEXTURE_QUALITY_ULTRA := "ultra"
const TEXTURE_QUALITIES := [
	TEXTURE_QUALITY_AUTO,
	TEXTURE_QUALITY_LEGACY,
	TEXTURE_QUALITY_STANDARD,
	TEXTURE_QUALITY_HIGH,
	TEXTURE_QUALITY_ULTRA,
]
const VEGETATION_QUALITIES := GrassCover.QUALITIES

## Resolves the stored texture-quality preference and the active graphics preset
## into the terrain atlas tier the world should render with.
static func texture_tier(quality: String, preset: String) -> int:
	match quality:
		TEXTURE_QUALITY_LEGACY:
			return TerrainAtlas.Tier.LEGACY
		TEXTURE_QUALITY_STANDARD:
			return TerrainAtlas.Tier.DETAILED
		TEXTURE_QUALITY_HIGH:
			return TerrainAtlas.Tier.HIGH
		TEXTURE_QUALITY_ULTRA:
			return TerrainAtlas.Tier.ULTRA
	match preset:
		"minimum":
			return TerrainAtlas.Tier.LEGACY
		"high":
			return TerrainAtlas.Tier.HIGH
		"ultra":
			return TerrainAtlas.Tier.ULTRA
		_:
			return TerrainAtlas.Tier.DETAILED

static func vegetation_quality(quality: String, preset: String) -> String:
	return GrassCover.effective_quality(quality, preset)

# --- Ocean ------------------------------------------------------------------
const OCEAN_REACH := 1200.0
## Simulated ocean water fills blocks up to V8_SEA_LEVEL and surfaces one block
## above. The decorative sheet is offset inside that volume: above the seabed,
## but far enough below the surface to avoid depth ties when flying high.
const OCEAN_SURFACE_OFFSET := 0.25
const OCEAN_WAVE_SPEED := 1.0
const COASTAL_WATER_FADE := 14.0
const OCEAN_SHALLOW := Color("#427e7b")
const OCEAN_DEEP := Color("#264e5b")
const OCEAN_HORIZON := Color("#88a9ad")
const OCEAN_FOAM := Color("#b3c9bd")

# --- Unshaded vegetation and held items --------------------------------------
## Grass blades, plant cards and the first-person viewmodel are drawn unshaded:
## they never pay for a second lit MultiMesh. Their light is computed by hand so
## they still respond to sun, shade and time of day. Blades facing the sun catch
## direct light, edge-on blades keep only the ambient fill, and roots sit darker
## than tips so a meadow has internal depth instead of one flat green.
const GRASS_ROOT_SHADE := 0.74
const GRASS_FACING_FLOOR := 0.60
const GRASS_SATURATION := 0.82
## Grass follows the darkened terrain palette: a little lighter than the ground
## so blades read as plants, but never as a separate neon or black-green layer.
const GRASS_BRIGHTNESS := 0.98
const PLANT_ROOT_SHADE := 0.78
## The held item keeps a little of the sun so it reads as part of the world, and
## never drops below this floor so it stays usable at night.
const HELD_LIGHT_SUN := 0.75
const HELD_LIGHT_FLOOR := 0.28

# --- Movement ---------------------------------------------------------------
const WIND_GRASS := 0.070
const WATER_ANIMATION := 1.0
