class_name GraphicsConfig
extends RefCounted
## Centralized presentation tuning for the natural-world overhaul.
##
## Gameplay never reads these values. Terrain and vegetation use the Compatibility
## renderer's shared materials; fog distance, ocean waves and wind are the only
## new animated systems, so their constants live here instead of being scattered
## through world edits and per-prop shaders.

# --- Lighting ---------------------------------------------------------------
const SUN_MIDDAY_ENERGY := 0.68
const SUN_SUNSET_ENERGY := 0.30
const SUN_SHADOW_OPACITY := 0.84
const AMBIENT_MIDDAY_ENERGY := 0.34
const AMBIENT_TWILIGHT_ENERGY := 0.35
const AMBIENT_NIGHT_ENERGY := 0.30
const SHADOW_DISTANCE_MEDIUM := 34.0
const SHADOW_DISTANCE_HIGH := 52.0
const TONEMAP_EXPOSURE := 0.84

# --- Atmospheric fog --------------------------------------------------------
## Godot's Compatibility fog is exponential; these two distances drive the
## shader-side fog on ocean and water surfaces and document the intended range
## for a future draw-distance setting. FOG_*_DENSITY drive the scene environment.
const FOG_START := 36.0
const FOG_END := 520.0
const FOG_DENSITY_MEDIUM := 0.0022
const FOG_DENSITY_HIGH := 0.0030
const FOG_DENSITY_NIGHT := 0.0040

# --- Ocean ------------------------------------------------------------------
const OCEAN_REACH := 1200.0
## Simulated ocean water fills blocks up to V8_SEA_LEVEL and surfaces one block
## above. The decorative sheet is offset inside that volume: above the seabed,
## but far enough below the surface to avoid depth ties when flying high.
const OCEAN_SURFACE_OFFSET := 0.25
const OCEAN_WAVE_SPEED := 1.0
const COASTAL_WATER_FADE := 14.0
const OCEAN_SHALLOW := Color("#378a92")
const OCEAN_DEEP := Color("#1d5d72")
const OCEAN_HORIZON := Color("#8fb4c4")
const OCEAN_FOAM := Color("#c6dfd8")

# --- Movement ---------------------------------------------------------------
const WIND_GRASS := 0.070
const WATER_ANIMATION := 1.0
