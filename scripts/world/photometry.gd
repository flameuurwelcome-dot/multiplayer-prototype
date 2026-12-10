extends RefCounted

const SUN_LUX := 100000.0
const MOON_LUX := 0.12
const EXPOSURE_ISO := 100.0
# Godot uses this conversion for CameraAttributesPractical.
const NORMALIZATION := EXPOSURE_ISO / 3072007.0
const LEGACY_LIGHTMAP_SCALE := { "garage_compiled": 0.004, "garage": 0.004, "market_world": 0.0042, "studio": 0.008 }


static func physical_units() -> bool:
	return ProjectSettings.get_setting("rendering/lights_and_shadows/use_physical_light_units", false)


static func direct_lux(zenith: float, elevation: float) -> float:
	if elevation <= 0.0:
		return 0.0
	# Kasten–Young optical air mass, with a representative broadband extinction.
	var degrees := rad_to_deg(asin(clampf(elevation, 0.0, 1.0)))
	var air_mass := 1.0 / (elevation + 0.50572 * pow(degrees + 6.07995, -1.6364))
	return zenith * exp(-0.19 * (air_mass - 1.0)) * smoothstep(0.0, 0.022, elevation)


static func render_energy(lamp: Light3D) -> float:
	if not physical_units():
		return lamp.light_energy
	var intensity := lamp.get_param(Light3D.PARAM_INTENSITY) * lamp.light_energy * NORMALIZATION
	if lamp is SpotLight3D:
		intensity /= PI
	elif lamp is OmniLight3D:
		intensity /= 4.0 * PI
	return intensity / PI


static func render_color(lamp: Light3D) -> Color:
	var tint := lamp.light_color.srgb_to_linear()
	return tint * lamp.get_correlated_color().srgb_to_linear() if physical_units() else tint


static func calibrate_fixture(lamp: Light3D, lumens: float, kelvin: float) -> void:
	if not physical_units() or lamp.light_energy <= 0.0:
		return
	# Keep the authored energy as the dimmer so controls, animation and saved rigs still work.
	lamp.set_param(Light3D.PARAM_INTENSITY, lumens / lamp.light_energy)
	lamp.light_temperature = kelvin
	if lamp is SpotLight3D:
		lamp.spot_attenuation = 2.0
	elif lamp is OmniLight3D:
		lamp.omni_attenuation = 2.0


static func calibrate_map(world: Node3D, profile: String) -> void:
	if not physical_units():
		return
	for lamp: Light3D in world.find_children("*", "Light3D", true, false):
		if not (lamp is SpotLight3D or lamp is OmniLight3D):
			continue
		var lumens := 4000.0
		var kelvin := 4000.0
		var section := str(lamp.get_parent().name)
		match profile:
			"garage", "garage_compiled":
				lumens = 1200.0 if lamp is OmniLight3D else 4200.0
			"market_world":
				match section:
					"FuelCanopy":
						lumens = 10000.0
					"PracticeCourt":
						lumens = 12000.0
					"VergeRetainingWalls":
						lumens = 6500.0
			"studio":
				match lamp.name:
					&"Stage key":
						lumens = 18000.0
					&"Stage rim":
						lumens = 12000.0
					&"Stage fill":
						lumens = 16000.0
					&"Backdrop wash":
						lumens = 15000.0
					_:
						lumens = 2300.0
				kelvin = 5600.0
		calibrate_fixture(lamp, float(lamp.get_meta(&"fixture_lumens", lumens)),
				float(lamp.get_meta(&"fixture_kelvin", kelvin)))
	var lightmap := world.get_node_or_null("LightmapGI") as LightmapGI
	if lightmap and lightmap.light_data:
		var probes: Dictionary = lightmap.light_data.get("probe_data")
		if is_equal_approx(probes.get("baked_exposure", 0.0), 1.0) and LEGACY_LIGHTMAP_SCALE.has(profile):
			probes.baked_exposure = NORMALIZATION / float(LEGACY_LIGHTMAP_SCALE[profile])
		if probes.has("baked_exposure"):
			# Godot applies baked exposure to the atlas, but reads the probe coefficients as-is.
			var scale := NORMALIZATION / maxf(float(probes.baked_exposure), 0.000001)
			var coefficients: PackedColorArray = probes.sh
			for index in coefficients.size():
				coefficients[index] *= scale
			probes.sh = coefficients
			var calibrated := lightmap.light_data.duplicate() as LightmapGIData
			calibrated.set("probe_data", probes)
			lightmap.light_data = calibrated


static func atlas_scale(data: LightmapGIData) -> float:
	if not physical_units():
		return 1.0
	return NORMALIZATION / maxf(float(data.get("probe_data").get("baked_exposure", 1.0)), 0.000001)
