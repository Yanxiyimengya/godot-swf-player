shader_type canvas_item;
render_mode unshaded, blend_premul_alpha;

uniform vec4 color_multiply = vec4(1.0);
uniform vec4 color_add = vec4(0.0);
uniform int fill_type = 65;
uniform vec4 bitmap_region = vec4(0.0, 0.0, 1.0, 1.0);
uniform sampler2D bitmap_smooth : filter_linear, repeat_disable;
uniform sampler2D bitmap_smooth_repeat : filter_linear, repeat_enable;
uniform sampler2D bitmap_sharp : filter_nearest, repeat_disable;
uniform sampler2D bitmap_sharp_repeat : filter_nearest, repeat_enable;

void fragment() {
	vec2 uv = UV;
	if (bitmap_region != vec4(0.0, 0.0, 1.0, 1.0)) {
		uv = bitmap_region.xy + clamp(uv, vec2(0.0), vec2(1.0)) * bitmap_region.zw;
	}
	vec4 result;
	if (fill_type == 64) {
		result = texture(bitmap_smooth_repeat, uv);
	} else if (fill_type == 65) {
		result = texture(bitmap_smooth, uv);
	} else if (fill_type == 66) {
		result = texture(bitmap_sharp_repeat, uv);
	} else {
		result = texture(bitmap_sharp, uv);
	}
	result = clamp(result * color_multiply + color_add, vec4(0.0), vec4(1.0));
	COLOR = vec4(result.rgb * result.a, result.a);
}
