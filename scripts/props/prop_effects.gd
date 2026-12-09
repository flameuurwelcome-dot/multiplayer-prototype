extends RefCounted

const PlumeShader := preload("res://scripts/props/blast_plume.gdshader")
const CloudShader := preload("res://scripts/props/nuke_cloud.gdshader")
const WaveShader := preload("res://scripts/props/nuke_wave.gdshader")

static var _plume_noise: NoiseTexture2D
static var _hot_plume: QuadMesh
static var _smoke_plume: QuadMesh
static var _soft_quad: QuadMesh


# `minor`: one of a stream of small bursts (the Admin Gun). Those skip the long smoke, and
# past a dozen at once they are not drawn at all.
static func blast(parent: Node, where: Vector3, size: float, minor := false) -> void:
	var camera := parent.get_viewport().get_camera_3d()
	if camera and camera.global_position.distance_squared_to(where) > 160.0 * 160.0:
		return
	if minor:
		if parent.get_tree().get_node_count_in_group(&"minor_blast") >= 12:
			return
		var burst_effect := _effect_at(parent, where)
		burst_effect.add_to_group(&"minor_blast")
		var spark := _emit(burst_effect, 7, 0.14, 52.0, Vector2(2.5, 6.0), Vector3.ZERO,
				Vector2(0.9, 2.6), [Color("#fff4c8"), Color("#ffb55dd0"), Color("#ff7b2d00")], 7.0, 0.25)
		spark.draw_pass_1 = _plume_quad(true)
		var flame := _emit(burst_effect, 14, 0.5, 88.0, Vector2(5.0, 14.0), Vector3.UP * 0.8,
				Vector2(0.85, 2.85), [Color.WHITE, Color("#ffffffe6"), Color("#ffffff00")], 11.0, 0.48)
		flame.draw_pass_1 = _plume_quad(true)
		spark.local_coords = true
		flame.local_coords = true
		burst_effect.scale = Vector3.ONE * size
		burst_effect.create_tween().tween_interval(0.7).finished.connect(burst_effect.queue_free)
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

	for plume: GPUParticles3D in [flash, fire, smoke]:
		plume.local_coords = true
	effect.scale = Vector3.ONE * size

	var light := OmniLight3D.new()
	light.light_color = Color("#ffb56d")
	light.light_energy = 9.0
	light.omni_range = 15.0 * size
	effect.add_child(light)
	var fade := effect.create_tween()
	fade.tween_property(light, "light_energy", 0.0, 0.14).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	fade.tween_callback(light.queue_free)
	fade.tween_interval(3.1)
	fade.tween_callback(effect.queue_free)


# A fuel fireball `wide` m across that burns for `seconds` (props.gd works both out from
# the fuel in it): the bomb's flash, fire and smoke, far bigger, slower and rising, and one
# light. About a hundred particles whatever its size.
static func fireball(parent: Node, where: Vector3, wide: float, seconds: float) -> void:
	var camera := parent.get_viewport().get_camera_3d()
	if camera and camera.global_position.distance_squared_to(where) > 3000.0 * 3000.0:
		return
	var effect := _effect_at(parent, where)
	effect.name = "Fireball"
	var flash := _emit(effect, 12, 0.14, 52.0, Vector2(2.5, 6.0), Vector3.ZERO,
			Vector2(0.9, 2.6), [Color("#fff4c8"), Color("#ffb55dd0"), Color("#ff7b2d00")], 7.0, 0.25)
	flash.draw_pass_1 = _plume_quad(true)
	var fire := _emit(effect, 40, 0.58, 96.0, Vector2(5.0, 14.0), Vector3.UP * 1.6,
			Vector2(1.0, 3.0), [Color.WHITE, Color("#ffffffe6"), Color("#ffffff00")], 11.0, 0.55)
	fire.draw_pass_1 = _plume_quad(true)
	var smoke := _emit(effect, 46, 3.4, 84.0, Vector2(2.8, 8.4), Vector3.UP * 0.9,
			Vector2(1.25, 3.5), [Color("#ffffff00"), Color("#ffffffe8"), Color("#ffffff00")], 2.1, 0.70)
	smoke.draw_pass_1 = _plume_quad(false)
	var growth := Curve.new()
	growth.add_point(Vector2(0.0, 0.45))
	growth.add_point(Vector2(0.33, 0.8))
	growth.add_point(Vector2(1.0, 1.0))
	var expansion := CurveTexture.new()
	expansion.curve = growth
	smoke.process_material.scale_curve = expansion
	# (The bomb's fire is about 5 m across and gone in half a second.)
	var slow := clampf(0.5 / seconds, 0.08, 1.0)
	for plume: GPUParticles3D in [flash, fire, smoke]:
		plume.local_coords = true
		plume.speed_scale = slow
		plume.visibility_range_end = 3000.0
	effect.scale = Vector3.ONE * (wide / 5.0)
	var light := OmniLight3D.new()
	light.light_color = Color("#ffb56d")
	light.light_energy = 14.0
	light.omni_range = wide * 4.0
	effect.add_child(light)
	var fade := effect.create_tween()
	fade.tween_property(light, "light_energy", 0.0, seconds * 1.3).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	fade.tween_callback(light.queue_free)
	fade.tween_interval(3.6 / slow)
	fade.tween_callback(effect.queue_free)
	effect.create_tween().tween_property(effect, "position:y", effect.position.y + wide * 0.7, seconds * 3.0).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)


