shader_type spatial;
render_mode unshaded, cull_disabled;

// Grass stays unshaded: one shared MultiMesh material is the whole point of the
// coverage system, so the light is computed by hand instead of paying for a lit
// per-fragment pass. The vertex shader turns each blade's horizontal normal
// toward the sun, and the fragment shader combines that facing with the world's
// ambient fill and direct sunlight.
uniform vec3 ambient_light : source_color = vec3(0.16, 0.17, 0.19);
uniform vec3 sun_light : source_color = vec3(0.8, 0.75, 0.68);
uniform vec3 sun_direction = vec3(0.0, 1.0, 0.0);
uniform float facing_floor = 0.60;
uniform float root_shade = 0.74;
uniform float saturation = 0.82;
uniform float brightness = 0.98;
uniform float wind_strength = 0.065;
uniform vec2 wind_direction = vec2(1.0, 0.36);
uniform float max_distance = 44.0;

varying float v_height;
varying float v_facing;

void vertex() {
	vec3 world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_height = UV.y;
	// The blade's stored normal is horizontal and perpendicular to its plane, so
	// a tuft of blades at different yaws lights unevenly: the ones turned toward
	// the sun catch direct light while edge-on blades fall back to the fill.
	vec3 world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	v_facing = abs(dot(world_normal, normalize(sun_direction)));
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
	vec3 albedo = COLOR.rgb;
	// A meadow reads calmer and closer to the terrain palette when the blades
	// keep a little of their own saturation instead of pure green.
	float luma = dot(albedo, vec3(0.299, 0.587, 0.114));
	albedo = mix(vec3(luma), albedo, saturation);
	float facing = facing_floor + (1.0 - facing_floor) * v_facing;
	vec3 lit = ambient_light + sun_light * facing;
	// Roots sit in the shade of the tuft; only the tips take full light. This is
	// the cheap stand-in for contact darkening that an unshaded card cannot bake.
	ALBEDO = albedo * lit * brightness * mix(root_shade, 1.0, v_height);
}
