shader_type spatial;
// Every solid part of a car: paint under a clear coat, trim, rubber, metal, lamps.
// Up to six dents push the surface in where the car has been hit (car.gd sets them on
// the mesh, in the mesh's own space), and a spawned car can be given its own paint.

uniform vec3 albedo : source_color = vec3(0.5);
uniform float metallic : hint_range(0.0, 1.0) = 0.0;
uniform float roughness : hint_range(0.0, 1.0) = 0.5;
uniform float coat : hint_range(0.0, 1.0) = 0.0;
uniform float glow = 0.0; // lamps: how brightly the colour shines
uniform float brake_glow = 0.0; // added while the driver brakes
uniform float painted : hint_range(0.0, 1.0) = 0.0; // takes the car's own paint colour

instance uniform vec4 paint : source_color = vec4(0.0); // rgb, and how much of it (0 keeps the model's)
instance uniform float braking = 0.0;
instance uniform vec4 dent_0 = vec4(0.0); // where and how wide
instance uniform vec4 dent_1 = vec4(0.0);
instance uniform vec4 dent_2 = vec4(0.0);
instance uniform vec4 dent_3 = vec4(0.0);
instance uniform vec4 dent_4 = vec4(0.0);
instance uniform vec4 dent_5 = vec4(0.0);
instance uniform vec4 push_0 = vec4(0.0); // which way and how deep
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
	// Deepest in the middle, level at the rim, and crumpled rather than a smooth bowl.
	float crumple = 0.8 + 0.2 * sin(dot(point, vec3(31.0, 47.0, 23.0)));
	float depth = (1.0 - far * far) * (1.0 - far * far) * crumple;
	vec3 slope = -4.0 * (1.0 - far * far) * from / (at.w * at.w) * crumple
			+ (1.0 - far * far) * (1.0 - far * far) * 0.2 * cos(dot(point, vec3(31.0, 47.0, 23.0))) * vec3(31.0, 47.0, 23.0) * 0.35;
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
	ALBEDO = mix(albedo, paint.rgb, paint.a * painted);
	METALLIC = metallic;
	ROUGHNESS = roughness;
	CLEARCOAT = coat;
	CLEARCOAT_ROUGHNESS = 0.04;
	EMISSION = albedo * (glow + brake_glow * braking);
}
