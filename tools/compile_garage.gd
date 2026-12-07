extends SceneTree
## godot --headless --script res://tools/compile_garage.gd
## Bake LightmapGI in the compiled scene, then run this script with -- --finalize.

const SOURCE := "res://scenes/maps/garage.scn"
const OUTPUT := "res://scenes/maps/garage_compiled.scn"
const ATLAS_TEXEL := 0.30

var _garage: Node3D
var _batches := {}
var _brushes := {}
var _paint_materials := {}
var _painted_meshes := {}
var _collision := {}


func _initialize() -> void:
	if "--finalize" in OS.get_cmdline_user_args():
		_strip_bake_helpers.call_deferred()
	else:
		_compile.call_deferred()


func _compile() -> void:
	var source := load(SOURCE) as PackedScene
	if not source:
		push_error("Unable to load the garage source scene. Import the project in Godot first.")
		quit(1)
		return
	_garage = source.instantiate(PackedScene.GEN_EDIT_STATE_INSTANCE)
	var script := _garage.get_script() as Script
	_garage.set_script(null)
	var lightmap := _garage.get_node("LightmapGI") as LightmapGI
	lightmap.light_data = null
	lightmap.texel_scale = 1.0
	root.add_child(_garage)
	var count := 0
	for section in _garage.get_children():
		if not section.has_meta(&"occlusion_bounds"):
			continue
		for visual: MeshInstance3D in section.find_children("*", "MeshInstance3D"):
			if visual.mesh and visual.is_visible_in_tree():
				_add_mesh(section, visual)
				for child in visual.get_children():
					child.reparent(visual.get_parent())
					child.owner = _garage
				visual.free()
				count += 1
		for body: StaticBody3D in section.find_children("*", "StaticBody3D"):
			_add_collision(section, body)
	await process_frame
	await process_frame
	for key in _brushes:
		var combiner: CSGCombiner3D = _brushes[key]
		var mesh := combiner.bake_static_mesh()
		if not mesh or mesh.get_surface_count() != 1:
			push_error("Unable to union garage brushes in %s." % [key])
			quit(1)
			return
		_append_brush(_surface(key), mesh)
		combiner.free()
	for section: Node3D in _collision:
		var combiner: CSGCombiner3D = _collision[section]
		var shape := combiner.bake_collision_shape()
		if not shape or shape.get_faces().is_empty():
			push_error("Unable to compile garage collision in %s." % section.name)
			quit(1)
			return
		combiner.free()
		var body := StaticBody3D.new()
		body.name = "Compiled collision"
		section.add_child(body)
		body.owner = _garage
		var collision := CollisionShape3D.new()
		collision.shape = shape
		body.add_child(collision)
		collision.owner = _garage
	var meshes := {}
	for key in _batches:
		var surface: SurfaceTool = _batches[key]
		surface.deindex()
		surface.index()
		# Keep the material surfaces in the same sector mesh so Godot can cull it together.
		var chunk := [key[0], key[1], key[2], key[3], key[5]]
		if not meshes.has(chunk):
			meshes[chunk] = ArrayMesh.new()
		surface.commit(meshes[chunk])
	var index := 0
	for key in meshes:
		var mesh: ArrayMesh = meshes[key]
		if key[2] == GeometryInstance3D.GI_MODE_STATIC:
			if mesh.lightmap_unwrap(Transform3D.IDENTITY, ATLAS_TEXEL) != OK:
				push_error("Unable to unwrap garage batch %d." % index)
				quit(1)
				return
		var visual := MeshInstance3D.new()
		visual.name = "Geometry %03d" % index
		visual.mesh = mesh
		visual.layers = key[1]
		visual.gi_mode = key[2]
		visual.cast_shadow = key[3]
		key[0].add_child(visual)
		visual.owner = _garage
		index += 1
	_garage.remove_from_group("garage_lighting")
	root.remove_child(_garage)
	_garage.add_to_group("garage_lighting", true)
	_garage.set_script(script)
	print("Compiled %d garage meshes into %d sector meshes and %d collision meshes." % [count, index, _collision.size()])
	_save()


func _strip_bake_helpers() -> void:
	var compiled := load(OUTPUT) as PackedScene
	if not compiled:
		push_error("Compile the garage before finalizing.")
		quit(1)
		return
	_garage = compiled.instantiate(PackedScene.GEN_EDIT_STATE_INSTANCE)
	var lightmap := _garage.get_node("LightmapGI") as LightmapGI
	if not lightmap.light_data or lightmap.light_data.lightmap_textures.is_empty():
		push_error("Bake the compiled garage lightmap before finalizing.")
		_garage.free()
		quit(1)
		return
	# LightmapGIData already stores probe positions and lighting. Hidden fill lights only affect the bake.
	for probe in _garage.find_children("*", "LightmapProbe"):
		probe.free()
	for light: Light3D in _garage.find_children("*", "Light3D"):
		if light.light_bake_mode == Light3D.BAKE_STATIC and not light.visible and light.light_cull_mask == 0:
			light.free()
	_save()


