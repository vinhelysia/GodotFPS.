shader_type canvas_item;
render_mode blend_disabled;

// Tarkov-style IconShadow + 2x supersample downscale composite pass.
// Reads the 2x-resolution transparent 3D SubViewport texture, renders a soft
// blurred alpha drop-shadow slightly offset behind the item, and composites
// the 2x2-downsampled foreground cleanly on top with straight alpha.

uniform sampler2D source_tex : filter_linear, repeat_disable;
uniform vec2 source_size = vec2(512.0, 256.0);
uniform vec2 shadow_offset_px = vec2(2.0, 2.5);
uniform float shadow_blur_px = 2.6;
uniform float shadow_opacity = 0.58;

vec4 sample_supersampled(vec2 uv) {
	vec2 px = 1.0 / max(source_size, vec2(1.0));
	vec2 q = px * 0.5;
	vec4 c0 = texture(source_tex, uv + vec2(-q.x, -q.y));
	vec4 c1 = texture(source_tex, uv + vec2( q.x, -q.y));
	vec4 c2 = texture(source_tex, uv + vec2(-q.x,  q.y));
	vec4 c3 = texture(source_tex, uv + vec2( q.x,  q.y));
	// Premultiply before averaging so transparent black pixels never darken edges.
	vec3 rgb_sum = c0.rgb * c0.a + c1.rgb * c1.a + c2.rgb * c2.a + c3.rgb * c3.a;
	float a_sum = c0.a + c1.a + c2.a + c3.a;
	float a = a_sum * 0.25;
	vec3 rgb = (a_sum > 0.0001) ? (rgb_sum / a_sum) : vec3(0.0);
	return vec4(rgb, a);
}

float sample_shadow_alpha(vec2 uv) {
	vec2 px = 1.0 / max(source_size, vec2(1.0));
	vec2 base = uv - shadow_offset_px * px;
	vec2 r = vec2(shadow_blur_px) * px;
	float acc = 0.0;
	acc += texture(source_tex, base).a * 0.24;
	acc += texture(source_tex, base + vec2( r.x,  0.0)).a * 0.12;
	acc += texture(source_tex, base + vec2(-r.x,  0.0)).a * 0.12;
	acc += texture(source_tex, base + vec2( 0.0,  r.y)).a * 0.12;
	acc += texture(source_tex, base + vec2( 0.0, -r.y)).a * 0.12;
	acc += texture(source_tex, base + vec2( r.x,  r.y)).a * 0.07;
	acc += texture(source_tex, base + vec2(-r.x,  r.y)).a * 0.07;
	acc += texture(source_tex, base + vec2( r.x, -r.y)).a * 0.07;
	acc += texture(source_tex, base + vec2(-r.x, -r.y)).a * 0.07;
	return clamp(acc * shadow_opacity, 0.0, 1.0);
}

void fragment() {
	vec4 fg = sample_supersampled(UV);
	float sh_a = sample_shadow_alpha(UV);
	float out_a = fg.a + sh_a * (1.0 - fg.a);
	vec3 out_rgb = (out_a > 0.0001) ? ((fg.rgb * fg.a) / out_a) : vec3(0.0);
	COLOR = vec4(out_rgb, out_a);
}
