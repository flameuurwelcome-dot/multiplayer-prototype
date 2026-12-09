shader_type spatial;

uniform vec3 baked_sky = vec3(0.0);
// The flat map's ground: a grey slab with a grid on it, a line every metre, every 10 m,
// every 100 m and (yellow) every kilometre. Each pixel works out which point of the ground
// it is looking at from the camera alone, not from the sheet it is drawn on, so the sheet
// can follow the camera while the lines stay where they are in the world. Lines too fine
// to see from where the camera is fade out instead of shimmering.

float lines(vec2 at, float every, float width) {
	vec2 pixel = fwidth(at);
	vec2 near = abs(fract(at / every - 0.5) - 0.5) * every; // metres to the nearest line
	vec2 wide = max(vec2(width), pixel);
	vec2 drawn = (1.0 - smoothstep(wide * 0.5, wide * 0.5 + pixel, near)) * clamp(width / pixel, 0.0, 1.0);
	drawn *= 1.0 - smoothstep(every * 0.15, every * 0.5, pixel);
	return max(drawn.x, drawn.y);
}

void fragment() {
	// Where the line of sight through this pixel meets the ground (y = 0).
	vec2 screen = FRAGCOORD.xy / VIEWPORT_SIZE * 2.0 - 1.0;
	vec4 through = INV_PROJECTION_MATRIX * vec4(screen, 1.0, 1.0);
	vec3 sight = mat3(INV_VIEW_MATRIX) * (through.xyz / through.w);
	vec3 eye = INV_VIEW_MATRIX[3].xyz;
	vec2 at = eye.xz - sight.xz * (eye.y / min(sight.y, -0.000001));

	// (Colours here are linear light, not what a colour picker shows.)
	vec3 colour = vec3(0.145, 0.15, 0.16);
	colour = mix(colour, vec3(0.10, 0.105, 0.115), lines(at, 1.0, 0.02));
	colour = mix(colour, vec3(0.27, 0.275, 0.29), lines(at, 10.0, 0.06));
	colour = mix(colour, vec3(0.52, 0.53, 0.55), lines(at, 100.0, 0.2));
	colour = mix(colour, vec3(0.89, 0.52, 0.04), lines(at, 1000.0, 0.6));
	ALBEDO = colour;
	EMISSION = colour * baked_sky;
	ROUGHNESS = 0.92;
}