func _save() -> void:
	var packed := PackedScene.new()
	var result := packed.pack(_garage)
	if result == OK:
		result = ResourceSaver.save(packed, OUTPUT, ResourceSaver.FLAG_COMPRESS)
	_garage.free()
	if result != OK:
		push_error("Unable to save the compiled garage scene (%s)." % error_string(result))
		quit(1)
		return
	quit()


func _add_collision(section: Node3D, body: StaticBody3D) -> void:
	# Preserve authored collision bodies with custom behavior, layers or materials.
	if body.get_script() or body.collision_layer != 1 or body.collision_mask != 1 \
			or body.physics_material_override or not body.get_groups().is_empty() or not body.get_meta_list().is_empty():
		return
	var shapes := body.find_children("*", "CollisionShape3D", false)
	if shapes.size() != 1 or shapes[0].disabled or not shapes[0].shape is BoxShape3D:
		return
	var original: CollisionShape3D = shapes[0]
	if not _collision.has(section):
		var combiner := CSGCombiner3D.new()
		combiner.calculate_tangents = false
		section.add_child(combiner)
		_collision[section] = combiner
	var brush := CSGBox3D.new()
	brush.size = original.shape.size
	brush.transform = section.global_transform.affine_inverse() * original.global_transform
	_collision[section].add_child(brush)
	for child in body.get_children():
		if child != original:
			child.reparent(section)
			child.owner = _garage
	body.free()


func _add_mesh(section: Node3D, visual: MeshInstance3D) -> void:
	var box := visual.mesh as BoxMesh
	var structure := box and visual.get_parent() is StaticBody3D
	var shell := structure and box.resource_name in ["Slab", "Wall"] and str(section.name).begins_with("P")
	var parent := _garage if shell else section
	var transform := parent.global_transform.affine_inverse() * visual.global_transform
	var brush_material := visual.get_active_material(0) as StandardMaterial3D
	if structure and brush_material and brush_material.uv1_world_triplanar:
		# Union the deck shell across sections so touching slabs share exterior faces.
		var region := section.position.y if shell else 0.0
		var key := [parent, visual.layers, visual.gi_mode, visual.cast_shadow, brush_material, region]
		if not _brushes.has(key):
			var combiner := CSGCombiner3D.new()
			parent.add_child(combiner)
			_brushes[key] = combiner
		var brush := CSGBox3D.new()
		brush.size = box.size
		brush.material = brush_material
		brush.transform = transform
		_brushes[key].add_child(brush)
		return
	for surface in visual.mesh.get_surface_count():
		var material := visual.get_active_material(surface)
		var mesh := visual.mesh
		var surface_index := surface
		if material is StandardMaterial3D and not material.albedo_texture and not material.vertex_color_use_as_albedo and not material.emission_enabled:
			mesh = _mesh_with_color(mesh, surface, material.albedo_color)
			surface_index = 0
			material = _paint_material(material)
		var key := [parent, visual.layers, visual.gi_mode, visual.cast_shadow, material, section.position.y if shell else 0.0]
		_surface(key).append_from(mesh, surface_index, transform)


func _paint_material(original: StandardMaterial3D) -> StandardMaterial3D:
	var signature := []
	for property in original.get_property_list():
		if property.usage & PROPERTY_USAGE_STORAGE and property.name not in ["albedo_color", "resource_name", "resource_path"]:
			signature.append(original.get(property.name))
	if not _paint_materials.has(signature):
		var material := original.duplicate() as StandardMaterial3D
		material.albedo_color = Color.WHITE
		material.vertex_color_use_as_albedo = true
		material.vertex_color_is_srgb = true
		_paint_materials[signature] = material
	return _paint_materials[signature]


func _mesh_with_color(source: Mesh, surface: int, color: Color) -> ArrayMesh:
	var key := [source, surface, color]
	if not _painted_meshes.has(key):
		var arrays := source.surface_get_arrays(surface)
		var colors := PackedColorArray()
		colors.resize(arrays[Mesh.ARRAY_VERTEX].size())
		colors.fill(color)
		arrays[Mesh.ARRAY_COLOR] = colors
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		_painted_meshes[key] = mesh
	return _painted_meshes[key]


func _append_brush(surface: SurfaceTool, mesh: ArrayMesh) -> void:
	var arrays := mesh.surface_get_arrays(0)
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
	# Triplanar brushes can share vertices across the original box UV seams.
	for corner in (indices.size() if not indices.is_empty() else vertices.size()):
		var index := corner if indices.is_empty() else indices[corner]
		var point := vertices[index].snapped(Vector3.ONE * 0.0001)
		var normal := normals[index].snapped(Vector3.ONE * 0.0001).normalized()
		var axis := Vector3.RIGHT if absf(normal.y) > 0.7 else Vector3.UP
		var tangent := axis.cross(normal).normalized()
		var bitangent := normal.cross(tangent)
		surface.set_normal(normal)
		surface.set_tangent(Plane(tangent, 1.0))
		surface.set_uv(Vector2(point.dot(tangent), point.dot(bitangent)))
		surface.add_vertex(point)


func _surface(key: Array) -> SurfaceTool:
	if not _batches.has(key):
		var surface := SurfaceTool.new()
		surface.begin(Mesh.PRIMITIVE_TRIANGLES)
		surface.set_material(key[4])
		_batches[key] = surface
	return _batches[key]
