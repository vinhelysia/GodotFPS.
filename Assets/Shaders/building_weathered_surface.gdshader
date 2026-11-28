shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D orm_tex : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap, repeat_enable;
uniform float normal_scale : hint_range(0.0, 2.5) = 1.0;

uniform bool is_directional = false;
uniform float brick_rows = 0.0;
uniform float align_cols = 0.0;
uniform float story_height = 3.4;

uniform float grime_strength : hint_range(0.0, 1.0) = 0.42;
uniform float peel_strength : hint_range(0.0, 1.0) = 0.0;
uniform float rust_strength : hint_range(0.0, 1.0) = 0.0;
uniform float drip_strength : hint_range(0.0, 1.0) = 0.30;
uniform float baseboard_dirt : hint_range(0.0, 1.0) = 0.35;
uniform float macro_contrast : hint_range(0.0, 0.5) = 0.16;

uniform vec4 grime_color : source_color = vec4(0.16, 0.15, 0.13, 1.0);
uniform vec4 peel_color : source_color = vec4(0.50, 0.46, 0.39, 1.0);
uniform vec4 rust_color : source_color = vec4(0.36, 0.19, 0.12, 1.0);

uniform bool winter_enabled = true;
uniform float snow_amount : hint_range(0.0, 1.0) = 0.85;
uniform vec4 snow_color : source_color = vec4(0.86, 0.89, 0.93, 1.0);

varying vec3 world_pos;
varying vec3 world_normal;
varying vec3 local_pos;
varying vec3 local_normal;

vec3 hash3(vec3 p) {
	p = vec3(
		dot(p, vec3(127.1, 311.7, 74.7)),
		dot(p, vec3(269.5, 183.3, 246.1)),
		dot(p, vec3(113.5, 271.9, 124.6))
	);
	return fract(sin(p) * 43758.5453123);
}

float noise3(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	vec3 u = f * f * (3.0 - 2.0 * f);

	return mix(
		mix(
			mix(dot(hash3(i + vec3(0.0, 0.0, 0.0)) - 0.5, f - vec3(0.0, 0.0, 0.0)),
				dot(hash3(i + vec3(1.0, 0.0, 0.0)) - 0.5, f - vec3(1.0, 0.0, 0.0)), u.x),
			mix(dot(hash3(i + vec3(0.0, 1.0, 0.0)) - 0.5, f - vec3(0.0, 1.0, 0.0)),
				dot(hash3(i + vec3(1.0, 1.0, 0.0)) - 0.5, f - vec3(1.0, 1.0, 0.0)), u.x),
			u.y
		),
		mix(
			mix(dot(hash3(i + vec3(0.0, 0.0, 1.0)) - 0.5, f - vec3(0.0, 0.0, 1.0)),
				dot(hash3(i + vec3(1.0, 0.0, 1.0)) - 0.5, f - vec3(1.0, 0.0, 1.0)), u.x),
			mix(dot(hash3(i + vec3(0.0, 1.0, 1.0)) - 0.5, f - vec3(0.0, 1.0, 1.0)),
				dot(hash3(i + vec3(1.0, 1.0, 1.0)) - 0.5, f - vec3(1.0, 1.0, 1.0)), u.x),
			u.y
		),
		u.z
	) + 0.5;
}

float fbm3(vec3 p) {
	float value = 0.0;
	float amp = 0.55;
	float freq = 1.0;
	for (int i = 0; i < 3; i++) {
		value += amp * noise3(p * freq);
		freq *= 2.07;
		amp *= 0.45;
	}
	return clamp(value, 0.0, 1.0);
}

vec2 hash21(float n) {
	return fract(sin(vec2(n, n + 1.37) * vec2(127.1, 311.7)) * 43758.5453123);
}

vec2 rot90(vec2 v, float k) {
	int r = int(mod(k, 4.0));
	if (r == 1) {
		return vec2(-v.y, v.x);
	} else if (r == 2) {
		return -v;
	} else if (r == 3) {
		return vec2(v.y, -v.x);
	}
	return v;
}

void vertex() {
	local_pos = VERTEX;
	local_normal = normalize(NORMAL);
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = normalize(MODEL_NORMAL_MATRIX * NORMAL);
}

