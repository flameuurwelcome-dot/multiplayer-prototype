extends SceneTree

## Run with the editor binary in a graphical session:
## godot --path . --script tools/bake_tree_lods.gd

const Forest := preload("res://scripts/world/forest.gd")
const TILE := 256


func _initialize() -> void:
	_bake.call_deferred()


func _bake() -> void:
	Forest._prepare_meshes()
	var viewport := SubViewport.new()
	viewport.size = Vector2i(TILE, TILE)
	viewport.own_world_3d = true
	viewport.transparent_bg = true
	viewport.msaa_3d = Viewport.MSAA_4X
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var lighting := WorldEnvironment.new()
	lighting.camera_attributes = CameraAttributesPractical.new()
	lighting.environment = Environment.new()
	lighting.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	lighting.environment.ambient_light_color = Color.WHITE
	lighting.environment.ambient_light_energy = 0.85
	viewport.add_child(lighting)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-65, 15, 0)
	sun.light_energy = 0.22
	viewport.add_child(sun)
	var camera := Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	viewport.add_child(camera)
	camera.make_current()
	var tree := MeshInstance3D.new()
	viewport.add_child(tree)
	for variant in Forest._pine_meshes.size():
		tree.mesh = Forest._pine_meshes[variant]
		var bounds := tree.mesh.get_aabb()
		var center := Vector3.UP * bounds.get_center().y
		camera.size = Forest.impostor_size(bounds)
		var atlas := Image.create_empty(TILE * 4, TILE * 2, false, Image.FORMAT_RGBA8)
		for row in 2:
			var tilt := deg_to_rad(0.0 if row == 0 else 56.0)
			for column in 4:
				var yaw := column * PI * 0.5
				var facing := Vector3(sin(yaw) * cos(tilt), sin(tilt), cos(yaw) * cos(tilt))
				camera.position = center + facing * 26.0
				camera.look_at(center)
				for frame in 3:
					await RenderingServer.frame_post_draw
				var tile := viewport.get_texture().get_image()
				assert(tile.get_used_rect().has_area())
				atlas.blit_rect(tile, Rect2i(0, 0, TILE, TILE), Vector2i(column * TILE, row * TILE))
		var path := "res://assets/trees/fir_impostor_%d.png" % (variant + 1)
		assert(atlas.save_png(path) == OK)
		print("Baked ", path)
	quit()
