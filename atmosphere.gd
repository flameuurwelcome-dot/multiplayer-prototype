extends Node3D

## The physical sky and its reflection cubemap are only refreshed when the sun moves.
## Cloud drift lives in a separate, depth-tested pass so it can stay smooth at any FPS.

const SKY_SHADER := preload("res://atmosphere.gdshader")
const CLOUDS := preload("res://clouds.gdshader")
const HOURS_PER_SECOND := 0.02
const REFRESH_PERIOD := 0.25

var hour := 14.0
var cycling := false
var indoor := false
var environment: Environment
var sun: DirectionalLight3D
var moon: DirectionalLight3D
var _cloud_material: ShaderMaterial
var _sky_material: ShaderMaterial
var _remaining := 0.0


func _ready() -> void:
	if indoor:
		environment = Environment.new()
		environment.background_mode = Environment.BG_COLOR
		environment.background_color = Color("#111618")
		environment.ambient_light_source = Environment.AMBIENT_SOURCE_DISABLED
		environment.ambient_light_energy = 0.0
		environment.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
		environment.sdfgi_read_sky_light = false
		environment.sdfgi_use_occlusion = true
		environment.sdfgi_cascades = 3
		environment.sdfgi_min_cell_size = 0.14
		environment.sdfgi_energy = 2.6
		environment.sdfgi_bounce_feedback = 0.28
		environment.sdfgi_probe_bias = 0.65
		environment.tonemap_mode = Environment.TONE_MAPPER_FILMIC
		environment.ssao_enabled = true
		environment.ssao_radius = 0.8
		environment.ssao_intensity = 1.4
		environment.ssao_light_affect = 0.25
		environment.ssil_radius = 1.6
		environment.fog_light_color = Color.BLACK
		environment.fog_density = 0.004
		environment.volumetric_fog_density = 0.006
		environment.volumetric_fog_length = 40.0
		environment.volumetric_fog_gi_inject = 0.0
		# The console can cut every light at once, so avoid lingering beam history.
		environment.volumetric_fog_temporal_reprojection_enabled = false
		_add_environment()
		set_process(false)
		return

	_sky_material = ShaderMaterial.new()
	_sky_material.shader = SKY_SHADER
	_sky_material.set_shader_parameter("stars", _star_map())
	var sky := Sky.new()
	sky.sky_material = _sky_material
	sky.process_mode = Sky.PROCESS_MODE_INCREMENTAL
	sky.radiance_size = Sky.RADIANCE_SIZE_128

	environment = Environment.new()
	environment.background_mode = Environment.BG_SKY
	environment.sky = sky
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	environment.fog_enabled = true
	environment.fog_density = 0.00043
	environment.fog_sky_affect = 0.0
	environment.fog_aerial_perspective = 0.25
	_add_environment()

	sun = DirectionalLight3D.new()
	sun.name = "Sun"
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 140.0
	sun.add_to_group("sun")
	add_child(sun)

	moon = DirectionalLight3D.new()
	moon.name = "Moon"
	moon.light_color = Color("#aebfec")
	moon.sky_mode = DirectionalLight3D.SKY_MODE_LIGHT_ONLY
	add_child(moon)
	_build_clouds()
	configure(hour, cycling)


func _add_environment() -> void:
	var world_env := WorldEnvironment.new()
	world_env.environment = environment
	world_env.set_meta("indoor", indoor)
	world_env.set_meta("base_fog_density", environment.fog_density)
	world_env.set_meta("base_volumetric_fog_density", environment.volumetric_fog_density)
	world_env.add_to_group("world_environment")
	add_child(world_env)


func configure(value: float, advance: bool) -> void:
	hour = fposmod(value, 24.0)
	cycling = advance
	set_process(advance)
	if sun:
		_refresh()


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
	sun.basis = Basis.looking_at(-to_sun)
	sun.light_energy = lerpf(0.0, 1.10, smoothstep(-0.025, 0.30, to_sun.y))
	sun.light_color = Color("#fff2e4").lerp(Color("#ffab70"), sunset * 0.74)
	moon.basis = Basis.looking_at(to_sun)
	moon.light_energy = 0.18 * (1.0 - daylight)
	environment.ambient_light_color = Color("#8499d1").lerp(Color("#c9d6eb"), daylight)
	environment.ambient_light_energy = lerpf(0.19, 0.44, daylight)
	environment.fog_light_color = Color("#252e47").lerp(Color("#859eb9"), daylight)
	_sky_material.set_shader_parameter("sun_direction", to_sun)
	_cloud_material.set_shader_parameter("sun_direction", to_sun)
	_cloud_material.set_shader_parameter("daylight", daylight)
	_cloud_material.set_shader_parameter("warmth", sunset * smoothstep(-0.16, 0.02, to_sun.y))


func _build_clouds() -> void:
	var noise := FastNoiseLite.new()
	noise.seed = 315039
	noise.frequency = 0.014
	noise.fractal_octaves = 5
	var cover := NoiseTexture2D.new()
	cover.width = 256
	cover.height = 256
	cover.seamless = true
	cover.seamless_blend_skirt = 0.18
	cover.noise = noise
	_cloud_material = ShaderMaterial.new()
	_cloud_material.shader = CLOUDS
	_cloud_material.render_priority = -100
	_cloud_material.set_shader_parameter("cover_texture", cover)

	# A clip-space triangle at sky depth. Opaque geometry masks it via the depth test.
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array([
		Vector3(-1, -1, 0), Vector3(3, -1, 0), Vector3(-1, 3, 0),
	])
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var clouds := MeshInstance3D.new()
	clouds.name = "CloudDeck"
	clouds.mesh = mesh
	clouds.material_override = _cloud_material
	clouds.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	clouds.ignore_occlusion_culling = true
	clouds.custom_aabb = AABB(Vector3.ONE * -10000.0, Vector3.ONE * 20000.0)
	add_child(clouds)


static func _star_map() -> Texture2D:
	var image := Image.create_empty(2048, 1024, false, Image.FORMAT_RGB8)
	image.fill(Color.BLACK)
	var rng := RandomNumberGenerator.new()
	rng.seed = 114719
	for i in 2100:
		var x := rng.randi_range(0, image.get_width() - 1)
		var y := rng.randi_range(10, 500)
		var color := Color("#7189b4").lerp(Color("#f1ddc8"), rng.randf())
		image.set_pixel(x, y, color * (0.63 if i < 90 else rng.randf_range(0.15, 0.39)))
	return ImageTexture.create_from_image(image)
