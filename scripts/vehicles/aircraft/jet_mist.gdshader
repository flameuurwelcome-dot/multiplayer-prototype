shader_type spatial;
render_mode blend_mix, cull_disabled, depth_draw_never, shadows_disabled, specular_disabled, diffuse_lambert_wrap;

// Cloud that forms where the air round the jet has lost enough pressure (jet.gd says how
// much: `amount`). One shader, three shapes:
// shape 0: a sheet lying over a wing. UV.x runs out along the wing, UV.y back along the air.
// shape 1: the cone near the speed of sound. UV.x runs round it, UV.y from its front to the
//          shock that ends it.
// shape 2: a rope, the core of a vortex. UV.x across it, UV.y along it.
// shape 3: the line a wing tip's vortex leaves in the air. UV.x across it; the mesh's
//          colour says how thick each point of it is.
uniform float amount = 0.0;
uniform float flow = 0.0; // how far the air has gone by, in lengths of the shape
uniform float shape = 0.0;
uniform float layer = 0.0;

float grain(vec2 at) {
	return fract(sin(dot(at, vec2(127.1, 311.7))) * 43758.5453);
}

float cloud(vec2 at) {
	vec2 cell = floor(at);
	vec2 within = fract(at);
	within = within * within * (3.0 - 2.0 * within);
	return mix(mix(grain(cell), grain(cell + vec2(1.0, 0.0)), within.x),
			mix(grain(cell + vec2(0.0, 1.0)), grain(cell + vec2(1.0, 1.0)), within.x), within.y);
}

void fragment() {
	float facing = abs(dot(normalize(NORMAL), normalize(VIEW)));
	float thick;
	if (shape < 0.5) {
		// Streaks drawn out along the air, thickest behind the leading edge and near the
		// body, where the suction is; more of the wing is covered the more there is.
		float streaks = cloud(vec2(UV.x * 7.0 + layer * 3.7, (UV.y - flow) * 1.5)) * 0.65
				+ cloud(vec2(UV.x * 23.0 - layer * 5.1, (UV.y - flow * 1.4) * 4.0)) * 0.35;
		float here = amount * mix(1.25, 0.7, UV.x);
		float cover = smoothstep(1.05 - here * 1.1, 1.3 - here * 0.9, streaks + here * 0.5);
		float along = smoothstep(0.0, 0.07, UV.y) * (1.0 - smoothstep(0.35 + 0.45 * here, 1.0, UV.y));
		float across = smoothstep(0.0, 0.05, UV.x) * (1.0 - smoothstep(0.8, 1.0, UV.x));
		thick = cover * along * across * 0.42;
	} else if (shape < 1.5) {
		// Thin where it starts, densest just ahead of the shock, and gone behind it.
		// A skin stands for a cloud that fills the cone: thin where the skin is seen edge on.
		float ragged = 0.55 + 0.45 * cloud(vec2(UV.x * 30.0, UV.y * 4.0 - flow * 2.0));
		thick = smoothstep(0.0, 0.8, UV.y) * (1.0 - smoothstep(0.9, 1.0, UV.y)) * ragged * pow(facing, 1.5) * amount * 0.75;
	} else if (shape > 2.5) {
		thick = COLOR.a * (1.0 - abs(UV.x * 2.0 - 1.0));
	} else {
		float core = 1.0 - abs(UV.x * 2.0 - 1.0);
		float ragged = 0.55 + 0.45 * cloud(vec2(UV.x * 3.0 + layer, (UV.y - flow) * 9.0));
		thick = core * core * smoothstep(0.0, 0.12, UV.y) * (1.0 - smoothstep(0.55, 1.0, UV.y)) * ragged * amount * 0.7;
	}
	ALBEDO = vec3(0.96, 0.97, 1.0);
	// Cloud has no side that faces the light: every bit of it is lit as the top of a cloud is.
	NORMAL = normalize((VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz);
	ROUGHNESS = 1.0;
	// Cloud lets light through: it is lit from behind as well.
	BACKLIGHT = vec3(0.7);
	ALPHA = clamp(thick, 0.0, 1.0);
}
