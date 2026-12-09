extends CanvasLayer

## Draw the held prop's silhouette in a separate mask and expand it in screen space.
const MASK_LAYER := 20
const OUTLINE_SHADER := preload("res://scripts/props/grab_outline.gdshader")

var _viewport: SubViewport
var _camera: Camera3D
var _overlay: ColorRect
var _proxies: Array[MeshInstance3D] = []
var _white := StandardMaterial3D.new()


func _ready() -> void:
	layer = 0
	_white.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED

	_viewport = SubViewport.new()
	_viewport.world_3d = get_viewport().world_3d
	_viewport.transparent_bg = true
	_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(_viewport)

	_camera = Camera3D.new()
	_camera.cull_mask = 1 << (MASK_LAYER - 1)
	_camera.environment = Environment.new()
	_camera.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_viewport.add_child(_camera)
	_camera.make_current()

	var material := ShaderMaterial.new()
	material.shader = OUTLINE_SHADER
	material.set_shader_parameter("mask_texture", _viewport.get_texture())
	_overlay = ColorRect.new()
	_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_overlay.material = material
	add_child(_overlay)
	_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_overlay.hide()


func show_prop(prop: Node3D) -> void:
	clear()
	for source: MeshInstance3D in prop.find_children("*", "MeshInstance3D", true, false):
		var proxy := MeshInstance3D.new()
		proxy.layers = 1 << (MASK_LAYER - 1)
		proxy.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		proxy.mesh = source.mesh
		proxy.material_override = _white
		source.add_child(proxy)
		var skeleton := source.get_node_or_null(source.skeleton) as Skeleton3D
		if skeleton and source.skin: # a ragdoll's mannequin: follow its pose
			proxy.skin = source.skin
			proxy.skeleton = proxy.get_path_to(skeleton)
		_proxies.append(proxy)
	_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_overlay.show()


func sync_camera(camera: Camera3D, rendered_position: Vector3) -> void:
	var pixels := Vector2i(get_viewport().get_texture().get_size())
	if pixels.x >= 2 and pixels.y >= 2 and _viewport.size != pixels:
		_viewport.size = pixels
	_camera.fov = camera.fov
	_camera.global_transform = Transform3D(camera.global_basis, rendered_position)


func clear() -> void:
	for proxy in _proxies:
		if is_instance_valid(proxy):
			proxy.get_parent().remove_child(proxy)
			proxy.queue_free()
	_proxies.clear()
	_overlay.hide()
	_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
