shader_type spatial;
// The sedan's body texture with its red paint swapped for another colour.

uniform sampler2D body : source_color, filter_linear_mipmap_anisotropic;
uniform vec3 paint : source_color = vec3(0.03, 0.2, 0.95);
uniform float gloss = 0.03;

void fragment() {
	vec3 base = texture(body, UV).rgb;
	float grey = min(base.g, base.b);
	ALBEDO = vec3(grey) + paint * max(base.r - grey, 0.0) * 1.25;
	ROUGHNESS = gloss;
	SPECULAR = 0.59;
}
