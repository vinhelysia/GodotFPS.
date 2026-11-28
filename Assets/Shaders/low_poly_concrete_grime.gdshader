shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

// World-space triplanar Tarkov Winter concrete, slush & MinLyingWater puddles shader
group_uniforms Concrete_Settings;
uniform vec4 base_color : source_color = vec4(0.30, 0.31, 0.32, 1.0);
uniform vec4 speckle_color : source_color = vec4(0.18, 0.19, 0.20, 1.0);
uniform float uv_scale : hint_range(0.05, 10.0, 0.05) = 0.45;
uniform float roughness_val : hint_range(0.0, 1.0, 0.05) = 0.88;

group_uniforms Grime_And_Dirt;
uniform vec4 grime_color : source_color = vec4(0.14, 0.14, 0.13, 1.0);
uniform float grime_amount : hint_range(0.0, 1.0, 0.01) = 0.55;
uniform float grime_scale : hint_range(0.05, 5.0, 0.05) = 0.25;

group_uniforms Triplanar_Blending;
uniform float sharpness : hint_range(1.0, 16.0, 0.1) = 4.0;

group_uniforms Tarkov_Winter_And_Slush;
uniform bool winter_enabled = true;
uniform float snow_coverage : hint_range(0.0, 1.0, 0.01) = 0.68;
uniform float min_lying_water : hint_range(0.0, 1.0, 0.01) = 0.78;
uniform vec4 snow_color : source_color = vec4(0.84, 0.87, 0.91, 1.0);
uniform vec4 slush_color : source_color = vec4(0.32, 0.33, 0.35, 1.0);

vec3 hash3(vec3 p) {
	p = vec3(
		dot(p, vec3(127.1, 311.7, 74.7)),
		dot(p, vec3(269.5, 183.3, 246.1)),
		dot(p, vec3(113.5, 271.9, 124.6))
	);
	return fract(sin(p) * 43758.5453123);
}

float noise(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	vec3 u = f * f * (3.0 - 2.0 * f);

	return mix(
		mix(
			mix(dot(hash3(i + vec3(0.0, 0.0, 0.0)), f - vec3(0.0, 0.0, 0.0)),
				dot(hash3(i + vec3(1.0, 0.0, 0.0)), f - vec3(1.0, 0.0, 0.0)), u.x),
			mix(dot(hash3(i + vec3(0.0, 1.0, 0.0)), f - vec3(0.0, 1.0, 0.0)),
				dot(hash3(i + vec3(1.0, 1.0, 0.0)), f - vec3(1.0, 1.0, 0.0)), u.x),
			u.y
		),
		mix(
			mix(dot(hash3(i + vec3(0.0, 0.0, 1.0)), f - vec3(0.0, 0.0, 1.0)),
				dot(hash3(i + vec3(1.0, 0.0, 1.0)), f - vec3(1.0, 0.0, 1.0)), u.x),
			mix(dot(hash3(i + vec3(0.0, 1.0, 1.0)), f - vec3(0.0, 1.0, 1.0)),
				dot(hash3(i + vec3(1.0, 1.0, 1.0)), f - vec3(1.0, 1.0, 1.0)), u.x),
			u.y
		),
		u.z
	);
}

float fbm(vec3 p) {
	float value = 0.0;
	float amplitude = 0.5;
	float frequency = 1.0;
	for (int i = 0; i < 3; i++) {
		value += amplitude * noise(p * frequency);
		frequency *= 2.0;
		amplitude *= 0.5;
	}
	return value;
}

float fbm01(vec3 p) {
	return clamp(fbm(p) + 0.5, 0.0, 1.0);
}

float triplanar_fbm(vec3 pos, vec3 normal, float scale) {
	vec3 blend = abs(normal);
	blend = pow(blend, vec3(sharpness));
	blend /= max(blend.x + blend.y + blend.z, 0.0001);

	float x_n = fbm(pos.zyx * scale);
	float y_n = fbm(pos.xzx * scale);
	float z_n = fbm(pos.xyx * scale);
	return x_n * blend.x + y_n * blend.y + z_n * blend.z;
}

