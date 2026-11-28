shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

uniform vec4 base_color : source_color = vec4(0.55, 0.54, 0.52, 1.0);
uniform float base_roughness : hint_range(0.05, 1.0) = 0.85;
uniform float base_metallic : hint_range(0.0, 1.0) = 0.0;
// 0 = concrete/stone, 1 = wood/timber, 2 = burlap/fabric, 3 = steel/rust, 4 = painted/marking
uniform int surface_type = 0;
uniform float base_y = 0.0;

uniform float grime_strength : hint_range(0.0, 1.0) = 0.45;
uniform float wear_strength : hint_range(0.0, 1.0) = 0.38;

uniform bool winter_enabled = true;
uniform float snow_amount : hint_range(0.0, 1.0) = 0.82;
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
		freq *= 2.13;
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
	vec3 col = base_color.rgb;
	float rough = base_roughness;
	float metal = base_metallic;

	float macro_n = fbm3(world_pos * 0.42 + vec3(7.3, 1.9, 13.4));
	float med_n = fbm3(world_pos * 2.2 + vec3(3.7, 11.1, 5.2));
	float micro_n = noise3(world_pos * 14.0 + vec3(17.0, 9.0, 4.0));

	float h_above = max(local_pos.y - base_y, 0.0);
	float wall_mask = clamp(1.0 - abs(local_normal.y) * 1.4, 0.0, 1.0);
	float up_mask = clamp(local_normal.y, 0.0, 1.0);

	if (surface_type == 0) {
		float agg = smoothstep(0.62, 0.72, micro_n) * 0.10 - smoothstep(0.28, 0.38, 1.0 - micro_n) * 0.06;
		col *= mix(0.84, 1.12, macro_n) * mix(0.88, 1.10, med_n);
		col += vec3(agg * 0.45);
		rough = clamp(rough + (med_n - 0.5) * 0.14 + abs(agg) * 0.4, 0.4, 0.98);
	} else if (surface_type == 1) {
		vec3 w_warp = world_pos * vec3(2.2, 16.0, 2.2) + vec3(med_n * 2.4);
		float fiber = sin((w_warp.x + w_warp.z) * 5.0 + fbm3(world_pos * 3.5) * 6.0) * 0.5 + 0.5;
		col *= mix(0.82, 1.12, macro_n);
		col *= mix(0.86, 1.08, fiber * 0.7 + micro_n * 0.3);
		rough = clamp(rough + (1.0 - fiber) * 0.10, 0.55, 0.98);
	} else if (surface_type == 2) {
		vec3 tb = abs(world_normal);
		tb /= max(tb.x + tb.y + tb.z, 0.001);
		float w_x = sin(world_pos.z * 65.0 + micro_n * 1.8) * sin(world_pos.y * 65.0 + micro_n * 1.8);
		float w_y = sin(world_pos.x * 65.0 + micro_n * 1.8) * sin(world_pos.z * 65.0 + micro_n * 1.8);
		float w_z = sin(world_pos.x * 65.0 + micro_n * 1.8) * sin(world_pos.y * 65.0 + micro_n * 1.8);
		float weave = w_x * tb.x + w_y * tb.y + w_z * tb.z;
		col *= mix(0.84, 1.10, macro_n);
		col += vec3(weave * 0.032);
		rough = clamp(rough + 0.06 - weave * 0.04, 0.75, 0.99);
	} else if (surface_type == 3) {
		float brush = noise3(vec3(world_pos.x * 24.0, world_pos.y * 5.0, world_pos.z * 24.0));
		col *= mix(0.86, 1.12, macro_n) * mix(0.92, 1.08, brush);
		float rust_field = fbm3(world_pos * 1.45 + vec3(19.3, 4.2, 8.8));
		float rust_mask = smoothstep(0.58 - wear_strength * 0.22, 0.74 - wear_strength * 0.12, rust_field * 0.75 + med_n * 0.25) * wear_strength;
		vec3 rust_col = vec3(0.32, 0.17, 0.10) * mix(0.80, 1.15, micro_n);
		col = mix(col, rust_col, rust_mask);
		rough = mix(rough + (brush - 0.5) * 0.12, 0.90, rust_mask);
		metal = mix(max(metal, 0.28), 0.05, rust_mask);
	} else {
		col *= mix(0.88, 1.08, macro_n);
		float chip_field = fbm3(world_pos * 1.9 + vec3(25.1, 6.3, 14.2));
		float chip_mask = smoothstep(0.64 - wear_strength * 0.16, 0.69 - wear_strength * 0.16, chip_field * 0.7 + micro_n * 0.3) * wear_strength;
		col = mix(col, vec3(0.38, 0.37, 0.35), chip_mask * 0.85);
		rough = mix(rough, 0.92, chip_mask);
	}

	float dirt_band = (1.0 - smoothstep(0.0, 0.52, h_above)) * wall_mask * (grime_strength * 0.85);
	float drip_n = fbm3(vec3(world_pos.x * 2.4, world_pos.y * 0.28, world_pos.z * 2.4) + vec3(31.2, 0.0, 9.4));
	float drip = smoothstep(0.56, 0.78, drip_n + dirt_band * 0.35) * grime_strength * 0.65 * wall_mask;
	float grime_field = fbm3(world_pos * 0.75 + vec3(5.2, 13.7, 21.6));
	float general_grime = smoothstep(0.54 - grime_strength * 0.22, 0.80 - grime_strength * 0.10, grime_field * 0.72 + med_n * 0.28) * grime_strength * 0.75;
	general_grime = max(general_grime, up_mask * grime_field * grime_strength * 0.35);

	float total_dirt = clamp(max(dirt_band, max(drip, general_grime)), 0.0, 0.82);
	vec3 dirt_col = vec3(0.16, 0.15, 0.12);
	col = mix(col, dirt_col, total_dirt);
	rough = mix(rough, 0.96, total_dirt * 0.65);

	if (winter_enabled) {
		vec3 gn = normalize(world_normal);
		float top_snow = smoothstep(0.16, 0.50, max(gn.y, 0.0) + (macro_n - 0.5) * 0.42);
		float frost_base = smoothstep(0.45, 0.74, macro_n * 0.6 + med_n * 0.4) * (1.0 - smoothstep(0.0, 1.35, h_above)) * 0.62;
		float snow_mask = clamp(max(top_snow, frost_base) * snow_amount, 0.0, 1.0);

		// Wet melt-line darkening right below snow cap
		float wet_rim = smoothstep(0.05, 0.35, snow_mask) * (1.0 - smoothstep(0.35, 0.75, snow_mask));
		col = mix(col, col * 0.62, wet_rim * 0.65);
		rough = mix(rough, 0.22, wet_rim * 0.75);

		col = mix(col, snow_color.rgb * mix(0.90, 1.04, micro_n), snow_mask * 0.93);
		rough = mix(rough, 0.55, snow_mask);
		metal *= (1.0 - snow_mask);
	}

	ALBEDO = col;
	ROUGHNESS = clamp(rough, 0.08, 1.0);
	METALLIC = clamp(metal, 0.0, 1.0);
}
