shader_type spatial;
render_mode unshaded, skip_vertex_transform, cull_disabled, depth_draw_never, shadows_disabled;

// Snowflakes that never run out: each one falls from its own spot and wraps around a box
// that follows the camera, so no script has to move them.
uniform vec3 box = vec3(48.0, 24.0, 48.0);
uniform float light = 1.0; // dimmer at night
uniform float shelter = 0.0; // 1 under a roof
varying float fade;

void vertex() {
	vec3 flake = MODEL_MATRIX[3].xyz;
	float size = length(MODEL_MATRIX[0].xyz);
	float seed = fract(sin(dot(flake, vec3(12.9898, 78.233, 37.719))) * 43758.5453);
	flake.y -= TIME * mix(1.0, 1.8, seed);
	flake.xz += vec2(sin(TIME * 0.61 + seed * 40.0), cos(TIME * 0.47 + seed * 23.0)) * 0.4 + vec2(0.35, 0.12) * TIME;
	vec3 offset = mod(flake - CAMERA_POSITION_WORLD + box * 0.5, box) - box * 0.5;
	vec3 edge = 1.0 - abs(offset) / (box * 0.5);
	vec4 seen = VIEW_MATRIX * vec4(CAMERA_POSITION_WORLD + offset, 1.0);
	fade = smoothstep(0.0, 0.2, min(edge.x, min(edge.y, edge.z))) * smoothstep(0.4, 1.5, -seen.z) * (1.0 - shelter);
	VERTEX = seen.xyz + vec3(VERTEX.xy * size, 0.0);
	NORMAL = vec3(0.0, 0.0, 1.0);
}

void fragment() {
	ALBEDO = vec3(light);
	ALPHA = (1.0 - smoothstep(0.25, 1.0, length(UV - 0.5) * 2.0)) * fade * 0.9;
}
