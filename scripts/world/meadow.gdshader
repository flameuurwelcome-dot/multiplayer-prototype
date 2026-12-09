shader_type spatial;
render_mode cull_disabled, diffuse_lambert, specular_disabled;

uniform sampler2D blade_texture : filter_linear_mipmap, repeat_disable;
uniform vec2 reach = vec2(21.0, 43.0);
uniform vec3 root_tone : source_color = vec3(0.163, 0.209, 0.098);
uniform vec3 green_tone : source_color = vec3(0.345, 0.453, 0.187);
uniform vec3 dry_tone : source_color = vec3(0.545, 0.526, 0.267);
uniform float height = 1.0;
uniform float thin = 1.0; // below 1, fewer blades come up
varying float dryness;
varying float stem;

void vertex() {
	vec3 root = MODEL_MATRIX[3].xyz;
	float distance_to_eye = distance(root, CAMERA_POSITION_WORLD);
	float edge = 1.0 - smoothstep(reach.x * 0.61, reach.x, distance_to_eye);
	float mid = smoothstep(reach.x * 0.34, reach.x * 0.83, distance_to_eye);
	mid *= 1.0 - smoothstep(reach.y * 0.61, reach.y, distance_to_eye);
	float coverage = mix(edge, mid, INSTANCE_CUSTOM.w);
	if (coverage < 0.025 || INSTANCE_CUSTOM.z > coverage * 1.16 * thin) {
		VERTEX = vec3(0.0);
	} else {
		float upper = UV.y * UV.y;
		float gust = sin(dot(root.xz, vec2(0.39, 0.23)) - TIME * 1.8)
			+ sin(dot(root.xz, vec2(0.12, -0.34)) - TIME * 1.14 + UV2.x) * 0.45;
		vec3 flex = transpose(mat3(MODEL_MATRIX)) * vec3(0.052, 0.0, 0.028);
		VERTEX += flex * gust * upper;
		VERTEX.y *= (0.65 + coverage * 0.35) * height;
	}
	dryness = smoothstep(0.25, 0.91,
		dot(vec3(INSTANCE_CUSTOM.x, INSTANCE_CUSTOM.y, UV2.x), vec3(0.43, 0.26, 0.31)));
	dryness *= dryness;
	stem = UV2.x;
}

void fragment() {
	float t = UV.y;
	vec3 upright = mat3(VIEW_MATRIX) * vec3(0.0, 1.0, 0.0);
	vec3 blade_normal = normalize(NORMAL);
	blade_normal *= mix(-1.0, 1.0, step(0.0, dot(blade_normal, upright)));
	NORMAL = normalize(mix(blade_normal, upright, 0.46));
	float grain = mix(0.78, 1.18, texture(blade_texture, vec2(UV.x, 1.0 - t)).r);
	vec3 color = mix(root_tone, mix(green_tone, dry_tone, dryness), smoothstep(0.06, 0.70, t));
	float midrib = 1.0 - smoothstep(0.03, 0.18, abs(UV.x - 0.5));
	ALBEDO = color * grain * (0.91 + 0.14 * stem + 0.09 * midrib);
	AO = mix(0.51, 1.0, smoothstep(0.0, 0.44, t));
	AO_LIGHT_AFFECT = 0.57;
	BACKLIGHT = ALBEDO * (0.21 * t);
	ROUGHNESS = 0.94;
	SPECULAR = 0.0;
}
