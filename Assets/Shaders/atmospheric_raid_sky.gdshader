shader_type sky;
render_mode use_debanding;

// Seamless Atmospheric Raid Sky
// - Sky.PROCESS_MODE_REALTIME: screen pass renders at native pixel resolution (zero cubemap face seams).
// - AT_CUBEMAP_PASS: smooth time-invariant Rayleigh/Mie dome for flicker-free PBR ambient & reflections.
// - Curved planet-shell projection + rotated-octave quintic gradient FBM: zero UV wrap seams, zero zenith pinch.

group_uniforms Sky_Atmosphere;
uniform vec4 sky_day_top : source_color = vec4(0.11, 0.27, 0.55, 1.0);
uniform vec4 sky_day_mid : source_color = vec4(0.29, 0.50, 0.77, 1.0);
uniform vec4 sky_day_horizon : source_color = vec4(0.74, 0.82, 0.90, 1.0);
uniform vec4 sky_sunset_horizon : source_color = vec4(0.95, 0.56, 0.32, 1.0);
uniform vec4 sky_night_top : source_color = vec4(0.03, 0.05, 0.10, 1.0);
uniform vec4 sky_night_horizon : source_color = vec4(0.09, 0.13, 0.20, 1.0);
uniform vec4 ground_color : source_color = vec4(0.20, 0.23, 0.27, 1.0);
uniform float horizon_glow_sharpness : hint_range(1.5, 8.0, 0.1) = 3.8;

group_uniforms Sun_And_Mie;
uniform vec4 sun_color : source_color = vec4(1.0, 0.96, 0.86, 1.0);
uniform float sun_disc_size : hint_range(0.004, 0.05, 0.001) = 0.011;
uniform float mie_intensity : hint_range(0.0, 1.5, 0.05) = 0.55;

group_uniforms Volumetric_Clouds;
uniform vec4 cloud_sunlit_color : source_color = vec4(1.0, 0.99, 0.97, 1.0);
uniform vec4 cloud_shadow_color : source_color = vec4(0.35, 0.44, 0.57, 1.0);
uniform float cloud_coverage : hint_range(0.05, 0.85, 0.01) = 0.48;
uniform float cloud_edge_crispness : hint_range(0.05, 0.45, 0.01) = 0.16;
uniform float cloud_scale : hint_range(0.15, 2.5, 0.05) = 0.72;
uniform float cloud_speed : hint_range(0.0, 0.08, 0.002) = 0.009;
uniform float cirrus_amount : hint_range(0.0, 1.0, 0.05) = 0.35;

vec2 hash22(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
	p3 += dot(p3, p3.yzx + 33.33);
	return -1.0 + 2.0 * fract((p3.xx + p3.yz) * p3.zy);
}

float grad_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);

	float n00 = dot(hash22(i + vec2(0.0, 0.0)), f - vec2(0.0, 0.0));
	float n10 = dot(hash22(i + vec2(1.0, 0.0)), f - vec2(1.0, 0.0));
	float n01 = dot(hash22(i + vec2(0.0, 1.0)), f - vec2(0.0, 1.0));
	float n11 = dot(hash22(i + vec2(1.0, 1.0)), f - vec2(1.0, 1.0));

	return 0.5 + 0.5 * mix(mix(n00, n10, u.x), mix(n01, n11, u.x), u.y);
}

const mat2 OCT_ROT = mat2(vec2(0.80, 0.60), vec2(-0.60, 0.80));

float fbm_macro(vec2 p) {
	float v = 0.0;
	float amp = 0.54;
	for (int i = 0; i < 4; i++) {
		v += amp * grad_noise(p);
		p = OCT_ROT * p * 2.03 + vec2(11.7, 5.3);
		amp *= 0.50;
	}
	return v;
}

float fbm_billow_detail(vec2 p) {
	float v = 0.0;
	float amp = 0.52;
	for (int i = 0; i < 5; i++) {
		float n = grad_noise(p);
		// Puffy rounded cauliflower tops via inverted ridge shaping
		float puff = 1.0 - abs(n * 2.0 - 1.0);
		puff = puff * puff;
		v += amp * mix(n, puff, 0.58);
		p = OCT_ROT * p * 2.12 + vec2(19.1, 7.9);
		amp *= 0.50;
	}
	return v;
}

