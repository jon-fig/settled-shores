shader_type spatial;
render_mode unshaded, cull_disabled;

uniform vec3 light_tint : source_color = vec3(1.0);
uniform vec3 sun_tint : source_color = vec3(0.0);
uniform float wind_strength = 0.065;
uniform vec2 wind_direction = vec2(1.0, 0.36);
uniform float max_distance = 44.0;

varying float v_height;

void vertex() {
	vec3 world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_height = UV.y;
	// COLOR.a carries the tuft's normalized density priority [0.0..1.0].
	// Core tufts (low priority) remain visible out to max_distance while
	// high-density detail tufts shrink smoothly into the ground nearer the eye.
	float priority = COLOR.a;
	float fade_end = mix(max_distance, max_distance * 0.62, priority);
	float fade_start = fade_end * 0.68;
	float dist = length(world_pos.xz - CAMERA_POSITION_WORLD.xz);
	float fade = 1.0 - smoothstep(fade_start, fade_end, dist);

	VERTEX.y *= fade;
	VERTEX.xz *= mix(0.35, 1.0, fade);

	if (wind_strength > 0.0001 && fade > 0.001) {
		float phase = dot(world_pos.xz, vec2(0.47, 0.31));
		float gust = sin(TIME * 1.45 + phase) + 0.35 * sin(TIME * 2.4 - phase * 1.3);
		float bend = v_height * v_height * wind_strength * fade;
		VERTEX.xz += wind_direction * bend * gust;
		VERTEX.y -= abs(gust) * bend * 0.22;
	}
}

void fragment() {
	// Root-to-tip gradient grounds the base in terrain shade and lets tips catch light.
	float shade = mix(0.68, 1.12, v_height);
	ALBEDO = COLOR.rgb * shade * light_tint + sun_tint * (v_height * 0.26);
}
