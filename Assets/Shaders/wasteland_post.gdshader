shader_type canvas_item;

// Soviet Wasteland screen-space atmosphere & radiation dosimeter post-process
uniform sampler2D screen_tex : hint_screen_texture, repeat_disable, filter_linear;
uniform float radiation : hint_range(0.0, 1.0) = 0.0;
uniform float cold_frost : hint_range(0.0, 1.0) = 0.0;
uniform float desaturation : hint_range(0.0, 1.0) = 0.22;
uniform vec3 tint : source_color = vec3(0.93, 0.96, 0.92);
uniform float vignette : hint_range(0.0, 1.0) = 0.38;
uniform float grain : hint_range(0.0, 0.2) = 0.032;

float hash21(vec2 p) {
	return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453);
}

void fragment() {
	vec2 centered = SCREEN_UV - vec2(0.5);
	float d = length(centered);
	vec2 off = centered * (0.002 + 0.014 * radiation);

	vec3 c = vec3(
		texture(screen_tex, clamp(SCREEN_UV + off, vec2(0.0), vec2(1.0))).r,
		texture(screen_tex, SCREEN_UV).g,
		texture(screen_tex, clamp(SCREEN_UV - off, vec2(0.0), vec2(1.0))).b
	);

	float luma = dot(c, vec3(0.2126, 0.7152, 0.0722));
	c = mix(c, vec3(luma), clamp(desaturation + cold_frost * 0.14, 0.0, 0.85));
	c *= tint;

	// Subtle cold blue-slate edge push in Nuclear Winter zone, amber-green push in Radiation zone
	vec3 cold_grade = vec3(0.88, 0.94, 1.05);
	vec3 rad_grade = vec3(0.82, 1.08, 0.68);
	c = mix(c, c * cold_grade, cold_frost * 0.35);
	c = mix(c, c * rad_grade, radiation * 0.45);

	float vig_edge = smoothstep(0.28, 0.86, d);
	c *= 1.0 - clamp(vignette + radiation * 0.22 + cold_frost * 0.10, 0.0, 0.88) * vig_edge;

	// Dosimeter film grain & static specks in radiation zones
	float noise_g = hash21(FRAGCOORD.xy + vec2(fract(TIME * 17.3) * 97.0, fract(TIME * 29.1) * 61.0)) - 0.5;
	c += noise_g * grain * (1.0 + radiation * 2.4);

	COLOR = vec4(clamp(c, vec3(0.0), vec3(1.0)), 1.0);
}
