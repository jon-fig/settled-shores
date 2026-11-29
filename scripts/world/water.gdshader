shader_type spatial;
// Ordinary alpha blending keeps overlapping sheets visible and lets opaque
// terrain show through. Chunk water instances are sorted by their real AABB
// centre (see chunk_node.gd); writing depth here made near faces cut off the
// rest of a waterfall and occlude later transparent objects.
render_mode blend_mix, depth_draw_opaque, cull_disabled, shadows_disabled;

varying vec3 world_position;
varying vec3 world_normal;
varying vec2 surface_uv;

void vertex() {
    world_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
    world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
    surface_uv = UV;
}

void fragment() {
    float vertical = 1.0 - abs(world_normal.y);

    // The mesher emits the true quad normal, so a sloped top actually has a
    // downhill direction. Crests follow it, bend with the channel and reverse
    // for a stream running the other way; flat lakes keep the gentle crossing
    // sway that gave the original water its visible motion.
    vec2 slope = world_normal.xz;
    float slope_amount = clamp(length(slope) * 2.5, 0.0, 1.0);
    vec2 flow_dir = slope_amount > 0.02 ? normalize(slope) : vec2(0.8, 0.6);
    vec2 across_dir = vec2(-flow_dir.y, flow_dir.x);
    float sway = sin(world_position.x * 2.3 + TIME * 1.4)
               * sin(world_position.z * 2.7 - TIME * 1.1);
    float crest = sin(dot(world_position.xz, flow_dir) * 3.6 - TIME * 3.4
                      + sin(dot(world_position.xz, across_dir) * 2.1) * 0.6);
    float top_ripple = mix(sway, crest, slope_amount * 0.75);

    // Long streaks descend the falling curtain. A positive time term moves a
    // constant phase toward lower Y; the old negative term made bands climb.
    float fall = sin(world_position.y * 2.6 + world_position.x * 3.1 + TIME * 5.0)
               * sin(world_position.z * 2.4 + world_position.y * 0.6 + TIME * 1.4);
    float ripple = mix(top_ripple, fall, vertical);

    // Muted blue/turquoise palette. Low corners read as shallow water and are
    // a little lighter, so tapered tongues and shores stay legible.
    float shallow = (1.0 - smoothstep(0.05, 0.8, surface_uv.y)) * (1.0 - vertical);
    vec3 deep = mix(vec3(0.06, 0.30, 0.42), vec3(0.10, 0.42, 0.50), shallow * 0.4);
    vec3 bright = vec3(0.16, 0.56, 0.64);
    ALBEDO = mix(deep, bright, clamp(0.5 + ripple * 0.16, 0.0, 1.0));
    ROUGHNESS = 0.28;

    // Restrained foam only at the foot of a real falling curtain (UV.x), never
    // across a still pool or a dry tapered tongue.
    float impact = (1.0 - smoothstep(0.02, 0.22, surface_uv.y))
                 * surface_uv.x * vertical;
    float foam = impact * (0.7 + 0.3 * sin(world_position.x * 7.0 + world_position.z * 6.0 + TIME * 5.0));
    ALBEDO = mix(ALBEDO, vec3(0.42, 0.66, 0.70), foam * 0.22);
    ALPHA = clamp(0.56 + ripple * 0.035 + foam * 0.10, 0.0, 0.9);
}
