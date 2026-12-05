extends SceneTree
## godot --headless --script res://tools/compile_garage.gd
## Bake LightmapGI in the compiled scene after regenerating it.

const SOURCE := "res://scenes/maps/garage.scn"
const OUTPUT := "res://scenes/maps/garage_compiled.scn"
const ATLAS_TEXEL := 0.30

var _garage: Node3D
var _batches := {}
var _brushes := {}
var _paint_materials := {}
var _painted_meshes := {}


func _initialize() -> void:
	_compile.call_deferred()


func _compile() -> void:
	_garage = (load(SOURCE) as PackedScene).instantiate(PackedScene.GEN_EDIT_STATE_INSTANCE)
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
			if visual.mesh and visual.visible:
				_add_mesh(section, visual)
				for child: Node3D in visual.get_children():
					child.reparent(visual.get_parent())
					child.owner = _garage
				visual.free()
				count += 1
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
	var index := 0
	for key in _batches:
		var surface: SurfaceTool = _batches[key]
		surface.deindex()
		surface.index()
		var mesh := surface.commit()
		if key[2] == GeometryInstance3D.GI_MODE_STATIC:
			if mesh.lightmap_unwrap(Transform3D.IDENTITY, ATLAS_TEXEL) != OK:
				push_error("Unable to unwrap garage batch %d." % index)
				quit(1)
				return
		var visual := MeshInstance3D.new()
		visual.name = "Batch %03d" % index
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
	var packed := PackedScene.new()
	var result := packed.pack(_garage)
	if result == OK:
		result = ResourceSaver.save(packed, OUTPUT, ResourceSaver.FLAG_COMPRESS)
	_garage.free()
	if result != OK:
		push_error("Unable to save the compiled garage scene (%s)." % error_string(result))
		quit(1)
		return
	print("Compiled %d garage meshes into %d material batches." % [count, index])
	quit()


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
