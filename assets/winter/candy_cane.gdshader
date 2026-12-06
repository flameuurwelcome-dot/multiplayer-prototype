shader_type spatial;

// Red stripes winding round a white stick. UV.x goes round it and UV.y along it, in meters.
void fragment() {
	float wind = UV.y * 3.2 + UV.x;
	float stripe = smoothstep(0.5 - min(fwidth(wind) * 2.0, 0.5), 0.5 + min(fwidth(wind) * 2.0, 0.5), abs(fract(wind) - 0.5) * 2.0);
	ALBEDO = mix(vec3(0.93, 0.93, 0.91), vec3(0.72, 0.03, 0.05), stripe);
	ROUGHNESS = 0.28;
}
