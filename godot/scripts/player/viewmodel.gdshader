shader_type spatial;
render_mode unshaded, shadows_disabled, cull_disabled;

uniform sampler2D albedo : source_color, hint_default_white, filter_nearest, repeat_disable;
// World light for this unshaded overlay. The viewmodel is not lit by the
// renderer, so the world supplies the same hand-computed tint it gives grass.
uniform vec3 light : source_color = vec3(1.0);

void vertex() {
	POSITION = PROJECTION_MATRIX * MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	// Godot uses reverse Z. Keep the arm's own depth ordering in a near-camera band.
	POSITION.z = mix(POSITION.z, POSITION.w, 0.995);
}

void fragment() {
	ALBEDO = COLOR.rgb * texture(albedo, UV).rgb * light;
}
