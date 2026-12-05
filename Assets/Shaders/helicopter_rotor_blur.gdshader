shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, shadows_disabled, specular_schlick_ggx;

// High-FPS GPU Helicopter Rotor Motion-Blur Disc Shader:
// Replaces 5,020 skinned + shadow-casting 3D blade triangles with two 2-triangle quads at flight RPM.
// All angular rotation runs on the GPU via TIME * angular_speed (zero CPU transform or Skeleton3D updates).

uniform float rpm_ratio : hint_range(0.0, 1.0) = 0.0;
uniform float blade_count : hint_range(2.0, 6.0, 1.0) = 4.0;
uniform float angular_speed : hint_range(-90.0, 90.0) = 28.0;
uniform vec4 blade_color : source_color = vec4(0.09, 0.11, 0.10, 1.0);
uniform vec4 hub_color : source_color = vec4(0.14, 0.16, 0.15, 1.0);
uniform vec4 tip_stripe_color : source_color = vec4(0.92, 0.76, 0.16, 1.0);
uniform float disc_base_opacity : hint_range(0.05, 0.65) = 0.24;
uniform float streak_opacity : hint_range(0.05, 0.85) = 0.42;

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float r = length(p);
	if (r > 1.0 || rpm_ratio <= 0.01) {
		discard;
	}

	float fade_in = smoothstep(0.28, 0.68, rpm_ratio);

	// Central metallic rotor hub cap so hiding the 3D rotor mesh leaves a solid hub silhouette
	if (r < 0.072) {
		ALBEDO = hub_color.rgb;
		ROUGHNESS = 0.42;
		METALLIC = 0.65;
		ALPHA = clamp(fade_in * 0.96, 0.0, 1.0);
	} else {
		float theta = atan(p.y, p.x);
		float phase = theta - TIME * angular_speed;

		// Primary 4-blade motion-blurred sector wave + subtle asymmetric trailing air-wash harmonic
		float wave_primary = 0.5 + 0.5 * cos(blade_count * phase);
		float wave_trail = 0.5 + 0.5 * sin(blade_count * phase - 0.85);
		// Higher RPM widens the motion-blur arc so discrete strobing disappears completely
		float sharpness = mix(5.5, 1.55, rpm_ratio);
		float streak = pow(wave_primary, sharpness) * 0.78 + pow(wave_trail, sharpness * 1.35) * 0.28;

		// Radial taper: denser mid-span chord, feathered outer edge and root cutout transition
		float root_mask = smoothstep(0.072, 0.14, r);
		float outer_mask = 1.0 - smoothstep(0.955, 1.0, r);
		float radial_profile = root_mask * outer_mask * mix(1.12, 0.78, r);

		// Sikorsky UH-60A yellow safety blade-tip band
		float tip_band = smoothstep(0.915, 0.935, r) * (1.0 - smoothstep(0.980, 0.996, r));
		vec3 col = mix(blade_color.rgb, tip_stripe_color.rgb, tip_band * 0.82);

		float alpha = (disc_base_opacity + streak * streak_opacity) * radial_profile * fade_in;
		// Subtle grazing-angle boost so the thin rotor plane stays readable from ground level
		float ndotv = abs(dot(NORMAL, VIEW));
		alpha *= mix(1.38, 0.92, ndotv);

		ALBEDO = col;
		ROUGHNESS = 0.55;
		METALLIC = 0.20;
		ALPHA = clamp(alpha, 0.0, 0.82);
	}
}
