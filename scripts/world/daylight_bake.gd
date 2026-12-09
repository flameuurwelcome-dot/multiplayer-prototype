extends Node

## Adds a static sunlight capture to the authored directional lightmap for this clock.
signal changed

const Fixtures := preload("res://scripts/world/baked_fixture_shadows.gd")
const Photometry := preload("res://scripts/world/photometry.gd")
const DepthShader := preload("res://scripts/world/daylight_depth.gdshader")
const AtlasShader := preload("res://scripts/world/daylight_lightmap.gdshader")
const SessionRules := preload("res://scripts/network/session_rules.gd")
const LIVE_SKY_LAYER := 1 << 19
const ATLAS_EDGE := 1024
const DEPTH_EDGE := 2048

var status := ""
var busy := false
var baked := false
var _generation := 0
var _work: Node
var _original: LightmapGIData
var _source: DirectionalLight3D
var _source_mask := 0
var _live_receivers: Array[VisualInstance3D] = []
var _shadow_pair: Array[Light3D] = []

@onready var world := get_parent() as Node3D
@onready var lightmap := world.get_node_or_null("LightmapGI") as LightmapGI
@onready var atmosphere = world.get_node("Atmosphere")


func _ready() -> void:
	_original = lightmap.light_data if lightmap else null
	add_to_group("daylight_bake")
	atmosphere.clock_changed.connect(restore)


func _exit_tree() -> void:
	_generation += 1


func available() -> bool:
	return RenderingServer.get_current_rendering_method() == &"forward_plus" and DisplayServer.get_name() != "headless" and _original != null


func action_label() -> String:
	return "Bake current lighting"


func can_bake() -> bool:
	return available() and not atmosphere.cycling and _sky_light().visible


func _sky_light() -> DirectionalLight3D:
	return atmosphere.sun if Photometry.render_energy(atmosphere.sun) >= Photometry.render_energy(atmosphere.moon) else atmosphere.moon


func restore() -> void:
	_generation += 1
	_clear_work()
	if baked:
		lightmap.light_data = _original
		_source.light_cull_mask = _source_mask
		for visual in _live_receivers:
			visual.layers &= ~LIVE_SKY_LAYER
		_live_receivers.clear()
		for light in _shadow_pair:
			light.hide()
			light.queue_free()
		_shadow_pair.clear()
		_source = null
	baked = false
	busy = false
	_report("")


func update_shadows() -> void:
	for light in _shadow_pair:
		light.visible = _source.shadow_enabled


