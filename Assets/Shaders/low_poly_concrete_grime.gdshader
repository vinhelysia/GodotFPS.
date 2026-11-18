shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

// World-space triplanar low-poly concrete & grime shader (godotshaders.com)
group_uniforms Concrete_Settings;
uniform vec4 base_color : source_color = vec4(0.32, 0.33, 0.31, 1.0);
uniform vec4 speckle_color : source_color = vec4(0.20, 0.21, 0.19, 1.0);
uniform float uv_scale : hint_range(0.05, 10.0, 0.05) = 0.45;
uniform float roughness_val : hint_range(0.0, 1.0, 0.05) = 0.88;

group_uniforms Grime_And_Dirt;
uniform vec4 grime_color : source_color = vec4(0.15, 0.14, 0.12, 1.0);
uniform float grime_amount : hint_range(0.0, 1.0, 0.01) = 0.55;
uniform float grime_scale : hint_range(0.05, 5.0, 0.05) = 0.25;

group_uniforms Triplanar_Blending;
uniform float sharpness : hint_range(1.0, 16.0, 0.1) = 4.0;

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
	world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	float base_noise = triplanar_fbm(world_pos, world_normal, uv_scale);
	float speckles = step(0.68, noise(world_pos * uv_scale * 8.0));
	vec3 concrete_rgb = mix(base_color.rgb, speckle_color.rgb, speckles * 0.35);
	concrete_rgb *= mix(0.86, 1.14, base_noise);

	float grime_noise = triplanar_fbm(world_pos, world_normal, grime_scale * 0.3);
	float grime_mask = smoothstep(0.4 - (grime_amount * 0.5), 0.8 - (grime_amount * 0.3), grime_noise);
	float vertical_factor = clamp(-world_normal.y, 0.0, 1.0);
	grime_mask = clamp(grime_mask + (vertical_factor * grime_amount * 0.5), 0.0, 1.0);

	ALBEDO = mix(concrete_rgb, grime_color.rgb, grime_mask);
	ROUGHNESS = mix(roughness_val, 0.96, grime_mask);
}
