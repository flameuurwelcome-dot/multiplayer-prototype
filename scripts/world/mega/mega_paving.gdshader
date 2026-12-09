shader_type spatial;

// Every hard surface of the Mega Map: roads, dirt tracks, the runway, taxiways, the apron,
// the test area, and the city's streets and sidewalks. `kind` picks which. Nothing here is a texture: the grain and every
// painted line are worked out per pixel, and lines too fine to see from where the camera
// is fade out instead of shimmering.
// UV is in metres: x across from the middle, y along. COLOR.a is how much paint there is
// (it goes to nothing where roads run into each other).

uniform int kind = 0; // 0 road, 1 dirt track, 2 runway, 3 taxiway, 4 apron, 5 test area, 6 city streets, 7 city sidewalks
uniform float half_width = 3.75;
uniform vec2 centre = vec2(0.0); // test area: the middle of the skid pad (x, z)
uniform vec4 strip = vec4(0.0); // test area: the drag strip (x, z, length, width)
// City streets: where the first avenue and the first street are (x, z) and how far apart they
// come (x, z); the number of the last avenue and street; half their widths from kerb to kerb.
uniform vec4 town = vec4(0.0, 0.0, 200.0, 100.0);
uniform vec2 town_last = vec2(7.0, 16.0);
uniform vec2 town_half = vec2(8.0, 5.5);
uniform float night = 0.0; // 0 by day, 1 at night: then the city's lamps light its ground

varying vec3 world;

float hash(vec2 p) {
	p = fract(p * vec2(0.1031, 0.1030));
	p += dot(p, p.yx + 33.33);
	return fract((p.x + p.y) * p.x);
}

float grain(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x), mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x), f.y);
}

// A painted band `width` wide whose middle is `from` away.
float band(float from, float width) {
	float pixel = fwidth(from);
	float wide = max(width, pixel);
	return (1.0 - smoothstep(wide * 0.5, wide * 0.5 + pixel, abs(from))) * clamp(width / pixel, 0.0, 1.0);
}

// A box: 1 inside `low`..`high`.
float box(vec2 at, vec2 low, vec2 high) {
	vec2 pixel = fwidth(at);
	vec2 inside = smoothstep(low - pixel, low, at) * (1.0 - smoothstep(high, high + pixel, at));
	return inside.x * inside.y;
}

float grid(vec2 at, float every, float width) {
	vec2 pixel = fwidth(at);
	vec2 near = abs(fract(at / every - 0.5) - 0.5) * every;
	vec2 wide = max(vec2(width), pixel);
	vec2 drawn = (1.0 - smoothstep(wide * 0.5, wide * 0.5 + pixel, near)) * clamp(width / pixel, 0.0, 1.0);
	drawn *= 1.0 - smoothstep(every * 0.15, every * 0.5, pixel);
	return max(drawn.x, drawn.y);
}

// The light the city's street lamps throw on the ground at a spot, by the rule that
// mega_details.gd stands them by: along an avenue a pair facing each other every 50 m, along
// a street one every 50 m, from side to side. No light is a real light here: this is all of it.
float lamp_light(vec2 at) {
	vec2 from = at - town.xy;
	vec2 nearest = clamp(floor(from / town.zw + 0.5), vec2(0.0), town_last);
	vec2 off = from - nearest * town.zw;
	// Avenues: 6.55 m either side of the middle and 8.3 m up, 25 m and 75 m along each block.
	float pair = clamp(floor((from.y - 25.0) / 50.0 + 0.5), 0.0, town_last.y * 2.0 - 1.0);
	vec2 to = vec2(abs(off.x) - 6.55, from.y - 25.0 - pair * 50.0);
	float light = pow(1.0 + dot(to, to) / (8.3 * 8.3), -1.5);
	// Streets: 4.65 m from the middle and 6.7 m up; on the north side 50 m and 150 m from an
	// avenue, on the south side 100 m from it.
	float number = clamp(floor(from.x / 50.0 + 0.5), 0.0, town_last.x * 4.0);
	float place = mod(number, 4.0);
	to = vec2(from.x - number * 50.0, off.y - (abs(place - 2.0) < 0.5 ? 4.65 : -4.65));
	light += pow(1.0 + dot(to, to) / (6.7 * 6.7), -1.5) * step(0.5, place);
	return light;
}

