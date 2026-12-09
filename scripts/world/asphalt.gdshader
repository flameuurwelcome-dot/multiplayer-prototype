shader_type spatial;
render_mode diffuse_burley;

uniform sampler2D aggregate : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D surface_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D wear_map : filter_linear_mipmap, repeat_enable;

varying vec3 world_pos;
varying vec3 world_normal;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = MODEL_NORMAL_MATRIX * NORMAL;
}

void fragment() {
	vec2 position = world_pos.xz;
	vec2 uv = position / 2.2;
	vec4 stone = texture(aggregate, uv);
	vec2 wide_uv = vec2(position.x + 0.32 * position.y, position.y - 0.21 * position.x) / 31.0;
	float wear = smoothstep(0.24, 0.57, texture(wear_map, wide_uv).r);
	ALBEDO = stone.rgb * mix(vec3(0.61, 0.66, 0.73), vec3(1.06, 1.04, 1.00), wear);
	ROUGHNESS = clamp(mix(0.49, 0.96, stone.a) + (wear - 0.5) * 0.14, 0.54, 0.96);
	SPECULAR = 0.34;
	float detail = 1.0 - smoothstep(12.0, 38.0, distance(world_pos, CAMERA_POSITION_WORLD));
	if (detail > 0.0 && world_normal.y > 0.9) {
		vec2 bump = texture(surface_normal, uv).rg * 2.0 - 1.0;
		NORMAL = normalize(mat3(VIEW_MATRIX) * vec3(bump.x * detail, 0.82, -bump.y * detail));
	}
}
