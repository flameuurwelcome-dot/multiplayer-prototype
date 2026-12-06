shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back;
// Car windows and lamp covers: tinted, see-through looking straight at them and a mirror
// at a glancing angle. Dents as in car_body.gdshader.

uniform vec3 albedo : source_color = vec3(0.02, 0.025, 0.03);
uniform float clear : hint_range(0.0, 1.0) = 0.5; // how see-through, looking straight at it

instance uniform vec4 dent_0 = vec4(0.0);
instance uniform vec4 dent_1 = vec4(0.0);
instance uniform vec4 dent_2 = vec4(0.0);
instance uniform vec4 dent_3 = vec4(0.0);
instance uniform vec4 dent_4 = vec4(0.0);
instance uniform vec4 dent_5 = vec4(0.0);
instance uniform vec4 push_0 = vec4(0.0);
instance uniform vec4 push_1 = vec4(0.0);
instance uniform vec4 push_2 = vec4(0.0);
instance uniform vec4 push_3 = vec4(0.0);
instance uniform vec4 push_4 = vec4(0.0);
instance uniform vec4 push_5 = vec4(0.0);

void dent(vec4 at, vec4 push, inout vec3 point, inout vec3 normal) {
	vec3 from = point - at.xyz;
	float far = length(from) / max(at.w, 0.001);
	if (at.w <= 0.0 || far >= 1.0) {
		return;
	}
	float depth = (1.0 - far * far) * (1.0 - far * far);
	vec3 slope = -4.0 * (1.0 - far * far) * from / (at.w * at.w);
	point += push.xyz * depth;
	normal = normalize(normal - slope * dot(push.xyz, normal) / max(1.0 + dot(push.xyz, slope), 0.25));
}

void vertex() {
	vec3 point = VERTEX;
	vec3 normal = NORMAL;
	dent(dent_0, push_0, point, normal);
	dent(dent_1, push_1, point, normal);
	dent(dent_2, push_2, point, normal);
	dent(dent_3, push_3, point, normal);
	dent(dent_4, push_4, point, normal);
	dent(dent_5, push_5, point, normal);
	VERTEX = point;
	NORMAL = normal;
}

void fragment() {
	float facing = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	ALBEDO = albedo;
	METALLIC = 0.0;
	ROUGHNESS = 0.03;
	SPECULAR = 0.7;
	ALPHA = mix(0.95, 1.0 - clear, facing);
}
