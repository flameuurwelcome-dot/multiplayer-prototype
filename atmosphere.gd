extends Node3D

## The physical sky and its reflection cubemap are only refreshed when the sun moves.
## Cloud drift lives in a separate, depth-tested pass so it can stay smooth at any FPS.

const SKY_SHADER := preload("res://atmosphere.gdshader")
const CLOUDS := preload("res://clouds.gdshader")
const CLOUD_COMPOSITE := preload("res://cloud_composite.gdshader")
const HOURS_PER_SECOND := 0.02
const REFRESH_PERIOD := 0.25

var hour := 14.0
var cycling := false
var environment: Environment
var sun: DirectionalLight3D
var moon: DirectionalLight3D
var _cloud_material: ShaderMaterial
var _cloud_viewport: SubViewport
var _cloud_pose := Transform3D.IDENTITY
var _cloud_projection := Projection()
var _sky_material: ShaderMaterial
var _remaining := 0.0


func _ready() -> void:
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
	var world_env := WorldEnvironment.new()
	world_env.environment = environment
	world_env.add_to_group("world_environment")
	add_child(world_env)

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


func configure(value: float, advance: bool) -> void:
	hour = fposmod(value, 24.0)
	cycling = advance
	set_process(advance)
	if sun:
		_refresh()


func _process(delta: float) -> void:
	hour = fposmod(hour + delta * HOURS_PER_SECOND, 24.0)
	_remaining -= delta
	if _remaining <= 0.0:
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
	var erosion_noise := FastNoiseLite.new()
	erosion_noise.seed = 409163
	erosion_noise.frequency = 0.059
	erosion_noise.fractal_octaves = 3
	var erosion := NoiseTexture3D.new()
	erosion.width = 64
	erosion.height = 64
	erosion.depth = 64
	erosion.seamless = true
	erosion.noise = erosion_noise
	_cloud_material = ShaderMaterial.new()
	_cloud_material.shader = CLOUDS
	_cloud_material.set_shader_parameter("cover_texture", cover)
	_cloud_material.set_shader_parameter("erosion_texture", erosion)
	add_to_group("clouds")

	# March the layer at half resolution before the depth-tested upsample.
	_cloud_viewport = SubViewport.new()
	_cloud_viewport.disable_3d = true
	_cloud_viewport.transparent_bg = true
	_cloud_viewport.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	add_child(_cloud_viewport)
	var cloud_layer := ColorRect.new()
	cloud_layer.material = _cloud_material
	cloud_layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_cloud_viewport.add_child(cloud_layer)
	RenderingServer.frame_pre_draw.connect(_prepare_cloud_frame)

	var composite := ShaderMaterial.new()
	composite.shader = CLOUD_COMPOSITE
	composite.render_priority = -100
	composite.set_shader_parameter("cloud_layer", _cloud_viewport.get_texture())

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
	clouds.material_override = composite
	clouds.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	clouds.ignore_occlusion_culling = true
	clouds.custom_aabb = AABB(Vector3.ONE * -10000.0, Vector3.ONE * 20000.0)
	add_child(clouds)


func _prepare_cloud_frame() -> void:
	var viewport := get_viewport()
	var camera := viewport.get_camera_3d()
	if not camera:
		return
	var size := Vector2i(viewport.get_visible_rect().size * (viewport.scaling_3d_scale * 0.5))
	size = size.max(Vector2i(2, 2))
	if _cloud_viewport.size != size:
		_cloud_viewport.size = size
	var pose := camera.get_camera_transform()
	var projection := camera.get_camera_projection()
	if pose != _cloud_pose:
		_cloud_pose = pose
		_cloud_material.set_shader_parameter("camera_origin", pose.origin)
		_cloud_material.set_shader_parameter("camera_basis", pose.basis)
	if projection != _cloud_projection:
		_cloud_projection = projection
		_cloud_material.set_shader_parameter("inverse_projection", projection.inverse())


func set_detail(detail: int) -> void:
	_cloud_material.set_shader_parameter("march_steps", [4, 6, 8, 11][detail])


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
