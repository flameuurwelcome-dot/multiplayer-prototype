// Height and control array lookup adapted from the MIT-licensed Terrain3D particle example.
// Copyright © 2023-2026 Cory Petkovsek, Roope Palmroos, and Contributors.
shader_type particles;
render_mode disable_velocity, disable_force;

uniform highp sampler2DArray height_maps : repeat_disable;
uniform highp sampler2DArray control_maps : repeat_disable;
uniform int region_map[1024];
uniform int region_size = 256;
uniform float vertex_spacing = 1.0;
uniform uint rows = 37u;
uniform float spacing = 0.216216;
uniform bool mid_tier = false;
uniform float extent = 353.0; // no grass further than this from the middle of the map
uniform vec2 grass_line = vec2(34.0, 47.0); // grass thins out between these heights and stops

ivec3 terrain_texel(ivec2 point) {
	ivec2 tile = ivec2(floor(vec2(point) / float(region_size)));
	ivec2 layer = tile + 16;
	int index = -1;
	if (all(greaterThanEqual(layer, ivec2(0))) && all(lessThan(layer, ivec2(32)))) {
		index = region_map[layer.y * 32 + layer.x] - 1;
	}
	return ivec3(point - tile * region_size, index);
}

float hash_cell(ivec2 cell, uint salt) {
	uint h = uint(cell.x) * 0x8da6b343u ^ uint(cell.y) * 0xd8163841u ^ salt * 0xcb1ab31fu;
	h = (h ^ (h >> 16u)) * 0x7feb352du;
	h = (h ^ (h >> 15u)) * 0x846ca68bu;
	return float((h ^ (h >> 16u)) & 0x00ffffffu) / 16777216.0;
}

float ground_cover(ivec3 texel) {
	uint control = floatBitsToUint(texelFetch(control_maps, texel, 0).r);
	float blend = float((control >> 14u) & 255u) / 255.0;
	float base = float((control >> 27u) == 0u);
	float above = float(((control >> 22u) & 31u) == 0u);
	return (control & 4u) == 0u ? mix(base, above, blend) : 0.0;
}

void start() {
	ivec2 cell = ivec2(round(EMISSION_TRANSFORM[3].xz / spacing))
		+ ivec2(int(INDEX % rows), int(INDEX / rows)) - int(rows / 2u);
	vec2 jitter = vec2(hash_cell(cell, 1u), hash_cell(cell, 2u)) - 0.5;
	vec2 xz = (vec2(cell) + jitter * 0.96) * spacing;
	vec2 sample_pos = xz / vertex_spacing;
	ivec2 p = ivec2(floor(sample_pos));
	vec2 t = fract(sample_pos);
	ivec3 a = terrain_texel(p);
	ivec3 b = terrain_texel(p + ivec2(1, 0));
	ivec3 c = terrain_texel(p + ivec2(0, 1));
	ivec3 d = terrain_texel(p + ivec2(1, 1));
	ACTIVE = min(min(a.z, b.z), min(c.z, d.z)) >= 0 && max(abs(xz.x), abs(xz.y)) <= extent;
	if (ACTIVE) {
		float mask = mix(mix(ground_cover(a), ground_cover(b), t.x),
			mix(ground_cover(c), ground_cover(d), t.x), t.y);
		vec4 h = vec4(texelFetch(height_maps, a, 0).r, texelFetch(height_maps, b, 0).r,
			texelFetch(height_maps, c, 0).r, texelFetch(height_maps, d, 0).r);
		// The triangle interpolation for blade roots to follow the clipmap surface.
		vec2 slope = t.x + t.y <= 1.0 ? h.yz - h.xx : h.ww - h.zy;
		float height = t.x + t.y <= 1.0 ? h.x + dot(t, slope) : h.w - dot(1.0 - t, slope);
		slope /= vertex_spacing;
		float patch = sin(dot(xz, vec2(0.65, 0.37))) * sin(dot(xz, vec2(-0.47, 0.66)));
		float coverage = smoothstep(0.24, 0.96, mask) * (0.87 + patch * 0.13);
		coverage *= 1.0 - smoothstep(0.37, 0.71, length(slope));
		coverage *= 1.0 - smoothstep(grass_line.x, grass_line.y, height);
		ACTIVE = mask >= 0.28 && hash_cell(cell, 3u) <= coverage;
		float yaw = hash_cell(cell, 4u) * TAU;
		float width = mix(0.79, 1.34, hash_cell(cell, 5u));
		float stretch = mix(0.66, 1.49, hash_cell(cell, 6u)) * (0.98 + patch * 0.25);
		float s = sin(yaw) * width;
		float r = cos(yaw) * width;
		vec2 slope_xz = slope * 0.60;
		TRANSFORM = mat4(vec4(r, dot(vec2(r, -s), slope_xz), -s, 0.0),
			vec4(0.0, stretch, 0.0, 0.0), vec4(s, dot(vec2(s, r), slope_xz), r, 0.0),
			vec4(xz.x, height - 0.037, xz.y, 1.0));
		CUSTOM = vec4(hash_cell(cell, 7u), patch * 0.5 + 0.5, hash_cell(cell, 8u), float(mid_tier));
	}
}
