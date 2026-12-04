shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never;

void fragment() {
	float edge = abs(UV.y - 0.5) * 2.0;
	float halo = 1.0 - smoothstep(0.18, 1.0, edge);
	float core = 1.0 - smoothstep(0.04, 0.42, edge);
	float pulse = pow(0.5 + 0.5 * sin(UV.x * 38.0 - TIME * 8.0), 5.0);
	float energy = 0.30 + 0.45 * pulse;
	ALBEDO = mix(vec3(1.0, 0.48, 0.14), vec3(1.0, 0.88, 0.62), core);
	ALPHA = halo * 0.42 + core * energy;
}
