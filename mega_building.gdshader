shader_type spatial;

// Every wall and roof of the Mega Map's city, in one material. Nothing here is a texture:
// windows, shop fronts and roofs are worked out per pixel from where the pixel is on its
// wall, and windows too small to see from where the camera is blend into the wall's average
// colour instead of shimmering. At night some of the windows are lit.
//
// UV: x is metres along the wall from its left end, y metres above the street.
// UV2: x is the style (below), y the wall's whole length, so that its windows divide it evenly.
// COLOR: rgb the wall's colour (the glass's on a glass tower), a a number of the building's own.

const float GLASS = 0.0; // a curtain wall: glass from floor to floor
const float MASONRY = 1.0; // a wall with a window in each bay
const float RIBBON = 2.0; // concrete with bands of window
const float SHED = 3.0; // a warehouse: ribbed metal, a few high windows, big doors
const float FLATS = 4.0; // housing: smaller windows, closer floors
const float ROOF = 5.0;
const float PLAIN = 6.0;
const float CIVIC = 7.0; // a public building: masonry with tall windows and no shops

const float GROUND = 4.6; // the height of the ground floor, with its shop fronts
const float STOREY = 3.6;

uniform float night = 0.0; // 0 by day, 1 at night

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

// 1 inside low..high, with edges a pixel soft. `at` and the bounds are in the same units.
float pane(vec2 at, vec2 low, vec2 high) {
	vec2 pixel = fwidth(at) + 1e-5;
	vec2 inside = smoothstep(low - pixel * 0.5, low + pixel * 0.5, at) * (1.0 - smoothstep(high - pixel * 0.5, high + pixel * 0.5, at));
	return inside.x * inside.y;
}

