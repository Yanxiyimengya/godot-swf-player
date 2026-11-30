shader_type canvas_item;
render_mode unshaded, blend_disabled;

uniform sampler2D lookup : filter_nearest, repeat_disable;

void fragment() {
	vec4 color = texture(TEXTURE, UV).gbar;
	ivec4 bytes = ivec4(round(color * 255.0));
	COLOR = vec4(
		texelFetch(lookup, ivec2(bytes.r, bytes.a), 0).r,
		texelFetch(lookup, ivec2(bytes.g, bytes.a), 0).r,
		texelFetch(lookup, ivec2(bytes.b, bytes.a), 0).r,
		color.a
	);
}
