extends Node3D

## The physical sky and its reflection cubemap are only refreshed when the sun moves.
## Cloud drift lives in a separate, depth-tested pass so it can stay smooth at any FPS.

signal clock_changed

const Photometry := preload("res://scripts/world/photometry.gd")
const HOURS_PER_SECOND := 0.02
const REFRESH_PERIOD := 0.25
const METER_GREY := 0.16

var hour := 14.0
var cycling := false
@export var indoor := false
var environment: Environment
var sun: DirectionalLight3D
var moon: DirectionalLight3D
var _cloud_material: ShaderMaterial
var _sky_material: ShaderMaterial
var _remaining := 0.0
var _exposure: CameraAttributesPractical
var _reference := 0.2
var _profile: String
var _physical := false
var _fixed_exposure := false
var _market_sky: DirectionalLight3D
var _market_bounce: DirectionalLight3D


func _ready() -> void:
	var world_environment: WorldEnvironment = $WorldEnvironment
	environment = world_environment.environment
	if not environment.resource_local_to_scene:
		environment = environment.duplicate()
		world_environment.environment = environment
	var world := get_parent() as Node3D
	_profile = world.scene_file_path.get_file().get_basename()
	_physical = Photometry.physical_units()
	_fixed_exposure = "menu_preview" in world and world.menu_preview
	_exposure = CameraAttributesPractical.new()
	_exposure.exposure_sensitivity = Photometry.EXPOSURE_ISO
	_exposure.auto_exposure_scale = METER_GREY
	_exposure.auto_exposure_speed = 1.55
	world_environment.camera_attributes = _exposure
	Photometry.calibrate_map(world, _profile)
	if _physical:
		environment.glow_intensity = 0.16
		environment.glow_hdr_luminance_cap = 3.5
		environment.glow_hdr_threshold = 1.8
	if indoor:
		_reference = 0.0012 if _physical else 0.10
		if _profile == "studio":
			_reference = 0.00135 if _physical else 0.14
		if _fixed_exposure:
			_reference = 0.00105 if _physical else METER_GREY
		if _physical:
			environment.ambient_light_energy *= 0.005
			environment.fog_light_energy *= 0.004
			environment.volumetric_fog_emission_energy *= 0.004
			environment.background_intensity = 25.0
		_update_meter()
		set_process(false)
		return
	sun = $Sun
	moon = $Moon
	moon.add_to_group("sun")
	moon.light_color = Color("#cedbfa")
	moon.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	moon.directional_shadow_split_1 = 0.24
	moon.directional_shadow_blend_splits = true
	if _physical:
		environment.background_intensity = 1.0 / Photometry.NORMALIZATION
		sun.set_param(Light3D.PARAM_INTENSITY, Photometry.SUN_LUX)
		moon.set_param(Light3D.PARAM_INTENSITY, Photometry.MOON_LUX)
		sun.light_angular_distance = 0.53
		moon.light_angular_distance = 0.52
		sun.light_color = Color.WHITE
		moon.light_color = Color.WHITE
		moon.light_temperature = 4300.0
		if _profile == "market_world":
			# Lightmap receivers skip Environment ambient. Both surfaces and props need the same fill.
			_market_sky = _make_sky_fill("Skylight", Vector3(-0.32, 0.79, 0.45))
			_market_bounce = _make_sky_fill("GroundBounce", Vector3(0.43, -0.79, -0.30))
			environment.ambient_light_source = Environment.AMBIENT_SOURCE_DISABLED
	_sky_material = environment.sky.sky_material
	_cloud_material = $CloudDeck.material_override
	configure(hour, cycling)


func _make_sky_fill(light_name: String, direction: Vector3) -> DirectionalLight3D:
	# shortcut: shadowless fill approximates the open canopy and glazed storefront. Use baked sky visibility for enclosed additions.
	var light := DirectionalLight3D.new()
	light.name = light_name
	light.basis = Basis.looking_at(-direction.normalized())
	light.light_specular = 0.0
	light.light_volumetric_fog_energy = 0.0
	light.light_bake_mode = Light3D.BAKE_DISABLED
	light.sky_mode = DirectionalLight3D.SKY_MODE_LIGHT_ONLY
	add_child(light)
	return light


func set_auto_exposure(enabled: bool) -> void:
	_exposure.auto_exposure_enabled = enabled and not _fixed_exposure
	# Tone mapping applies the fixed gain to ambient, sky and emissive effects together.
	environment.tonemap_exposure = 1.0 if _exposure.auto_exposure_enabled else METER_GREY / _reference


