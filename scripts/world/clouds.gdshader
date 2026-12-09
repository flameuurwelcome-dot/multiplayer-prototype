shader_type spatial;
render_mode unshaded, fog_disabled, cull_disabled, depth_draw_never, shadows_disabled;

uniform sampler2D cloud_panorama : filter_linear_mipmap, repeat_enable;
uniform vec3 sun_direction = vec3(0.3, 0.8, 0.5);
uniform vec3 moon_direction = vec3(-0.3, -0.8, -0.5);
uniform float moonlight = 0.0;
uniform float daylight = 1.0;
uniform float warmth = 0.0;
uniform float radiance_scale = 1.0;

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
	if (view.y <= 0.008) {
		discard;
	}
	float longitude = atan(view.x, -view.z) / TAU + 0.5 - TIME * 0.00024;
	float latitude = 0.5 - asin(clamp(view.y, 0.0, 1.0)) / PI;
	vec4 cloud = texture(cloud_panorama, vec2(longitude, latitude));
	float sunward = 0.4 + 0.6 * pow(max(dot(view, sun_direction), 0.0), 2.0);
	vec3 shadow = mix(vec3(0.016, 0.023, 0.04), vec3(0.36, 0.48, 0.61), daylight);
	float moonward = pow(max(dot(view, moon_direction), 0.0), 12.0) * moonlight;
	vec3 night_lit = vec3(0.028, 0.038, 0.063) + vec3(0.072, 0.10, 0.15) * moonward;
	vec3 lit = mix(night_lit, mix(vec3(1.15, 1.21, 1.28),
		vec3(1.22, 0.72, 0.43), warmth * sunward), daylight);
	ALBEDO = mix(shadow, lit, cloud.r) * radiance_scale;
	ALPHA = cloud.a * smoothstep(0.008, 0.075, view.y) * mix(0.52, 0.94, daylight);
}
