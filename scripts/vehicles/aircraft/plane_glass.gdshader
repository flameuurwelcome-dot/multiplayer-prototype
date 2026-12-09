shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_disabled;

// The glass of a damaged aeroplane (plane_damage.gd): the model's own glass, with the
// panes that sit in a part that has been torn off left out. See plane_wreck.gdshader.

const int PARTS = 10;

uniform vec4 albedo : source_color = vec4(1.0);
uniform float roughness = 0.05;
uniform float metallic = 0.0;
uniform vec3 low[PARTS];
uniform vec3 high[PARTS];
uniform vec4 slant[PARTS];
uniform float shown[PARTS];

varying vec3 rest;

void vertex() {
	rest = VERTEX;
}

void fragment() {
	int part = PARTS - 2;
	for (int i = 0; i < PARTS; i++) {
		if (all(greaterThanEqual(rest, low[i])) && all(lessThan(rest, high[i])) && dot(slant[i].xyz, rest) + slant[i].w >= 0.0) {
			part = i;
			break;
		}
	}
	if (shown[part] < 0.5) {
		discard;
	}
	ALBEDO = albedo.rgb;
	ALPHA = albedo.a;
	ROUGHNESS = roughness;
	METALLIC = metallic;
}
