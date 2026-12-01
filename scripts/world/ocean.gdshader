shader_type spatial;
// Decorative ocean beyond the finite playable map. Purely visual: the shader
// never touches authoritative voxel water, collision or navigation. A single
// sheet beneath the voxel surface avoids coplanar overlap at the map border.
render_mode unshaded, cull_back;

uniform vec3 shallow_color : source_color = vec3(0.22, 0.54, 0.57);
uniform vec3 deep_color : source_color = vec3(0.11, 0.36, 0.45);
uniform vec3 horizon_color : source_color = vec3(0.56, 0.71, 0.77);
uniform vec3 foam_color : source_color = vec3(0.78, 0.88, 0.85);
uniform float wave_speed = 1.0;
uniform float animation = 1.0;
uniform float daylight = 1.0;
uniform vec2 world_min;
uniform vec2 world_max;
uniform float fog_start = 36.0;
uniform float fog_end = 520.0;

varying vec3 world_position;

void vertex() {
	world_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	// The sheet is a horizon backdrop, not an underwater ceiling or floor.
	bool inside_world = all(greaterThanEqual(CAMERA_POSITION_WORLD.xz, world_min))
		&& all(lessThanEqual(CAMERA_POSITION_WORLD.xz, world_max));
	if (CAMERA_POSITION_WORLD.y < world_position.y
		|| (inside_world && CAMERA_POSITION_WORLD.y < world_position.y + 0.85)) {
		discard;
	}
	vec2 p = world_position.xz;
	float t = TIME * wave_speed * animation;

	// Three cheap world-space waves at different scales and directions. The
	// slowest one carries the large colour shifts, the fastest one only adds
	// sparse stylized highlights so the sea never looks like a scrolling texture.
	float swell = sin(p.x * 0.16 + p.y * 0.11 + t * 0.55)
		* sin(p.y * 0.13 - p.x * 0.07 - t * 0.42);
	float crossing = sin(dot(p, vec2(0.27, -0.19)) * 0.9 - t * 0.78);
	float ripple = sin(dot(p, vec2(-0.63, 0.42)) * 1.7 + t * 1.25);
	float wave = swell * 0.52 + crossing * 0.33 + ripple * 0.15;

	vec3 color = mix(deep_color, shallow_color, clamp(0.52 + wave * 0.22, 0.0, 1.0));
	float highlight = smoothstep(0.82, 1.06, wave + 0.18 * crossing);
	color = mix(color, vec3(0.68, 0.81, 0.80), highlight * 0.07);

	// Outside the playable rectangle only. The foam band is a couple of blocks
	// wide, so it reads as a shoreline without querying terrain per fragment.
	vec2 outside = max(world_min - p, p - world_max);
	float edge_distance = length(max(outside, vec2(0.0)));
	float shore = 1.0 - smoothstep(0.4, 2.6, edge_distance);
	float foam = shore * smoothstep(0.28, 0.82, wave * 0.5 + 0.5);
	color = mix(color, foam_color, foam * 0.14);

	// A calm distance blend toward the sky/fog colour hides the far plane and
	// keeps the horizon visually continuous with ground-level gameplay fog.
	float distance_to_eye = length(world_position - CAMERA_POSITION_WORLD);
	float far_blend = smoothstep(fog_start, fog_end, distance_to_eye);
	color = mix(color, horizon_color, far_blend * 0.88);
	// Keep the unlit decorative sheet in step with the day/night cycle.
	color *= mix(0.35, 1.0, daylight);

	ALBEDO = color;
}
