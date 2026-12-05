extends TextureRect

const Studio := preload("res://studio.gd")
const Mannequin := preload("res://assets/mannequin.glb")
const Motion := preload("res://assets/player_motion.res")
const Model := preload("res://avatar_model.gd")
const AvatarRig := preload("res://avatar_rig.gd")
const FADE_TIME := 1.10
# Two track endpoints, the height of the framing point, the lens, and the shot length.
const SHOTS := [
	[Vector3(-3.6, 2.55, 7.85), Vector3(-1.85, 1.94, 6.15), 1.04, 43.0, 16.0],
	[Vector3(2.80, 1.68, 3.40), Vector3(2.12, 1.46, 3.68), 1.17, 34.0, 14.0],
	[Vector3(-0.76, 1.50, 2.72), Vector3(0.18, 1.65, 2.32), 1.41, 28.0, 13.0],
	[Vector3(4.22, 2.24, 4.75), Vector3(5.05, 2.78, 5.65), 0.94, 42.0, 17.0],
]

var _viewport: SubViewport
var _camera: Camera3D
var _mannequin: Node3D
var _mannequin_meshes: Array[Node]
var _rig: AvatarRig
var _fade: ColorRect
var _shot := 0
var _elapsed := 0.0


func _ready() -> void:
	expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_viewport = SubViewport.new()
	_viewport.set_meta("studio_preview", true)
	_viewport.own_world_3d = true
	_viewport.gui_disable_input = true
	_viewport.physics_object_picking = false
	_viewport.msaa_3d = Viewport.MSAA_2X
	_viewport.use_debanding = true
	_viewport.anisotropic_filtering_level = Viewport.ANISOTROPY_16X
	add_child(_viewport)
	get_window().size_changed.connect(_resize_view)
	_resize_view()
	texture = _viewport.get_texture()
	var room := Studio.new()
	room.menu_preview = true
	_viewport.add_child(room)

	_mannequin = Mannequin.instantiate()
	_mannequin.position = Studio.STAGE_MARK
	_mannequin.rotation.y = -0.16
	_viewport.add_child(_mannequin)
	var body := StandardMaterial3D.new()
	body.albedo_color = Color("#b6aaa0")
	body.roughness = 0.50
	var joints := StandardMaterial3D.new()
	joints.albedo_color = Color("#323d43")
	joints.roughness = 0.6
	_mannequin_meshes = _mannequin.find_children("*", "MeshInstance3D", true, false)
	for mesh: MeshInstance3D in _mannequin_meshes:
		if mesh.get_surface_override_material_count() > 0:
			mesh.set_surface_override_material(0, body)
		if mesh.get_surface_override_material_count() > 1:
			mesh.set_surface_override_material(1, joints)
	var animator := _mannequin.find_child("AnimationPlayer", true, false) as AnimationPlayer
	animator.add_animation_library(&"motion", Motion)
	animator.play(&"motion/idle")
	animator.advance(0.0)

	_camera = Camera3D.new()
	_camera.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_camera.far = 62.0
	_viewport.add_child(_camera)
	_camera.make_current()

	_fade = ColorRect.new()
	_fade.color = Color.BLACK
	_fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_fade)
	_fade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	visibility_changed.connect(_sync_visibility)
	_sync_visibility()


func _resize_view() -> void:
	# Canvas layout uses logical units. The render target follows the drawable.
	_viewport.size = get_window().size.max(Vector2i(2, 2))


func set_avatar(asset: Dictionary) -> void:
	if _rig:
		_rig.get_parent().remove_child(_rig)
		_rig.queue_free()
		_rig = null
	if not asset.is_empty():
		var driver := _mannequin.find_child("Skeleton3D", true, false) as Skeleton3D
		_rig = AvatarRig.new()
		_rig.transform = _mannequin.transform
		_viewport.add_child(_rig)
		if not _rig.fit(asset.rig, Model.DEFAULT_HEIGHT, PI + float(asset.turn) * PI / 2.0, driver):
			_rig.queue_free()
			_rig = null
	for mesh: MeshInstance3D in _mannequin_meshes:
		mesh.visible = _rig == null


func _sync_visibility() -> void:
	var active := is_visible_in_tree()
	_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS if active else SubViewport.UPDATE_DISABLED
	_viewport.process_mode = Node.PROCESS_MODE_INHERIT if active else Node.PROCESS_MODE_DISABLED
	set_process(active)
	if active:
		_shot = 0
		_elapsed = 0.0
		_frame_shot()


func _process(delta: float) -> void:
	_elapsed += delta
	var duration: float = SHOTS[_shot][4]
	if _elapsed >= duration:
		_shot = (_shot + 1) % SHOTS.size()
		_elapsed = 0.0
	_frame_shot()


func _frame_shot() -> void:
	var shot: Array = SHOTS[_shot]
	var progress := smoothstep(0.0, float(shot[4]), _elapsed)
	_camera.position = Studio.STAGE_MARK + (shot[0] as Vector3).lerp(shot[1], progress)
	_camera.fov = shot[3]
	_camera.look_at(Studio.STAGE_MARK + Vector3.UP * float(shot[2]))
	var cut_distance := minf(_elapsed, float(shot[4]) - _elapsed)
	_fade.color.a = 1.0 - smoothstep(0.0, FADE_TIME, cut_distance)
	_fade.visible = _fade.color.a > 0.0
