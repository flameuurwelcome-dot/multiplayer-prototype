shader_type spatial;
render_mode diffuse_burley;

uniform sampler2D meadow_map : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D meadow_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D trail_map : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D trail_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D cliff_map : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D cliff_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D snow_map : source_color, filter_linear_mipmap, repeat_enable;
uniform vec4 tracks[2];

varying vec3 world_pos;
varying vec3 world_normal;
varying vec3 terrain_variation;

float hash(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float noise_at(vec2 p) {
	vec2 cell = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(cell), hash(cell + vec2(1.0, 0.0)), f.x),
		mix(hash(cell + vec2(0.0, 1.0)), hash(cell + vec2(1.0)), f.x), f.y);
}

float distance_to_track(vec2 p, vec4 track) {
	vec2 heading = track.zw - track.xy;
	vec2 offset = p - track.xy;
	float along = clamp(dot(offset, heading) / dot(heading, heading), 0.0, 1.0);
	float bend = sin(along * TAU) * sin(along * PI) * 3.0;
	return length(offset - heading * along - normalize(vec2(heading.y, -heading.x)) * bend);
}

vec2 normal_gradient(sampler2D map, vec2 uv, vec2 dx, vec2 dy) {
	vec2 slope = textureGrad(map, uv, dx, dy).rg * 2.0 - 1.0;
	return slope / sqrt(max(1.0 - dot(slope, slope), 0.30));
}

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = MODEL_NORMAL_MATRIX * NORMAL;
	terrain_variation.x = noise_at(world_pos.xz * 0.035);
	terrain_variation.y = noise_at(world_pos.xz * 0.012 + vec2(25.7, 13.6));
	terrain_variation.z = noise_at(world_pos.xz * 0.110 + vec2(16.8, -14.3));
}

