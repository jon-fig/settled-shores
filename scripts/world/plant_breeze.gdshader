shader_type spatial;
render_mode unshaded, cull_disabled;
uniform sampler2D atlas : source_color, filter_nearest_mipmap;
uniform vec4 tint : source_color = vec4(1.0);
uniform float wind_strength = 0.032;
uniform vec2 wind_direction = vec2(1.0, 0.36);
void vertex() {
	vec2 origin = MODEL_MATRIX[3].xz;
	float phase = dot(origin, vec2(0.52,0.29));
	vec2 local_wind = vec2(dot(normalize(MODEL_MATRIX[0].xz), wind_direction),
		dot(normalize(MODEL_MATRIX[2].xz), wind_direction));
	VERTEX.xz += local_wind * wind_strength * max(VERTEX.y,0.0) * (sin(TIME*1.3+phase)+0.3*sin(TIME*2.1-phase));
}
void fragment() {
	vec4 texel = texture(atlas,UV);
	ALBEDO = texel.rgb*tint.rgb*COLOR.rgb;
	ALPHA = texel.a;
	ALPHA_SCISSOR_THRESHOLD = 0.42;
}