func bake() -> void:
	if not can_bake() or busy or baked:
		return
	var source := _sky_light()
	var basis := source.global_basis.orthonormalized()
	var sunlight := Photometry.render_color(source) * (Photometry.render_energy(source) / Photometry.atlas_scale(_original))
	var textures := _original.lightmap_textures
	if textures.size() != 1 or textures[0].get_layers() % 4 != 0 or not _original.get("_uses_packed_directional"):
		_report("This lightmap layout does not support a daylight bake.")
		return

	busy = true
	var generation := _generation
	_report("Capturing shadows from the map…")
	await get_tree().process_frame
	if generation != _generation:
		return
	_work = Node.new()
	add_child(_work)
	var depth := _viewport(DEPTH_EDGE)
	var camera := depth.get_camera_3d()
	var view_space := Transform3D(basis.inverse(), Vector3.ZERO)
	var users: Array = _original.get("user_data")
	var users_by_page := {}
	var receivers: Array[VisualInstance3D] = []
	var bounds := AABB()
	for index in range(0, users.size(), 4):
		var visual := lightmap.get_node_or_null(users[index]) as MeshInstance3D
		if visual == null or visual.mesh == null or users[index + 3] != -1:
			_fail()
			return
		var projected := view_space * visual.global_transform * visual.get_aabb()
		bounds = projected if receivers.is_empty() else bounds.merge(projected)
		receivers.append(visual)
		var page: int = users[index + 2]
		if not users_by_page.has(page):
			users_by_page[page] = []
		users_by_page[page].append([visual, users[index + 1]])

	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = maxf(bounds.size.x, bounds.size.y) * 1.025
	camera.far = bounds.size.z + 490.0
	camera.global_transform = Transform3D(basis, basis * Vector3(
			bounds.get_center().x, bounds.get_center().y, bounds.end.z + 240.0))
	camera.environment.background_color = Color.WHITE
	var shadow_material := ShaderMaterial.new()
	shadow_material.shader = DepthShader
	shadow_material.set_shader_parameter(&"depth_range", camera.far)
	for visual: MeshInstance3D in world.find_children("*", "MeshInstance3D"):
		if not visual.mesh or not visual.is_visible_in_tree() or visual.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
			continue
		var material := visual.get_active_material(0) as BaseMaterial3D
		if material and material.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
			continue
		var caster := MeshInstance3D.new()
		caster.mesh = visual.mesh
		caster.transform = visual.global_transform
		caster.material_override = shadow_material
		depth.add_child(caster)
	_add_foliage_casters(depth, shadow_material)
	depth.render_target_update_mode = SubViewport.UPDATE_ONCE
	await RenderingServer.frame_post_draw
	if generation != _generation:
		return

	var paint := ShaderMaterial.new()
	paint.shader = AtlasShader
	paint.set_shader_parameter(&"static_depth", depth.get_texture())
	paint.set_shader_parameter(&"depth_origin", camera.global_position)
	paint.set_shader_parameter(&"depth_basis", basis)
	paint.set_shader_parameter(&"depth_extent", camera.size)
	paint.set_shader_parameter(&"depth_range", camera.far)
	paint.set_shader_parameter(&"sunlight", Vector3(sunlight.r, sunlight.g, sunlight.b))
	var combined := await _render_atlas(users_by_page, paint, generation)
	if generation != _generation:
		return
	if not combined:
		_fail()
		return
	lightmap.light_data = combined
	for visual: VisualInstance3D in world.find_children("*", "VisualInstance3D"):
		if (visual.layers & Fixtures.STRUCTURE_LAYER) != 0 and (visual.layers & LIVE_SKY_LAYER) == 0 and visual not in receivers:
			visual.layers |= LIVE_SKY_LAYER
			_live_receivers.append(visual)
	_source = source
	_source_mask = source.light_cull_mask
	source.light_cull_mask = _source_mask & ~Fixtures.STRUCTURE_LAYER
	_shadow_pair = Fixtures.add_moving_shadow_pair(source, 0.32)
	update_shadows()
	_clear_work()
	baked = true
	busy = false
	_report("Lighting baked at %s" % SessionRules.format_hour(atmosphere.hour))


func _render_atlas(users_by_page: Dictionary, paint: ShaderMaterial, token: int) -> LightmapGIData:
	paint.set_shader_parameter(&"fixture_lightmap", _original.lightmap_textures[0])
	var atlas := _viewport(ATLAS_EDGE)
	var chart := MeshInstance3D.new()
	var background := MeshInstance3D.new()
	background.mesh = QuadMesh.new()
	atlas.add_child(background)
	atlas.add_child(chart)
	var background_paint := paint.duplicate() as ShaderMaterial
	paint.set_shader_parameter(&"receiver", true)
	background.material_override = background_paint
	chart.material_override = paint
	chart.custom_aabb = AABB(Vector3(-1024, -1024, -1024), Vector3(2048, 2048, 2048))

	var images: Array[Image] = []
	var pages := _original.lightmap_textures[0].get_layers() / 4
	for page in pages:
		if not users_by_page.has(page):
			return null
		_report("Baking lighting · %d of %d pages" % [page + 1, pages])
		chart.mesh = _chart_mesh(users_by_page[page])
		for paint_material in [paint, background_paint]:
			paint_material.set_shader_parameter(&"page", page)
		for coefficient in 4:
			for paint_material in [paint, background_paint]:
				paint_material.set_shader_parameter(&"coefficient", coefficient)
			atlas.render_target_update_mode = SubViewport.UPDATE_ONCE
			await RenderingServer.frame_post_draw
			if token != _generation:
				return null
			var layer := atlas.get_texture().get_image()
			if layer == null or layer.is_empty():
				return null
			images.append(layer)

	var result := Texture2DArray.new()
	if result.create_from_images(images) != OK:
		return null
	var combined := _original.duplicate() as LightmapGIData
	combined.set("lightmap_textures", [result] as Array[TextureLayered])
	return combined


