extends "res://scripts/world/daylight_bake.gd"

const CaptureShader := preload("res://scripts/world/static_shadow_capture.gdshader")

var map_id := ""
var _overlay: MeshInstance3D
var _flat_sheet: MeshInstance3D
var _flat_material: ShaderMaterial
var _structure_layers: Dictionary[int, int] = {}
var _previous_casters: Dictionary[int, int] = {}
var _studio_modes: Dictionary[int, int] = {}
var _tile_center := Vector3.ZERO
var _coverage := 384.0


func _ready() -> void:
	super._ready()
	_coverage = float(world.get_meta(&"lighting_bake_extent", 480.0 if map_id == "range" else 384.0))
	set_process(false)
	if map_id == "studio":
		var rig = world.get_node("Lighting")
		rig.fixture_changed.connect(_studio_fixture_changed)
		rig.blackout_changed.connect(_studio_fixture_changed)


func available() -> bool:
	return RenderingServer.get_current_rendering_method() == &"forward_plus" and DisplayServer.get_name() != "headless"


func can_bake() -> bool:
	return available() and (atmosphere.indoor or (not atmosphere.cycling and _sky_light().visible))


func action_label() -> String:
	return "Use authored lighting bake" if map_id == "garage" else super.action_label()


func restore() -> void:
	if _overlay:
		_overlay.hide()
		_overlay.queue_free()
		_overlay = null
	if _flat_material:
		_flat_sheet.material_override = _flat_material
		_flat_material = null
	for id in _structure_layers:
		var receiver := instance_from_id(id) as VisualInstance3D
		if receiver:
			receiver.layers = _structure_layers[id]
	_structure_layers.clear()
	for id in _previous_casters:
		var lamp := instance_from_id(id) as Light3D
		if lamp:
			lamp.remove_meta(&"baked_static_shadows")
			lamp.shadow_caster_mask = _previous_casters[id]
	_previous_casters.clear()
	if not _studio_modes.is_empty():
		for id in _studio_modes:
			var lamp := instance_from_id(id) as Light3D
			if lamp:
				lamp.light_bake_mode = _studio_modes[id]
		_studio_modes.clear()
		world.get_node("Lighting").set_runtime_bake(null)
		world.get_node("PositionalShadows").refresh_bake_modes()
	for helper in _shadow_pair:
		helper.hide()
		helper.queue_free()
	_shadow_pair.clear()
	if is_instance_valid(_source):
		_source.light_cull_mask = _source_mask
		_source = null
	set_process(false)
	baked = false
	super.restore()


func bake() -> void:
	if not can_bake() or busy or baked:
		return
	if map_id == "garage":
		baked = _original != null
		_report("Authored fixture lightmap active" if baked else "The garage lightmap needs to be baked in the editor.")
		return
	if map_id == "flat":
		_bake_flat()
		return
	var camera := world.get_viewport().get_camera_3d()
	if camera:
		await _capture(camera.global_position)


func _process(_delta: float) -> void:
	var camera := world.get_viewport().get_camera_3d()
	if baked and not busy and camera and _tile_center.distance_squared_to(camera.global_position) > pow(_coverage * 0.26, 2):
		_capture(camera.global_position)


func _bake_flat() -> void:
	_source = _sky_light()
	_source_mask = _source.light_cull_mask
	_flat_sheet = world.get_node("GroundLook") as MeshInstance3D
	_flat_material = _flat_sheet.material_override as ShaderMaterial
	var material := _flat_material.duplicate() as ShaderMaterial
	var strength := Photometry.render_energy(_source) * maxf(_source.global_basis.z.y, 0.0)
	if Photometry.physical_units():
		strength /= Photometry.NORMALIZATION # Godot normalizes material emission after the shader.
	var colour := Photometry.render_color(_source) * strength
	material.set_shader_parameter(&"baked_sky", Vector3(colour.r, colour.g, colour.b))
	_flat_sheet.material_override = material
	_structure_layers[_flat_sheet.get_instance_id()] = _flat_sheet.layers
	_flat_sheet.layers = Fixtures.STRUCTURE_LAYER
	_source.light_cull_mask = _source_mask & ~Fixtures.STRUCTURE_LAYER
	_shadow_pair = Fixtures.add_moving_shadow_pair(_source, 0.55)
	update_shadows()
	baked = true
	_report("Lighting baked at %s" % SessionRules.format_hour(atmosphere.hour))


