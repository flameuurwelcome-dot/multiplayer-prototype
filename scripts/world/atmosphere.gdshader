shader_type sky;

uniform sampler2D stars : source_color, filter_linear;
uniform vec3 sun_direction = vec3(0.3, 0.8, 0.5);
uniform vec3 moon_direction = vec3(-0.3, -0.8, -0.5);
uniform float radiance_scale = 1.0;

const vec3 RAYLEIGH = vec3(0.20, 0.37, 0.83);
const vec3 MIE = vec3(0.075);
const float ASYMMETRY = 0.78;

void sky() {
	vec3 view = normalize(EYEDIR);
	float elevation = max(view.y, 0.0);
	float solar_height = sun_direction.y;
	float cos_scatter = clamp(dot(view, sun_direction), -1.0, 1.0);
	float horizon = exp(-elevation * 5.5);

	// Single scattering with an analytic air mass approximation for the view and sun paths.
	float view_mass = 1.0 / (0.24 + 0.76 * pow(elevation, 0.61));
	float sun_mass = 1.0 / (0.13 + 0.87 * max(solar_height, 0.0));
	vec3 sunlight = exp(-(RAYLEIGH + MIE) * (0.39 * sun_mass));
	vec3 transmitted = exp(-(RAYLEIGH + MIE) * (view_mass * 0.83));
	float phase_rayleigh = 0.75 * (1.0 + cos_scatter * cos_scatter);
	float phase_mie = (1.0 - ASYMMETRY * ASYMMETRY) /
			pow(1.0 + ASYMMETRY * ASYMMETRY - 2.0 * ASYMMETRY * cos_scatter, 1.5);
	vec3 scattering = (RAYLEIGH * phase_rayleigh + MIE * phase_mie * 0.14) / (RAYLEIGH + MIE);
	vec3 daylight = 1.72 * sunlight * (1.0 - transmitted) * scattering;

	float day = smoothstep(-0.20, 0.27, solar_height);
	float dusk = (1.0 - smoothstep(0.04, 0.34, solar_height)) * smoothstep(-0.24, -0.012, solar_height);
	float sundisk = smoothstep(0.99992, 0.999975, cos_scatter) * smoothstep(-0.025, 0.0, solar_height);
	vec3 late_light = vec3(0.54, 0.19, 0.061) * dusk * horizon * (0.27 + 0.73 * max(cos_scatter, 0.0));
	vec3 night = mix(vec3(0.004, 0.008, 0.021), vec3(0.012, 0.023, 0.043), horizon);
	if (!AT_CUBEMAP_PASS) {
		float dark = 1.0 - smoothstep(-0.36, -0.13, solar_height);
		night += texture(stars, SKY_COORDS).rgb * dark * smoothstep(-0.015, 0.12, view.y);
	}
	float to_moon = dot(view, moon_direction);
	float moon_visibility = smoothstep(0.0, 0.10, moon_direction.y);
	float moon = smoothstep(0.99989, 0.99993, to_moon) * moon_visibility;
	float moon_halo = pow(max(to_moon, 0.0), 96.0) * moon_visibility;
	vec3 above_ground = mix(night, daylight, day) + late_light + sunlight * sundisk * 7.5
		+ vec3(1.14, 1.29, 1.49) * moon + vec3(0.025, 0.041, 0.07) * moon_halo;
	vec3 below_ground = mix(vec3(0.008, 0.014, 0.023), vec3(0.25, 0.33, 0.37), day);
	COLOR = mix(below_ground, above_ground, smoothstep(-0.21, 0.02, view.y)) * radiance_scale;
}
