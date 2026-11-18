shader_type canvas_item;

// Damage vignette + chromatic aberration (CC0 by Ructoon on godotshaders.com, Godot 4)
uniform sampler2D SCREEN_TEXTURE : hint_screen_texture, filter_linear;

uniform vec2 r_displacement = vec2(4.0, 0.0);
uniform vec2 g_displacement = vec2(0.0, 0.0);
uniform vec2 b_displacement = vec2(-4.0, 0.0);
uniform float height : hint_range(0.05, 1.0, 0.05) = 0.7;
uniform float width : hint_range(0.05, 1.0, 0.05) = 0.5;
uniform float fade : hint_range(0.0, 2.0, 0.05) = 0.7;
uniform vec4 tint_color : source_color = vec4(0.55, 0.04, 0.04, 1.0);
uniform float intensity : hint_range(0.0, 1.0, 0.01) = 0.0;

void fragment() {
	if (intensity <= 0.001) {
		discard;
	}
	float shrink_width = 2.0 / width;
	float shrink_height = 2.0 / height;
	float dist = distance(
		vec2(UV.x * shrink_width, UV.y * shrink_height),
		vec2(0.5 * shrink_width, 0.5 * shrink_height)
	);
	float vignette = clamp(dist - fade, 0.0, 1.0) * intensity;

	vec2 px = SCREEN_PIXEL_SIZE * intensity;
	float r = texture(SCREEN_TEXTURE, SCREEN_UV + px * r_displacement).r;
	float g = texture(SCREEN_TEXTURE, SCREEN_UV + px * g_displacement).g;
	float b = texture(SCREEN_TEXTURE, SCREEN_UV + px * b_displacement).b;

	vec3 tinted = mix(vec3(r, g, b), tint_color.rgb, vignette * 0.65);
	COLOR = vec4(tinted, clamp(vignette, 0.0, 0.85));
}
