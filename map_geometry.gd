extends Node3D

## Shared static map geometry. Batch visual surfaces by material per structure.

var _walls: Dictionary
var _body: StaticBody3D
var _gable_surface: SurfaceTool
var _planar_materials: Dictionary[Material, StandardMaterial3D]
var _occluders: Array[OccluderInstance3D] = []
var _occlusion_areas: Array[AABB] = []
var _first_occluder := 0
var _last_camera := Vector3.INF
var _occlusion_active := false


func _enter_tree() -> void:
	process_priority = 80
	set_process(DisplayServer.get_name() != "headless")


func _begin(label: String, position: Vector3) -> void:
	_body = StaticBody3D.new()
	_body.name = label
	_body.position = position
	add_child(_body)
	_walls = {}
	_gable_surface = null
	_first_occluder = _occluders.size()


func _box(at: Vector3, size: Vector3, material: Material, solid := true, orientation := Basis.IDENTITY) -> void:
	var cube := BoxMesh.new()
	cube.size = size
	var pose := Transform3D(orientation, at)
	if not _walls.has(material):
		var surface := SurfaceTool.new()
		surface.begin(Mesh.PRIMITIVE_TRIANGLES)
		surface.set_material(material)
		_walls[material] = surface
	_walls[material].append_from(cube, 0, pose)
	if solid:
		var collision := CollisionShape3D.new()
		var shape := BoxShape3D.new()
		shape.size = size
		collision.shape = shape
		collision.transform = pose
		_body.add_child(collision)
		if material is StandardMaterial3D and material.transparency == BaseMaterial3D.TRANSPARENCY_DISABLED \
				and minf(size.x, minf(size.y, size.z)) > 0.02 \
				and (size.x * size.y >= 24.0 or size.y * size.z >= 24.0 or size.x * size.z >= 48.0):
			var blocker := BoxOccluder3D.new()
			blocker.size = size - Vector3.ONE * 0.02
			var occluder := OccluderInstance3D.new()
			occluder.occluder = blocker
			occluder.transform = pose
			_body.add_child(occluder)
			_occluders.append(occluder)


func _finish(separate_emitters := false) -> void:
	var mesh := ArrayMesh.new()
	var emitters: ArrayMesh = ArrayMesh.new() if separate_emitters else null
	for material: Material in _walls:
		var tool: SurfaceTool = _walls[material]
		tool.index()
		var arrays := tool.commit_to_arrays()
		var is_emitter: bool = emitters != null and material is StandardMaterial3D and material.emission_enabled and not material.has_meta(&"ambient_fill")
		if material is StandardMaterial3D and material.uv1_triplanar and material.uv1_world_triplanar and _project_uvs(arrays, material):
			if not _planar_materials.has(material):
				var planar := material.duplicate() as StandardMaterial3D
				planar.uv1_triplanar = false
				planar.uv1_world_triplanar = false
				planar.uv1_scale = Vector3.ONE
				planar.uv1_offset = Vector3.ZERO
				_planar_materials[material] = planar
			material = _planar_materials[material]
		var target := emitters if is_emitter else mesh
		target.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		target.surface_set_material(target.get_surface_count() - 1, material)
	if _gable_surface:
		_gable_surface.commit(mesh)
	var visual := MeshInstance3D.new()
	visual.mesh = mesh
	_body.add_child(visual)
	if emitters and emitters.get_surface_count() > 0:
		var bulbs := MeshInstance3D.new()
		bulbs.mesh = emitters
		# The matching lights provide bounce. SDFGI would cache the initial emission.
		bulbs.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		bulbs.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_body.add_child(bulbs)
	if _occluders.size() > _first_occluder and mesh.get_aabb().size.y >= 2.0:
		_occlusion_areas.append((_body.global_transform * mesh.get_aabb()).grow(1.0))


func _process(_delta: float) -> void:
	var camera := get_viewport().get_camera_3d()
	if not camera or camera.global_position == _last_camera:
		return
	_last_camera = camera.global_position
	var enabled := false
	for area in _occlusion_areas:
		if area.has_point(_last_camera):
			enabled = true
			break
	if enabled:
		# VClip can put the camera inside a wall that is back-face culled.
		for occluder in _occluders:
			var size: Vector3 = occluder.occluder.size
			if AABB(-size * 0.5, size).grow(camera.near * 2.0).has_point(occluder.to_local(_last_camera)):
				enabled = false
				break
	if enabled != _occlusion_active:
		_occlusion_active = enabled
		RenderingServer.viewport_set_use_occlusion_culling(get_viewport().get_viewport_rid(), enabled)


func _exit_tree() -> void:
	if _occlusion_active:
		RenderingServer.viewport_set_use_occlusion_culling(get_viewport().get_viewport_rid(), false)


# Axis-aligned faces already use just one of the three world projections.
func _project_uvs(arrays: Array, material: StandardMaterial3D) -> bool:
	if not _body.global_basis.is_equal_approx(Basis.IDENTITY):
		return false
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var uvs := PackedVector2Array()
	var tangents := PackedFloat32Array()
	uvs.resize(vertices.size())
	tangents.resize(vertices.size() * 4)
	var origin := _body.global_position
	for i in vertices.size():
		var normal := normals[i]
		var axis := normal.abs().max_axis_index()
		if absf(normal[axis]) < 0.99999:
			return false
		var p := (origin + vertices[i]) * material.uv1_scale + material.uv1_offset
		var tangent := Vector3.FORWARD if axis == Vector3.AXIS_X else Vector3.RIGHT
		var bitangent := Vector3.FORWARD if axis == Vector3.AXIS_Y else Vector3.UP
		match axis:
			Vector3.AXIS_X: uvs[i] = Vector2(-p.z, -p.y)
			Vector3.AXIS_Y: uvs[i] = Vector2(p.x, p.z)
			Vector3.AXIS_Z: uvs[i] = Vector2(p.x, -p.y)
		tangents[i * 4] = tangent.x
		tangents[i * 4 + 1] = tangent.y
		tangents[i * 4 + 2] = tangent.z
		tangents[i * 4 + 3] = signf(normal.cross(tangent).dot(bitangent))
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_TANGENT] = tangents
	return true


func _sign(text: String, at: Vector3, pixel_size: float) -> Label3D:
	var sign := Label3D.new()
	sign.text = text
	sign.font_size = 68
	sign.pixel_size = pixel_size
	sign.outline_size = 7
	sign.position = at
	sign.visibility_range_end = 150.0
	_body.add_child(sign)
	return sign


static func _surface(texture: Texture2D, repeat_size: float, normal: Texture2D = null) -> StandardMaterial3D:
	var surface := StandardMaterial3D.new()
	surface.albedo_texture = texture
	surface.roughness = 0.91
	surface.uv1_triplanar = true
	surface.uv1_world_triplanar = true
	surface.uv1_scale = Vector3.ONE / repeat_size
	surface.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	if normal:
		surface.normal_texture = normal
		surface.normal_enabled = true
		surface.normal_scale = 0.55
	return surface


static func _pavement() -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = preload("res://asphalt.gdshader")
	material.set_shader_parameter("aggregate", preload("res://assets/textures/yard_asphalt.png"))
	material.set_shader_parameter("surface_normal", preload("res://assets/textures/yard_asphalt_normal.png"))
	material.set_shader_parameter("wear_map", preload("res://assets/textures/yard_asphalt_wear.jpg"))
	return material


static func _color_material(color: Color, emissive := false) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = 0.71
	material.emission_enabled = emissive
	if emissive:
		material.emission = color
		material.emission_energy_multiplier = 1.25
	return material
