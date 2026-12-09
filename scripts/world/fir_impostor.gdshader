shader_type spatial;
render_mode skip_vertex_transform, cull_disabled, diffuse_lambert, specular_disabled;

uniform sampler2D atlas : source_color, filter_linear_mipmap, repeat_disable;
uniform float center_height;
uniform float snow = 0.0; // winter.gd turns this up
varying flat vec2 tile;

void vertex() {
	vec3 center = (MODEL_MATRIX * vec4(0.0, center_height, 0.0, 1.0)).xyz;
	vec3 facing = normalize(CAMERA_POSITION_WORLD - center + vec3(0.0, 0.0, 0.0001));
	vec3 right = normalize(cross(vec3(0.0, 1.0, 0.0), facing));
	vec3 up = cross(facing, right);
	float scale = length(MODEL_MATRIX[0].xyz);
	vec3 horizontal = vec3(facing.x, 0.0, facing.z);
	float local_x = dot(horizontal, MODEL_MATRIX[0].xyz);
	float local_z = dot(horizontal, MODEL_MATRIX[2].xyz);
	float azimuth = atan(local_x, local_z);
	tile = vec2(mod(floor(azimuth * (2.0 / PI) + 0.5), 4.0), step(0.55, facing.y));
	vec3 point = center + (right * VERTEX.x + up * (VERTEX.y - center_height)) * scale;
	VERTEX = (VIEW_MATRIX * vec4(point, 1.0)).xyz;
	NORMAL = mat3(VIEW_MATRIX) * vec3(0.0, 1.0, 0.0);
}

void fragment() {
	vec4 conifer = texture(atlas, (tile + clamp(UV, vec2(0.008), vec2(0.992))) * vec2(0.25, 0.5));
	ALBEDO = mix(conifer.rgb * COLOR.rgb, vec3(0.84, 0.88, 0.93), snow * clamp(0.2 + conifer.g * 2.4, 0.0, 0.8));
	ALPHA = conifer.a;
	ALPHA_SCISSOR_THRESHOLD = 0.39;
	ROUGHNESS = 0.96;
	SPECULAR = 0.0;
}
