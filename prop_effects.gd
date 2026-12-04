extends RefCounted

const PlumeShader := preload("res://blast_plume.gdshader")

static var _plume_noise: NoiseTexture2D
static var _hot_plume: QuadMesh
static var _smoke_plume: QuadMesh
static var _cinder_mesh: SphereMesh
static var _soft_quad: QuadMesh
static var _spark_quad: QuadMesh


static func blast(parent: Node, where: Vector3) -> void:
	var camera := parent.get_viewport().get_camera_3d()
	if camera and camera.global_position.distance_squared_to(where) > 160.0 * 160.0:
		return
	var effect := _effect_at(parent, where)
	effect.name = "BombBlast"
	# A tight flash and fire core lead the burst. Dark plumes expand more slowly behind them.
	var flash := _emit(effect, 12, 0.14, 52.0, Vector2(2.5, 6.0), Vector3.ZERO,
			Vector2(0.9, 2.6), [Color("#fff4c8"), Color("#ffb55dd0"), Color("#ff7b2d00")], 7.0, 0.25)
	flash.draw_pass_1 = _plume_quad(true)
	var fire := _emit(effect, 34, 0.58, 88.0, Vector2(5.0, 14.0), Vector3.UP * 0.8,
			Vector2(0.85, 2.85), [Color.WHITE, Color("#ffffffe6"), Color("#ffffff00")], 11.0, 0.48)
	fire.draw_pass_1 = _plume_quad(true)
	var smoke := _emit(effect, 46, 2.9, 81.0, Vector2(2.8, 8.4), Vector3.UP * 0.50,
			Vector2(1.25, 3.5), [Color("#ffffff00"), Color("#ffffffe8"), Color("#ffffff00")], 2.1, 0.70)
	smoke.draw_pass_1 = _plume_quad(false)
	var growth := Curve.new()
	growth.add_point(Vector2(0.0, 0.45))
	growth.add_point(Vector2(0.33, 0.8))
	growth.add_point(Vector2(1.0, 1.0))
	var expansion := CurveTexture.new()
	expansion.curve = growth
	smoke.process_material.scale_curve = expansion

	var sparks := _emit(effect, 64, 0.85, 105.0, Vector2(9.0, 23.0), Vector3.DOWN * 15.0,
			Vector2(0.025, 0.105), [Color("#fff0ba"), Color("#e56c29"), Color("#ff542000")], 0.7, 0.22)
	if not _spark_quad:
		_spark_quad = _billboard_quad().duplicate() as QuadMesh
		_spark_quad.size = Vector2(0.19, 3.2)
	sparks.draw_pass_1 = _spark_quad
	sparks.process_material.particle_flag_align_y = true

	var fragments := _emit(effect, 24, 1.15, 87.0, Vector2(5.0, 12.0), Vector3.DOWN * 18.0,
			Vector2(0.065, 0.23), [Color.WHITE, Color.WHITE, Color("#ffffff00")], 0.35, 0.22)
	fragments.draw_pass_1 = _debris_mesh()
	fragments.process_material.particle_flag_align_y = true

	var light := OmniLight3D.new()
	light.light_color = Color("#ffb56d")
	light.light_energy = 9.0
	light.omni_range = 15.0
	effect.add_child(light)
	var fade := effect.create_tween()
	fade.tween_property(light, "light_energy", 0.0, 0.14).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	fade.tween_callback(light.queue_free)
	fade.tween_interval(3.1)
	fade.tween_callback(effect.queue_free)


static func _plume_quad(hot: bool) -> QuadMesh:
	var cached := _hot_plume if hot else _smoke_plume
	if cached:
		return cached
	if not _plume_noise:
		var noise := FastNoiseLite.new()
		noise.frequency = 0.035
		noise.fractal_octaves = 4
		_plume_noise = NoiseTexture2D.new()
		_plume_noise.width = 128
		_plume_noise.height = 128
		_plume_noise.seamless = true
		_plume_noise.noise = noise
	var material := ShaderMaterial.new()
	material.shader = PlumeShader
	material.set_shader_parameter("billows", _plume_noise)
	if hot:
		material.set_shader_parameter("fire", true)
		material.set_shader_parameter("shadow_tint", Color("#961d07"))
		material.set_shader_parameter("light_tint", Color("#ffc463"))
	var quad := QuadMesh.new()
	quad.material = material
	if hot:
		_hot_plume = quad
	else:
		_smoke_plume = quad
	return quad


