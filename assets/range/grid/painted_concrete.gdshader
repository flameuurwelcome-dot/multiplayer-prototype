shader_type spatial;
render_mode diffuse_burley;

uniform sampler2D painted_concrete : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D concrete_surface : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;

void vertex() {
	vec3 axis = abs(NORMAL);
	vec3 u_axis = vec3(1.0, 0.0, 0.0);
	vec3 v_axis = vec3(0.0, 0.0, 1.0);
	if (axis.x > axis.y && axis.x > axis.z) {
		u_axis = vec3(0.0, 0.0, 1.0);
		v_axis = vec3(0.0, 1.0, 0.0);
	} else if (axis.z > axis.y) {
		v_axis = vec3(0.0, 1.0, 0.0);
	}

	// Measure ramp markings along the ramp's surface and align level faces in world space.
	vec3 position = VERTEX + transpose(mat3(MODEL_MATRIX)) * MODEL_MATRIX[3].xyz;
	UV = vec2(dot(position, u_axis), dot(position, v_axis)) / 16.0;
	TANGENT = normalize(u_axis - NORMAL * dot(u_axis, NORMAL));
	vec3 across = cross(NORMAL, TANGENT);
	BINORMAL = across * (dot(across, v_axis) < 0.0 ? -1.0 : 1.0);
}

void fragment() {
	vec4 surface = texture(concrete_surface, UV);
	ALBEDO = texture(painted_concrete, UV).rgb;
	NORMAL_MAP = surface.rgb;
	ROUGHNESS = surface.a;
	SPECULAR = 0.23;
}
