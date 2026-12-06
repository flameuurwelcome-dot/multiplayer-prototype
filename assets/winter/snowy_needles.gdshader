shader_type spatial;
render_mode cull_disabled, specular_disabled;

// Fir needles with snow lying on whatever faces the sky (winter.gd puts this on the Range's trees).
uniform sampler2D needles : source_color, filter_linear_mipmap_anisotropic;
uniform vec3 tint : source_color = vec3(0.902, 0.922, 0.843);
uniform float snow = 1.0;
varying float settled;

void vertex() {
	vec3 facing = normalize(mat3(MODEL_MATRIX) * NORMAL);
	vec3 at = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	// Uneven from branch to branch, so no two trees carry the same load.
	float patches = 0.74 + 0.26 * sin(at.x * 1.7 + at.y * 2.3) * sin(at.z * 1.9 - at.y * 1.1);
	settled = smoothstep(-0.25, 0.7, facing.y) * patches;
}

void fragment() {
	vec4 leaf = texture(needles, UV);
	// The pale tips of a branch card take the snow first.
	float cover = clamp(settled * snow * (0.55 + leaf.g * 2.4), 0.0, 1.0);
	ALBEDO = mix(leaf.rgb * tint * COLOR.rgb, vec3(0.84, 0.88, 0.93), cover * 0.9);
	ALPHA = leaf.a;
	ALPHA_SCISSOR_THRESHOLD = 0.38;
	ROUGHNESS = 0.96;
}
