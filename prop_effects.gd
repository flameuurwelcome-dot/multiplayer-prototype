extends RefCounted

static var _soft_quad: QuadMesh
static var _spark_quad: QuadMesh


static func blast(parent: Node, where: Vector3) -> void:
	var effect := _effect_at(parent, where)
	effect.name = "BombBlast"
	_emit(effect, 110, 0.47, 82.0, Vector2(3.0, 9.0), Vector3.UP * 2.5,
			Vector2(0.38, 1.10), [Color("#ffdf8a"), Color("#f96a26d0"), Color("#bd432300")], 0.5, 0.18)
	_emit(effect, 128, 2.55, 74.0, Vector2(1.9, 7.1), Vector3.UP * 1.45,
			Vector2(0.95, 3.05), [Color("#42332fcc"), Color("#4d4744de"), Color("#75736e00")], 0.68, 0.3)
	var sparks := _emit(effect, 160, 1.15, 94.0, Vector2(7.0, 23.0), Vector3.DOWN * 15.0,
			Vector2(0.035, 0.14), [Color("#fff3b0"), Color("#ff6e27"), Color("#ff542000")], 0.6, 0.14)
	if not _spark_quad:
		_spark_quad = _billboard_quad().duplicate() as QuadMesh
		_spark_quad.size = Vector2(0.42, 2.6)
	sparks.draw_pass_1 = _spark_quad
	sparks.process_material.particle_flag_align_y = true
	_emit(effect, 56, 1.35, 88.0, Vector2(3.5, 10.0), Vector3.UP * 0.35,
			Vector2(0.48, 1.25), [Color("#9b765767"), Color("#71665c69"), Color("#86786b00")], 0.32, 0.42)

	var light := OmniLight3D.new()
	light.light_color = Color("#ffd393")
	light.light_energy = 7.0
	light.omni_range = 16.0
	effect.add_child(light)
	var fade := effect.create_tween()
	fade.tween_property(light, "light_energy", 0.0, 0.26).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	fade.tween_callback(light.queue_free)
	fade.tween_interval(2.55)
	fade.tween_callback(effect.queue_free)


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