float fbm_cirrus(vec2 p) {
	float v = 0.0;
	float amp = 0.55;
	vec2 q = p * vec2(0.45, 2.10);
	for (int i = 0; i < 4; i++) {
		v += amp * grad_noise(q);
		q = OCT_ROT * q * 2.18 + vec2(5.7, 13.4);
		amp *= 0.48;
	}
	return v;
}

// Smooth curved atmosphere-shell projection: continuous across exact zenith (dir.y = 1.0)
vec2 project_cloud_shell(vec3 dir, float shell_height) {
	float r = 10.5;
	float y = max(dir.y, 0.0);
	float dist = sqrt(r * r * y * y + 2.0 * r * shell_height + shell_height * shell_height) - r * y;
	return dir.xz * dist;
}

float sample_cumulus(vec2 p, float cov) {
	// Macro weather map separates distinct cloud banks from clear deep-blue sky lanes
	float weather = fbm_macro(p * 0.42);
	vec2 warp = vec2(
		grad_noise(p * 0.65 + vec2(4.2, 8.1)),
		grad_noise(p * 0.65 + vec2(13.5, 1.9))
	) - 0.5;
	float detail = fbm_billow_detail(p * 1.35 + warp * 0.65);

	// Erode edges with billow detail for sculpted cumulus silhouettes
	float combined = weather * 0.68 + detail * 0.42;
	float thresh = 1.0 - cov * 0.92;
	return smoothstep(thresh - 0.03, thresh + cloud_edge_crispness, combined);
}

