shader_type spatial;
// Every solid part of a car: paint under a clear coat, the cabin, rubber, metal, lamps.
// A surface is a colour, or a colour times the model's own texture.
// The body is bent by the car's structure (car_structure.gd): a grid of points through the
// car, 6 across, 4 up and 10 along, each with how far it has been pushed. Every car's grid
// is one row of a small texture all cars share (`lattices`), and every vertex moves with the
// eight grid points around it. Where the grid is creased the metal buckles, and the paint
// scrapes off the sharpest folds. Tyres use the same shader and get a flat spot where they
// stand on the ground.
// (car_glass.gdshader bends the same way: keep the two alike.)

uniform vec3 albedo : source_color = vec3(0.5);
uniform sampler2D albedo_map : source_color, hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float metallic : hint_range(0.0, 1.0) = 0.0;
uniform float roughness : hint_range(0.0, 1.0) = 0.5;
uniform float coat : hint_range(0.0, 1.0) = 0.0;
uniform float glow = 0.0; // lamps: how brightly the colour shines
uniform float brake_glow = 0.0; // added while the driver brakes
uniform float painted : hint_range(0.0, 1.0) = 0.0; // takes the car's own paint colour
uniform float red_lamps : hint_range(0.0, 1.0) = 0.0; // the red parts of the texture are the tail lamps
uniform sampler2D lattices : filter_nearest, repeat_disable;

instance uniform vec4 paint : source_color = vec4(0.0); // rgb, and how much of it (0 keeps the model's)
instance uniform float braking = 0.0;
instance uniform vec4 lattice = vec4(0.0, 0.0, 0.0, -1.0); // the grid's first corner in the mesh's space, and its row (-1: not bent)
instance uniform vec3 lattice_scale = vec3(1.0); // grid points per metre
instance uniform vec4 squash = vec4(0.0); // tyres: which way the ground is (in the world), and how far from the hub

const ivec3 GRID = ivec3(6, 4, 10);

varying vec3 place; // on the car as it was built, so scuffs stay where they are
varying float crease;

vec4 grid_point(ivec3 at, int row) {
	return texelFetch(lattices, ivec2(at.x + GRID.x * (at.y + GRID.y * at.z), row), 0);
}

vec3 scatter(vec3 cell) {
	cell = fract(cell * vec3(0.1031, 0.1030, 0.0973));
	cell += dot(cell, cell.yxz + 33.33);
	return fract((cell.xxy + cell.yxx) * cell.zyx);
}

float wave(vec3 at) {
	vec3 whole = floor(at);
	vec3 part = at - whole;
	part = part * part * (3.0 - 2.0 * part);
	return mix(
			mix(mix(scatter(whole).x, scatter(whole + vec3(1.0, 0.0, 0.0)).x, part.x),
				mix(scatter(whole + vec3(0.0, 1.0, 0.0)).x, scatter(whole + vec3(1.0, 1.0, 0.0)).x, part.x), part.y),
			mix(mix(scatter(whole + vec3(0.0, 0.0, 1.0)).x, scatter(whole + vec3(1.0, 0.0, 1.0)).x, part.x),
				mix(scatter(whole + vec3(0.0, 1.0, 1.0)).x, scatter(whole + vec3(1.0, 1.0, 1.0)).x, part.x), part.y),
			part.z);
}

// Crumpled sheet metal: smooth buckles a hand or two across, each with a sharp ridge where
// it folded, and smaller ones on top.
float buckled(vec3 at) {
	float wide = 1.0 - abs(2.0 * wave(at * 5.0) - 1.0);
	float fine = 1.0 - abs(2.0 * wave(at * 11.0 + 31.0) - 1.0);
	return wide * 0.8 + fine * 0.2;
}

void vertex() {
	place = VERTEX;
	crease = 0.0;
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
		// How the shift changes across the cell says how the surface has turned.
		vec3 by_x = (mix(mix(c100, c110, part.y), mix(c101, c111, part.y), part.z) - mix(mix(c000, c010, part.y), mix(c001, c011, part.y), part.z)).xyz * lattice_scale.x;
		vec3 by_y = (mix(x10, x11, part.z) - mix(x00, x01, part.z)).xyz * lattice_scale.y;
		vec3 by_z = (mix(x01, x11, part.y) - mix(x00, x10, part.y)).xyz * lattice_scale.z;
		vec3 a = vec3(1.0, 0.0, 0.0) + by_x;
		vec3 b = vec3(0.0, 1.0, 0.0) + by_y;
		vec3 c = vec3(0.0, 0.0, 1.0) + by_z;
		vec3 normal = cross(b, c) * NORMAL.x + cross(c, a) * NORMAL.y + cross(a, b) * NORMAL.z;
		normal = dot(normal, normal) > 0.000001 ? normalize(normal) : NORMAL;
		crease = shift.a;
		// Creased metal buckles in and out a little.
		float buckle = sin(dot(VERTEX, vec3(23.0, 31.0, 17.0))) * sin(dot(VERTEX, vec3(-13.0, 9.0, 27.0)));
		VERTEX += shift.xyz + normal * (buckle * crease * 0.03);
		NORMAL = normal;
	}
	if (squash.w > 0.0) {
		// A tyre: everything past the ground is pressed flat, and the sidewall bulges.
		float size = length(MODEL_MATRIX[1].xyz);
		vec3 down = normalize(transpose(mat3(MODEL_MATRIX)) * squash.xyz);
		float past = dot(VERTEX, down) - squash.w / size;
		if (past > 0.0) {
			VERTEX -= down * past;
			VERTEX.x += sign(VERTEX.x) * min(past, 0.05) * 0.45;
		}
	}
}

void fragment() {
	vec3 drawn = texture(albedo_map, UV).rgb;
	vec3 colour = mix(albedo, paint.rgb, paint.a * painted) * drawn;
	float rough = roughness;
	float shine = coat;
	if (crease > 0.015) {
		// The surface leans the way the buckles slope, and the paint has scraped off the
		// sharpest folds down to the primer.
		const vec2 nudge = vec2(0.012, 0.0);
		float height = buckled(place);
		vec3 slope = (vec3(buckled(place + nudge.xyy), buckled(place + nudge.yxy), buckled(place + nudge.yyx)) - height) / nudge.x;
		vec3 lean = mat3(VIEW_MATRIX) * (mat3(MODEL_MATRIX) * slope);
		lean -= NORMAL * dot(lean, NORMAL);
		NORMAL = normalize(NORMAL - lean * (0.034 * crease));
		float bare = smoothstep(0.91, 0.98, height) * smoothstep(0.55, 1.0, crease) * painted;
		colour = mix(colour, vec3(0.2, 0.2, 0.21), bare * 0.6);
		rough = mix(rough, 0.55, crease * 0.5 + bare * 0.4);
		shine *= 1.0 - 0.5 * crease;
	}
	ALBEDO = colour;
	METALLIC = metallic;
	ROUGHNESS = rough;
	CLEARCOAT = shine;
	CLEARCOAT_ROUGHNESS = 0.04;
	float lamp = red_lamps * clamp((drawn.r - 1.8 * max(drawn.g, drawn.b)) * 5.0, 0.0, 1.0);
	EMISSION = albedo * drawn * (glow + brake_glow * braking) + drawn * lamp * (0.5 + 3.0 * braking);
}