func _capture(center: Vector3) -> void:
	var studio := map_id == "studio"
	if studio and (not _original or not _original.get("_uses_packed_directional")):
		_fail()
		return
	var atlas_gain := 1.0 / Photometry.atlas_scale(_original) if studio else 1.0
	var lights: Array[Light3D] = []
	if studio:
		for fixture: SpotLight3D in world.get_node("Lighting").find_children("*", "SpotLight3D", true, false):
			if fixture.is_visible_in_tree() and fixture.light_energy > 0.001:
				lights.append(fixture)
	else:
		lights.append(_sky_light())
	# shortcut: the Studio atlas shader holds 40 fixtures, expand its arrays if the rig grows.
	if lights.is_empty() or lights.size() > 40:
		_report("No active rig to bake." if lights.is_empty() else "This rig exceeds 40 lights.")
		return
	busy = true
	var token := _generation
	_report("Capturing static shadows…")
	await get_tree().process_frame
	if token != _generation:
		return
	_work = Node.new()
	add_child(_work)
	var view := _viewport(192 if studio else DEPTH_EDGE)
	var capture := view.get_camera_3d()
	capture.environment.background_color = Color.WHITE
	var depth_material := ShaderMaterial.new()
	depth_material.shader = DepthShader
	var horizontal := Vector2(center.x, center.z)
	var radius := _coverage * 0.5
	var max_bounds := Rect2(horizontal - Vector2.ONE * (radius + 110.0), Vector2.ONE * (_coverage + 220.0))
	for visual: MeshInstance3D in world.find_children("*", "MeshInstance3D", true, false):
		if not visual.mesh or not visual.is_visible_in_tree() or visual.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
			continue
		var material := visual.get_active_material(0) as BaseMaterial3D
		if material and material.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
			continue
		var bounds := visual.global_transform * visual.get_aabb()
		var footprint := Rect2(Vector2(bounds.position.x, bounds.position.z), Vector2(bounds.size.x, bounds.size.z)).grow(0.1)
		if studio or max_bounds.intersects(footprint):
			_add_caster(view, visual.mesh, visual.global_transform, depth_material)
	if not studio:
		_add_foliage_casters(view, depth_material, max_bounds)

	var images: Array[Image] = []
	var matrices: Array[Projection] = []
	var settings := PackedVector4Array()
	var colors := PackedVector3Array()
	for lamp in lights:
		var extent := _coverage
		var falloff := 1.0
		if studio:
			capture.projection = Camera3D.PROJECTION_PERSPECTIVE
			capture.fov = minf(lamp.spot_angle, Fixtures.MAX_SHADOW_SPOT_ANGLE) * 2.0
			capture.far = lamp.spot_range
			capture.global_transform = lamp.global_transform
			extent = tan(deg_to_rad(capture.fov * 0.5))
			falloff = maxf(lamp.spot_angle_attenuation, 0.05)
			var color := Photometry.render_color(lamp) * Photometry.render_energy(lamp) * atlas_gain
			colors.append(Vector3(color.r, color.g, color.b))
		else:
			capture.projection = Camera3D.PROJECTION_ORTHOGONAL
			capture.size = _coverage
			capture.far = 770.0
			var basis := lamp.global_basis.orthonormalized()
			capture.global_transform = Transform3D(basis, center + basis.z * 360.0)
		depth_material.set_shader_parameter(&"depth_range", capture.far)
		matrices.append(Projection(capture.global_transform.affine_inverse()))
		var energy := Photometry.render_energy(lamp)
		var contrast := 0.72 * energy / maxf(energy + atmosphere.environment.ambient_light_energy, 0.0000001)
		settings.append(Vector4(extent, capture.far, falloff, lamp.spot_attenuation if studio else contrast))
		view.render_target_update_mode = SubViewport.UPDATE_ONCE
		await RenderingServer.frame_post_draw
		if token != _generation:
			return
		var image := view.get_texture().get_image()
		if image == null or image.is_empty():
			_fail()
			return
		images.append(image)
		if studio:
			_report("Baking fixture shadows · %d of %d" % [images.size(), lights.size()])
	var textures := Texture2DArray.new()
	if textures.create_from_images(images) != OK:
		_fail()
		return
	if studio:
		await _bake_studio_atlas(textures, matrices, settings, colors, lights, token)
		return
	var material := ShaderMaterial.new()
	material.shader = CaptureShader
	material.render_priority = -120
	material.set_shader_parameter(&"static_depth", textures)
	material.set_shader_parameter(&"light_view", matrices[0])
	material.set_shader_parameter(&"light_settings", settings[0])
	if _overlay == null:
		_overlay = MeshInstance3D.new()
		_overlay.mesh = QuadMesh.new()
		_overlay.mesh.size = Vector2(2.0, 2.0)
		_overlay.custom_aabb = AABB(Vector3.ONE * -20000.0, Vector3.ONE * 40000.0)
		_overlay.ignore_occlusion_culling = true
		_overlay.extra_cull_margin = 16000.0
		_overlay.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_overlay.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		add_child(_overlay)
	_overlay.material_override = material
	_update_casters(lights)
	_clear_work()
	_tile_center = center
	baked = true
	busy = false
	set_process(true)
	_report("Lighting baked at %s" % SessionRules.format_hour(atmosphere.hour))


