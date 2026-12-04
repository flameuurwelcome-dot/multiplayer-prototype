shader_type canvas_item;

void fragment() {
	vec2 p = UV - vec2(0.5);
	p.x *= 2.4;
	vec3 ink = vec3(0.10, 0.12, 0.15);
	vec3 amber = vec3(0.99, 0.73, 0.38);

	// The grid and the two spawn points are a top-down view of the platform.
	vec2 grid = abs(fract(p * 12.0 + 0.5) - 0.5);
	float grid_line = 1.0 - smoothstep(0.006, 0.035, min(grid.x, grid.y));
	ink += vec3(0.21, 0.25, 0.32) * grid_line * (1.0 - smoothstep(0.05, 1.35, length(p)));
	float border = max(abs(p.x) - 0.72, abs(p.y) - 0.288);
	ink = mix(ink, vec3(0.18, 0.21, 0.26), 0.57 * (1.0 - smoothstep(-0.004, 0.003, border)));
	ink = mix(ink, vec3(0.55, 0.46, 0.32), 1.0 - smoothstep(0.001, 0.008, abs(border)));

	float point = length(vec2(abs(p.x) - 0.432, p.y));
	ink += amber * 0.16 * exp(-18.0 * point);
	ink = mix(ink, amber, 0.55 * (1.0 - smoothstep(0.001, 0.008, abs(point - 0.067))));
	ink = mix(ink, amber, 1.0 - smoothstep(0.02, 0.027, point));

	// Round and outline the preview without clipping the layout around it.
	vec2 edge = abs(p) - vec2(1.16, 0.46);
	float frame = length(max(edge, vec2(0.0))) + min(max(edge.x, edge.y), 0.0) - 0.039;
	ink = mix(ink, vec3(0.27, 0.30, 0.36), smoothstep(-0.007, -0.002, frame));
	COLOR = vec4(ink, 1.0 - smoothstep(-0.003, 0.001, frame));
}
