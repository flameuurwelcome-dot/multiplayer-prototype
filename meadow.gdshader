shader_type spatial;
render_mode cull_disabled, diffuse_lambert, specular_disabled;

uniform bool clump = false;
varying vec3 leaf_normal;

void vertex() {
	vec2 patch = MODEL_MATRIX[3].xz;
	float gust = sin(dot(patch, vec2(0.118, 0.168)) - TIME * 1.53);
	float tip = UV.y * UV.y;
	float ripple = clump ? 0.0 : 0.23 * sin(dot(patch, vec2(-1.46, 0.61)) + TIME * 3.27);
	VERTEX.xz += vec2(0.081, 0.059) * (gust + ripple) * tip;
	leaf_normal = normalize(MODEL_NORMAL_MATRIX * NORMAL + vec3(0.0, 1.8, 0.0));
}

void fragment() {
	NORMAL = mat3(VIEW_MATRIX) * normalize(leaf_normal);
	float height = clamp(UV.y, 0.0, 1.0);
	vec3 blade = COLOR.rgb * mix(0.32, 1.22, sqrt(height));
	ALBEDO = OUTPUT_IS_SRGB ? pow(blade, vec3(1.0 / 2.2)) : blade;
	ROUGHNESS = 0.94;
	AO = mix(0.74, 1.0, height);
	SPECULAR = 0.0;
}
