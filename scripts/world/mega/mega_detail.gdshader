shader_type spatial;

// Every small thing on the Mega Map (lamp posts, traffic lights, signs, benches, bins, parked
// cars, guardrails, poles, fence posts, the gas station's fittings) in one material without
// a texture. What a face is comes with its corners:
// COLOR: its colour. UV2.x: its style (below). UV2.y and UV: what that style needs.

const float PAINT = 0.0; // matt
const float GLOSS = 1.0; // a car's paint
const float GLASS = 2.0;
const float LAMP = 3.0; // glows when it is dark
const float SIGNAL = 4.0; // one lamp of a traffic light. UV2.y: 0 to 2 are red, amber and green for the avenue, 3 to 5 for the street. UV.x: seconds its crossing runs ahead. COLOR.rg: where on the lens
const float SIGN = 5.0; // a sign's face. UV: across and up it, 0 to 1. UV2.y: 0 stop, 1 arrows to the right, 2 parking, 3 a plain board
const float WHEEL = 6.0; // UV: from the hub, 1 at the tread

uniform float night = 0.0; // 0 by day, 1 at night

// One letter of a font three dots wide and five high: `dots` holds its rows from the top.
float letter(int dots, vec2 at) {
	if (at.x < 0.0 || at.x >= 1.0 || at.y < 0.0 || at.y >= 1.0) {
		return 0.0;
	}
	int column = int(at.x * 3.0);
	int row = int((1.0 - at.y) * 5.0);
	return float((dots >> (14 - row * 3 - column)) & 1);
}

void fragment() {
	float style = floor(UV2.x + 0.5);
	float which = floor(UV2.y + 0.5);
	vec3 colour = COLOR.rgb;
	float rough = 0.82;
	float metal = 0.0;
	vec3 glow = vec3(0.0);
	if (style == GLOSS) {
		rough = 0.32;
		metal = 0.1;
	} else if (style == GLASS) {
		rough = 0.1;
		metal = 0.7;
	} else if (style == LAMP) {
		glow = colour * night * 3.0;
		colour *= 0.6;
	} else if (style == SIGNAL) {
		float street = step(2.5, which);
		float lamp = which - street * 3.0;
		// Forty seconds round: green for 16, amber for 3, red while the other way has its turn.
		float clock = mod(TIME + UV.x + street * 20.0, 40.0);
		float lit = lamp > 1.5 ? step(clock, 16.0) : (lamp > 0.5 ? step(16.0, clock) * step(clock, 19.0) : step(19.0, clock));
		vec3 hue = lamp > 1.5 ? vec3(0.03, 1.0, 0.22) : (lamp > 0.5 ? vec3(1.0, 0.55, 0.02) : vec3(1.0, 0.06, 0.03));
		float lens = 1.0 - smoothstep(0.8, 0.95, length(COLOR.rg * 2.0 - 1.0));
		colour = mix(vec3(0.012), hue * 0.07, lens);
		glow = hue * lit * lens * 1.8;
		rough = 0.4;
	} else if (style == SIGN) {
		vec2 at = UV;
		vec3 white = vec3(0.6);
		if (which < 0.5) {
			// Stop: white letters and a white edge on red.
			vec2 middle = abs(at - 0.5) * 2.0;
			float rim = max(max(middle.x, middle.y), (middle.x + middle.y) * 0.7071);
			float mark = step(0.86, rim) * step(rim, 0.95);
			vec2 word = (at - vec2(0.14, 0.36)) / vec2(0.72, 0.28);
			float place = floor(word.x * 4.0);
			int dots = place < 0.5 ? 31183 : (place < 1.5 ? 29842 : (place < 2.5 ? 31599 : 31716)); // S, T, O, P
			mark += letter(dots, vec2(fract(word.x * 4.0) * 1.25 - 0.125, word.y)) * step(0.0, word.x) * step(word.x, 1.0);
			colour = mix(vec3(0.42, 0.012, 0.012), white, clamp(mark, 0.0, 1.0));
		} else if (which < 1.5) {
			// A bend: black arrowheads on yellow, pointing the way the road goes.
			float arrows = step(0.5, fract(at.x * 2.0 + abs(at.y - 0.5) * 1.3 + 0.15));
			float edge = step(0.05, at.x) * step(at.x, 0.95) * step(0.07, at.y) * step(at.y, 0.93);
			colour = mix(vec3(0.015), vec3(0.6, 0.42, 0.02), arrows * edge);
		} else if (which < 2.5) {
			float mark = letter(31716, (at - vec2(0.31, 0.2)) / vec2(0.38, 0.6));
			colour = mix(vec3(0.02, 0.07, 0.3), white, mark);
		}
		rough = 0.55;
	} else if (style == WHEEL) {
		float from = length(UV);
		float rim = 1.0 - smoothstep(0.6, 0.66, from);
		float spokes = step(0.3, abs(fract(atan(UV.y, UV.x) / 6.2832 * 5.0) - 0.5)) * step(0.2, from);
		colour = mix(vec3(0.012), mix(vec3(0.22, 0.225, 0.23), vec3(0.03), spokes * 0.8), rim);
		rough = mix(0.9, 0.35, rim);
		metal = 0.6 * rim * (1.0 - spokes);
	}
	ALBEDO = colour;
	ROUGHNESS = rough;
	METALLIC = metal;
	SPECULAR = 0.45;
	EMISSION = glow;
}
