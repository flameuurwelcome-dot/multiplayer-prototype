shader_type canvas_item;

// The view through a rifle scope: a round picture with a fine cross, thick posts toward
// the rim, and black everywhere else.

uniform float aspect = 1.7778;

void fragment() {
	vec2 p = (UV - 0.5) * vec2(aspect, 1.0);
	float r = length(p);
	float outside = smoothstep(0.462, 0.472, r);
	vec2 a = abs(p);
	float fine = max(1.0 - smoothstep(0.0006, 0.0016, a.x), 1.0 - smoothstep(0.0006, 0.0016, a.y));
	float posts = max((1.0 - smoothstep(0.0032, 0.0044, a.x)) * step(0.13, a.y),
			(1.0 - smoothstep(0.0032, 0.0044, a.y)) * step(0.13, a.x));
	float shade = smoothstep(0.34, 0.47, r) * 0.6; // the tube darkens the rim
	float rim = smoothstep(0.452, 0.462, r) * 0.85;
	COLOR = vec4(0.0, 0.0, 0.0, max(max(outside, max(fine, posts)), max(shade, rim)));
}
