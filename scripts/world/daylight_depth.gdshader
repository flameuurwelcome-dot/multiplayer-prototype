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
	// Binary fractions keep the high byte exact in the half-float render target.
	float depth = clamp(-VERTEX.z / depth_range, 0.0, 1.0) * 256.0;
	ALBEDO = vec3(floor(depth) / 256.0, fract(depth), 0.0);
}
