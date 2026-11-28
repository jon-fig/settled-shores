shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_disabled, shadows_disabled;
varying vec3 world_position;
void vertex() {
    world_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}
void fragment() {
    float ripple = sin(world_position.x * 3.0 + TIME * 1.3) * sin(world_position.z * 3.3 - TIME);
    ALBEDO = mix(vec3(0.06, 0.30, 0.42), vec3(0.15, 0.55, 0.63), 0.5 + ripple * 0.16);
    ROUGHNESS = 0.28;
    // Keep partial transparency stable; the small ripple term avoids a flat
    // alpha band while staying well inside the existing visual range.
    ALPHA = 0.56 + ripple * 0.03;
}
