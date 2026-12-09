shader_type spatial;
render_mode unshaded, fog_disabled, cull_disabled;

uniform sampler2DArray fixture_lightmap : filter_linear, repeat_disable;
uniform sampler2D static_depth : filter_nearest, repeat_disable;
uniform vec3 depth_origin;
uniform mat3 depth_basis;
uniform float depth_extent;
uniform float depth_range;
uniform vec3 sunlight;
uniform int page;
uniform int coefficient;
uniform bool receiver = false;
uniform bool keep_fixture_bounce = true;
uniform sampler2DArray studio_depth : filter_nearest, repeat_disable;
uniform mat4 studio_views[40];
uniform vec4 studio_settings[40]; // tan(half-FOV), range, angular falloff, distance falloff
uniform vec3 studio_colors[40];
uniform int studio_count = 0;

varying vec3 world_point;
varying vec3 world_normal;

vec3 studio_light(vec3 at, vec3 normal) {
	vec3 total = vec3(0.0);
	vec2 resolution = vec2(textureSize(studio_depth, 0).xy);
	for (int i = 0; i < studio_count; i++) {
		mat4 inverse_light = studio_views[i];
		vec4 settings = studio_settings[i];
		vec3 local = (inverse_light * vec4(at + normal * 0.045, 1.0)).xyz;
		float distance = length(local);
		if (local.z > -0.06 || distance >= settings.y) {
			continue;
		}
		vec3 ray = -local / distance;
		float cone_end = inversesqrt(1.0 + settings.x * settings.x);
		float angular = clamp((ray.z - cone_end) / (1.0 - cone_end), 0.0, 1.0);
		vec3 local_normal = normalize(mat3(inverse_light) * normal);
		float incidence = max(dot(local_normal, ray), 0.0);
		if (angular <= 0.0 || incidence <= 0.025) {
			continue;
		}
		float w = -local.z * settings.x * 2.0;
		vec2 uv = vec2(local.x, -local.y) / w + 0.5;
		ivec2 pixel = ivec2(uv * resolution);
		float visibility = 0.0;
		for (int y = -1; y <= 1; y++) {
			for (int x = -1; x <= 1; x++) {
				ivec2 tap = clamp(pixel + ivec2(x, y), ivec2(0), ivec2(resolution) - ivec2(1));
				vec2 z = texelFetch(studio_depth, ivec3(tap, i), 0).rg;
				vec2 offset = ((vec2(tap) + 0.5) / resolution - uv) * vec2(w, -w);
				float projected_depth = -local.z + dot(local_normal.xy, offset) * ray.z / max(incidence, 0.12);
				visibility += step(projected_depth - 0.035, (z.x + z.y / 256.0) * settings.y);
			}
		}
		float weight = pow(max(0.0, 1.0 - pow(distance / settings.y, 4.0)), 2.0);
		float attenuation = weight * pow(max(distance, 1.0), -settings.w) * (1.0 - pow(1.0 - angular, settings.z));
		total += studio_colors[i] * (visibility * incidence * attenuation / 9.0);
	}
	return total;
}

void vertex() {
	world_point = VERTEX;
	world_normal = NORMAL;
	POSITION = vec4(UV * 2.0 - 1.0, receiver ? 0.8 : 0.1, 1.0);
}

void fragment() {
	float layer = float(page * 4);
	vec3 original = texture(fixture_lightmap, vec3(UV, layer + float(coefficient))).rgb;
	if (!keep_fixture_bounce) {
		original = coefficient == 0 ? vec3(0.0) : vec3(0.5);
	}
	if (receiver && studio_count > 0) {
		vec3 direct = studio_light(world_point, normalize(world_normal));
		if (coefficient == 0) {
			original += direct;
		} else if (keep_fixture_bounce) {
			vec3 base = texture(fixture_lightmap, vec3(UV, layer)).rgb;
			original = mix(original, vec3(0.5), direct / max(base + direct, vec3(0.0001)));
		}
	} else if (receiver) {
		vec3 normal = normalize(world_normal);
		mat3 world_to_depth = transpose(depth_basis);
		vec3 direction = depth_basis[2];
		vec3 local = world_to_depth * (world_point + normal * 0.045 - depth_origin);
		vec3 local_normal = world_to_depth * normal;
		vec2 sample_uv = vec2(local.x, -local.y) / depth_extent + 0.5;
		ivec2 depth_size = textureSize(static_depth, 0);
		ivec2 center = ivec2(sample_uv * vec2(depth_size));
		float lit = 0.0;
		for (int y = -1; y <= 1; y++) {
			for (int x = -1; x <= 1; x++) {
				ivec2 tap = clamp(center + ivec2(x, y), ivec2(0), depth_size - ivec2(1));
				vec2 depth = texelFetch(static_depth, tap, 0).rg;
				float blocker = (depth.x + depth.y / 256.0) * depth_range;
				// Compare each sample at the receiver plane's depth at that pixel, including on sloped roofs.
				vec2 offset = ((vec2(tap) + 0.5) / vec2(depth_size) - sample_uv) * depth_extent * vec2(1.0, -1.0);
				float receiver_depth = -local.z + dot(local_normal.xy, offset) / max(local_normal.z, 0.12);
				lit += step(receiver_depth - 0.025, blocker);
			}
		}
		float facing = max(dot(normal, direction), 0.0);
		vec3 light = sunlight * (lit / 9.0);
		vec3 direct_light = light * facing;
		vec3 base = texture(fixture_lightmap, vec3(UV, layer)).rgb;
		// Keep both the fixture directions and the sun's response to material normals.
		vec3 lobe = min(light * 0.45 * smoothstep(0.0, 0.12, facing), (base + direct_light) * 1.5);
		vec3 constant = direct_light - lobe * facing;
		if (coefficient == 0) {
			original += constant;
		} else {
			// Godot stores the Y, Z and X lobe coefficients relative to the first layer.
			float axis = coefficient == 1 ? direction.y : (coefficient == 2 ? direction.z : direction.x);
			vec3 weighted = (original - vec3(0.5)) * base + lobe * (axis / 8.0);
			original = clamp(vec3(0.5) + weighted / max(base + constant, vec3(0.0001)), 0.0, 1.0);
		}
	}
	ALBEDO = original;
}
