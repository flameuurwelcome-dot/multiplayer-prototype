shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled;

// The nuke's shockwave. wall 0: a thin dome, seen where you look along its skin.
// wall 1: a ring of dust, thickest at the ground (a cylinder 1 high around the origin).
uniform vec4 tint : source_color = vec4(1.0);
uniform float wall = 0.0;

varying float height;

void vertex() {
	height = VERTEX.y + 0.5;
}

void fragment() {
	float skin = pow(1.0 - abs(dot(NORMAL, VIEW)), 4.0);
	float dust = pow(clamp(1.0 - height, 0.0, 1.0), 1.5);
	ALBEDO = tint.rgb;
	ALPHA = tint.a * mix(skin, dust, wall);
}
