shader_type spatial;
render_mode blend_add, unshaded, cull_disabled, depth_draw_never, shadows_disabled;

// The afterburner's flame: a tapering tube behind the nozzle; `along` runs from the nozzle
// to its tip. The exhaust leaves faster than sound and at another pressure than the air
// round it, so it squeezes and swells in a row of bright knots (shock diamonds).
uniform float burn = 0.0; // 0 out to 1 full afterburner
uniform float knots = 6.0;

varying float along; // (the tube is 1 long about its middle, its top at the nozzle)

void vertex() {
	along = 0.5 - VERTEX.y;
}

void fragment() {
	float facing = abs(dot(normalize(NORMAL), normalize(VIEW)));
	float core = pow(facing, 1.6);
	float flicker = 0.9 + 0.1 * sin(TIME * 61.0 + along * 14.0) * sin(TIME * 37.0);
	float diamond = pow(abs(sin(along * knots * PI + 0.4)), 5.0) * (1.0 - along) * (1.0 - along);
	float fade = pow(1.0 - along, 2.2) * smoothstep(0.0, 0.03, along);
	vec3 hot = mix(vec3(1.0, 0.42, 0.12), vec3(1.0, 0.8, 0.55), core * (1.0 - along));
	vec3 edge = vec3(0.35, 0.3, 1.0) * (1.0 - core) * (1.0 - along) * 0.6;
	ALBEDO = (hot * (fade * (0.25 + 0.75 * core) + diamond * 1.3) + edge * fade) * burn * flicker * 0.85;
}
