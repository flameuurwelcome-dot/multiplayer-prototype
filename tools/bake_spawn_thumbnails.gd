extends SceneTree

## Run with a display to rebuild the spawn catalog's static previews from the game meshes.
const Catalog := preload("res://scripts/ui/spawn_menu.gd")
const Props := preload("res://scripts/props/props.gd")


func _initialize() -> void:
	_bake.call_deferred()


func _bake() -> void:
	var view := SubViewport.new()
	view.size = Catalog.THUMBNAIL_SIZE
	view.own_world_3d = true
	view.transparent_bg = true
	view.msaa_3d = Viewport.MSAA_4X
	root.add_child(view)
	var camera := Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	view.add_child(camera)
	camera.make_current()
	var world := WorldEnvironment.new()
	world.camera_attributes = CameraAttributesPractical.new()
	world.environment = Environment.new()
	world.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	world.environment.ambient_light_color = Color(0.88, 0.93, 1.0)
	world.environment.ambient_light_energy = 0.72
	view.add_child(world)
	var key := DirectionalLight3D.new()
	key.rotation_degrees = Vector3(-46, 35, 0)
	key.light_color = Color(1.0, 0.90, 0.75)
	key.light_energy = 1.4
	view.add_child(key)
	var rim := DirectionalLight3D.new()
	rim.rotation_degrees = Vector3(-28, -140, 0)
	rim.light_color = Color(0.58, 0.74, 1.0)
	rim.light_energy = 0.9
	view.add_child(rim)
	var props := Props.new()
	view.add_child(props)
	props.set_physics_process(false)
	var size := Catalog.THUMBNAIL_SIZE
	var rows := ceili(float(Catalog.THUMBNAILS.size()) / Catalog.SHEET_COLUMNS)
	var sheet := Image.create_empty(size.x * Catalog.SHEET_COLUMNS, size.y * rows, false, Image.FORMAT_RGBA8)
	for index in Catalog.THUMBNAILS.size():
		var kind: String = Catalog.THUMBNAILS[index]
		var prop: Node3D
		if kind == "_model":
			var icon := MeshInstance3D.new()
			icon.mesh = BoxMesh.new()
			var material := StandardMaterial3D.new()
			material.albedo_color = Color("#657589")
			icon.material_override = material
			props.add_child(icon)
			prop = icon
		else:
			var prop_name := "prop_%d" % index
			props._create(prop_name, kind, Transform3D.IDENTITY, false)
			prop = props.get_node(prop_name)
			if kind.begins_with("pickup_"):
				prop.rotation.z = PI / 2.0
		for label: Label3D in prop.find_children("*", "Label3D", true, false):
			label.hide()

		var bounds := AABB()
		for mesh: MeshInstance3D in [prop] if prop is MeshInstance3D else prop.find_children("*", "MeshInstance3D", true, false):
			if mesh.is_visible_in_tree():
				var box := mesh.global_transform * mesh.get_aabb()
				bounds = bounds.merge(box) if bounds.has_volume() else box
		var center := bounds.get_center()
		var angle := Vector3(2.8, 1.4, -1.1) if kind.begins_with("pickup_") else Vector3(2.1, 1.5, 2.7)
		var furniture := Props.Catalog.CHAIRS.has(kind) or Props.Car.SPECS.has(kind) # (the cars too are seen from the front)
		if furniture:
			angle.z = -2.7
		key.rotation_degrees.y = 145 if furniture else 35
		rim.rotation_degrees.y = -40 if furniture else -140
		camera.position = center + angle * maxf(1.0, bounds.size.length())
		camera.look_at(center)
		var cam_bounds := camera.global_transform.affine_inverse() * bounds
		camera.size = maxf(cam_bounds.size.y, cam_bounds.size.x * size.y / size.x) * 1.12
		view.render_target_update_mode = SubViewport.UPDATE_ONCE
		await RenderingServer.frame_post_draw
		var shot := view.get_texture().get_image()
		assert(shot and not shot.is_empty(), "Thumbnail rendering requires a graphics display.")
		shot.convert(Image.FORMAT_RGBA8)
		var at := Vector2i(index % Catalog.SHEET_COLUMNS, index / Catalog.SHEET_COLUMNS) * size
		sheet.blit_rect(shot, Rect2i(Vector2i.ZERO, size), at)
		prop.queue_free()
		await process_frame
	assert(sheet.save_webp(Catalog.SHEET_PATH, true, 0.88) == OK)
	print("Baked %d spawn thumbnails." % Catalog.THUMBNAILS.size())
	quit()
