shader_type spatial;

// Every hard surface of the Mega Map: roads, dirt tracks, the runway, taxiways, the apron
// and the test area. `kind` picks which. Nothing here is a texture: the grain and every
// painted line are worked out per pixel, and lines too fine to see from where the camera
// is fade out instead of shimmering.
// UV is in metres: x across from the middle, y along. COLOR.a is how much paint there is
// (it goes to nothing where roads run into each other).

uniform int kind = 0; // 0 road, 1 dirt track, 2 runway, 3 taxiway, 4 apron, 5 test area
uniform float half_width = 3.75;
uniform vec2 centre = vec2(0.0); // test area: the middle of the skid pad (x, z)
uniform vec4 strip = vec4(0.0); // test area: the drag strip (x, z, length, width)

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

void vertex() {
	world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	// Far away the land is drawn coarser and would cut through a road lying on it, so a far
	// road is drawn a little nearer than it is. It stays in the same place on the screen.
	vec4 seen = MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	seen.xyz *= 1.0 - smoothstep(120.0, 420.0, length(seen.xyz)) * (kind < 2 ? 0.0035 : 0.0004);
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
	} else {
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
	}
	ALBEDO = colour;
	ROUGHNESS = rough;
	SPECULAR = 0.3;
}
