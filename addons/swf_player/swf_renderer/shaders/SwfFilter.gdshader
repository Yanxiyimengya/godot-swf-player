shader_type canvas_item;
render_mode unshaded, blend_premul_alpha;

uniform int effect = 1;
uniform vec2 blur_step = vec2(0.0);
uniform int taps = 1;
uniform sampler2D original : filter_linear, repeat_disable;
uniform vec2 offset = vec2(0.0);
uniform vec4 effect_color = vec4(0.0);
uniform vec4 highlight_color = vec4(1.0);
uniform float strength = 1.0;
uniform bool inner = false;
uniform bool knockout = false;
uniform bool composite_source = true;
uniform bool on_top = false;
uniform sampler2D effect_ramp : filter_linear, repeat_disable;
uniform vec4 channel_r = vec4(1.0, 0.0, 0.0, 0.0);
uniform vec4 channel_g = vec4(0.0, 1.0, 0.0, 0.0);
uniform vec4 channel_b = vec4(0.0, 0.0, 1.0, 0.0);
uniform vec4 channel_a = vec4(0.0, 0.0, 0.0, 1.0);
uniform vec4 channels_add = vec4(0.0);
uniform vec2 pixel_size = vec2(0.0);
uniform ivec2 kernel_size = ivec2(1);
uniform float kernel[225];
uniform float divisor = 1.0;
uniform float bias = 0.0;
uniform bool clamp_edge = true;
uniform bool preserve_alpha = true;

vec4 over(vec4 top, vec4 bottom) {
	return top + bottom * (1.0 - top.a);
}

vec4 straight(vec4 premul) {
	return vec4(premul.rgb / max(premul.a, 0.000001), premul.a);
}

vec4 premultiply(vec4 color) {
	return vec4(color.rgb * color.a, color.a);
}

void fragment() {
	vec4 out_color = vec4(0.0);
	if (effect == 1) {
		for (int i = -taps; i <= taps; i++) {
			out_color += texture(TEXTURE, UV + blur_step * float(i));
		}
		out_color /= float(taps * 2 + 1);
	} else if (effect == 6) {
		vec4 c = straight(texture(TEXTURE, UV));
		out_color = premultiply(clamp(vec4(dot(channel_r, c), dot(channel_g, c),
			dot(channel_b, c), dot(channel_a, c)) + channels_add, 0.0, 1.0));
	} else if (effect == 5) {
		for (int y = 0; y < kernel_size.y; y++) {
			for (int x = 0; x < kernel_size.x; x++) {
				vec2 p = UV + vec2(ivec2(x, y) - kernel_size / 2) * pixel_size;
				vec4 sample_color = effect_color;
				if (clamp_edge || all(equal(clamp(p, 0.0, 1.0), p))) {
					sample_color = straight(texture(TEXTURE, p));
				}
				out_color += sample_color * kernel[y * kernel_size.x + x];
			}
		}
		out_color = clamp(out_color / divisor + vec4(bias), 0.0, 1.0);
		if (preserve_alpha) {
			out_color.a = texture(TEXTURE, UV).a;
		}
		out_color = premultiply(out_color);
	} else {
		vec4 src = texture(original, UV);
		float shadow = texture(TEXTURE, UV - offset).a;
		float coverage = clamp((inner ? 1.0 - shadow : shadow) * strength, 0.0, 1.0);
		vec4 shade = effect_color;
		if (effect == 3 || effect == 7) {
			float light = texture(TEXTURE, UV + offset).a;
			float bevel = clamp((light - shadow) * strength, -1.0, 1.0);
			shade = bevel >= 0.0 ? highlight_color : effect_color;
			coverage = abs(bevel);
			if (effect == 7) {
				shade = texture(effect_ramp, vec2(0.5 + bevel * 0.5, 0.5));
				coverage = 1.0;
			}
		} else if (effect == 4) {
			shade = texture(effect_ramp, vec2(coverage, 0.5));
			coverage = 1.0;
		}
		shade.a *= coverage;
		vec4 fx = premultiply(shade);
		if (!composite_source || knockout) {
			out_color = fx * (inner ? src.a : 1.0 - src.a);
		} else if (inner || on_top) {
			out_color = over(fx * (inner ? src.a : 1.0), src);
		} else {
			out_color = over(src, fx);
		}
	}
	COLOR = out_color;
}

