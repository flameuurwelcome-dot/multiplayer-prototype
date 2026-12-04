shader_type canvas_item;
render_mode unshaded, blend_disabled;

uniform mat3 camera_basis;
uniform mat4 inverse_projection;
uniform vec3 camera_origin;

uniform sampler2D cover_texture : filter_linear_mipmap, repeat_enable;
uniform sampler3D erosion_texture : filter_linear, repeat_enable;
uniform vec3 sun_direction = vec3(0.3, 0.8, 0.5);
uniform float daylight = 1.0;
uniform float warmth = 0.0;
uniform int march_steps = 8;

const float BASE = 335.0;
const float TOP = 520.0;

float density_at(vec3 pos, float lod) {
	float height = (pos.y - BASE) / (TOP - BASE);
	vec2 uv = pos.xz * 0.00061;
	float cover = textureLod(cover_texture, uv, lod).r;
	float profile = smoothstep(0.0, 0.30, height) * (1.0 - smoothstep(0.61, 1.0, height));
	float shape = cover + 0.23 * profile - 0.73;
	if (shape < -0.09) {
		return 0.0;
	}
	float erosion = textureLod(erosion_texture, pos * 0.0036, 0.0).r;
	return clamp((shape + (erosion - 0.53) * 0.38) * 4.0, 0.0, 1.0) * profile;
}

void fragment() {
	vec2 ndc = vec2(UV.x * 2.0 - 1.0, 1.0 - UV.y * 2.0);
	vec4 ray = inverse_projection * vec4(ndc, 1.0, 1.0);
	vec3 view = normalize(camera_basis * ray.xyz);
	vec3 origin = camera_origin;
	float transmittance = 1.0;
	vec3 incident = vec3(0.0);
	if (abs(view.y) > 0.024) {
		float a = (BASE - origin.y) / view.y;
		float b = (TOP - origin.y) / view.y;
		float start = max(min(a, b), 0.0);
		float end = min(max(a, b), 4200.0);
		if (end > start) {
			float step_size = (end - start) / float(march_steps);
			vec3 wind = vec3(2.1, 0.0, 0.8) * TIME;
			float lod = log2(max(start * 0.00054, 1.0));
			float phase = 0.77 + 0.56 * pow(max(dot(view, sun_direction), 0.0), 7.0);
			vec3 fill = mix(vec3(0.018, 0.027, 0.049), vec3(0.37, 0.46, 0.60), daylight);
			vec3 sun_color = mix(vec3(0.97, 0.98, 0.97), vec3(1.08, 0.63, 0.36), warmth);
			float jitter = fract(52.9829189 * fract(dot(FRAGCOORD.xy, vec2(0.06711056, 0.00583715))));
			for (int i = 0; i < march_steps; i++) {
				float depth = start + (float(i) + mix(0.37, 0.63, jitter)) * step_size;
				vec3 pos = origin + wind + view * depth;
				float density = density_at(pos, lod);
				if (density > 0.005) {
					float shadow = density_at(pos + sun_direction * 43.0, lod);
					float scattered = exp(-2.5 * shadow - 0.87 * density);
					vec3 light = fill + sun_color * scattered * phase * daylight;
					float opacity = 1.0 - exp(-density * step_size * 0.019);
					incident += light * opacity * transmittance;
					transmittance *= 1.0 - opacity;
				}
				if (transmittance < 0.035) {
					break;
				}
			}
			float distance_fade = 1.0 - smoothstep(2000.0, 4200.0, start);
			incident *= distance_fade;
			transmittance = mix(1.0, transmittance, distance_fade);
		}
	}
	// Premultiply before upsampling so cloud edges stay clean against the sky.
	COLOR = vec4(incident * 0.5, 1.0 - transmittance);
}