void fragment() {
	vec3 n = normalize(world_normal);
	vec3 dx = dFdx(world_pos);
	vec3 dy = dFdy(world_pos);
	float altitude = world_pos.y + terrain_variation.y * 14.0;
	float stone = max(smoothstep(0.23, 0.64, 1.0 - n.y), smoothstep(17.0, 57.0, altitude));
	float view_distance = length(world_pos - CAMERA_POSITION_WORLD);
	vec3 albedo = vec3(0.0);
	float roughness = 0.9;
	vec3 bump = vec3(0.0);
	if (stone < 0.995) {
		float meadow_tile = 2.05;
		vec2 uv = world_pos.xz / meadow_tile;
		vec4 grass = textureGrad(meadow_map, uv, dx.xz / meadow_tile, dy.xz / meadow_tile);
		float dense = smoothstep(0.4, 0.9, COLOR.r);
		vec3 meadow_tint = mix(vec3(0.95, 0.91, 0.61), vec3(0.78, 0.91, 0.69), dense);
		albedo = grass.rgb * meadow_tint * mix(0.82, 1.16, terrain_variation.y);
		roughness = grass.a;
		float detail = 1.0 - smoothstep(85.0, 240.0, view_distance);
		if (detail > 0.001) {
			vec2 meadow_bump = normal_gradient(meadow_normal, uv, dx.xz / meadow_tile, dy.xz / meadow_tile);
			bump = vec3(meadow_bump.x, 0.0, meadow_bump.y) * detail * 0.73;
		}

		float worn = 0.0;
		if (world_pos.x > -27.0 && world_pos.x < 82.0 && world_pos.z > -22.0 && world_pos.z < 24.0) {
			float path_distance = min(distance_to_track(world_pos.xz, tracks[0]), distance_to_track(world_pos.xz, tracks[1]));
			worn = 1.0 - smoothstep(1.2, 3.3, path_distance + 1.05 * terrain_variation.z);
		}
		float clearing = 1.0 - smoothstep(25.0, 121.0, dot(world_pos.xz, world_pos.xz));
		float dirt = max(worn * 0.86, clearing * 0.94);
		dirt = max(dirt, (1.0 - dense) * smoothstep(0.49, 0.84, terrain_variation.x) * 0.41);
		if (dirt > 0.01) {
			vec2 gravel_uv = world_pos.xz / 3.0;
			vec4 gravel = textureGrad(trail_map, gravel_uv, dx.xz / 3.0, dy.xz / 3.0);
			albedo = mix(albedo, gravel.rgb * vec3(0.74, 0.71, 0.66), dirt);
			roughness = mix(roughness, gravel.a, dirt);
			if (detail > 0.001) {
				vec2 gravel_bump = normal_gradient(trail_normal, gravel_uv, dx.xz / 3.0, dy.xz / 3.0);
				bump = mix(bump, vec3(gravel_bump.x, 0.0, gravel_bump.y) * detail * 0.75, dirt);
			}
		}
	}

	if (stone > 0.01) {
		vec3 weights = pow(abs(n), vec3(4.0));
		vec3 scale = vec3(1.0 / 15.0, 1.0 / 11.0, 1.0 / 15.0);
		vec3 rock = world_pos * scale;
		vec3 rx = dx * scale;
		vec3 ry = dy * scale;
		weights = max(weights - 0.037, vec3(0.0));
		weights /= dot(weights, vec3(1.0));
		vec4 stone_color = vec4(0.0);
		vec3 rock_bump = vec3(0.0);
		float detail = 1.0 - smoothstep(95.0, 285.0, view_distance);
		if (weights.x > 0.0) {
			stone_color += textureGrad(cliff_map, rock.zy, rx.zy, ry.zy) * weights.x;
			if (detail > 0.001) {
				vec2 bx = normal_gradient(cliff_normal, rock.zy, rx.zy, ry.zy);
				rock_bump += vec3(0.0, bx.y, bx.x) * weights.x;
			}
		}
		if (weights.y > 0.0) {
			stone_color += textureGrad(cliff_map, rock.xz, rx.xz, ry.xz) * weights.y;
			if (detail > 0.001) {
				vec2 by = normal_gradient(cliff_normal, rock.xz, rx.xz, ry.xz);
				rock_bump += vec3(by.x, 0.0, by.y) * weights.y;
			}
		}
		if (weights.z > 0.0) {
			stone_color += textureGrad(cliff_map, rock.xy, rx.xy, ry.xy) * weights.z;
			if (detail > 0.001) {
				vec2 bz = normal_gradient(cliff_normal, rock.xy, rx.xy, ry.xy);
				rock_bump += vec3(bz.x, bz.y, 0.0) * weights.z;
			}
		}
		float beds = sin(world_pos.y * 0.39 + world_pos.x * 0.08 + world_pos.z * 0.034
			+ (terrain_variation.x - 0.5) * 3.5);
		vec3 mineral = mix(vec3(0.65, 0.75, 0.80), vec3(0.81, 0.90, 0.98), terrain_variation.y);
		albedo = mix(albedo, stone_color.rgb * mineral * (0.91 + 0.11 * beds), stone);
		roughness = mix(roughness, stone_color.a, stone);
		bump = mix(bump, rock_bump * (0.82 * detail), stone);
	}

	float snow = smoothstep(93.0, 126.0, world_pos.y + terrain_variation.y * 17.0)
		* smoothstep(0.47, 0.85, n.y + terrain_variation.z * 0.23);
	if (snow > 0.01) {
		vec3 ice = textureGrad(snow_map, world_pos.xz / 18.0, dx.xz / 18.0, dy.xz / 18.0).rgb;
		albedo = mix(albedo, ice * vec3(1.03, 1.07, 1.10), snow);
		roughness = mix(roughness, 0.84, snow);
		bump *= 1.0 - snow * 0.83;
	}
	ALBEDO = albedo;
	ROUGHNESS = max(roughness, 0.67);
	SPECULAR = 0.27;
	NORMAL = normalize(mat3(VIEW_MATRIX) * (n + bump - n * dot(n, bump)));
}
