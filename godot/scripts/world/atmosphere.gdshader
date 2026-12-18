shader_type sky;

uniform vec3 horizon : source_color;
uniform vec3 zenith : source_color;
uniform vec3 sun_direction;
uniform float daylight;
uniform float cloud_cover = 0.48;
uniform float cloud_speed = 0.012;

float hash(vec2 p) {
	return fract(sin(dot(mod(p, 1024.0), vec2(41.3, 113.9))) * 4375.13);
}

uniform sampler2D cloud_texture : repeat_enable, filter_linear;

void sky() {
	vec3 d = EYEDIR;
	vec3 col = mix(horizon, zenith, smoothstep(0.0, 0.85, d.y));
	float sun = dot(d, sun_direction);
	col = mix(col, vec3(1.0,0.9,0.7), smoothstep(0.9994,0.9996,sun));
	if (daylight < 1.0 && d.y > 0.0) {
		vec2 stars = d.xz * (190.0 / (1.0 + d.y));
		vec2 cell = floor(stars);
		vec2 center = vec2(hash(cell + 0.37), hash(cell + 5.83)) * 0.55 + 0.225;
		float star = smoothstep(0.95, 1.0, hash(cell)) *
			(1.0 - smoothstep(0.03, 0.22, length(fract(stars) - center)));
		col += vec3(0.65, 0.73, 0.88) * star * (1.0-daylight) * smoothstep(0.05,0.35,d.y);
	}
	col = mix(col,vec3(0.78,0.85,0.94),smoothstep(0.9991,0.9993,-sun)*smoothstep(0.0,0.1,d.y));
	COLOR = col;
	if (cloud_cover > 0.0 && d.y > 0.07) {
		vec2 p = d.xz / max(0.09,d.y) * 2.0 + TIME * cloud_speed * vec2(1.0,0.35);
		float field = texture(cloud_texture, p * 0.11).r;
		float cloud = smoothstep(1.0-cloud_cover,1.07-cloud_cover,field)*smoothstep(0.07,0.24,d.y);
		vec3 cloud_tone = mix(horizon, vec3(1.0, 0.97, 0.92), daylight * 0.62);
		COLOR = mix(col, cloud_tone, cloud * 0.72);
	}
}
