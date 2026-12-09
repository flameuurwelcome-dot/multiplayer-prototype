shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled;

// The Mega Map's thin and see-through things, which a plain mesh would turn into a shimmer
// of dots: power lines, wire-mesh fences, and lamps seen as points of light from far away.
// A wire and a point of light are never drawn thinner than a pixel: they get fainter instead.
// UV2.x is the style:
//   0 a wire. NORMAL is the way it runs, UV.x the side of it (-1 or 1), UV2.y half its thickness.
//   1 wire mesh. UV is metres along and up the fence.
//   2 a point of light. UV is the corner (-1 to 1), UV2.y how big the lamp is. It is there only at night.

uniform float night = 0.0; // 0 by day, 1 at night
uniform float wire_radiance = 1.0;
uniform float lamp_radiance = 1.0;

varying float cover;

void vertex() {
	float style = floor(UV2.x + 0.5);
	vec4 seen = MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	float pixel = -seen.z * 2.0 / (abs(PROJECTION_MATRIX[1][1]) * VIEWPORT_SIZE.y); // metres across a pixel, that far away
	cover = 1.0;
	if (style == 0.0) {
		vec3 along = normalize((MODELVIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
		vec3 side = normalize(cross(along, seen.xyz));
		float wide = max(UV2.y, pixel * 0.6);
		seen.xyz += side * UV.x * wide;
		cover = UV2.y / wide;
	} else if (style == 2.0) {
		float wide = max(UV2.y, pixel * 1.5);
		seen.xy += UV * wide;
		seen.z += 0.4;
		cover = clamp(UV2.y * UV2.y / (wide * wide) * 40.0, 0.35, 1.0);
	}
	POSITION = PROJECTION_MATRIX * seen;
}

void fragment() {
	float style = floor(UV2.x + 0.5);
	// Wire mesh: two sets of slanting wires 6 cm apart. Too far to tell them apart, it is a haze.
	vec2 slant = vec2(UV.x + UV.y, UV.x - UV.y) / 0.085;
	vec2 pixel = fwidth(slant);
	vec2 from = abs(fract(slant) - 0.5);
	vec2 wires = 1.0 - smoothstep(vec2(0.03), vec2(0.03) + pixel, from);
	float fine = 1.0 - smoothstep(0.25, 0.8, max(pixel.x, pixel.y));
	float mesh = mix(0.14, max(wires.x, wires.y), fine);
	float point = 1.0 - smoothstep(0.15, 1.0, length(UV));
	vec3 colour = COLOR.rgb;
	float alpha = cover;
	if (style == 1.0) {
		alpha = mesh;
	} else if (style == 2.0) {
		alpha = cover * point * point * night;
	}
	if (style < 1.5) {
		colour *= wire_radiance;
	} else {
		colour *= lamp_radiance;
	}
	ALBEDO = colour;
	ALPHA = alpha;
}
