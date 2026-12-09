shader_type spatial;
render_mode shadows_disabled;

// Fairy lights: every bulb in the string has its own colour and twinkles at its own pace.
varying float glow;

void vertex() {
	float id = float(INSTANCE_ID);
	glow = 0.72 + 0.28 * sin(TIME * (1.6 + fract(id * 0.618) * 2.2) + id * 2.4);
}

void fragment() {
	ALBEDO = vec3(0.0);
	EMISSION = COLOR.rgb * glow * 1.5;
}
