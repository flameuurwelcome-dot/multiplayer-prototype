shader_type spatial;
render_mode skip_vertex_transform, cull_disabled, diffuse_lambert, specular_disabled;

uniform sampler2D clumps : source_color, filter_linear_mipmap, repeat_disable;
uniform bool billboard = false;
varying flat vec2 tiles;

void vertex() {
	vec3 root = MODEL_MATRIX[3].xyz;
	float upper = 1.0 - UV.y;
	float gust = sin(dot(root.xz, vec2(0.118, 0.168)) - TIME * 1.53);
	vec3 position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	if (billboard) {
		vec2 facing = normalize(CAMERA_POSITION_WORLD.xz - root.xz + vec2(0.0, 0.0001));
		vec3 right = vec3(facing.y, 0.0, -facing.x);
		position = root + right * VERTEX.x * length(MODEL_MATRIX[0].xyz)
			+ VERTEX.y * MODEL_MATRIX[1].xyz + VERTEX.y * vec3(facing.x, 0.0, facing.y) * 0.31;
	}
	position.xz += vec2(0.085, 0.055) * gust * upper * upper;
	VERTEX = (VIEW_MATRIX * vec4(position, 1.0)).xyz;
	NORMAL = mat3(VIEW_MATRIX) * vec3(0.0, 1.0, 0.0);
	float choice = mod(floor(COLOR.a * 4.0) + UV2.x, 4.0);
	tiles = vec2(mod(choice, 2.0), floor(choice * 0.5));
}

void fragment() {
	vec2 coord = (UV + tiles) * 0.5;
	vec4 leaf = texture(clumps, coord);
	if (leaf.a < (billboard ? 0.28 : 0.39)) {
		discard;
	}
	float upper = 1.0 - UV.y;
	NORMAL = mat3(VIEW_MATRIX) * vec3(0.0, 1.0, 0.0);
	ALBEDO = leaf.rgb * COLOR.rgb * mix(0.66, 1.44, upper);
	ROUGHNESS = 0.96;
	SPECULAR = 0.0;
}
