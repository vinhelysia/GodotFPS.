shader_type sky;

// Procedural Toon / Stylized Sky (inspired by krzmig & GDQuest on godotshaders.com)
// Fully procedural: no external cloud or star textures required.

group_uniforms Sky_Gradient;
uniform vec4 sky_day_top : source_color = vec4(0.26, 0.36, 0.48, 1.0);
uniform vec4 sky_day_horizon : source_color = vec4(0.62, 0.68, 0.72, 1.0);
uniform vec4 sky_sunset_horizon : source_color = vec4(0.78, 0.42, 0.24, 1.0);
uniform vec4 sky_night_top : source_color = vec4(0.05, 0.08, 0.14, 1.0);
uniform vec4 sky_night_horizon : source_color = vec4(0.12, 0.16, 0.24, 1.0);
uniform float horizon_falloff : hint_range(0.5, 8.0, 0.1) = 2.6;

group_uniforms Sun_And_Moon;
uniform float sun_radius : hint_range(0.01, 0.2, 0.005) = 0.045;
uniform vec4 sun_color : source_color = vec4(1.0, 0.92, 0.76, 1.0);
uniform float moon_radius : hint_range(0.01, 0.2, 0.005) = 0.035;
uniform vec4 moon_color : source_color = vec4(0.82, 0.88, 0.98, 1.0);

group_uniforms Toon_Clouds;
uniform vec4 cloud_lit_color : source_color = vec4(0.88, 0.89, 0.90, 1.0);
uniform vec4 cloud_shadow_color : source_color = vec4(0.45, 0.49, 0.54, 1.0);
uniform float cloud_scale : hint_range(0.5, 8.0, 0.1) = 2.2;
uniform float cloud_speed : hint_range(0.0, 0.2, 0.005) = 0.015;
uniform float cloud_coverage : hint_range(0.1, 0.9, 0.02) = 0.48;
uniform int cloud_bands : hint_range(2, 6, 1) = 3;

group_uniforms Stars;
uniform float star_density : hint_range(50.0, 400.0, 10.0) = 180.0;
uniform float star_threshold : hint_range(0.95, 0.999, 0.001) = 0.992;

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float hash31(vec3 p) {
	p = fract(p * vec3(443.897, 441.423, 437.195));
	p += dot(p, p.yzx + 19.19);
	return fract((p.x + p.y) * p.z);
}

float value_noise2(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float cloud_fbm(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	for (int i = 0; i < 4; i++) {
		v += a * value_noise2(p);
		p *= 2.03;
		a *= 0.5;
	}
	return v;
}

void sky() {
	vec3 dir = normalize(EYEDIR);
	vec3 sun_dir = LIGHT0_ENABLED ? normalize(LIGHT0_DIRECTION) : normalize(vec3(0.4, 0.55, -0.7));
	float sun_y = sun_dir.y;

	float day_factor = smoothstep(-0.12, 0.22, sun_y);
	float sunset_factor = (1.0 - abs(clamp(sun_y * 3.5, -1.0, 1.0))) * smoothstep(-0.25, 0.0, sun_y);

	vec3 top_col = mix(sky_night_top.rgb, sky_day_top.rgb, day_factor);
	vec3 hor_col = mix(sky_night_horizon.rgb, sky_day_horizon.rgb, day_factor);
	hor_col = mix(hor_col, sky_sunset_horizon.rgb, sunset_factor * 0.75);

	float h_blend = pow(1.0 - clamp(abs(dir.y), 0.0, 1.0), horizon_falloff);
	vec3 col = mix(top_col, hor_col, h_blend);

	// Procedural twinkling stars at night (upper hemisphere)
	if (dir.y > 0.02 && day_factor < 0.8) {
		vec3 star_cell = floor(dir * star_density);
		float s = hash31(star_cell);
		if (s > star_threshold) {
			float twinkle = 0.65 + 0.35 * sin(TIME * 2.5 + s * 100.0);
			col += vec3(0.9, 0.94, 1.0) * twinkle * (1.0 - day_factor) * smoothstep(0.02, 0.25, dir.y);
		}
	}

	// Stylized sun & moon discs
	float sun_dot = dot(dir, sun_dir);
	float sun_disc = smoothstep(cos(sun_radius), cos(sun_radius * 0.85), sun_dot);
	col = mix(col, sun_color.rgb * 1.4, sun_disc * smoothstep(-0.15, 0.05, sun_y));

	float moon_dot = dot(dir, -sun_dir);
	float moon_disc = smoothstep(cos(moon_radius), cos(moon_radius * 0.88), moon_dot);
	col = mix(col, moon_color.rgb, moon_disc * (1.0 - day_factor));

	// Cel-banded procedural clouds projected onto sky dome
	if (dir.y > 0.02) {
		vec2 uv = (dir.xz / (dir.y + 0.18)) * cloud_scale;
		uv += vec2(TIME * cloud_speed, TIME * cloud_speed * 0.35);
		float n = cloud_fbm(uv);
		float mask = smoothstep(cloud_coverage, cloud_coverage + 0.12, n);
		float bands = float(max(cloud_bands, 2));
		float stepped = floor(clamp((n - cloud_coverage) / max(1.0 - cloud_coverage, 0.01), 0.0, 0.999) * bands) / (bands - 1.0);
		vec3 c_col = mix(cloud_shadow_color.rgb, cloud_lit_color.rgb, stepped) * mix(0.28, 1.0, day_factor);
		c_col = mix(c_col, sky_sunset_horizon.rgb, sunset_factor * 0.35);
		float horizon_fade = smoothstep(0.02, 0.16, dir.y);
		col = mix(col, c_col, mask * horizon_fade * 0.9);
	}

	COLOR = col;
}