void fragment() {
	vec2 duvx = dFdx(UV);
	vec2 duvy = dFdy(UV);

	// Smooth world-space anti-tiling patch selector
	float patch_k = fbm3(world_pos * 0.26 + vec3(3.1, 7.4, 1.9));
	float l = clamp(patch_k, 0.0, 0.999) * 8.0;
	float ia = floor(l);
	float ib = ia + 1.0;
	float blend_w = smoothstep(0.28, 0.72, fract(l));

	vec2 off_a = hash21(ia);
	vec2 off_b = hash21(ib);

	vec2 uv_a;
	vec2 uv_b;
	vec2 dxa;
	vec2 dya;
	vec2 dxb;
	vec2 dyb;

	if (is_directional) {
		if (brick_rows > 0.5) {
			off_a.y = floor(off_a.y * brick_rows) / brick_rows;
			off_b.y = floor(off_b.y * brick_rows) / brick_rows;
		}
		if (align_cols > 0.5) {
			off_a.x = floor(off_a.x * align_cols) / align_cols;
			off_b.x = floor(off_b.x * align_cols) / align_cols;
		}
		uv_a = UV + off_a;
		uv_b = UV + off_b;
		dxa = duvx;
		dya = duvy;
		dxb = duvx;
		dyb = duvy;
	} else {
		uv_a = rot90(UV, ia) + off_a;
		uv_b = rot90(UV, ib) + off_b;
		dxa = rot90(duvx, ia);
		dya = rot90(duvy, ia);
		dxb = rot90(duvx, ib);
		dyb = rot90(duvy, ib);
	}

	vec3 alb_a = textureGrad(albedo_tex, uv_a, dxa, dya).rgb;
	vec3 alb_b = textureGrad(albedo_tex, uv_b, dxb, dyb).rgb;
	vec3 orm_a = textureGrad(orm_tex, uv_a, dxa, dya).rgb;
	vec3 orm_b = textureGrad(orm_tex, uv_b, dxb, dyb).rgb;
	vec3 nrm_a = textureGrad(normal_tex, uv_a, dxa, dya).rgb * 2.0 - 1.0;
	vec3 nrm_b = textureGrad(normal_tex, uv_b, dxb, dyb).rgb * 2.0 - 1.0;
	if (!is_directional) {
		nrm_a.xy = rot90(nrm_a.xy, ia);
		nrm_b.xy = rot90(nrm_b.xy, ib);
	}
	vec3 nrm = normalize(mix(nrm_a, nrm_b, blend_w));
	float weather_bump = 0.0;

	vec3 albedo = mix(alb_a, alb_b, blend_w);
	vec3 orm = mix(orm_a, orm_b, blend_w);
	float rough = orm.g;
	float metal = orm.b;

	// Non-repeating 3D macro tonal modulation
	float macro_n = fbm3(world_pos * 0.19 + vec3(11.3, 4.7, 19.2));
	albedo *= mix(1.0 - macro_contrast, 1.0 + macro_contrast * 0.65, macro_n);

	// Story-aware vertical damp/dirt bands on vertical walls
	float wall_mask = clamp(1.0 - abs(local_normal.y) * 1.4, 0.0, 1.0);
	float floor_up = clamp(local_normal.y, 0.0, 1.0);
	float h_story = mod(max(local_pos.y + 0.02, 0.0), max(story_height, 0.5));
	float floor_band = (1.0 - smoothstep(0.0, 0.55, h_story)) * wall_mask * baseboard_dirt;
	float is_multistory = step(story_height, 5.0);
	float ceil_band = smoothstep(max(story_height - 0.65, 0.5), story_height, h_story) * wall_mask * is_multistory * drip_strength * 0.55;

	float fine_detail = fbm3(world_pos * 2.4 + vec3(2.7, 9.1, 4.3));

	// Non-repeating peeling plaster / chipped paint patches
	if (peel_strength > 0.01) {
		float peel_field = fbm3(world_pos * vec3(0.45, 0.36, 0.45) + vec3(23.1, 5.4, 17.8));
		float peel_val = peel_field * 0.70 + fine_detail * 0.30;
		float thresh = 0.68 - peel_strength * 0.18;
		float peel_mask = smoothstep(thresh, thresh + 0.035, peel_val) * peel_strength;
		float peel_lip = smoothstep(thresh - 0.035, thresh, peel_val) * (1.0 - peel_mask) * peel_strength;
		vec3 sub_col = peel_color.rgb * mix(0.84, 1.08, fine_detail);
		albedo = mix(albedo, sub_col, clamp(peel_mask, 0.0, 1.0));
		albedo *= 1.0 - clamp(peel_lip, 0.0, 1.0) * 0.28;
		rough = mix(rough, 0.95, clamp(peel_mask, 0.0, 1.0));
		weather_bump += clamp(peel_lip, 0.0, 1.0) * 0.55 + clamp(peel_mask, 0.0, 1.0) * 0.25;
	}

	// Non-repeating world-space rust spots for metal
	if (rust_strength > 0.01) {
		float rust_n = fbm3(world_pos * 0.58 + vec3(19.0, 3.3, 8.7));
		float rust_mask = smoothstep(0.60 - rust_strength * 0.18, 0.75 - rust_strength * 0.10, rust_n * 0.75 + fine_detail * 0.25) * rust_strength;
		albedo = mix(albedo, rust_color.rgb * mix(0.82, 1.15, fine_detail), rust_mask);
		rough = mix(rough, 0.90, rust_mask);
		metal = mix(metal, 0.05, rust_mask);
		weather_bump += rust_mask * 0.35;
	}

	// Non-repeating gravity water drips & general grime
	float drip_n = fbm3(vec3(world_pos.x * 2.1, world_pos.y * 0.22, world_pos.z * 2.1) + vec3(41.2, 0.0, 13.7));
	float drip_mask = smoothstep(0.56, 0.78, drip_n + floor_band * 0.45 + ceil_band * 0.45) * drip_strength * wall_mask;

	float grime_n = fbm3(world_pos * 0.32 + vec3(5.8, 12.1, 31.4));
	float grime_mask = smoothstep(0.54 - grime_strength * 0.24, 0.80 - grime_strength * 0.12, grime_n * 0.72 + fine_detail * 0.28) * grime_strength;
	grime_mask = max(grime_mask, floor_up * grime_n * grime_strength * 0.45);

	float total_dirty = clamp(max(grime_mask, max(drip_mask, floor_band * 0.65 + ceil_band * 0.55)), 0.0, 0.86);
	albedo = mix(albedo, grime_color.rgb, total_dirty);
	rough = mix(rough, 0.96, total_dirty * 0.65);

	if (winter_enabled) {
		vec3 gn = normalize(world_normal);
		bool is_roof = (rust_strength > 0.45) || (local_pos.y > 11.4);
		bool is_exterior_wall = (drip_strength >= 0.23) && (peel_strength < 0.45);
		if (is_roof || is_exterior_wall) {
			float roof_snow = smoothstep(0.16, 0.46, max(gn.y, 0.0) + (grime_n - 0.5) * 0.38);
			float ledge_frost = smoothstep(0.46, 0.72, grime_n * 0.55 + fine_detail * 0.45 + floor_band * 0.45 + ceil_band * 0.35) * wall_mask * 0.70;
			float snow_mask = clamp(max(roof_snow, ledge_frost) * snow_amount, 0.0, 1.0);

			// Wet melting frost streaks below snow ledges & along vertical rain drips
			float wet_streak = clamp(drip_mask * 0.85 + smoothstep(0.05, 0.32, snow_mask) * (1.0 - smoothstep(0.32, 0.72, snow_mask)), 0.0, 1.0);
			albedo = mix(albedo, albedo * 0.64, wet_streak * 0.55);
			rough = mix(rough, 0.20, wet_streak * 0.75);

			albedo = mix(albedo, snow_color.rgb * mix(0.90, 1.04, fine_detail), snow_mask * 0.93);
			rough = mix(rough, 0.55, snow_mask);
			metal *= (1.0 - snow_mask);
			weather_bump *= (1.0 - snow_mask * 0.5);
		}
	}

	ALBEDO = albedo;
	ROUGHNESS = clamp(rough, 0.08, 1.0);
	METALLIC = clamp(metal, 0.0, 1.0);
	AO = orm.r;
	NORMAL_MAP = clamp(nrm * 0.5 + 0.5, 0.0, 1.0);
	NORMAL_MAP_DEPTH = normal_scale * (1.0 + weather_bump);
}
