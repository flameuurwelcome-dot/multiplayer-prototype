extends RefCounted

const PINES := [
	preload("res://assets/trees/douglas_fir_1.glb"),
	preload("res://assets/trees/douglas_fir_2.glb"),
	preload("res://assets/trees/douglas_fir_3.glb"),
]
const BARK := preload("res://assets/trees/pine_bark.jpg")
const BARK_NORMAL := preload("res://assets/trees/pine_bark_normal.png")
const NEEDLES := preload("res://assets/trees/pine_needles.png")
const IMPOSTOR_SHADER := preload("res://scripts/world/fir_impostor.gdshader")
const CHUNK_SIZE := 48.0
const NEAR_END := 54.0
const MIDDLE_END := 148.0
const SHADOW_END := 108.0

static var _pine_meshes: Array[Mesh] = []
static var _middle_meshes: Array[Mesh] = []
static var _impostor_meshes: Array[Mesh] = []
static var _grass: Mesh


static func populate(parent: Node3D, trees: Array[Transform3D], grass: Array[Transform3D]) -> void:
	_prepare_meshes()
	var tree_batches := {}
	var grass_batches := {}
	for tree in trees:
		var cell := Vector2i(floori(tree.origin.x / CHUNK_SIZE), floori(tree.origin.z / CHUNK_SIZE))
		if not tree_batches.has(cell):
			var batch: Array[Transform3D] = []
			tree_batches[cell] = batch
		tree_batches[cell].append(tree)
	for tuft in grass:
		var cell := Vector2i(floori(tuft.origin.x / 28.0), floori(tuft.origin.z / 28.0))
		if not grass_batches.has(cell):
			var batch: Array[Transform3D] = []
			grass_batches[cell] = batch
		grass_batches[cell].append(tuft)
	for cell: Vector2i in tree_batches:
		# Keep one topology per grove so each only submits one bark and one needle surface.
		var variant := posmod(cell.x * 7 + cell.y * 11, _pine_meshes.size())
		var spots: Array[Transform3D] = tree_batches[cell]
		var near := _add_batch(parent, _pine_meshes[variant], spots, NEAR_END)
		var tree_bounds := _pine_meshes[variant].get_aabb()
		var bounds := spots[0] * tree_bounds
		for spot in spots:
			bounds = bounds.merge(spot * tree_bounds)
		bounds = bounds.grow(2.0)
		near.custom_aabb = bounds
		var middle := _add_batch(parent, _middle_meshes[variant], spots, MIDDLE_END)
		middle.custom_aabb = bounds
		middle.visibility_range_begin = NEAR_END
		middle.visibility_range_begin_margin = 5.0
		middle.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		var proxy := _add_batch(parent, _impostor_meshes[variant], spots, 0.0)
		proxy.custom_aabb = bounds
		proxy.visibility_range_begin = MIDDLE_END
		proxy.visibility_range_begin_margin = 5.0
		proxy.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		proxy.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		var shadow := _add_batch(parent, _middle_meshes[variant], spots, SHADOW_END)
		shadow.custom_aabb = bounds
		shadow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
		shadow.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	for cell in grass_batches:
		_add_batch(parent, _grass, grass_batches[cell], 58.0)

	var trunks := StaticBody3D.new()
	trunks.name = "TreeTrunks"
	parent.add_child(trunks)
	var shape := CapsuleShape3D.new()
	shape.radius = 0.14
	shape.height = 3.7
	for tree in trees:
		var collision := CollisionShape3D.new()
		collision.shape = shape
		collision.transform = tree.translated_local(Vector3.UP * 1.80)
		trunks.add_child(collision)


static func _prepare_meshes() -> void:
	if not _pine_meshes.is_empty():
		return
	var bark := StandardMaterial3D.new()
	bark.albedo_texture = BARK
	bark.uv1_triplanar = true
	bark.uv1_scale = Vector3.ONE * 1.9
	bark.roughness = 0.94
	bark.normal_enabled = true
	bark.normal_texture = BARK_NORMAL
	bark.normal_scale = 0.55
	bark.vertex_color_use_as_albedo = true
	bark.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	var needles := StandardMaterial3D.new()
	needles.albedo_texture = NEEDLES
	needles.albedo_color = Color("#e6ebd7")
	needles.roughness = 0.96
	needles.metallic_specular = 0.0
	needles.vertex_color_use_as_albedo = true
	needles.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	needles.alpha_scissor_threshold = 0.38
	needles.cull_mode = BaseMaterial3D.CULL_DISABLED
	needles.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	for variant in PINES.size():
		var tree: Node3D = PINES[variant].instantiate()
		for node_name in ["Pine", "PineLOD1"]:
			var pine_node := tree.find_child(node_name, true, false) as MeshInstance3D
			var pine := pine_node.mesh as ArrayMesh
			for index in pine.get_surface_count():
				var material := pine.surface_get_material(index)
				pine.surface_set_material(index, needles if material.resource_name == "Needles" else bark)
			if node_name == "Pine":
				_pine_meshes.append(pine)
			else:
				_middle_meshes.append(pine)
		_impostor_meshes.append(_impostor_mesh(_pine_meshes[variant].get_aabb(), variant + 1))
		tree.free()

	var grass_material := StandardMaterial3D.new()
	grass_material.albedo_color = Color("#537440")
	grass_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	grass_material.vertex_color_use_as_albedo = true
	grass_material.roughness = 0.94
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	surface.set_material(grass_material)
	for blade in 7:
		var radial := Vector3.RIGHT.rotated(Vector3.UP, blade * 2.399963)
		var side := radial.cross(Vector3.UP) * 0.032
		var root := radial * (0.035 + blade * 0.014)
		surface.set_color(Color("#537541"))
		surface.add_vertex(root - side)
		surface.add_vertex(root + side)
		surface.set_color(Color("#a8b882"))
		surface.add_vertex(root + radial * (0.11 + 0.017 * blade) + Vector3.UP * (0.24 + 0.03 * (blade % 4)))
	surface.generate_normals()
	_grass = surface.commit()


static func impostor_size(bounds: AABB) -> float:
	# Allow the crown to rotate in place and fit the upper-angle captures.
	return bounds.size.length() * 1.04


static func _impostor_mesh(bounds: AABB, variant: int) -> QuadMesh:
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE * impostor_size(bounds)
	quad.center_offset.y = bounds.get_center().y
	var atlas_path := "res://assets/trees/fir_impostor_%d.png" % variant
	var material := ShaderMaterial.new()
	material.shader = IMPOSTOR_SHADER
	if ResourceLoader.exists(atlas_path):
		material.set_shader_parameter("atlas", load(atlas_path))
	material.set_shader_parameter("center_height", quad.center_offset.y)
	quad.material = material
	return quad


static func _add_batch(parent: Node3D, mesh: Mesh, spots: Array[Transform3D], fade_distance: float) -> MultiMeshInstance3D:
	var batch := MultiMesh.new()
	batch.transform_format = MultiMesh.TRANSFORM_3D
	batch.mesh = mesh
	batch.use_colors = true
	batch.instance_count = spots.size()
	for i in spots.size():
		var color := Color("#c1c5b7").lerp(Color.WHITE, fposmod(spots[i].origin.x * 0.631 + spots[i].origin.z * 0.273, 1.0))
		batch.set_instance_transform(i, spots[i])
		batch.set_instance_color(i, color)
	var visual := MultiMeshInstance3D.new()
	visual.multimesh = batch
	if fade_distance > 0.0:
		visual.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		visual.visibility_range_end = fade_distance
		visual.visibility_range_end_margin = 5.0
	parent.add_child(visual)
	return visual
