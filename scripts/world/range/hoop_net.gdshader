shader_type spatial;
render_mode cull_disabled;

// A basketball net: diamond-shaped string drawn on a cone.
void fragment() {
	vec2 cell = UV * vec2(18.0, 9.0);
	float string = min(abs(fract(cell.x + cell.y) - 0.5), abs(fract(cell.x - cell.y) - 0.5));
	ALBEDO = vec3(0.93, 0.93, 0.9);
	ROUGHNESS = 0.9;
	ALPHA = 1.0 - smoothstep(0.05, 0.1, string);
	ALPHA_SCISSOR_THRESHOLD = 0.5;
}