# A fuel fire `wide` m across on `body` at `at`: flames and a column of smoke that is left
# behind as the body moves. fan() turns it up and down and put_out() ends it. `lit`: this
# one carries the wreck's light. Forty-two particles.
static func fire(body: Node3D, at: Vector3, wide: float, lit: bool) -> Node3D:
	var effect := Node3D.new()
	effect.name = "Fire"
	effect.position = at
	body.add_child(effect)
	var size := clampf(wide, 1.2, 9.0)
	var flames := _emit(effect, 22, 0.9, 26.0, Vector2(1.0, 2.6) * sqrt(size), Vector3.UP * 2.5,
			Vector2(0.45, 1.0) * size, [Color.WHITE, Color("#ffffffe6"), Color("#ffffff00")], 0.8, size * 0.32)
	flames.draw_pass_1 = _plume_quad(true)
	var smoke := _emit(effect, 20, 5.0, 16.0, Vector2(1.6, 3.6) * sqrt(size), Vector3.UP * 0.8,
			Vector2(0.9, 2.0) * size, [Color("#ffffff00"), Color("#ffffffd0"), Color("#ffffff00")], 0.25, size * 0.3)
	smoke.draw_pass_1 = _plume_quad(false)
	var growth := Curve.new()
	growth.add_point(Vector2(0.0, 0.4))
	growth.add_point(Vector2(1.0, 1.0))
	var expansion := CurveTexture.new()
	expansion.curve = growth
	smoke.process_material.scale_curve = expansion
	for plume: GPUParticles3D in [flames, smoke]:
		plume.one_shot = false
		plume.explosiveness = 0.0
		plume.visibility_aabb = AABB(Vector3.ONE * -60.0, Vector3.ONE * 120.0)
		plume.visibility_range_end = 1200.0
		plume.restart()
	var light: OmniLight3D = null
	if lit:
		light = OmniLight3D.new()
		light.light_color = Color("#ff9a4d")
		light.omni_range = 6.0 + size * 2.5
		light.position = Vector3.UP * (size * 0.5 + 0.5)
		light.distance_fade_enabled = true
		light.distance_fade_begin = 220.0
		light.distance_fade_length = 60.0
		effect.add_child(light)
	effect.set_meta(&"fire", [flames, smoke, light])
	return effect


# How hard a fire() burns, 0 to 1.
static func fan(effect: Node3D, strength: float) -> void:
	var made: Array = effect.get_meta(&"fire")
	(made[0] as GPUParticles3D).amount_ratio = clampf(strength, 0.0, 1.0)
	(made[1] as GPUParticles3D).amount_ratio = clampf(strength * 1.4, 0.0, 1.0)
	if made[2] != null:
		(made[2] as OmniLight3D).light_energy = 3.0 * strength


static func put_out(effect: Node3D) -> void:
	var made: Array = effect.get_meta(&"fire")
	(made[0] as GPUParticles3D).emitting = false
	(made[1] as GPUParticles3D).emitting = false
	if made[2] != null:
		(made[2] as OmniLight3D).queue_free()
	effect.create_tween().tween_interval(5.5).finished.connect(effect.queue_free)


