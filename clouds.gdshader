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

float cloud_cover(vec2 uv) {
	float base = texture(cover_texture, uv).r;
	float detail = texture(cover_texture, uv * 3.7 - vec2(0.29, 0.47)).r;
	return base * 0.85 + detail * 0.15;
}

void fragment() {
	vec3 view = normalize(sky_ray);
	if (view.y < 0.02) {
		discard;
	}
	vec2 wind = vec2(0.0013, 0.00054) * TIME;
	vec2 uv = view.xz * 0.39 / (view.y + 0.14) + wind;
	float density = cloud_cover(uv);
	float cloud_alpha = smoothstep(0.50, 0.66, density) * smoothstep(0.02, 0.21, view.y) * 0.88;
	float backlight = max(dot(view, sun_direction), 0.0);
	float tint = clamp((density - cloud_cover(uv + sun_direction.xz * 0.035)) * 6.0 + 0.51, 0.0, 1.0);
	vec3 shade = mix(vec3(0.04, 0.062, 0.11), vec3(0.43, 0.52, 0.66), daylight);
	vec3 lit = mix(vec3(0.16, 0.19, 0.26), mix(vec3(1.15, 1.22, 1.32), vec3(1.0, 0.48, 0.25), warmth), daylight);
	vec3 cloud = mix(shade, lit, tint) + vec3(0.28, 0.17, 0.08) * pow(backlight, 12.0) * daylight;
	float moon_dot = dot(view, -sun_direction);
	float moon = smoothstep(0.99983, 0.99987, moon_dot) * (1.0 - daylight);
	if (cloud_alpha + moon < 0.002) {
		discard;
	}
	ALBEDO = mix(vec3(1.4, 1.52, 1.62) * moon, cloud, cloud_alpha);
	ALPHA = moon * (1.0 - cloud_alpha) + cloud_alpha;
}
