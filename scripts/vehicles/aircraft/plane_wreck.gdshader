shader_type spatial;
render_mode cull_disabled; // torn skin is seen from the inside too

// What a damaged aeroplane, and each part torn off it, is drawn with (plane_damage.gd puts
// it on in place of the model's own materials the first time something breaks; an aeroplane
// that has not been hit never uses it). The model is in up to ten parts, each a box in the
// model's own space with one slanted side. A part can be left out (torn off: the prop it
// became draws only that part, from the same mesh), bent about the line it broke along,
// squashed back towards the part behind it, crumpled and blackened by fire.

const int PARTS = 10;

uniform sampler2D albedo_texture : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool textured = true;
uniform vec4 albedo : source_color = vec4(1.0);
uniform float roughness = 0.4;
uniform float metallic = 0.0;
uniform bool sheet = false; // a thin part, painted on both sides; otherwise its inside is bare primer
uniform vec3 low[PARTS];
uniform vec3 high[PARTS];
uniform vec4 slant[PARTS]; // and on this side of a plane
uniform float shown[PARTS];
uniform float crush[PARTS];
uniform vec3 hinge[PARTS];
uniform vec4 bent[PARTS]; // about this line through `hinge`, by this many radians
uniform int hangs[PARTS]; // the part it hangs on, which swings it along when it bends (-1: none)
uniform vec4 squash[PARTS]; // what is beyond this plane is pushed back towards it as it is crushed
uniform float soot = 0.0;
uniform float curl = 0.0; // the propeller's blades bent back

varying vec3 rest;

int part_at(vec3 at) {
	for (int i = 0; i < PARTS; i++) {
		if (all(greaterThanEqual(at, low[i])) && all(lessThan(at, high[i])) && dot(slant[i].xyz, at) + slant[i].w >= 0.0) {
			return i;
		}
	}
	return PARTS - 2;
}

vec3 swung(vec3 arm, vec4 turn) {
	return arm * cos(turn.w) + cross(turn.xyz, arm) * sin(turn.w) + turn.xyz * dot(turn.xyz, arm) * (1.0 - cos(turn.w));
}

float folds(vec3 at) {
	vec3 q = at * 6.0;
	return sin(q.x * 1.3 + q.z * 2.1 + 1.7 * sin(q.y * 2.9 + q.x)) * 0.5 + sin(q.z * 0.83 - q.x * 0.61 + q.y * 1.9) * 0.5;
}

void vertex() {
	rest = VERTEX;
	int part = part_at(VERTEX);
	float crushed = crush[part];
	vec3 at = VERTEX;
	if (curl > 0.0) {
		// A blade that has hit the ground curls back from where it struck to its tip.
		float reach = length(at.xy);
		at.z += curl * reach * reach * 0.42;
		at.xy *= 1.0 - curl * 0.12 * reach;
	}
	vec4 wall = squash[part];
	float beyond = dot(wall.xyz, at) + wall.w;
	if (beyond > 0.0) {
		at -= wall.xyz * (beyond * crushed * 0.55);
	}
	vec3 q = rest * 9.0;
	at += (NORMAL * folds(rest) * 0.06 + vec3(sin(q.y * 1.3 + q.z), sin(q.x * 1.1 + q.z * 1.7), sin(q.x * 1.9 + q.y * 0.7)) * 0.03) * crushed;
	if (bent[part].w != 0.0) {
		at = hinge[part] + swung(at - hinge[part], bent[part]);
		NORMAL = swung(NORMAL, bent[part]);
	}
	int held = hangs[part];
	if (held >= 0 && bent[held].w != 0.0) {
		at = hinge[held] + swung(at - hinge[held], bent[held]);
		NORMAL = swung(NORMAL, bent[held]);
	}
	VERTEX = at;
}

void fragment() {
	int part = part_at(rest);
	if (shown[part] < 0.5) {
		discard;
	}
	float crushed = crush[part];
	vec3 colour = albedo.rgb;
	if (textured) {
		colour *= texture(albedo_texture, UV).rgb;
	}
	float rough = roughness;
	float metal = metallic;
	if (!FRONT_FACING && !sheet) {
		colour = vec3(0.16, 0.19, 0.08); // the primer inside the skin
		rough = 0.8;
		metal = 0.0;
	}
	// Creased metal: the folds catch the light, and the paint is scraped off their ridges.
	float height = folds(rest * 2.6) * 0.6 + folds(rest * 7.0) * 0.4;
	if (crushed > 0.0) {
		vec3 across = dFdx(VERTEX);
		vec3 down = dFdy(VERTEX);
		vec3 first = cross(down, NORMAL);
		vec3 second = cross(NORMAL, across);
		float volume = dot(across, first);
		vec3 lean = sign(volume) * (dFdx(height) * first + dFdy(height) * second);
		NORMAL = normalize(abs(volume) * NORMAL - 0.035 * crushed * lean);
		float bare = smoothstep(0.45, 0.8, height) * crushed;
		colour = mix(colour, vec3(0.42, 0.43, 0.45), bare * 0.7);
		metal = mix(metal, 0.8, bare * 0.7);
		rough = mix(rough, 0.55, crushed * 0.5);
	}
	float burnt = soot * (0.72 + 0.28 * folds(rest * 1.7));
	colour = mix(colour, vec3(0.012, 0.011, 0.01), clamp(burnt, 0.0, 1.0));
	ALBEDO = colour;
	ROUGHNESS = mix(rough, 0.95, clamp(burnt, 0.0, 1.0));
	METALLIC = metal * (1.0 - clamp(burnt, 0.0, 1.0));
}