func _viewport(edge: int) -> SubViewport:
	var view := SubViewport.new()
	view.own_world_3d = true
	view.use_hdr_2d = true
	view.size = Vector2i(edge, edge)
	view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_work.add_child(view)
	var camera := Camera3D.new()
	camera.position.z = 1.0
	camera.environment = Environment.new()
	camera.environment.background_mode = Environment.BG_COLOR
	camera.environment.ambient_light_source = Environment.AMBIENT_SOURCE_DISABLED
	view.add_child(camera)
	camera.make_current()
	return view


func _add_foliage_casters(view: SubViewport, opaque: ShaderMaterial, area := Rect2()) -> void:
	var shadow_meshes := {}
	for visual: MultiMeshInstance3D in world.find_children("*", "MultiMeshInstance3D"):
		if (not visual.multimesh or not visual.multimesh.mesh or not visual.is_visible_in_tree()
				or visual.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF):
			continue
		if area.has_area():
			var bounds := visual.global_transform * visual.get_aabb()
			var footprint := Rect2(Vector2(bounds.position.x, bounds.position.z), Vector2(bounds.size.x, bounds.size.z))
			if not area.intersects(footprint):
				continue
		var source := visual.multimesh.mesh
		if not shadow_meshes.has(source):
			var mesh := source.duplicate() as Mesh
			for surface in source.get_surface_count():
				var original := source.surface_get_material(surface) as BaseMaterial3D
				var material := opaque
				if original and original.albedo_texture and original.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR:
					material = opaque.duplicate() as ShaderMaterial
					material.set_shader_parameter(&"cutout", true)
					material.set_shader_parameter(&"opacity_texture", original.albedo_texture)
					material.set_shader_parameter(&"opacity_threshold", original.alpha_scissor_threshold)
				mesh.surface_set_material(surface, material)
			shadow_meshes[source] = mesh
		var caster := MultiMeshInstance3D.new()
		caster.multimesh = visual.multimesh.duplicate() as MultiMesh
		caster.multimesh.mesh = shadow_meshes[source]
		caster.transform = visual.global_transform
		view.add_child(caster)


func _chart_mesh(bindings: Array) -> ArrayMesh:
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	for binding: Array in bindings:
		var visual: MeshInstance3D = binding[0]
		var rect: Rect2 = binding[1]
		var normal_basis := visual.global_basis.inverse().transposed()
		for surface in visual.mesh.get_surface_count():
			var arrays := visual.mesh.surface_get_arrays(surface)
			var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
			var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var source_normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
			var uv2: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV2]
			for i in range(0, points.size() if indices.is_empty() else indices.size(), 3):
				var triangle := PackedVector2Array()
				for corner in 3:
					var vertex := i + corner if indices.is_empty() else indices[i + corner]
					vertices.append(visual.global_transform * points[vertex])
					normals.append((normal_basis * source_normals[vertex]).normalized())
					triangle.append(rect.position + uv2[vertex] * rect.size)
				var center := (triangle[0] + triangle[1] + triangle[2]) / 3.0
				for uv in triangle:
					# Extend each triangle into its padded chart edge for bilinear filtering.
					uvs.append(uv + (uv - center).normalized() * (1.0 / ATLAS_EDGE))
	var buffers := []
	buffers.resize(Mesh.ARRAY_MAX)
	buffers[Mesh.ARRAY_VERTEX] = vertices
	buffers[Mesh.ARRAY_NORMAL] = normals
	buffers[Mesh.ARRAY_TEX_UV] = uvs
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, buffers)
	return mesh


func _clear_work() -> void:
	if _work:
		_work.queue_free()
		_work = null


func _fail() -> void:
	restore()
	_report("Lighting bake failed. Live lighting is active.")


func _report(text: String) -> void:
	status = text
	changed.emit()
