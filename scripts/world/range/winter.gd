extends Node3D

## The Range at Christmas: snow over the meadow and on the firs, a light snowfall and the
## decorations (scenes/maps/winter_decor.tscn, built by tools/build_winter.gd).
## world.gd adds this while its WINTER switch is on.

const DECOR := preload("res://scenes/maps/winter_decor.tscn")
const NEEDLES := preload("res://assets/winter/snowy_needles.gdshader")
const FLAKES := preload("res://assets/winter/snowfall.gdshader")
const Photometry := preload("res://scripts/world/photometry.gd")
const FLAKE_COUNT := 1400
const FLAKE_BOX := Vector3(48.0, 24.0, 48.0) # the flakes wrap around this much space about the camera
const CHECK_PERIOD := 0.25

var _snowfall: ShaderMaterial
var _sun: DirectionalLight3D
var _atmosphere: Node
var _glows: Array[OmniLight3D] = []
var _roofed := false
var _repainted: Array[Array] = [] # what _cover_trees changed: [mesh, surface, its plain material] or [picture material, -1, null]
var _shelter := 0.0
var _check := 0.0


func _ready() -> void:
	var world := get_parent()
	add_child(DECOR.instantiate()) # solid, so every peer needs it
	world.get_node("Ground").set_meta(&"winter", true) # tyres find snow where the meadow was (surfaces.gd)
	if DisplayServer.get_name() == "headless":
		set_process(false)
		return
	_cover_ground(world.get_node("Ground"))
	_cover_trees(world.get_node("Vegetation"))
	_start_snowfall()
	_atmosphere = world.get_node("Atmosphere")
	_sun = _atmosphere.sun
	for light in get_tree().get_nodes_in_group(&"festive_glow"):
		Photometry.calibrate_fixture(light, 280.0, 2900.0)
		light.set_meta(&"glow", light.light_energy)
		_glows.append(light)


# The meadow becomes the snow that the mountain tops already wear, and the bare earth of the
# tracks and the forest floor becomes trodden, greyer snow.
func _cover_ground(terrain: Node) -> void:
	var textures: Array = terrain.get("assets").get("texture_list")
	for ground in 2:
		for property in ["albedo_texture", "normal_texture", "uv_scale", "normal_depth", "detiling_rotation", "detiling_shift"]:
			textures[ground].set(property, textures[3].get(property))
	textures[1].set("albedo_color", Color(0.74, 0.72, 0.69))


# The firs' meshes and pictures are shared with other maps (the Mega Map's forest): when the
# Range is left, they get their green needles back.
func _exit_tree() -> void:
	for change: Array in _repainted:
		if change[1] < 0:
			change[0].set_shader_parameter("snow", 0.0)
		else:
			change[0].surface_set_material(change[1], change[2])
	_repainted.clear()


func _cover_trees(vegetation: Node) -> void:
	var snowy := {} # needle material -> the same needles under snow
	for grove in vegetation.get_children():
		if not grove is MultiMeshInstance3D:
			continue
		var mesh: Mesh = grove.multimesh.mesh
		for surface in mesh.get_surface_count():
			var picture := mesh.surface_get_material(surface) as ShaderMaterial
			var plain := mesh.surface_get_material(surface) as BaseMaterial3D
			if picture:
				if picture.get_shader_parameter("snow") != 1.0:
					_repainted.append([picture, -1, null])
				picture.set_shader_parameter("snow", 1.0) # trees far away are flat pictures
			elif plain and plain.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR:
				_repainted.append([mesh, surface, plain])
				if not snowy.has(plain):
					var needles := ShaderMaterial.new()
					needles.shader = NEEDLES
					needles.set_shader_parameter("needles", plain.albedo_texture)
					needles.set_shader_parameter("tint", plain.albedo_color)
					snowy[plain] = needles
				mesh.surface_set_material(surface, snowy[plain])


func _start_snowfall() -> void:
	_snowfall = ShaderMaterial.new()
	_snowfall.shader = FLAKES
	_snowfall.set_shader_parameter("box", FLAKE_BOX)
	var flake := QuadMesh.new()
	flake.size = Vector2.ONE * 0.05
	flake.material = _snowfall
	var flakes := MultiMesh.new()
	flakes.transform_format = MultiMesh.TRANSFORM_3D
	flakes.mesh = flake
	flakes.instance_count = FLAKE_COUNT
	var rng := RandomNumberGenerator.new()
	rng.seed = 2412
	for i in FLAKE_COUNT:
		var at := Vector3(rng.randf(), rng.randf(), rng.randf()) * FLAKE_BOX
		flakes.set_instance_transform(i, Transform3D(Basis.from_scale(Vector3.ONE * rng.randf_range(0.6, 1.5)), at))
	var falling := MultiMeshInstance3D.new()
	falling.name = "Snowfall"
	falling.multimesh = flakes
	falling.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	falling.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	falling.custom_aabb = AABB(Vector3.ONE * -8192.0, Vector3.ONE * 16384.0) # the shader moves them to the camera
	add_child(falling)


func _process(delta: float) -> void:
	_check -= delta
	if _check <= 0.0:
		_check = CHECK_PERIOD
		var camera := get_viewport().get_camera_3d()
		if camera:
			# No snow indoors: anything solid overhead counts as a roof.
			var eye := camera.global_position
			var up := PhysicsRayQueryParameters3D.create(eye, eye + Vector3.UP * 40.0)
			_roofed = not get_world_3d().direct_space_state.intersect_ray(up).is_empty()
		var daylight := clampf(_sun.light_energy, 0.0, 1.0)
		var snow_light := lerpf(0.3, 1.0, daylight)
		if Photometry.physical_units():
			snow_light = Photometry.render_energy(_sun) * 0.55 + _atmosphere.environment.ambient_light_energy
			snow_light += Photometry.render_energy(_atmosphere.moon)
		_snowfall.set_shader_parameter("light", snow_light)
		for light in _glows:
			light.light_energy = float(light.get_meta(&"glow")) * lerpf(1.0, 0.15, daylight)
	var shelter := move_toward(_shelter, float(_roofed), delta * 3.0)
	if shelter != _shelter:
		_shelter = shelter
		_snowfall.set_shader_parameter("shelter", _shelter)
