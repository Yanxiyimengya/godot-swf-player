shader_type canvas_item;
render_mode unshaded, blend_premul_alpha;

uniform int fill_type = 0;
uniform vec4 solid_color = vec4(1.0);
uniform vec4 color_multiply = vec4(1.0);
uniform vec4 color_add = vec4(0.0);
uniform bool mask_only = false;
uniform vec2 fill_x = vec2(1.0, 0.0);
uniform vec2 fill_y = vec2(0.0, 1.0);
uniform vec2 fill_origin = vec2(0.0);
uniform vec2 bitmap_size = vec2(1.0);
uniform vec4 bitmap_region = vec4(0.0, 0.0, 1.0, 1.0);
uniform sampler2D bitmap_smooth : filter_linear, repeat_disable;
uniform sampler2D bitmap_smooth_repeat : filter_linear, repeat_enable;
uniform sampler2D bitmap_sharp : filter_nearest, repeat_disable;
uniform sampler2D bitmap_sharp_repeat : filter_nearest, repeat_enable;
uniform int stop_count = 0;
uniform float offsets[16];
uniform vec4 stops[16];
uniform int spread = 0;
uniform bool linear_rgb = false;
uniform float focal_point = 0.0;

varying vec2 shape_position;
varying vec4 item_color;

void vertex() {
	shape_position = VERTEX;
	item_color = COLOR;
}

vec3 to_linear(vec3 color) {
	return mix(pow((color + 0.055) / 1.055, vec3(2.4)), color / 12.92,
		lessThanEqual(color, vec3(0.04045)));
}

vec3 to_srgb(vec3 color) {
	return mix(1.055 * pow(color, vec3(1.0 / 2.4)) - 0.055, color * 12.92,
		lessThanEqual(color, vec3(0.0031308)));
}

vec4 sample_gradient(float t) {
	if (stop_count == 0) {
		return vec4(0.0);
	}
	if (spread == 1) {
		t = 1.0 - abs(mod(t, 2.0) - 1.0);
	} else if (spread == 2) {
		t = fract(t);
	}
	for (int i = 1; i < stop_count; i++) {
		if (t < offsets[i]) {
			float f = clamp((t - offsets[i - 1]) / max(0.000001, offsets[i] - offsets[i - 1]), 0.0, 1.0);
			vec4 result = mix(stops[i - 1], stops[i], f);
			if (linear_rgb) {
				result.rgb = to_srgb(mix(to_linear(stops[i - 1].rgb), to_linear(stops[i].rgb), f));
			}
			return result;
		}
	}
	return stops[stop_count - 1];
}

float focal_ratio(vec2 p) {
	float focus = clamp(focal_point, -0.999, 0.999);
	vec2 delta = p - vec2(focus, 0.0);
	float focus_term = 1.0 - focus * focus;
	return (focus * delta.x + sqrt(max(0.0, focus_term * dot(delta, delta)
		+ focus * focus * delta.x * delta.x))) / focus_term;
}

void fragment() {
	vec2 local = mat2(fill_x, fill_y) * shape_position + fill_origin;
	vec4 result = solid_color;
	if (mask_only) {
		result = vec4(1.0);
	} else if (fill_type == 16) {
		result = sample_gradient(local.x * 0.5 + 0.5);
	} else if (fill_type == 18) {
		result = sample_gradient(length(local));
	} else if (fill_type == 19) {
		result = sample_gradient(focal_ratio(local));
	} else if (fill_type >= 64) {
		vec2 uv = local / bitmap_size;
		if (bitmap_region != vec4(0.0, 0.0, 1.0, 1.0)) {
			uv = bitmap_region.xy + clamp(uv, vec2(0.0), vec2(1.0)) * bitmap_region.zw;
		}
		if (fill_type == 64) {
			result = texture(bitmap_smooth_repeat, uv);
		} else if (fill_type == 65) {
			result = texture(bitmap_smooth, uv);
		} else if (fill_type == 66) {
			result = texture(bitmap_sharp_repeat, uv);
		} else {
			result = texture(bitmap_sharp, uv);
		}
	}
	result = clamp(result * color_multiply + color_add, vec4(0.0), vec4(1.0)) * item_color;
	COLOR = vec4(result.rgb * result.a, result.a);
}

