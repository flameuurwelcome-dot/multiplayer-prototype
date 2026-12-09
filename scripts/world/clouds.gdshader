shader_type spatial;
render_mode unshaded, fog_disabled, cull_disabled, depth_draw_never, shadows_disabled;

uniform sampler2D cover_texture : filter_linear_mipmap, repeat_enable;
uniform vec3 sun_direction = vec3(0.3, 0.8, 0.5);
uniform float daylight = 1.0;
uniform float warmth = 0.0;

varying vec3 sky_ray;

void vertex() {
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	POSITION = vec4(VERTEX.xy, -0.999999, 1.0);
#else
	POSITION = vec4(VERTEX.xy, 0.000001, 1.0);
#endif
	vec4 ray = INV_PROJECTION_MATRIX * vec4(VERTEX.xy, 1.0, 1.0);
	sky_ray = mat3(INV_VIEW_MATRIX) * ray.xyz;
}

void fragment() {
	vec3 view = normalize(sky_ray);
	float depth = (435.0 - CAMERA_POSITION_WORLD.y) / view.y;
	if (abs(view.y) < 0.023 || depth < 0.0 || depth > 5200.0) {
		discard;
	}
	vec2 position = CAMERA_POSITION_WORLD.xz + depth * view.xz;
	vec2 uv = position * 0.00065 + vec2(0.00106, 0.00038) * TIME;
	float lod = log2(max(depth / 1250.0, 1.0));
	float base = textureLod(cover_texture, uv, lod).r;
	float grain = textureLod(cover_texture, uv * 3.2 + vec2(0.21, 0.63), lod + 0.5).r;
	float mass = base * 0.80 + grain * 0.20;
	float opacity = 0.92 * smoothstep(0.52, 0.66, mass);
	float thin = smoothstep(0.56, 0.72, grain) * 0.16 * smoothstep(0.25, 0.7, abs(view.y));
	float alpha = max(opacity, thin) * (1.0 - smoothstep(2600.0, 5200.0, depth));
	if (alpha < 0.004) {
		discard;
	}
	float shade = textureLod(cover_texture, uv + sun_direction.xz * 0.052, lod).r;
	float rim = smoothstep(-0.07, 0.09, (base - shade) * 0.65 + 0.025);
	vec3 low = mix(vec3(0.023, 0.035, 0.061), vec3(0.40, 0.50, 0.65), daylight);
	vec3 high = mix(vec3(0.10, 0.14, 0.22), mix(vec3(1.35, 1.38, 1.42), vec3(1.30, 0.81, 0.55), warmth), daylight);
	ALBEDO = mix(low, high, rim * (1.0 - 0.31 * smoothstep(0.59, 0.79, mass)));
	ALPHA = alpha;
}