void fragment() {
	float style = floor(UV2.x + 0.5);
	float own = COLOR.a;
	vec3 wall = COLOR.rgb;
	vec3 colour = wall;
	float rough = 0.86;
	float metal = 0.0;
	vec3 glow = vec3(0.0);
	if (style == ROOF) {
		// Gravel and felt, with a darker patch here and there.
		float speck = grain(UV * 5.0) * 0.5 + grain(UV * 0.6) * 0.5;
		float patch = step(0.82, hash(floor(UV / 7.0) + own * 37.0));
		colour = wall * (0.82 + 0.3 * speck) * (1.0 - 0.25 * patch);
		rough = 0.95;
	} else if (style == PLAIN) {
		colour = wall * (0.92 + 0.14 * grain(UV * 1.7));
	} else {
		float height = UV.y;
		float span = max(UV2.y, 1.0);
		// How wide a bay is and how tall a floor, then where in its bay and floor this pixel is.
		float bay = style == GLASS ? 1.6 : (style == MASONRY ? 3.1 : (style == RIBBON ? 1.5 : (style == SHED ? 5.0 : (style == CIVIC ? 3.8 : 3.3))));
		float bays = max(floor(span / bay + 0.5), 1.0);
		float across = UV.x / span * bays;
		float up = (height - GROUND) / STOREY;
		vec2 cell = vec2(fract(across), fract(up));
		vec2 which = vec2(floor(across), floor(up));
		// How much of the pattern a pixel covers: past about one bay a pixel, only the average is left.
		float coarse = max(fwidth(across), fwidth(up));
		float fine = 1.0 - smoothstep(0.35, 0.9, coarse);
		float speck = grain(vec2(UV.x, height) * 3.0);
		vec3 glass = vec3(0.045, 0.06, 0.075);
		float window = 0.0; // how much of this pixel is glass
		float share = 0.0; // and how much of the whole wall is
		float lit_share = 0.22; // the share of windows lit at night
		vec3 lamp = vec3(1.0, 0.78, 0.5);
		if (style == GLASS) {
			glass = wall;
			// Mullions between the panes, and a band of darker glass over each floor's edge.
			float mullion = 1.0 - pane(cell, vec2(0.04, -1.0), vec2(0.96, 2.0));
			float band = 1.0 - pane(cell, vec2(-1.0, 0.24), vec2(2.0, 2.0));
			vec3 frame = mix(vec3(0.1, 0.105, 0.11), vec3(0.42, 0.43, 0.44), step(0.5, fract(own * 7.3)));
			wall = mix(glass * 0.55, frame, mullion * fine);
			window = (1.0 - max(mullion, band)) * fine + 0.7 * (1.0 - fine);
			colour = mix(wall, glass, 1.0 - max(mullion, band) * fine);
			share = 0.7;
			lit_share = 0.2;
			lamp = vec3(0.92, 0.9, 0.82);
		} else if (style == SHED) {
			// Ribbed sheet, a row of small windows under the eaves, a roller door now and then.
			colour = wall * (0.9 + 0.1 * speck) * (1.0 - 0.1 * fine * step(0.5, fract(UV.x / 0.35)));
			window = pane(vec2(cell.x, height), vec2(0.3, 5.2), vec2(0.7, 6.1)) * fine;
			float door = step(0.6, hash(vec2(which.x, own * 91.0))) * pane(vec2(cell.x, height), vec2(0.12, 0.0), vec2(0.88, 4.3));
			colour = mix(colour, wall * 0.45 * (0.85 + 0.15 * step(0.5, fract(height / 0.3))), door * fine);
			colour = mix(colour, glass, window);
			share = 0.02;
			lit_share = 0.15;
		} else {
			vec2 low = vec2(0.27, 0.27);
			vec2 high = vec2(0.73, 0.8);
			if (style == RIBBON) {
				low = vec2(0.03, 0.3);
				high = vec2(0.97, 0.76);
				lit_share = 0.2;
				lamp = vec3(0.92, 0.9, 0.82);
			} else if (style == FLATS) {
				low = vec2(0.2, 0.3);
				high = vec2(0.62, 0.82);
				lit_share = 0.34;
			} else if (style == CIVIC) {
				low = vec2(0.32, 0.16);
				high = vec2(0.68, 0.86);
			}
			window = pane(cell, low, high) * (style == CIVIC ? step(1.2, height) : 1.0);
			share = (high.x - low.x) * (high.y - low.y);
			// Brick or stone: courses, and a sill under each window.
			colour = wall * (0.9 + 0.12 * speck);
			if (style != RIBBON) {
				colour *= 1.0 - 0.07 * fine * step(0.82, fract(height / 0.3));
				colour = mix(colour, wall * 1.25, fine * pane(cell, vec2(low.x - 0.04, low.y - 0.045), vec2(high.x + 0.04, low.y)));
			}
			// A frame round the glass.
			float frame = window - pane(cell, low + vec2(0.025, 0.02), high - vec2(0.025, 0.02));
			colour = mix(colour, mix(colour, glass, share), 1.0 - fine);
			colour = mix(colour, glass, window * fine);
			colour = mix(colour, wall * 0.5, frame * fine);
			window = window * fine + share * (1.0 - fine);
		}
		// Some rooms have their blinds down, some their lights on.
		float room = hash(which + own * 53.0);
		if (style != SHED && style != GLASS) {
			colour = mix(colour, vec3(0.5, 0.48, 0.42), window * fine * step(0.78, room) * 0.8);
		}
		float lit = step(1.0 - lit_share, hash(which * 1.7 + own * 19.0));
		lit = mix(lit_share, lit, fine);
		glow = lamp * (0.5 + 0.5 * room) * lit * window * night * 0.4;
		// The ground floor: shop windows under a signboard, two bays to a shop.
		if (height < GROUND && style != SHED && style != CIVIC) {
			float shops = max(floor(span / 5.5 + 0.5), 1.0);
			float along = UV.x / span * shops;
			vec2 shop = vec2(fract(along), height);
			float number = floor(along);
			float open = step(style == FLATS ? 0.55 : 0.12, hash(vec2(number, own * 71.0)));
			float near = 1.0 - smoothstep(0.35, 0.9, fwidth(along));
			float front = pane(shop, vec2(0.07, 0.45), vec2(0.93, 3.25)) * open;
			float door = pane(shop, vec2(0.42, 0.0), vec2(0.58, 3.25));
			float signboard = pane(shop, vec2(0.04, 3.45), vec2(0.96, 4.25)) * open;
			float hue = hash(vec2(number, own * 13.0));
			vec3 board = mix(mix(vec3(0.5, 0.07, 0.05), vec3(0.05, 0.2, 0.42), step(0.33, hue)), mix(vec3(0.07, 0.3, 0.14), vec3(0.62, 0.45, 0.06), step(0.8, hue)), step(0.6, hue));
			vec3 base = style == GLASS ? vec3(0.16, 0.165, 0.17) : wall * (0.8 + 0.1 * speck);
			// Not every shop has a bright sign.
			board = mix(board, base * 0.45, step(0.55, hash(vec2(number, own * 29.0))));
			colour = mix(base, vec3(0.05, 0.065, 0.08), max(front, door) * near);
			colour = mix(colour, board, signboard * near);
			window = max(front, door) * near;
			glow = (vec3(1.0, 0.86, 0.66) * front * 0.22 + board * signboard * 0.5) * near * night;
		}
		// Glass is smooth and mirrors the sky.
		rough = mix(rough, 0.12, window);
		metal = 0.72 * window;
	}
	ALBEDO = colour;
	ROUGHNESS = rough;
	METALLIC = metal;
	SPECULAR = 0.45;
	EMISSION = glow;
}
