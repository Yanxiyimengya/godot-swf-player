shader_type canvas_item;
render_mode unshaded, blend_premul_alpha;

uniform sampler2D mask_texture : filter_linear, repeat_disable;
uniform bool use_mask = false;
varying vec4 item_color;

void vertex() {
	item_color = COLOR;
}

void fragment() {
	vec4 result = texture(TEXTURE, UV);
	if (use_mask) {
		result *= texture(mask_texture, UV).a;
	}
	COLOR = vec4(result.rgb * item_color.rgb, result.a) * item_color.a;
}