static func _debris_mesh() -> SphereMesh:
	if not _cinder_mesh:
		_cinder_mesh = SphereMesh.new()
		_cinder_mesh.radius = 0.5
		_cinder_mesh.height = 1.3
		_cinder_mesh.radial_segments = 5
		_cinder_mesh.rings = 2
		var stone := StandardMaterial3D.new()
		stone.albedo_color = Color("#47352b")
		stone.roughness = 1.0
		stone.vertex_color_use_as_albedo = true
		stone.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_cinder_mesh.material = stone
	return _cinder_mesh


static func fuse(parent: Node3D, tip: Vector3) -> void:
	var emitter := _emit(parent, 16, 0.38, 56.0, Vector2(0.25, 1.25), Vector3.DOWN * 0.9,
			Vector2(0.014, 0.052), [Color("#fff2aa"), Color("#ff8b2d"), Color("#ff3d1600")], 0.25, 0.015, false)
	emitter.position = tip


static func burst(parent: Node, where: Vector3, count: int, colors: Array[Color], dust := false) -> void:
	var camera := parent.get_viewport().get_camera_3d()
	if camera and camera.global_position.distance_squared_to(where) > 70.0 * 70.0:
		return
	if parent.get_tree().get_node_count_in_group(&"minor_prop_effect") >= 28:
		return
	var effect := _effect_at(parent, where)
	effect.name = "PropParticles"
	effect.add_to_group(&"minor_prop_effect")
	if dust:
		_emit(effect, count, 0.6, 68.0, Vector2(0.65, 2.4), Vector3.UP * 0.7,
				Vector2(0.09, 0.30), colors, 0.62, 0.12)
	else:
		_emit(effect, count, 0.46, 85.0, Vector2(1.1, 5.0), Vector3.DOWN * 7.0,
				Vector2(0.022, 0.065), colors, 0.62, 0.035)
	effect.create_tween().tween_interval(0.75).finished.connect(effect.queue_free)


static func _effect_at(parent: Node, where: Vector3) -> Node3D:
	var effect := Node3D.new()
	# Keep the effects out of Props so its children remain networked props.
	parent.get_parent().add_child(effect)
	effect.global_position = where
	return effect


static func _emit(parent: Node3D, count: int, duration: float, spread: float, speed: Vector2,
		gravity: Vector3, sizes: Vector2, colors: Array[Color], damping: float, radius: float,
		one_shot := true) -> GPUParticles3D:
	var particles := GPUParticles3D.new()
	particles.emitting = false
	particles.amount = count
	particles.lifetime = duration
	particles.one_shot = one_shot
	particles.explosiveness = 0.93 if one_shot else 0.0
	particles.fixed_fps = 60 if one_shot else 30
	particles.visibility_aabb = AABB(Vector3.ONE * -14.0, Vector3.ONE * 28.0) if one_shot else AABB(Vector3.ONE * -1.5, Vector3.ONE * 3.0)
	particles.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	particles.draw_order = GPUParticles3D.DRAW_ORDER_VIEW_DEPTH
	particles.draw_pass_1 = _billboard_quad()

	var motion := ParticleProcessMaterial.new()
	motion.direction = Vector3.UP
	motion.spread = spread
	motion.gravity = gravity
	motion.initial_velocity_min = speed.x
	motion.initial_velocity_max = speed.y
	motion.damping_min = damping
	motion.damping_max = damping * 2.4
	motion.scale_min = sizes.x
	motion.scale_max = sizes.y
	motion.angle_min = -180.0
	motion.angle_max = 180.0
	motion.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	motion.emission_sphere_radius = radius
	motion.lifetime_randomness = 0.35
	var fade := Gradient.new()
	fade.offsets = PackedFloat32Array([0.0, 0.32, 1.0])
	fade.colors = PackedColorArray(colors)
	var ramp := GradientTexture1D.new()
	ramp.gradient = fade
	motion.color_ramp = ramp
	particles.process_material = motion
	parent.add_child(particles)
	particles.emitting = true
	return particles


static func _billboard_quad() -> QuadMesh:
	if _soft_quad:
		return _soft_quad
	var edge := Gradient.new()
	edge.offsets = PackedFloat32Array([0.0, 0.3, 0.68, 1.0])
	edge.colors = PackedColorArray([Color.WHITE, Color.WHITE, Color(1, 1, 1, 0.33), Color(1, 1, 1, 0)])
	var disc := GradientTexture2D.new()
	disc.width = 64
	disc.height = 64
	disc.gradient = edge
	disc.fill = GradientTexture2D.FILL_RADIAL
	disc.fill_from = Vector2(0.5, 0.5)
	disc.fill_to = Vector2(1.0, 0.5)
	var material := StandardMaterial3D.new()
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	material.vertex_color_use_as_albedo = true
	material.albedo_texture = disc
	_soft_quad = QuadMesh.new()
	_soft_quad.size = Vector2.ONE
	_soft_quad.material = material
	return _soft_quad
