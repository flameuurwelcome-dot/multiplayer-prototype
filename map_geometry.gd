extends Node3D

## Shared static map geometry. Batch visual surfaces by material per structure.

var _walls: Dictionary
var _body: StaticBody3D
var _gable_surface: SurfaceTool


func _begin(label: String, position: Vector3) -> void:
	_body = StaticBody3D.new()
	_body.name = label
	_body.position = position
	add_child(_body)
	_walls = {}
	_gable_surface = null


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


func _finish() -> void:
	var mesh := ArrayMesh.new()
	for tool: SurfaceTool in _walls.values():
		tool.index()
		tool.commit(mesh)
	if _gable_surface:
		_gable_surface.commit(mesh)
	var visual := MeshInstance3D.new()
	visual.mesh = mesh
	_body.add_child(visual)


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
