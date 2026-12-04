shader_type spatial;
render_mode unshaded, fog_disabled, cull_disabled, depth_draw_never, shadows_disabled;

uniform sampler2D cloud_layer : filter_linear, repeat_disable;

void vertex() {
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	POSITION = vec4(VERTEX.xy, -0.999999, 1.0);
#else
	POSITION = vec4(VERTEX.xy, 0.000001, 1.0);
#endif
}

void fragment() {
	vec4 cloud = texture(cloud_layer, SCREEN_UV);
	if (cloud.a < 0.004) {
		discard;
	}
	ALBEDO = cloud.rgb * (2.0 / cloud.a);
	ALPHA = cloud.a;
}
