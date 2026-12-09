shader_type spatial;
render_mode unshaded, fog_disabled, cull_disabled;

uniform float depth_range;
uniform bool cutout = false;
uniform sampler2D opacity_texture : filter_linear_mipmap, repeat_enable;
uniform float opacity_threshold = 0.5;

void fragment() {
	if (cutout && texture(opacity_texture, UV).a < opacity_threshold) {
		discard;
	}
	// Two channels preserve sub-centimeter depth precision in the HDR render target.
	float depth = clamp(-VERTEX.z / depth_range, 0.0, 1.0) * 255.0;
	ALBEDO = vec3(floor(depth) / 255.0, fract(depth), 0.0);
}