void vertex() {
	world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	// Far away the land is drawn coarser and would cut through a road lying on it, so a far
	// road is drawn a little nearer than it is. It stays in the same place on the screen.
	vec4 seen = MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	// (Not in the city: its ground is level, and its streets must stay under its sidewalks.)
	seen.xyz *= 1.0 - smoothstep(120.0, 420.0, length(seen.xyz)) * (kind < 2 ? 0.0035 : (kind < 6 ? 0.0004 : 0.0));
	POSITION = PROJECTION_MATRIX * seen;
}

void fragment() {
	vec2 at = world.xz;
	float across = UV.x;
	float along = UV.y;
	float speck = grain(at * 9.0) * 0.6 + grain(at * 1.3) * 0.4;
	float blotch = grain(at * 0.07);
	vec3 white = vec3(0.78);
	vec3 yellow = vec3(0.78, 0.52, 0.04);
	vec3 colour;
	float rough = 0.9;
	float paint = COLOR.a;
	if (kind == 0) {
		colour = vec3(0.045, 0.046, 0.05) * (0.8 + 0.3 * speck + 0.2 * blotch);
		// Wear where the tyres run.
		colour *= 1.0 - 0.12 * (band(abs(across) - 1.9, 1.4));
		float side = abs(across) - half_width;
		if (side > 0.0) {
			colour = mix(vec3(0.15, 0.135, 0.115), vec3(0.2, 0.185, 0.16), speck); // gravel shoulder
			rough = 1.0;
		}
		float dash = step(fract(along / 12.0), 0.25);
		float lines = band(across, 0.12) * dash + band(side + 0.3, 0.12);
		colour = mix(colour, mix(white, yellow, band(across, 0.5)), lines * paint * (0.75 + 0.25 * speck));
	} else if (kind == 1) {
		colour = mix(vec3(0.13, 0.095, 0.06), vec3(0.2, 0.15, 0.1), speck * 0.7 + blotch * 0.3);
		colour *= 1.0 - 0.25 * band(abs(across) - 0.85, 0.5); // ruts
		colour = mix(colour, vec3(0.1, 0.13, 0.05), smoothstep(half_width - 0.5, half_width + 0.6, abs(across)) * 0.7);
		rough = 1.0;
	} else if (kind == 2) {
		colour = vec3(0.05, 0.051, 0.055) * (0.8 + 0.3 * speck + 0.25 * blotch);
		colour *= 1.0 - 0.3 * band(across, 9.0) * (1.0 - smoothstep(300.0, 700.0, half_width - abs(along))); // rubber where wheels land
		float end = half_width - abs(along); // metres in from the nearer end
		float lines = band(across, 0.9) * step(fract(along / 50.0), 0.6) * step(72.0, end);
		lines += band(abs(across) - 21.0, 0.9);
		// Threshold: twelve bars across each end.
		float bars = step(fract((across + 22.5) / 3.6 - 0.25), 0.5) * step(abs(across), 19.8);
		lines += bars * box(vec2(end, 0.0), vec2(6.0, -1.0), vec2(36.0, 1.0));
		// Aiming point and touchdown bars.
		lines += box(vec2(end, abs(across)), vec2(400.0, 5.0), vec2(445.0, 11.0));
		for (int zone = 0; zone < 4; zone++) {
			float from = 150.0 + float(zone) * 150.0 + (zone >= 2 ? 150.0 : 0.0);
			lines += box(vec2(end, abs(across)), vec2(from, 4.5), vec2(from + 22.5, 6.3 + (zone < 2 ? 5.4 : 1.8)))
				* step(fract((abs(across) - 4.5) / 3.6), 0.5);
		}
		colour = mix(colour, white, clamp(lines, 0.0, 1.0) * (0.8 + 0.2 * speck));
	} else if (kind == 3) {
		colour = vec3(0.07, 0.071, 0.075) * (0.8 + 0.3 * speck + 0.2 * blotch);
		colour = mix(colour, yellow, band(across, 0.15) * paint);
	} else if (kind == 4) {
		colour = vec3(0.2, 0.2, 0.195) * (0.85 + 0.2 * speck + 0.15 * blotch);
		colour *= 1.0 - 0.45 * grid(at, 7.5, 0.04); // joints between the slabs
	} else if (kind == 5) {
		colour = vec3(0.145, 0.15, 0.16) * (0.92 + 0.12 * speck);
		colour = mix(colour, vec3(0.10, 0.105, 0.115), grid(at, 1.0, 0.02));
		colour = mix(colour, vec3(0.27, 0.275, 0.29), grid(at, 10.0, 0.06));
		colour = mix(colour, vec3(0.52, 0.53, 0.55), grid(at, 100.0, 0.2));
		// Skid pad: circles 30, 60 and 100 m out.
		float away = length(at - centre);
		float rings = band(away - 30.0, 0.3) + band(away - 60.0, 0.3) + band(away - 100.0, 0.3);
		colour = mix(colour, vec3(0.89, 0.52, 0.04), clamp(rings, 0.0, 1.0));
		// Drag strip: dark asphalt, two lanes, a line across every 100 m.
		vec2 run = at - strip.xy;
		float on_strip = box(run, vec2(0.0, -strip.w * 0.5), vec2(strip.z, strip.w * 0.5));
		vec3 tarmac = vec3(0.05, 0.051, 0.055) * (0.8 + 0.3 * speck);
		float marks = band(run.y, 0.15) + band(abs(run.y) - (strip.w * 0.5 - 0.3), 0.15);
		marks += band(fract(run.x / 100.0 + 0.5) * 100.0 - 50.0, 0.4) * 0.6;
		marks += band(run.x - 1.0, 0.6) + band(run.x - 402.336, 0.6) + band(run.x - 1000.0, 0.6);
		colour = mix(colour, mix(tarmac, white, clamp(marks, 0.0, 1.0)), on_strip);
	} else if (kind == 6) {
		colour = vec3(0.05, 0.051, 0.056) * (0.8 + 0.3 * speck + 0.25 * blotch);
		// Which avenue and which street this pixel is nearest, and how far from their middles.
		vec2 from = at - town.xy;
		vec2 nearest = clamp(floor(from / town.zw + 0.5), vec2(0.0), town_last);
		vec2 off = from - nearest * town.zw;
		vec2 past = abs(off) - town_half; // metres beyond the avenue's kerb line (x) and the street's (y)
		// Each kind of marking is worked out for every pixel and then the right one is picked: a
		// pixel's width (fwidth) means nothing inside an "if" that its neighbours do not take, and
		// that drew dotted lines where one kind of marking met the next.
		// An avenue between crossings: a double line down the middle, two lanes each way.
		float avenue_gold = band(abs(off.x) - 0.2, 0.12);
		float avenue_lines = avenue_gold + band(abs(off.x) - 3.7, 0.12) * step(fract(at.y / 9.0), 0.33) + band(abs(off.x) - 7.25, 0.12);
		float avenue_worn = band(abs(off.x) - 1.95, 1.3) + band(abs(off.x) - 5.45, 1.3);
		// A street: a lane each way, and a row of parking places along each kerb.
		float street_gold = band(off.y, 0.12) * step(fract(at.x / 9.0), 0.33);
		float street_lines = street_gold + band(abs(off.y) - 3.3, 0.1) + band(fract(at.x / 6.0 + 0.5) * 6.0 - 3.0, 0.1) * step(3.3, abs(off.y));
		float street_worn = band(abs(off.y) - 1.7, 1.3);
		// At a crossing: where people cross, and where the traffic stops.
		float avenue_stop = box(vec2(past.y, abs(off.x)), vec2(0.6, -1.0), vec2(3.6, town_half.x - 0.4)) * step(fract(off.x / 1.2 + 0.25), 0.5)
				+ band(past.y - 4.6, 0.4);
		float street_stop = box(vec2(past.x, abs(off.y)), vec2(0.6, -1.0), vec2(3.6, town_half.y - 0.4)) * step(fract(off.y / 1.2 + 0.25), 0.5)
				+ band(past.x - 4.6, 0.4);
		float on_avenue = step(past.x, 0.0) * step(5.2, past.y);
		float on_street = step(past.y, 0.0) * step(5.2, past.x);
		float by_avenue = step(past.x, 0.0) * step(0.0, past.y) * (1.0 - on_avenue);
		float by_street = step(past.y, 0.0) * step(0.0, past.x) * (1.0 - on_street);
		float gold = avenue_gold * on_avenue + street_gold * on_street;
		float lines = avenue_lines * on_avenue + street_lines * on_street + avenue_stop * by_avenue + street_stop * by_street;
		colour *= 1.0 - 0.1 * (avenue_worn * on_avenue + street_worn * on_street);
		// A manhole cover here and there.
		vec2 plot = floor(at / 23.0);
		vec2 lid = (plot + 0.25 + 0.5 * vec2(hash(plot), hash(plot + 7.7))) * 23.0;
		colour = mix(colour, vec3(0.028, 0.028, 0.03), (1.0 - smoothstep(0.38, 0.42, length(at - lid))) * step(0.55, hash(plot + 3.1)));
		colour = mix(colour, mix(white, yellow, clamp(gold, 0.0, 1.0)), clamp(lines, 0.0, 1.0) * (0.72 + 0.28 * speck));
	} else {
		// What the city walks on, told apart by COLOR.r: sidewalk, square, lawn, parking lot.
		if (COLOR.r > 0.9) {
			colour = vec3(0.185, 0.182, 0.172) * (0.86 + 0.16 * speck) * (0.93 + 0.14 * hash(floor(at / 1.5)));
			colour *= 1.0 - 0.4 * grid(at, 1.5, 0.03);
		} else if (COLOR.r > 0.6) {
			colour = vec3(0.235, 0.22, 0.195) * (0.88 + 0.14 * speck) * (0.92 + 0.16 * hash(floor(at / 3.0)));
			colour *= 1.0 - 0.4 * grid(at, 3.0, 0.04);
		} else if (COLOR.r > 0.3) {
			colour = mix(vec3(0.05, 0.13, 0.03), vec3(0.075, 0.17, 0.04), step(0.5, fract(UV.x / 12.0))) * (0.85 + 0.3 * speck);
			rough = 1.0;
		} else {
			// Rows of parking places 2.5 by 5 m: one against the sidewalk at each end, pairs back to
			// back between them with a 6 m aisle, and a lane left clear from each gate. mega_details.gd
			// parks its cars by the same rule.
			colour = vec3(0.058, 0.059, 0.064) * (0.8 + 0.3 * speck + 0.25 * blotch);
			float row = fract((UV.y + 2.0) / 16.0) * 16.0;
			float kept = step(3.75, abs(UV.x - 46.25)) * step(5.0, abs(UV.x - 137.5)) * step(UV.y, 83.05);
			float marks = (band(fract(UV.x / 2.5 + 0.5) * 2.5 - 1.25, 0.1) * step(row, 10.0) + band(row - 5.0, 0.1)) * kept;
			colour = mix(colour, white, clamp(marks, 0.0, 1.0) * COLOR.g * (0.7 + 0.3 * speck));
		}
	}
	ALBEDO = colour;
	ROUGHNESS = rough;
	SPECULAR = 0.3;
	if (kind >= 6) {
		float light = lamp_light(at) * 2.2;
		if (kind == 7 && COLOR.r < 0.3) {
			// A parking lot's six masts, each with two lamps 10.7 m up.
			vec2 mast = vec2(30.0 + 62.5 * clamp(floor((UV.x - 30.0) / 62.5 + 0.5), 0.0, 2.0), 19.0 + 48.0 * clamp(floor((UV.y - 19.0) / 48.0 + 0.5), 0.0, 1.0));
			light += 1.7 * pow(1.0 + dot(UV - mast, UV - mast) / (10.7 * 10.7), -1.5);
		}
		EMISSION = colour * vec3(1.0, 0.8, 0.52) * light * night * 0.7;
	}
}
