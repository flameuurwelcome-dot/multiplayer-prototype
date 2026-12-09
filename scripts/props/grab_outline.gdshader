shader_type canvas_item;
render_mode unshaded;

uniform sampler2D mask_texture : filter_nearest, repeat_disable;

void fragment() {
	vec2 pixels = vec2(textureSize(mask_texture, 0));
	vec2 step_uv = max(2.0, round(pixels.y / 480.0)) / pixels;
	float center = texture(mask_texture, UV).a;
	float outer = 0.0;

	for (int i = 0; i < 8; i++) {
		float angle = float(i) * TAU / 8.0;
		vec2 offset = vec2(cos(angle), sin(angle)) * step_uv;
		outer = max(outer, texture(mask_texture, UV + offset).a);
	}

	COLOR = vec4(1.0, 0.74, 0.39, max(0.0, outer - center));
}