# Points floating up from a basketball hoop.
static func score(parent: Node, where: Vector3, text: String) -> void:
	var label := Label3D.new()
	label.text = text
	label.font_size = 110
	label.outline_size = 18
	label.pixel_size = 0.006
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.no_depth_test = true
	label.modulate = Color(1.0, 0.82, 0.35)
	parent.get_parent().add_child(label)
	label.global_position = where
	var rise := label.create_tween().set_parallel()
	rise.tween_property(label, "position:y", label.position.y + 1.1, 1.3).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	rise.tween_property(label, "modulate:a", 0.0, 1.3).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	rise.chain().tween_callback(label.queue_free)


# Tyre smoke: a low grey-white puff that hangs for a moment.
static func puff(parent: Node, where: Vector3, size: float, tint := Color(0.88, 0.88, 0.88, 0.34)) -> void:
	var camera := parent.get_viewport().get_camera_3d()
	if camera and camera.global_position.distance_squared_to(where) > 90.0 * 90.0:
		return
	if parent.get_tree().get_node_count_in_group(&"minor_prop_effect") >= 28:
		return
	var effect := _effect_at(parent, where)
	effect.add_to_group(&"minor_prop_effect")
	_emit(effect, 3, 1.1, 60.0, Vector2(0.3, 1.2), Vector3.UP * 0.5, Vector2(0.7, 1.5) * size,
			[Color(tint, 0.0), tint, Color(tint.darkened(0.08), 0.0)], 1.6, 0.15)
	effect.create_tween().tween_interval(1.3).finished.connect(effect.queue_free)


