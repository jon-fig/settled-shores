shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_disabled, shadows_disabled;
varying vec3 world_position;
varying vec3 world_normal;

void vertex() {
    world_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
    world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
    // Crests travel diagonally across level surfaces. Adding the surface height
    // to the phase makes the pattern drift toward the low edge of a slope, so a
    // shallowing stream reads as flowing downhill rather than standing still.
    float surface = sin(world_position.x * 2.6 + world_position.z * 1.7
                      + world_position.y * 2.2 - TIME * 1.8)
                  * sin(world_position.z * 3.1 - world_position.x * 0.8 + TIME * 0.6);
    // Exposed sides carry streaks that drift downward, following a falling
    // curtain from the lip to the floor instead of animating in place.
    float fall = sin(world_position.y * 3.4 + world_position.x * 1.1 - TIME * 2.6)
               * sin(world_position.z * 2.2 + TIME * 0.9);
    float vertical = 1.0 - abs(world_normal.y);
    float ripple = mix(surface, fall, vertical);

    ALBEDO = mix(vec3(0.06, 0.30, 0.42), vec3(0.15, 0.55, 0.63), 0.5 + ripple * 0.14);
    ROUGHNESS = 0.28;
    // Keep partial transparency stable; the small ripple term avoids a flat
    // alpha band while staying well inside the existing visual range.
    ALPHA = 0.56 + ripple * 0.025;
}
