shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled;

uniform sampler2D billows : repeat_enable, filter_linear_mipmap;
uniform sampler2D scene_depth : hint_depth_texture, repeat_disable, filter_nearest;
uniform vec3 shadow_tint : source_color = vec3(0.16, 0.13, 0.11);
uniform vec3 light_tint : source_color = vec3(0.46, 0.41, 0.36);
uniform bool fire = false;

varying float age;
varying float opacity;
varying vec2 variation;
varying float spin;

void vertex() {
	vec3 size = vec3(length(MODEL_MATRIX[0].xyz), length(MODEL_MATRIX[1].xyz), length(MODEL_MATRIX[2].xyz));
	MODELVIEW_MATRIX = mat4(vec4(size.x, 0.0, 0.0, 0.0), vec4(0.0, size.y, 0.0, 0.0),
			vec4(0.0, 0.0, size.z, 0.0), VIEW_MATRIX * MODEL_MATRIX[3]);
	age = INSTANCE_CUSTOM.y;
	opacity = COLOR.a;
	spin = INSTANCE_CUSTOM.x + age * 0.4;
	variation = fract(float(INSTANCE_ID) * vec2(0.618034, 0.754878));
}

void fragment() {
	vec2 p = (UV - 0.5) * 2.0;
	vec2 rotated = mat2(vec2(cos(spin), sin(spin)), vec2(-sin(spin), cos(spin))) * p;
	vec2 drift = vec2(0.0, -age * 0.2);
	float coarse = texture(billows, rotated * 0.40 + variation + drift).r;
	float fine = texture(billows, rotated * 0.96 + variation - drift).r;
	float shape = 1.0 - length(p) + (coarse - 0.52) * 0.69 + (fine - 0.5) * 0.22;
	float density = smoothstep(0.04, 0.49, shape);
	vec4 terrain = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, texture(scene_depth, SCREEN_UV).r, 1.0);
	float depth_fade = smoothstep(0.0, 0.40, VERTEX.z - terrain.z / terrain.w);

	float front_light = clamp(coarse * 0.72 + p.y * -0.22 + density * 0.20, 0.0, 1.0);
	ALBEDO = mix(shadow_tint, light_tint, front_light);
	if (fire) {
		float heat = smoothstep(0.12, 0.9, density * 0.65 + coarse * 0.44 - age * 0.44);
		ALBEDO = mix(shadow_tint, light_tint, heat) * (1.0 + 1.25 * heat);
	}
	ALPHA = density * opacity * depth_fade;
}
