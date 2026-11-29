shader_type spatial;
// Depth-writing transparency. Opaque terrain draws first and stays visible
// through the water; a nearer water surface owns the depth, so a farther one
// can never paint over it. That holds both inside one chunk and across chunk
// borders, without sorting whole chunks or a per-view index rebuild.
render_mode blend_mix, depth_draw_always, cull_disabled, shadows_disabled;

varying vec3 world_position;
varying vec3 world_normal;
varying float corner_height;

void vertex() {
    world_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
    world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
    corner_height = UV.y;
}

void fragment() {
    float vertical = 1.0 - abs(world_normal.y);

    // A sloped top face carries its downhill direction in its normal. Crests
    // travel along that direction, so they follow a bend and reverse with a
    // channel that runs the other way. Flat water keeps a quiet, slow ripple.
    vec2 slope = world_normal.xz;
    float slope_amount = clamp(length(slope) * 2.0, 0.0, 1.0);
    vec2 flow_dir = slope_amount > 0.001 ? normalize(slope) : vec2(0.8, 0.6);
    vec2 across_dir = vec2(-flow_dir.y, flow_dir.x);
    float phase = dot(world_position.xz, flow_dir) * 6.0 - TIME * 4.0
                + sin(dot(world_position.xz, across_dir) * 3.2) * 0.7;
    float crest = smoothstep(0.55, 0.95, sin(phase) * 0.5 + 0.5) * slope_amount;
    float quiet = (1.0 - slope_amount) * (sin(phase * 0.15 + world_position.y) * 0.5 + 0.5);

    // Falling curtains use longer, higher-contrast streaks. A positive time
    // term moves a constant phase toward lower Y; the old negative term made
    // the bands climb the waterfall.
    float fall = sin(world_position.y * 2.1 + world_position.x * 3.6 + TIME * 5.0)
               * sin(world_position.z * 2.8 + world_position.y * 0.5 + TIME * 1.6);
    float streak = smoothstep(0.25, 0.85, fall * 0.5 + 0.5);

    float ripple = mix(crest + quiet * 0.12, streak, vertical);

    vec3 deep = mix(vec3(0.06, 0.30, 0.42), vec3(0.09, 0.37, 0.49), vertical);
    vec3 bright = mix(vec3(0.15, 0.55, 0.63), vec3(0.26, 0.68, 0.73), vertical);
    ALBEDO = mix(deep, bright, clamp(0.5 + ripple * 0.32, 0.0, 1.0));
    ROUGHNESS = 0.28;

    // Restrained foam where a falling curtain meets its receiving surface.
    // UV.y is the corner's height inside its own cell, so this stays local to
    // the last slice of a falling face and never washes over a whole pool.
    float impact = smoothstep(0.22, 0.02, corner_height) * vertical;
    float foam = impact * (0.65 + 0.35 * sin(world_position.x * 8.0 + world_position.z * 7.0 + TIME * 6.0));
    ALBEDO = mix(ALBEDO, vec3(0.60, 0.80, 0.82), foam * 0.3);
    ALPHA = clamp(0.56 + ripple * 0.035 + foam * 0.12, 0.0, 0.92);
}