varying vec3 world_pos;
varying vec3 world_normal;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = normalize(MODEL_NORMAL_MATRIX * NORMAL);
}

void fragment() {
	vec3 gn = normalize(world_normal);
	float base_noise = triplanar_fbm(world_pos, gn, uv_scale);
	float speckles = step(0.68, noise(world_pos * uv_scale * 8.0) + 0.5);
	vec3 concrete_rgb = mix(base_color.rgb, speckle_color.rgb, speckles * 0.35);
	concrete_rgb *= mix(0.86, 1.14, base_noise + 0.5);

	float grime_noise = triplanar_fbm(world_pos, gn, grime_scale * 0.3) + 0.5;
	float grime_mask = smoothstep(0.4 - (grime_amount * 0.5), 0.8 - (grime_amount * 0.3), grime_noise);
	float vertical_factor = clamp(-gn.y, 0.0, 1.0);
	grime_mask = clamp(grime_mask + (vertical_factor * grime_amount * 0.5), 0.0, 1.0);

	vec3 col = mix(concrete_rgb, grime_color.rgb, grime_mask);
	float rough = mix(roughness_val, 0.96, grime_mask);
	float metal = 0.0;

	if (winter_enabled) {
		float up_face = clamp(gn.y, 0.0, 1.0);
		float macro_field = fbm01(world_pos * 0.085 + vec3(5.2, 1.3, 9.7));
		float med_field = fbm01(world_pos * 0.42 + vec3(13.4, 7.1, 3.8));
		float fine_field = fbm01(world_pos * 2.4 + vec3(2.1, 17.5, 6.4));

		// Combined drift height field across ground and roads
		float drift = macro_field * 0.55 + med_field * 0.32 + fine_field * 0.13;
		float thresh = 1.0 - snow_coverage;

		// 1. Melting slush rim around snow drifts
		float slush_mask = smoothstep(thresh - 0.14, thresh + 0.04, drift) * smoothstep(0.5, 0.85, up_face);
		// 2. Clean-to-windswept snow blanket on top of drifts
		float snow_mask = smoothstep(thresh - 0.02, thresh + 0.16, drift) * smoothstep(0.4, 0.8, up_face);

		// 3. Tarkov MinLyingWater: mirror-like wet puddles & damp asphalt in exposed snow-free depressions
		float puddle_noise = fbm01(world_pos * 0.11 + vec3(23.1, 0.0, 14.8));
		float exposed = 1.0 - snow_mask;
		float damp_asphalt = exposed * min_lying_water * 0.65 * smoothstep(0.85, 0.98, up_face);
		float deep_puddle = smoothstep(0.42, 0.54, puddle_noise) * exposed * min_lying_water * smoothstep(0.94, 0.995, up_face);

		// Darken wet concrete/asphalt & boost specular reflection
		col = mix(col, col * 0.52, damp_asphalt);
		rough = mix(rough, 0.24, damp_asphalt);

		// Slush transition layer
		vec3 s_slush = slush_color.rgb * mix(0.82, 1.10, fine_field);
		col = mix(col, s_slush, slush_mask * (1.0 - snow_mask) * 0.85);
		rough = mix(rough, 0.28, slush_mask * (1.0 - snow_mask));

		// Deep standing meltwater puddles (reflects sky, buildings, floodlights & flares)
		col = mix(col, col * 0.44, deep_puddle);
		rough = mix(rough, 0.045, deep_puddle);
		metal = mix(metal, 0.24, deep_puddle);

		// Snow blanket on top
		vec3 s_col = snow_color.rgb * mix(0.88, 1.05, fine_field);
		col = mix(col, s_col, snow_mask * 0.94);
		rough = mix(rough, 0.58, snow_mask);
		metal *= (1.0 - snow_mask);
	}

	ALBEDO = col;
	ROUGHNESS = clamp(rough, 0.04, 1.0);
	METALLIC = clamp(metal, 0.0, 1.0);
}
