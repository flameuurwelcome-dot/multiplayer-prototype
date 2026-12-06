shader_type spatial;
render_mode specular_disabled;

// One tier of the decorated tree: a cone one unit tall, scaled to size. Snow lies on the
// upper part of the tier with a ragged lower edge, and the boughs show below it.
varying float rise;
varying vec3 at;

void vertex() {
	rise = VERTEX.y + 0.5;
	at = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float around = atan(at.x - NODE_POSITION_WORLD.x, at.z - NODE_POSITION_WORLD.z);
	float ragged = sin(around * 9.0 + at.y * 2.1) * 0.6 + sin(around * 23.0 - at.y * 5.0) * 0.4;
	float snow = smoothstep(0.26, 0.38, rise + ragged * 0.09);
	float needles = 0.5 + 0.5 * sin(around * 70.0 + sin(at.y * 9.0) * 2.0);
	ALBEDO = mix(mix(vec3(0.014, 0.062, 0.025), vec3(0.026, 0.1, 0.04), needles), vec3(0.86, 0.9, 0.95), snow);
	ROUGHNESS = 0.9;
}
