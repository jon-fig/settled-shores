shader_type spatial;
render_mode unshaded, shadows_disabled;

uniform vec4 tint : source_color = vec4(1.0);

void vertex() {
	POSITION = PROJECTION_MATRIX * MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	// Godot uses reverse Z. Keep the arm's own depth ordering in a near-camera band.
	POSITION.z = mix(POSITION.z, POSITION.w, 0.995);
}

void fragment() {
	ALBEDO = tint.rgb;
}
