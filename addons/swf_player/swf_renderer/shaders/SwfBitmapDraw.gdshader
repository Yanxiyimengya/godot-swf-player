shader_type canvas_item;
render_mode unshaded, blend_premul_alpha;

uniform vec4 multiplier = vec4(1.0);
uniform vec4 offset = vec4(0.0);
uniform vec4 solid_color = vec4(1.0);
uniform vec4 clip_rect;
uniform bool solid = false;
uniform bool use_clip = false;
uniform bool source_premultiplied = false;
uniform bool source_opaque = false;
uniform bool force_opaque = false;

varying vec2 target_position;
varying vec4 vertex_modulate;

void vertex() {
	target_position = (MODEL_MATRIX * vec4(VERTEX, 0.0, 1.0)).xy;
	vertex_modulate = COLOR;
}

void fragment() {
	if (use_clip && (any(lessThan(target_position, clip_rect.xy)) || any(greaterThanEqual(target_position, clip_rect.zw)))) {
		discard;
	}
	vec4 pixel = solid ? solid_color : texture(TEXTURE, UV);
	if (source_premultiplied && pixel.a > 0.0) {
		pixel.rgb /= pixel.a;
	}
	if (source_opaque) {
		pixel.a = 1.0;
	}
	pixel = clamp(pixel * vertex_modulate * multiplier + offset, vec4(0.0), vec4(1.0));
	if (force_opaque) {
		pixel.a = 1.0;
	}
	COLOR = vec4(pixel.rgb * pixel.a, pixel.a);
}
