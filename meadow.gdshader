shader_type spatial;
render_mode cull_disabled, diffuse_lambert, specular_disabled;

uniform vec2 reach = vec2(48.0, 72.0);

void vertex() {
	vec2 patch = MODEL_MATRIX[3].xz;
	float distance_to_view = distance(CAMERA_POSITION_WORLD, MODEL_MATRIX[3].xyz);
	float scale = 1.0 - smoothstep(reach.x, reach.y, distance_to_view);
	float gust = sin(dot(patch, vec2(0.092, 0.146)) - TIME * 1.36);
	float flutter = sin(dot(patch, vec2(-1.71, 0.42)) + TIME * 3.15);
	VERTEX *= max(scale, 0.003);
	VERTEX.xz += vec2(0.070, 0.052) * (gust + 0.27 * flutter) * UV.y * UV.y * scale;
}

void fragment() {
	// Upward lighting on both sides keeps back faces from turning black.
	NORMAL = mat3(VIEW_MATRIX) * normalize(vec3(-0.12, 0.97, 0.18));
	vec3 blade_color = COLOR.rgb * mix(0.47, 1.33, sqrt(clamp(UV.y, 0.0, 1.0)));
	ALBEDO = OUTPUT_IS_SRGB ? pow(blade_color, vec3(1.0 / 2.2)) : blade_color;
	ROUGHNESS = 0.96;
	AO = mix(0.78, 1.0, clamp(UV.y, 0.0, 1.0));
	SPECULAR = 0.0;
}