func _update_meter() -> void:
	var minimum := _reference * 0.30
	var maximum := _reference * 4.0
	if _physical:
		minimum = minf(minimum, 0.00040 if indoor else 0.00036)
		if indoor:
			# Keep small, bright fixture lenses from pulling the whole room into silhouette.
			maximum = _reference * 0.85
		elif _profile in ["range", "flat"]:
			var dark := 1.0 - smoothstep(0.000035, 0.001, _reference)
			minimum = lerpf(minimum, 0.0000012, dark)
			maximum = lerpf(maximum, 0.0000031, dark)
	# Practical attributes convert ISO to normalized linear luminance using ISO / 800.
	_exposure.auto_exposure_min_sensitivity = minimum * 800.0
	_exposure.auto_exposure_max_sensitivity = maximum * 800.0
	if not _exposure.auto_exposure_enabled:
		environment.tonemap_exposure = METER_GREY / _reference


func configure(value: float, advance: bool) -> void:
	var wrapped := fposmod(value, 24.0)
	var clock_updated := not is_equal_approx(hour, wrapped) or cycling != advance
	hour = wrapped
	cycling = advance
	set_process(advance)
	if sun:
		_refresh()
	if clock_updated:
		clock_changed.emit()


func _process(delta: float) -> void:
	hour = fposmod(hour + delta * HOURS_PER_SECOND, 24.0)
	_remaining -= delta
	if sun and _remaining <= 0.0:
		_refresh()


func _refresh() -> void:
	_remaining = REFRESH_PERIOD
	var angle := (hour - 6.0) * TAU / 24.0
	var path := Vector3.BACK.rotated(Vector3.UP, deg_to_rad(-32))
	var up := Vector3.UP.rotated(path, deg_to_rad(21))
	var east := path.cross(up).normalized()
	var to_sun := up * sin(angle) + east * cos(angle)
	var daylight := smoothstep(-0.12, 0.32, to_sun.y)
	var sunset := 1.0 - smoothstep(0.02, 0.45, to_sun.y)
	var to_moon := Vector3(-to_sun.x, -to_sun.y * 0.58, -to_sun.z).normalized()
	var moonlight := smoothstep(0.0, 0.28, to_moon.y)
	sun.basis = Basis.looking_at(-to_sun)
	moon.basis = Basis.looking_at(-to_moon)
	if _physical:
		sun.light_energy = Photometry.direct_lux(Photometry.SUN_LUX, to_sun.y) / Photometry.SUN_LUX
		moon.light_energy = Photometry.direct_lux(Photometry.MOON_LUX, to_moon.y) / Photometry.MOON_LUX
		sun.light_temperature = lerpf(2200.0, 5750.0, smoothstep(0.025, 0.55, to_sun.y))
		var diffuse_lux := 12500.0 * smoothstep(-0.026, 0.72, to_sun.y)
		diffuse_lux += 350.0 * smoothstep(-0.14, 0.026, to_sun.y) + 0.001 + 0.025 * moonlight
		environment.ambient_light_energy = diffuse_lux * Photometry.NORMALIZATION / PI
		if _market_sky:
			_market_sky.light_intensity_lux = diffuse_lux * 1.15
			_market_sky.light_color = Color("#c9dcf3")
			_market_bounce.light_intensity_lux = diffuse_lux * 0.60
			_market_bounce.light_color = Color("#e6d1bb")
		var sky_scale := clampf(environment.ambient_light_energy * 5.0, 0.000020, 0.90)
		# Sky background intensity also scales all lightmap probes in Godot's renderer.
		_sky_material.set_shader_parameter("radiance_scale", sky_scale)
		environment.fog_light_energy = sky_scale
		_cloud_material.set_shader_parameter("radiance_scale", sky_scale)
		var night_reference := 0.000022 if _market_sky else 0.000013
		_reference = maxf(night_reference, Photometry.render_energy(sun) * 0.21 + sky_scale * 0.18)
	else:
		sun.light_energy = 1.10 * smoothstep(-0.025, 0.30, to_sun.y)
		moon.light_energy = 0.36 * moonlight
		sun.light_color = Color("#fff2e4").lerp(Color("#ffab70"), sunset * 0.74)
		environment.ambient_light_energy = lerpf(0.14, 0.44, daylight)
		_reference = lerpf(0.11, 0.36, daylight)
	sun.visible = sun.light_energy > 0.0
	moon.visible = moon.light_energy > 0.0
	environment.ambient_light_color = Color("#8b9ab6").lerp(Color("#c9d6eb"), daylight)
	environment.fog_light_color = Color("#283448").lerp(Color("#859eb9"), daylight)
	_sky_material.set_shader_parameter("sun_direction", to_sun)
	_sky_material.set_shader_parameter("moon_direction", to_moon)
	_cloud_material.set_shader_parameter("sun_direction", to_sun)
	_cloud_material.set_shader_parameter("moon_direction", to_moon)
	_cloud_material.set_shader_parameter("moonlight", moonlight)
	_cloud_material.set_shader_parameter("daylight", daylight)
	_cloud_material.set_shader_parameter("warmth", sunset * smoothstep(-0.16, 0.02, to_sun.y))
	_update_meter()
