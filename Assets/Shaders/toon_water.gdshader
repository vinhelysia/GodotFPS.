shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, specular_toon;

// Procedural Toon Water (inspired by dairycultist & Thundergecko8 on godotshaders.com)
// Uses DEPTH_TEXTURE for shoreline/intersection foam and procedural waves (no external textures).

uniform sampler2D DEPTH_TEXTURE : hint_depth_texture, filter_linear;

group_uniforms Water_Colors;
uniform vec4 shallow_color : source_color = vec4(0.18, 0.38, 0.39, 0.82);
uniform vec4 deep_color : source_color = vec4(0.07, 0.16, 0.20, 0.95);
uniform vec4 foam_color : source_color = vec4(0.82, 0.86, 0.85, 1.0);
uniform float depth_distance : hint_range(0.2, 12.0, 0.1) = 2.5;

group_uniforms Waves_And_Ripples;
uniform float wave_speed : hint_range(0.0, 3.0, 0.05) = 0.8;
uniform float wave_amplitude : hint_range(0.0, 0.4, 0.01) = 0.06;
uniform float wave_frequency : hint_range(0.1, 4.0, 0.05) = 0.9;
uniform int color_bands : hint_range(2, 6, 1) = 3;

group_uniforms Shoreline_Foam;
uniform float foam_distance : hint_range(0.05, 2.0, 0.05) = 0.55;
uniform float foam_noise_scale : hint_range(0.5, 12.0, 0.25) = 3.5;

varying vec3 world_pos;

float hash21(vec2 p) {
	p = fract(p * vec2(127.1, 311.7));
	p += dot(p, p + 34.23);
	return fract(p.x * p.y);
}

float noise2(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(
		mix(hash21(i), hash21(i + vec2(1.0, 0.0)), u.x),
		mix(hash21(i + vec2(0.0, 1.0)), hash21(i + vec2(1.0, 1.0)), u.x),
		u.y
	);
}

void vertex() {
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float t = TIME * wave_speed;
	float w = sin(wp.x * wave_frequency + t) * cos(wp.z * wave_frequency * 0.85 + t * 0.8);
	VERTEX.y += w * wave_amplitude;
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	// Linearize scene depth behind water surface
	float raw_depth = texture(DEPTH_TEXTURE, SCREEN_UV).x;
	vec4 ndc = vec4(SCREEN_UV * 2.0 - 1.0, raw_depth, 1.0);
	vec4 view_pos = INV_PROJECTION_MATRIX * ndc;
	view_pos.xyz /= view_pos.w;
	float water_depth = max(-view_pos.z + VERTEX.z, 0.0);

	// Stepped toon depth absorption
	float depth_t = clamp(water_depth / max(depth_distance, 0.01), 0.0, 1.0);
	float bands = float(max(color_bands, 2));
	float stepped_t = floor(clamp(depth_t, 0.0, 0.999) * bands) / (bands - 1.0);
	vec4 water_col = mix(shallow_color, deep_color, stepped_t);

	// Procedural shoreline & ripple foam
	float ripple = noise2(world_pos.xz * foam_noise_scale + vec2(TIME * wave_speed * 0.35));
	float shore_mask = step(water_depth, foam_distance * (0.55 + 0.65 * ripple));

	ALBEDO = mix(water_col.rgb, foam_color.rgb, shore_mask);
	ALPHA = mix(water_col.a, foam_color.a, shore_mask);
	ROUGHNESS = mix(0.18, 0.75, shore_mask);
}