# A nuclear blast: the screen goes white, a fireball swells and climbs into a mushroom
# cloud on a column of smoke, and a ring of dust races out along the ground with the
# shockwave (`wave_speed` m/s out to `reach` m).
static func nuke(parent: Node, where: Vector3, wave_speed: float, reach: float) -> void:
	var effect := _effect_at(parent, where)
	effect.name = "NukeBlast"
	var camera := parent.get_viewport().get_camera_3d()
	var distance := camera.global_position.distance_to(where) if camera else 0.0

	# Whiteout, then the picture burns back in.
	var layer := CanvasLayer.new()
	layer.layer = 40
	var white := ColorRect.new()
	white.color = Color(1.0, 0.98, 0.93, clampf(1.6 - distance / 450.0, 0.4, 1.0))
	white.set_anchors_preset(Control.PRESET_FULL_RECT)
	white.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(white)
	effect.add_child(layer)
	var glare := effect.create_tween()
	glare.tween_interval(0.3)
	glare.tween_property(white, "color:a", 0.0, 3.2).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	glare.tween_callback(layer.queue_free)

	var light := OmniLight3D.new()
	light.light_color = Color("#ffd9a0")
	light.light_energy = 60.0
	light.omni_range = 520.0
	light.omni_attenuation = 0.6
	light.position = Vector3.UP * 26.0
	effect.add_child(light)
	var dim := effect.create_tween()
	dim.tween_property(light, "light_energy", 6.0, 1.6).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	dim.tween_property(light, "light_energy", 0.0, 7.0)
	dim.tween_callback(light.queue_free)

	# The fireball swells where the bomb was, climbs, and cools into the mushroom's cap.
	var ball := SphereMesh.new()
	ball.radius = 1.0
	ball.height = 2.0
	ball.radial_segments = 48
	ball.rings = 24
	var column := CylinderMesh.new()
	column.top_radius = 0.8
	column.bottom_radius = 1.3
	column.height = 1.0
	column.radial_segments = 32
	column.rings = 20
	column.cap_top = false
	column.cap_bottom = false
	var cap := _lump(effect, ball, 0.3, Vector3.ONE * 2.3, Vector3(0.0, 0.1, 0.0))
	var stem := _lump(effect, column, 0.3, Vector3(2.3, 11.0, 2.3), Vector3(0.0, -0.9, 0.0))
	var ground := _lump(effect, ball, 0.28, Vector3(2.6, 1.0, 2.6), Vector3(0.0, 0.05, 0.0))
	var lift := func(height: float) -> void:
		cap.position.y = height
		stem.position.y = height * 0.5
		stem.scale.y = height
	cap.scale = Vector3.ONE * 3.0
	stem.scale = Vector3(2.0, 1.0, 2.0)
	ground.scale = Vector3(6.0, 2.0, 6.0)
	ground.position = Vector3.UP * 2.0
	lift.call(4.0)
	var climb := effect.create_tween()
	climb.tween_method(lift, 4.0, 22.0, 1.1).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	climb.tween_method(lift, 22.0, 108.0, 15.0).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	var swell := effect.create_tween()
	swell.tween_property(cap, "scale", Vector3.ONE * 30.0, 1.1).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	swell.tween_property(cap, "scale", Vector3(47.0, 24.0, 47.0), 9.0).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	var cool := effect.create_tween()
	cool.tween_interval(1.0)
	cool.tween_property(cap.material_override, "shader_parameter/heat", 0.5, 2.5)
	cool.tween_property(cap.material_override, "shader_parameter/heat", 0.0, 6.0)
	var rest := effect.create_tween().set_parallel()
	rest.tween_property(stem, "scale:x", 11.0, 4.0).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	rest.tween_property(stem, "scale:z", 11.0, 4.0).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	rest.tween_property(ground, "scale", Vector3(50.0, 10.0, 50.0), 4.5).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	rest.tween_property(stem.material_override, "shader_parameter/heat", 0.0, 4.0).set_delay(0.6)
	rest.tween_property(ground.material_override, "shader_parameter/heat", 0.0, 2.6).set_delay(0.3)
	for lump: MeshInstance3D in [cap, stem, ground]:
		rest.tween_property(lump.material_override, "shader_parameter/thin", 1.0, 11.0).set_delay(15.0)

	# The shockwave: a faint dome and a wall of dust along the ground, racing outward.
	var dome_mesh := SphereMesh.new()
	dome_mesh.radius = 1.0
	dome_mesh.height = 1.0
	dome_mesh.is_hemisphere = true
	dome_mesh.radial_segments = 64
	dome_mesh.rings = 16
	var wall_mesh := CylinderMesh.new()
	wall_mesh.top_radius = 1.0
	wall_mesh.bottom_radius = 1.0
	wall_mesh.height = 1.0
	wall_mesh.radial_segments = 64
	wall_mesh.rings = 1
	wall_mesh.cap_top = false
	wall_mesh.cap_bottom = false
	var travel := reach / wave_speed
	var spread := effect.create_tween().set_parallel()
	for wave: Array in [[dome_mesh, 0.0, Color(1.0, 0.98, 0.94, 0.5), 1.0], [wall_mesh, 1.0, Color(0.78, 0.72, 0.62, 0.75), 9.0]]:
		var front := MeshInstance3D.new()
		front.mesh = wave[0]
		var look := ShaderMaterial.new()
		look.shader = WaveShader
		look.set_shader_parameter("wall", wave[1])
		look.set_shader_parameter("tint", wave[2])
		front.material_override = look
		front.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var tall: float = wave[3]
		front.scale = Vector3(6.0, tall if wave[1] > 0.5 else 6.0, 6.0)
		front.position = Vector3.UP * (tall * 0.5 if wave[1] > 0.5 else 0.0)
		effect.add_child(front)
		spread.tween_property(front, "scale", Vector3(reach, tall if wave[1] > 0.5 else reach, reach), travel)
		var tint: Color = wave[2]
		spread.tween_method(func(alpha: float) -> void: look.set_shader_parameter("tint", Color(tint, alpha)),
				tint.a, 0.0, travel).set_ease(Tween.EASE_IN)
		spread.tween_callback(front.queue_free).set_delay(travel)

	effect.create_tween().tween_interval(27.0).finished.connect(effect.queue_free)


# One boiling lump of the nuke's cloud.
static func _lump(parent: Node3D, mesh: Mesh, lumps: float, grain: Vector3, drift: Vector3) -> MeshInstance3D:
	var lump := MeshInstance3D.new()
	lump.mesh = mesh
	var look := ShaderMaterial.new()
	look.shader = CloudShader
	look.set_shader_parameter("heat", 1.0)
	look.set_shader_parameter("thin", 0.0)
	look.set_shader_parameter("lumps", lumps)
	look.set_shader_parameter("grain", grain)
	look.set_shader_parameter("drift", drift)
	lump.material_override = look
	lump.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	lump.extra_cull_margin = 60.0
	parent.add_child(lump)
	return lump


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
		gravity: Vector3, sizes: Vector2, colors: Array[Color], damping: float, radius: float) -> GPUParticles3D:
	var particles := GPUParticles3D.new()
	particles.emitting = false
	particles.amount = count
	particles.lifetime = duration
	particles.one_shot = true
	particles.explosiveness = 0.93
	particles.fixed_fps = 60
	particles.visibility_aabb = AABB(Vector3.ONE * -14.0, Vector3.ONE * 28.0)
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
