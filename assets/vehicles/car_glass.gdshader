shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back;
// Car windows and lamp covers: tinted, see-through looking straight at them and a mirror
// at a glancing angle. Bent by the car's structure exactly as car_body.gdshader is (keep
// the two alike). Windows crack as the body around them is pushed in, and fall out.

uniform vec3 albedo : source_color = vec3(0.02, 0.025, 0.03);
uniform float clear : hint_range(0.0, 1.0) = 0.5; // how see-through, looking straight at it
uniform float breaks : hint_range(0.0, 1.0) = 1.0; // windows crack and fall out; lamp covers do not
uniform sampler2D lattices : filter_nearest, repeat_disable;

instance uniform vec4 lattice = vec4(0.0, 0.0, 0.0, -1.0);
instance uniform vec3 lattice_scale = vec3(1.0);
instance uniform vec4 cracks = vec4(0.0); // windscreen, rear window, left, right: 0 whole, 1 gone

const ivec3 GRID = ivec3(6, 4, 10);

varying vec2 across; // on the pane, in metres
varying float cracked;

vec4 grid_point(ivec3 at, int row) {
	return texelFetch(lattices, ivec2(at.x + GRID.x * (at.y + GRID.y * at.z), row), 0);
}

vec2 scatter(vec2 cell) {
	return fract(sin(vec2(dot(cell, vec2(127.1, 311.7)), dot(cell, vec2(269.5, 183.3)))) * 43758.5453);
}

void vertex() {
	// Which pane this is, as tools/build_cars.gd wrote it into the mesh: 0 the windscreen,
	// 1 the rear window, 2 and 3 the side windows, 4 a lamp cover.
	int pane = int(UV.x * 4.0 + 0.5);
	if (pane == 0) {
		cracked = cracks.x;
		across = vec2(VERTEX.x, VERTEX.y * 0.8 + VERTEX.z * 0.6);
	} else if (pane == 1) {
		cracked = cracks.y;
		across = vec2(VERTEX.x, VERTEX.y * 0.8 - VERTEX.z * 0.6);
	} else if (pane < 4) {
		cracked = pane == 2 ? cracks.z : cracks.w;
		across = vec2(VERTEX.z, VERTEX.y);
	} else {
		cracked = 0.0;
		across = VERTEX.xy;
	}
	cracked *= breaks;
	if (lattice.w >= 0.0) {
		vec3 grid = clamp((VERTEX - lattice.xyz) * lattice_scale, vec3(0.0), vec3(GRID) - 1.001);
		ivec3 cell = ivec3(floor(grid));
		vec3 part = grid - vec3(cell);
		int row = int(lattice.w + 0.5);
		vec4 c000 = grid_point(cell, row);
		vec4 c100 = grid_point(cell + ivec3(1, 0, 0), row);
		vec4 c010 = grid_point(cell + ivec3(0, 1, 0), row);
		vec4 c110 = grid_point(cell + ivec3(1, 1, 0), row);
		vec4 c001 = grid_point(cell + ivec3(0, 0, 1), row);
		vec4 c101 = grid_point(cell + ivec3(1, 0, 1), row);
		vec4 c011 = grid_point(cell + ivec3(0, 1, 1), row);
		vec4 c111 = grid_point(cell + ivec3(1, 1, 1), row);
		vec4 x00 = mix(c000, c100, part.x);
		vec4 x10 = mix(c010, c110, part.x);
		vec4 x01 = mix(c001, c101, part.x);
		vec4 x11 = mix(c011, c111, part.x);
		vec4 shift = mix(mix(x00, x10, part.y), mix(x01, x11, part.y), part.z);
		vec3 by_x = (mix(mix(c100, c110, part.y), mix(c101, c111, part.y), part.z) - mix(mix(c000, c010, part.y), mix(c001, c011, part.y), part.z)).xyz * lattice_scale.x;
		vec3 by_y = (mix(x10, x11, part.z) - mix(x00, x01, part.z)).xyz * lattice_scale.y;
		vec3 by_z = (mix(x01, x11, part.y) - mix(x00, x10, part.y)).xyz * lattice_scale.z;
		vec3 a = vec3(1.0, 0.0, 0.0) + by_x;
		vec3 b = vec3(0.0, 1.0, 0.0) + by_y;
		vec3 c = vec3(0.0, 0.0, 1.0) + by_z;
		vec3 normal = cross(b, c) * NORMAL.x + cross(c, a) * NORMAL.y + cross(a, b) * NORMAL.z;
		NORMAL = dot(normal, normal) > 0.000001 ? normalize(normal) : NORMAL;
		VERTEX += shift.xyz;
	}
}

void fragment() {
	if (cracked >= 0.995) {
		discard; // the pane has fallen out
	}
	float facing = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	vec3 colour = albedo;
	float seen = mix(0.95, 1.0 - clear, facing);
	float rough = 0.03;
	if (cracked > 0.01) {
		// Shards: the pane breaks into cells, more and smaller the worse it is, with white
		// lines between them, and it frosts over before it goes.
		vec2 at = across * mix(6.0, 15.0, cracked);
		vec2 whole = floor(at);
		float nearest = 8.0;
		float second = 8.0;
		for (int y = -1; y <= 1; y++) {
			for (int x = -1; x <= 1; x++) {
				vec2 cell = whole + vec2(float(x), float(y));
				vec2 from = cell + scatter(cell) - at;
				float far = dot(from, from);
				if (far < nearest) {
					second = nearest;
					nearest = far;
				} else if (far < second) {
					second = far;
				}
			}
		}
		float edge = sqrt(second) - sqrt(nearest);
		float line = (1.0 - smoothstep(0.0, 0.03 + 0.06 * cracked, edge)) * smoothstep(0.0, 0.25, cracked);
		float frost = smoothstep(0.45, 1.0, cracked) * 0.35;
		colour = mix(colour, vec3(0.82, 0.86, 0.88), max(line, frost));
		seen = mix(seen, 0.93, max(line, frost));
		rough = mix(rough, 0.5, max(line, frost));
	}
	ALBEDO = colour;
	METALLIC = 0.0;
	ROUGHNESS = rough;
	SPECULAR = 0.7;
	ALPHA = seen;
}
