shader_type canvas_item;

void fragment() {
	vec2 p = UV - vec2(0.5);
	p.x *= 2.4;
	vec3 ink = vec3(0.09, 0.13, 0.105);
	vec3 green = vec3(0.78, 0.94, 0.55);

	// The grid and the two spawn points are a top-down view of the platform.
	vec2 grid = abs(fract(p * 12.0 + 0.5) - 0.5);
	float grid_line = 1.0 - smoothstep(0.006, 0.035, min(grid.x, grid.y));
	ink += vec3(0.13, 0.22, 0.16) * grid_line * (1.0 - smoothstep(0.05, 1.35, length(p)));
	float border = max(abs(p.x) - 0.72, abs(p.y) - 0.288);
	ink = mix(ink, vec3(0.18, 0.28, 0.19), 0.57 * (1.0 - smoothstep(-0.004, 0.003, border)));
	ink = mix(ink, vec3(0.48, 0.64, 0.42), 1.0 - smoothstep(0.001, 0.008, abs(border)));

	float point = length(vec2(abs(p.x) - 0.432, p.y));
	ink += green * 0.16 * exp(-18.0 * point);
	ink = mix(ink, green, 0.55 * (1.0 - smoothstep(0.001, 0.008, abs(point - 0.067))));
	ink = mix(ink, green, 1.0 - smoothstep(0.02, 0.027, point));

	// Round and outline the preview without clipping the layout around it.
	vec2 edge = abs(p) - vec2(1.16, 0.46);
	float frame = length(max(edge, vec2(0.0))) + min(max(edge.x, edge.y), 0.0) - 0.039;
	ink = mix(ink, vec3(0.19, 0.25, 0.2), smoothstep(-0.007, -0.002, frame));
	COLOR = vec4(ink, 1.0 - smoothstep(-0.003, 0.001, frame));
}
