shader_type spatial;
// Ordinary alpha blending lets opaque terrain show through. Chunk water
// instances are sorted by their real AABB centre (see chunk_node.gd); writing
// depth here made near faces cut off the rest of a waterfall.
render_mode blend_mix, depth_draw_opaque, cull_disabled, shadows_disabled;

uniform vec3 fog_color : source_color = vec3(0.56, 0.71, 0.77);
uniform float fog_start = 36.0;
uniform float fog_end = 520.0;
uniform float animation = 1.0;
uniform vec2 world_size = vec2(0.0);
uniform float coastal_fade = 8.0;

varying vec3 world_position;
varying vec3 world_normal;
varying vec2 surface_uv;

void vertex() {
    // A sub-centimetre vertical ripple is purely cosmetic; authoritative flow
    // levels, collision and interaction targeting keep their exact voxel state.
    if (NORMAL.y > 0.85 && animation > 0.0) {
        vec3 base = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
        VERTEX.y += sin(base.x * 1.9 + base.z * 1.4 + TIME * 1.6)
                  * sin(base.z * 2.2 - TIME * 1.1) * 0.012 * animation;
    }
    world_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
    world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
    surface_uv = UV;
}

void fragment() {
    float vertical = 1.0 - abs(world_normal.y);
    float water_time = TIME * animation;

    // The mesher emits the true quad normal, so a sloped top actually has a
    // downhill direction. Crests follow it, bend with the channel and reverse
    // for a stream running the other way; flat lakes keep the gentle crossing
    // sway that gave the original water its visible motion.
    vec2 slope = world_normal.xz;
    float slope_amount = clamp(length(slope) * 2.5, 0.0, 1.0);
    vec2 flow_dir = slope_amount > 0.02 ? normalize(slope) : vec2(0.8, 0.6);
    vec2 across_dir = vec2(-flow_dir.y, flow_dir.x);
    float sway = sin(world_position.x * 2.3 + water_time * 1.4)
               * sin(world_position.z * 2.7 - water_time * 1.1);
    float crest = sin(dot(world_position.xz, flow_dir) * 3.6 - water_time * 3.4
                      + sin(dot(world_position.xz, across_dir) * 2.1) * 0.6);
    float crossing = sin(dot(world_position.xz, vec2(-0.64, 0.43)) * 1.7 + water_time * 1.25);
    float top_ripple = mix(sway * 0.75 + crossing * 0.25, crest, slope_amount * 0.75);

    // Long streaks descend the falling curtain. A positive time term moves a
    // constant phase toward lower Y; the old negative term made bands climb.
    float fall = sin(world_position.y * 2.6 + world_position.x * 3.1 + water_time * 5.0)
               * sin(world_position.z * 2.4 + world_position.y * 0.6 + water_time * 1.4);
    float ripple = mix(top_ripple, fall, vertical);

    // Muted blue/turquoise palette. Low corners read as shallow water and are
    // a little lighter, so tapered tongues and shores stay legible.
    float shallow = (1.0 - smoothstep(0.05, 0.8, surface_uv.y)) * (1.0 - vertical);
    vec3 deep = mix(vec3(0.10, 0.27, 0.31), vec3(0.18, 0.38, 0.39), shallow * 0.4);
    vec3 bright = vec3(0.29, 0.48, 0.46);
    ALBEDO = mix(deep, bright, clamp(0.5 + ripple * 0.16, 0.0, 1.0));
    ROUGHNESS = 0.28;

    // View-angle tint gives broad water surfaces a lighter edge without a
    // depth texture or another render pass. Keep vertical falls unaffected.
    vec3 to_eye = normalize(CAMERA_POSITION_WORLD - world_position);
    float grazing = pow(1.0 - clamp(abs(dot(to_eye, world_normal)), 0.0, 1.0), 2.0);
    float glint = smoothstep(0.62, 0.88, crossing * 0.35 + top_ripple * 0.35 + 0.5);
    ALBEDO = mix(ALBEDO, vec3(0.43, 0.60, 0.57), grazing * 0.12 * (1.0 - vertical));
    ALBEDO += vec3(0.020, 0.032, 0.028) * glint * (1.0 - vertical);

    // Restrained foam only at the foot of a real falling curtain (UV.x), never
    // across a still pool or a dry tapered tongue.
    float impact = (1.0 - smoothstep(0.02, 0.22, surface_uv.y))
                 * surface_uv.x * vertical;
    float foam = impact * (0.7 + 0.3 * sin(world_position.x * 7.0 + world_position.z * 6.0 + water_time * 5.0));
    ALBEDO = mix(ALBEDO, vec3(0.62, 0.73, 0.68), foam * 0.22);

    // Shallow tongues stay readable over sand; deeper sheets lose a little
    // transparency so rivers and coastal water do not read as one flat plane.
    float shallow_sheet = (1.0 - smoothstep(0.18, 0.92, surface_uv.y)) * (1.0 - vertical);
    ALPHA = clamp(0.50 + ripple * 0.035 + foam * 0.10 + shallow_sheet * 0.10, 0.0, 0.88);

    // Natural worlds place this voxel sheet over a decorative ocean. Ease the
    // outer water cells into that sheet so a high camera cannot see a sharp
    // rectangular difference in transparency at the finite map boundary.
    if (world_size.x > 0.0) {
        float edge = min(min(world_position.x, world_size.x - world_position.x),
                         min(world_position.z, world_size.y - world_position.z));
        ALPHA *= smoothstep(0.0, coastal_fade, edge);
    }

    // Match the decorative ocean and scene fog at distance. Nearby water keeps
    // its own colour so submerged terrain stays legible during gameplay.
    float distance_to_eye = length(world_position - CAMERA_POSITION_WORLD);
    float far_blend = smoothstep(fog_start, fog_end, distance_to_eye);
    ALBEDO = mix(ALBEDO, fog_color, far_blend * 0.80);
}
