shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never;

uniform sampler2D mask_texture : filter_linear_mipmap, repeat_disable;
uniform vec4 edge_color : source_color = vec4(1.0, 0.3, 0.03, 1.0);
uniform vec4 core_color : source_color = vec4(1.0, 0.9, 0.55, 1.0);
uniform float brightness = 4.0;
uniform bool cone = false;
instance uniform float flash_strength = 1.0;
instance uniform float flash_brightness = 1.0;

void fragment() {
	vec2 uv = cone ? vec2(1.0 - UV.y, UV.x) : UV;
	float mask = texture(mask_texture, uv).r;
	if (cone) {
		mask *= sin(UV.y * 3.14159265);
	}
	ALBEDO = mix(edge_color.rgb, core_color.rgb, smoothstep(0.25, 0.8, mask)) * brightness * flash_brightness;
	ALPHA = mask * flash_strength;
}
