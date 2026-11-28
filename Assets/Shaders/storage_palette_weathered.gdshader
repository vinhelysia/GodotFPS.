shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_disabled, diffuse_burley, specular_schlick_ggx;

uniform sampler2D palette_tex : source_color, filter_nearest, repeat_disable;
uniform float grime_strength : hint_range(0.0, 1.0) = 0.44;
uniform float rust_strength : hint_range(0.0, 1.0) = 0.36;

uniform bool winter_enabled = true;
uniform float snow_amount : hint_range(0.0, 1.0) = 0.84;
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
		freq *= 2.11;
		amp *= 0.45;
	}
	return clamp(value, 0.0, 1.0);
}

void vertex() {
	local_pos = VERTEX;
	local_normal = normalize(NORMAL);
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = normalize(MODEL_NORMAL_MATRIX * NORMAL);
}

void fragment() {
	vec3 pal = textureLod(palette_tex, UV, 0.0).rgb;
	float max_c = max(pal.r, max(pal.g, pal.b));
	float min_c = min(pal.r, min(pal.g, pal.b));
	float chroma = max_c - min_c;

	// Infer material response from palette color swatch (wooden pallets/crates vs dark steel racks vs painted drums/containers)
	float is_wood = step(0.04, pal.r - pal.b) * smoothstep(0.10, 0.25, pal.r) * (1.0 - smoothstep(0.18, 0.35, chroma));
	float is_steel = (1.0 - smoothstep(0.03, 0.12, chroma)) * (1.0 - smoothstep(0.18, 0.52, max_c));

	float macro_n = fbm3(world_pos * 0.48 + vec3(4.1, 8.2, 2.9));
	float med_n = fbm3(world_pos * 2.5 + vec3(11.3, 3.4, 7.8));
	float micro_n = noise3(world_pos * 18.0 + vec3(2.5, 6.1, 14.3));

	vec3 col = pal * mix(0.84, 1.12, macro_n) * mix(0.92, 1.06, med_n);
	float rough = mix(0.64, 0.86, is_wood);
	float metal = mix(0.14, 0.42, is_steel) * (1.0 - is_wood);

	// Wood grain on pallets/crates vs brushed/pebble texture on steel/painted surfaces
	float wood_grain = sin((world_pos.x + world_pos.z) * 14.0 + med_n * 4.5) * 0.045;
	float metal_grain = (micro_n - 0.5) * 0.06;
	col += vec3(mix(metal_grain, wood_grain, is_wood));

	float wall_mask = clamp(1.0 - abs(local_normal.y) * 1.4, 0.0, 1.0);
	float up_mask = clamp(local_normal.y, 0.0, 1.0);
	float h_above = max(local_pos.y, 0.0);

	// Non-repeating world-space rust oxidation on metal/painted props
	float rust_field = fbm3(world_pos * 1.15 + vec3(19.0, 3.3, 8.7));
	float rust_mask = smoothstep(0.58 - rust_strength * 0.20, 0.74 - rust_strength * 0.12, rust_field * 0.74 + med_n * 0.26) * rust_strength * (1.0 - is_wood * 0.75);
	col = mix(col, vec3(0.33, 0.17, 0.10) * mix(0.82, 1.14, micro_n), rust_mask);
	rough = mix(rough, 0.90, rust_mask);
	metal = mix(metal, 0.04, rust_mask);

	// Bottom floor dirt + vertical rain streaks + general dust grime
	float dirt_band = (1.0 - smoothstep(0.0, 0.42, h_above)) * wall_mask * (grime_strength * 0.85);
	float drip_n = fbm3(vec3(world_pos.x * 2.5, world_pos.y * 0.30, world_pos.z * 2.5) + vec3(33.1, 0.0, 12.7));
	float drip = smoothstep(0.56, 0.78, drip_n + dirt_band * 0.35) * grime_strength * 0.60 * wall_mask;
	float grime_field = fbm3(world_pos * 0.70 + vec3(6.8, 15.2, 24.4));
	float gen_grime = smoothstep(0.55 - grime_strength * 0.22, 0.80 - grime_strength * 0.10, grime_field * 0.70 + med_n * 0.30) * grime_strength * 0.70;
	gen_grime = max(gen_grime, up_mask * grime_field * grime_strength * 0.32);

	float total_dirt = clamp(max(dirt_band, max(drip, gen_grime)), 0.0, 0.80);
	col = mix(col, vec3(0.15, 0.14, 0.12), total_dirt);
	rough = mix(rough, 0.95, total_dirt * 0.65);

	if (winter_enabled) {
		vec3 gn = normalize(world_normal);
		float top_snow = smoothstep(0.18, 0.48, max(gn.y, 0.0) + (macro_n - 0.5) * 0.38);
		float frost_base = smoothstep(0.46, 0.74, macro_n * 0.6 + med_n * 0.4) * (1.0 - smoothstep(0.0, 1.1, h_above)) * 0.58;
		float snow_mask = clamp(max(top_snow, frost_base) * snow_amount, 0.0, 1.0);
		float wet_rim = smoothstep(0.05, 0.35, snow_mask) * (1.0 - smoothstep(0.35, 0.72, snow_mask));
		col = mix(col, col * 0.62, wet_rim * 0.6);
		rough = mix(rough, 0.22, wet_rim * 0.7);
		col = mix(col, snow_color.rgb * mix(0.90, 1.04, micro_n), snow_mask * 0.92);
		rough = mix(rough, 0.56, snow_mask);
		metal *= (1.0 - snow_mask);
	}

	ALBEDO = col;
	ROUGHNESS = clamp(rough, 0.12, 1.0);
	METALLIC = clamp(metal, 0.0, 1.0);
}