void sky() {
	vec3 dir = normalize(EYEDIR);
	vec3 sun_dir = LIGHT0_ENABLED ? normalize(LIGHT0_DIRECTION) : normalize(vec3(0.45, 0.62, -0.64));
	float sun_y = sun_dir.y;

	float day_factor = smoothstep(-0.14, 0.24, sun_y);
	float twilight = (1.0 - abs(clamp(sun_y * 3.2, -1.0, 1.0))) * smoothstep(-0.26, 0.05, sun_y);

	vec3 zenith_col = mix(sky_night_top.rgb, sky_day_top.rgb, day_factor);
	vec3 mid_col = mix(sky_night_top.rgb * 1.4, sky_day_mid.rgb, day_factor);
	vec3 hor_col = mix(sky_night_horizon.rgb, sky_day_horizon.rgb, day_factor);
	hor_col = mix(hor_col, sky_sunset_horizon.rgb, twilight * 0.80);

	float elev = clamp(dir.y, 0.0, 1.0);
	vec3 sky_grad = mix(mid_col, zenith_col, pow(elev, 0.58));
	float hor_mask = pow(1.0 - elev, horizon_glow_sharpness);
	vec3 base_sky = mix(sky_grad, hor_col, hor_mask);

	// Atmospheric Mie glow around sun
	float sun_dot = clamp(dot(dir, sun_dir), -1.0, 1.0);
	float sun_cos = max(sun_dot, 0.0);
	float sun_angle = acos(sun_dot);
	vec3 sun_tint = mix(sky_sunset_horizon.rgb, sun_color.rgb, smoothstep(-0.04, 0.32, sun_y));
	float mie_wide = pow(sun_cos, 4.0) * 0.18 + exp(-sun_angle * 7.5) * 0.42;
	base_sky += sun_tint * mie_wide * mie_intensity * smoothstep(-0.18, 0.10, sun_y);

	if (dir.y < 0.0) {
		float g_blend = smoothstep(0.0, -0.25, dir.y);
		COLOR = mix(hor_col, ground_color.rgb * mix(0.22, 1.0, day_factor), g_blend);
	} else if (AT_CUBEMAP_PASS) {
		vec3 avg_cloud = mix(cloud_shadow_color.rgb, cloud_sunlit_color.rgb, 0.65) * mix(0.20, 0.95, day_factor);
		float soft_cov = clamp(cloud_coverage * 0.28, 0.0, 0.38) * smoothstep(0.0, 0.35, dir.y);
		COLOR = mix(base_sky, avg_cloud, soft_cov);
	} else {
		vec3 col = base_sky;

		// Soft photographic solar core + bloom corona (drawn BEFORE clouds so clouds occlude the sun!)
		float sun_vis = smoothstep(-0.08, 0.06, sun_y);
		float sun_core = smoothstep(sun_disc_size * 1.35, sun_disc_size * 0.45, sun_angle);
		float sun_corona = exp(-sun_angle / max(sun_disc_size * 3.2, 0.005)) * 0.85;
		col += sun_color.rgb * (sun_core * 2.8 + sun_corona * mie_intensity) * sun_vis;

		// Subtle night stars
		if (day_factor < 0.55) {
			vec2 sp = project_cloud_shell(dir, 1.0) * 40.0;
			float sn = grad_noise(sp) * grad_noise(OCT_ROT * sp * 1.93);
			float star = smoothstep(0.56, 0.62, sn) * (1.0 - day_factor * 1.8) * smoothstep(0.05, 0.30, dir.y);
			col += vec3(0.88, 0.93, 1.0) * star * 0.85;
		}

		// Layer 1: High-altitude wind-sheared cirrus wisps
		float horizon_fade_high = smoothstep(0.02, 0.18, dir.y);
		if (cirrus_amount > 0.01 && horizon_fade_high > 0.001) {
			vec2 cirrus_uv = project_cloud_shell(dir, 1.75) * (cloud_scale * 0.55);
			cirrus_uv += vec2(TIME * cloud_speed * 0.40, -TIME * cloud_speed * 0.15);
			float cn = fbm_cirrus(cirrus_uv + vec2(fbm_macro(cirrus_uv * 0.5) * 0.4));
			float c_mask = smoothstep(0.56, 0.80, cn) * cirrus_amount * horizon_fade_high;
			vec3 c_tint = mix(cloud_sunlit_color.rgb, sun_tint, twilight * 0.55) * mix(0.22, 0.96, day_factor);
			col = mix(col, c_tint, c_mask * 0.42);
		}

		// Layer 2: Sculpted 3D Cumulus Deck with multi-step sun shadowing & silver lining
		float horizon_fade = smoothstep(0.012, 0.13, dir.y);
		if (horizon_fade > 0.001) {
			vec2 wind = vec2(TIME * cloud_speed, TIME * cloud_speed * 0.36);
			vec2 cuv = project_cloud_shell(dir, 1.0) * cloud_scale + wind;
			float density = sample_cumulus(cuv, cloud_coverage);

			if (density > 0.002) {
				vec2 sun_step = normalize(sun_dir.xz + vec2(0.0001)) * 0.16;
				float occ1 = sample_cumulus(cuv + sun_step, cloud_coverage);
				float occ2 = sample_cumulus(cuv + sun_step * 2.4, cloud_coverage);
				float occ3 = sample_cumulus(cuv + sun_step * 4.5, cloud_coverage);

				float optical_depth = occ1 * 0.55 + occ2 * 0.45 + occ3 * 0.30 + density * 0.22;
				float direct_lit = exp(-optical_depth * 2.15);
				// Subtle powder effect so thin cumulus fringes catch sunlight
				float powder = 1.0 - exp(-density * 3.4);
				float lit_factor = clamp(direct_lit * mix(0.72, 1.18, powder), 0.0, 1.0);

				// Forward-scattered silver lining when clouds pass near the sun
				float silver_rim = pow(sun_cos, 7.0) * exp(-density * 1.8) * 0.95;

				vec3 lit_c = mix(cloud_sunlit_color.rgb * 1.05, sun_tint * 1.08, twilight * 0.65);
				vec3 shd_c = mix(cloud_shadow_color.rgb, zenith_col * 0.85 + vec3(0.12), 0.25);
				vec3 cloud_col = mix(shd_c, lit_c, lit_factor) + sun_tint * silver_rim * sun_vis;
				cloud_col *= mix(0.22, 1.0, day_factor);

				// Atmospheric perspective melts low horizon clouds smoothly into horizon haze
				float dist_haze = 1.0 - smoothstep(0.015, 0.30, dir.y);
				cloud_col = mix(cloud_col, hor_col, dist_haze * 0.66);

				float alpha = clamp(density * 1.18, 0.0, 1.0) * horizon_fade;
				col = mix(col, cloud_col, alpha);
			}
		}

		COLOR = col;
	}
}
