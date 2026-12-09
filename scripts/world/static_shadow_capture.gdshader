shader_type spatial;
render_mode unshaded, blend_mul, fog_disabled, depth_draw_never, depth_test_disabled, cull_disabled;

uniform sampler2D scene_depth : hint_depth_texture, filter_nearest, repeat_disable;
uniform sampler2D scene_normals : hint_normal_roughness_texture, filter_nearest, repeat_disable;
uniform sampler2DArray static_depth : filter_nearest, repeat_disable;
uniform mat4 light_view;
uniform vec4 light_settings; // extent, shadow depth range, unused, light energy

void vertex() {
	POSITION = vec4(VERTEX.xy, 0.01, 1.0);
}

void fragment() {
	float raw_depth = texture(scene_depth, SCREEN_UV).r;
	if (raw_depth <= 0.000001) {
		discard;
	}
	vec4 view = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, raw_depth, 1.0);
	vec3 world_point = (INV_VIEW_MATRIX * vec4(view.xyz / view.w, 1.0)).xyz;
	vec3 normal = normalize(mat3(INV_VIEW_MATRIX) * (texture(scene_normals, SCREEN_UV).xyz * 2.0 - 1.0));
	vec3 local_normal = normalize(mat3(light_view) * normal);
	vec3 point = (light_view * vec4(world_point + normal * 0.12, 1.0)).xyz;
	vec2 st = vec2(point.x, -point.y) / light_settings.x;
	float edge = max(abs(st.x), abs(st.y));
	if (edge > 0.49 || point.z >= -0.03 || -point.z >= light_settings.y || local_normal.z <= 0.025) {
		discard;
	}
	ivec2 size_pixels = textureSize(static_depth, 0).xy;
	vec2 uv = st + 0.5;
	ivec2 center = ivec2(uv * vec2(size_pixels));
	float blocked = 0.0;
	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			ivec2 tap = clamp(center + ivec2(x, y), ivec2(0), size_pixels - ivec2(1));
			vec2 depth = texelFetch(static_depth, ivec3(tap, 0), 0).rg;
			float blocker = (depth.r + depth.g / 256.0) * light_settings.y;
			vec2 offset = ((vec2(tap) + 0.5) / vec2(size_pixels) - uv) * light_settings.x * vec2(1.0, -1.0);
			float receiver_depth = -point.z + dot(local_normal.xy, offset) / max(0.12, local_normal.z);
			blocked += step(blocker, receiver_depth - 0.16);
		}
	}
	if (blocked <= 0.0) {
		discard;
	}
	float falloff = 1.0 - smoothstep(0.38, 0.49, edge);
	float contrast = 0.72 * light_settings.w / (light_settings.w + 0.12);
	ALBEDO = vec3(1.0 - contrast * falloff * blocked / 9.0);
	ALPHA = 1.0;
}
