shader_type spatial;

// A basketball: orange pebbled rubber with black seams.
varying vec3 at;

void vertex() {
	at = normalize(VERTEX);
}

void fragment() {
	vec3 p = normalize(at);
	// Two great circles and the two curved side seams.
	float seam = min(min(abs(p.y), abs(p.x)), abs(abs(p.x) - (0.58 + 0.3 * p.y * p.y)));
	float rubber = smoothstep(0.012, 0.024, seam);
	float pebbles = sin(p.x * 260.0) * sin(p.y * 260.0) * sin(p.z * 260.0);
	ALBEDO = mix(vec3(0.02), vec3(0.82, 0.3, 0.06) * (0.93 + 0.07 * pebbles), rubber);
	ROUGHNESS = mix(0.5, 0.82, rubber);
}
