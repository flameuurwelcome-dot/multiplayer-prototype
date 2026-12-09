shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled;

uniform sampler2D plume_frames : source_color, repeat_disable, filter_linear_mipmap;
uniform sampler2D scene_depth : hint_depth_texture, repeat_disable, filter_nearest;
uniform bool fire = false;

varying float age;
varying float opacity;
varying vec3 tint;
varying float spin;

void vertex() {
	vec3 size = vec3(length(MODEL_MATRIX[0].xyz), length(MODEL_MATRIX[1].xyz), length(MODEL_MATRIX[2].xyz));
	MODELVIEW_MATRIX = mat4(vec4(size.x, 0.0, 0.0, 0.0), vec4(0.0, size.y, 0.0, 0.0),
			vec4(0.0, 0.0, size.z, 0.0), VIEW_MATRIX * MODEL_MATRIX[3]);
	age = INSTANCE_CUSTOM.y;
	opacity = COLOR.a;
	tint = COLOR.rgb;
	spin = INSTANCE_CUSTOM.x + age * 0.4;
}

void fragment() {
	vec2 p = (UV - 0.5) * 2.0;
	vec2 rotated = mat2(vec2(cos(spin), sin(spin)), vec2(-sin(spin), cos(spin))) * p;
	vec2 frame_uv = rotated * 0.5 + 0.5;
	if (any(lessThan(frame_uv, vec2(0.0))) || any(greaterThan(frame_uv, vec2(1.0)))) {
		discard;
	}
	float frame = clamp(age * 3.0, 0.0, 3.0);
	vec4 first = texture(plume_frames, vec2((frame_uv.x + floor(frame)) * 0.25, frame_uv.y));
	vec4 next = texture(plume_frames, vec2((frame_uv.x + min(floor(frame) + 1.0, 3.0)) * 0.25, frame_uv.y));
	vec4 sprite = mix(first, next, fract(frame));
	vec4 terrain = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, texture(scene_depth, SCREEN_UV).r, 1.0);
	float depth_fade = smoothstep(0.0, 0.40, VERTEX.z - terrain.z / terrain.w);
	ALBEDO = sprite.rgb * tint * (fire ? 1.65 - 0.85 * age : 0.48);
	ALPHA = sprite.a * opacity * depth_fade;
}
