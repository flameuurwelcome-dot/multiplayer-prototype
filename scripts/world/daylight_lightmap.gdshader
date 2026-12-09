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

varying vec3 world_point;
varying vec3 world_normal;

void vertex() {
	world_point = VERTEX;
	world_normal = NORMAL;
	POSITION = vec4(UV * 2.0 - 1.0, receiver ? 0.8 : 0.1, 1.0);
}

void fragment() {
	float layer = float(page * 4);
	vec3 original = texture(fixture_lightmap, vec3(UV, layer + float(coefficient))).rgb;
	if (receiver) {
		vec3 normal = normalize(world_normal);
		vec3 local = transpose(depth_basis) * (world_point + normal * 0.045 - depth_origin);
		vec2 sample_uv = vec2(local.x, -local.y) / depth_extent + 0.5;
		vec2 texel = 1.0 / vec2(textureSize(static_depth, 0));
		float lit = 0.0;
		for (int y = -1; y <= 1; y++) {
			for (int x = -1; x <= 1; x++) {
				vec2 depth = texture(static_depth, sample_uv + vec2(float(x), float(y)) * texel).rg;
				float blocker = (depth.x + depth.y / 255.0) * depth_range;
				lit += step(-local.z - 0.025, blocker);
			}
		}
		vec3 direction = depth_basis[2];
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
