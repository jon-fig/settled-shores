shader_type spatial;
render_mode unshaded, cull_disabled;
uniform sampler2D atlas : source_color, filter_nearest_mipmap;
uniform vec4 tint : source_color = vec4(1.0);
uniform float wind_strength = 0.032;
uniform vec2 wind_direction = vec2(1.0, 0.36);
// Plants are drawn unshaded, so a height-based darkening at the base replaces
// the contact shade a lit card would have received from the ground.
uniform float root_shade = 0.78;

varying float v_plant_height;

void vertex() {
	// Compatibility shaders do not expose INSTANCE_MATRIX. Vary phase from
	// per-vertex world position instead; roots are fixed and all batches share
	// this one inexpensive sway calculation.
	vec3 world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 origin = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	v_plant_height = clamp((world.y - origin.y) / 0.75, 0.0, 1.0);
	float phase = dot(world.xz, vec2(0.52, 0.29));
	float height_weight = clamp(max(VERTEX.y, 0.0), 0.0, 1.0);
	float gust = sin(TIME * 1.3 + phase) + 0.3 * sin(TIME * 2.1 - phase);
	VERTEX.xz += wind_direction * wind_strength * height_weight * height_weight * gust;
}
void fragment() {
	vec4 texel = texture(atlas,UV);
	ALBEDO = texel.rgb*tint.rgb*COLOR.rgb*mix(root_shade, 1.0, v_plant_height);
	ALPHA = texel.a;
	ALPHA_SCISSOR_THRESHOLD = 0.42;
}
