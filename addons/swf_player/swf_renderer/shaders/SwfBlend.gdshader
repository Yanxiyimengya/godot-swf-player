shader_type canvas_item;
render_mode unshaded, blend_disabled;

uniform sampler2D backdrop : hint_screen_texture, filter_nearest, repeat_disable;
uniform int mode = 3;

vec3 hard_light(vec3 s, vec3 d) {
	return mix(2.0 * s * d, 1.0 - 2.0 * (1.0 - s) * (1.0 - d), greaterThanEqual(s, vec3(0.5)));
}

vec3 blend_color(vec3 s, vec3 d) {
	switch (mode) {
		case 3: return s * d;
		case 4: return s + d - s * d;
		case 5: return max(s, d);
		case 6: return min(s, d);
		case 7: return abs(d - s);
		case 8: return min(s + d, vec3(1.0));
		case 9: return max(d - s, vec3(0.0));
		case 10: return 1.0 - d;
		case 13: return hard_light(d, s);
		case 14: return hard_light(s, d);
	}
	return s;
}

void fragment() {
	vec4 source = texture(TEXTURE, UV);
	vec4 dest = texture(backdrop, SCREEN_UV);
	if (mode == 11) {
		COLOR = dest * source.a;
	} else if (mode == 12) {
		COLOR = dest * (1.0 - source.a);
	} else {
		vec3 s = source.rgb / max(source.a, 0.000001);
		vec3 d = dest.rgb / max(dest.a, 0.000001);
		float intersection = source.a * dest.a;
		COLOR = vec4(source.rgb * (1.0 - dest.a) + dest.rgb * (1.0 - source.a)
			+ blend_color(s, d) * intersection, source.a + dest.a - intersection);
	}
}

