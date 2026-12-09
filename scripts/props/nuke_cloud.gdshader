shader_type spatial;
render_mode unshaded, shadows_disabled;

// One lump of the nuke's mushroom cloud (cap, stem or ground cloud): a ball or column
// whose surface boils. It starts as fire, cools into smoke from the bulges inward, and
// at the end breaks up into wisps.
uniform float heat : hint_range(0.0, 1.0) = 1.0;
uniform float thin : hint_range(0.0, 1.0) = 0.0;
uniform float lumps = 0.25; // how far the surface bulges, in mesh units
uniform vec3 grain = vec3(2.3); // bulges across the mesh
uniform vec3 drift = vec3(0.0, 0.1, 0.0); // how the pattern rolls, in mesh units per second
uniform vec3 smoke_dark : source_color = vec3(0.1, 0.085, 0.075);
uniform vec3 smoke_light : source_color = vec3(0.68, 0.62, 0.56);

varying float bulge;
varying vec3 pattern;
varying vec3 world_normal;

float hash(vec3 p) {
	p = fract(p * 0.3183099 + 0.1) * 17.0;
	return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}

float noise(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(
		mix(mix(hash(i), hash(i + vec3(1.0, 0.0, 0.0)), f.x), mix(hash(i + vec3(0.0, 1.0, 0.0)), hash(i + vec3(1.0, 1.0, 0.0)), f.x), f.y),
		mix(mix(hash(i + vec3(0.0, 0.0, 1.0)), hash(i + vec3(1.0, 0.0, 1.0)), f.x), mix(hash(i + vec3(0.0, 1.0, 1.0)), hash(i + vec3(1.0, 1.0, 1.0)), f.x), f.y),
		f.z);
}

float billows(vec3 p) {
	return noise(p) * 0.55 + noise(p * 2.1 + 7.3) * 0.3 + noise(p * 4.3 + 2.9) * 0.15;
}

void vertex() {
	pattern = VERTEX * grain + drift * TIME;
	bulge = billows(pattern);
	VERTEX += NORMAL * (bulge - 0.4) * lumps;
	world_normal = (MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz;
}

void fragment() {
	float shape = bulge * 0.7 + billows(pattern * 3.1) * 0.3;
	if (shape < mix(-0.1, 0.9, thin)) {
		discard;
	}
	float lit = normalize(world_normal).y * 0.5 + 0.5;
	vec3 smoke = mix(smoke_dark, smoke_light, lit * smoothstep(0.3, 0.7, shape));
	// White-hot at first, then orange with red creases.
	vec3 fire = mix(vec3(1.5, 0.2, 0.03), vec3(2.6, 1.25, 0.3), smoothstep(0.3, 0.7, shape));
	fire = mix(fire, vec3(5.0, 4.6, 3.6), smoothstep(0.75, 1.0, heat));
	// As it cools, the glow retreats into the creases.
	float glow = 1.0 - smoothstep(heat * 1.2 - 0.25, heat * 1.2 + 0.05, shape);
	ALBEDO = mix(smoke, fire, glow);
}