func _bake_studio_atlas(depth: Texture2DArray, poses: Array[Projection], settings: PackedVector4Array,
		colors: PackedVector3Array, lights: Array[Light3D], token: int) -> void:
	var bindings := {}
	var users: Array = _original.get("user_data")
	for index in range(0, users.size(), 4):
		var visual := lightmap.get_node_or_null(users[index]) as MeshInstance3D
		if not visual or users[index + 3] != -1:
			_fail()
			return
		var page: int = users[index + 2]
		if not bindings.has(page):
			bindings[page] = []
		bindings[page].append([visual, users[index + 1]])
	var include_bounce := lightmap.light_data == _original
	var shader := ShaderMaterial.new()
	shader.shader = AtlasShader
	shader.set_shader_parameter(&"studio_count", lights.size())
	shader.set_shader_parameter(&"studio_depth", depth)
	shader.set_shader_parameter(&"studio_views", poses)
	shader.set_shader_parameter(&"studio_settings", settings)
	shader.set_shader_parameter(&"studio_colors", colors)
	shader.set_shader_parameter(&"keep_fixture_bounce", include_bounce)
	var result := await _render_atlas(bindings, shader, token)
	if token != _generation:
		return
	if not result:
		_fail()
		return
	if not include_bounce:
		var probes: Dictionary = result.get("probe_data")
		probes.points = PackedVector3Array()
		result.set("probe_data", probes)
	_mark_structure()
	for lamp in lights:
		_studio_modes[lamp.get_instance_id()] = lamp.light_bake_mode
		lamp.light_bake_mode = Light3D.BAKE_STATIC
	world.get_node("Lighting").set_runtime_bake(result)
	world.get_node("PositionalShadows").refresh_bake_modes()
	_clear_work()
	baked = true
	busy = false
	_report("Current studio rig baked")


func _update_casters(lights: Array[Light3D]) -> void:
	# Terrain3D keeps casting from the moving layer because its horizon extends beyond this capture.
	_mark_structure()
	for lamp in lights:
		var id := lamp.get_instance_id()
		if not _previous_casters.has(id):
			_previous_casters[id] = lamp.shadow_caster_mask
		lamp.set_meta(&"baked_static_shadows", true)
		lamp.shadow_caster_mask = Fixtures.MOVING_LAYER


func _mark_structure() -> void:
	for visual: VisualInstance3D in world.find_children("*", "VisualInstance3D", true, false):
		if visual == _overlay or (_work and _work.is_ancestor_of(visual)):
			continue
		if (visual is MeshInstance3D or visual is MultiMeshInstance3D) and (visual.layers & Fixtures.MOVING_LAYER) != 0:
			_structure_layers[visual.get_instance_id()] = visual.layers
			visual.layers = (visual.layers & ~Fixtures.MOVING_LAYER) | Fixtures.STRUCTURE_LAYER


func _studio_fixture_changed(_value: Variant) -> void:
	if busy or baked:
		restore()


func _add_caster(view: SubViewport, mesh: Mesh, pose: Transform3D, material: ShaderMaterial) -> void:
	var caster := MeshInstance3D.new()
	caster.mesh = mesh
	caster.transform = pose
	caster.material_override = material
	view.add_child(caster)
