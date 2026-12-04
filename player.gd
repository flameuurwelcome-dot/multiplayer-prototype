extends CharacterBody3D

## One player. Every copy of the game has one of these per connected person.
## Only the person who owns it (its "multiplayer authority") moves it with
## their keyboard. Everyone else just receives its position over the network
## and glides it there.

const SPEED := 6.0
const JUMP_VELOCITY := 5.0
const MOUSE_SENSITIVITY := 0.003 # multiplied by the "Mouse sensitivity" setting
const REMOTE_SMOOTHING := 15.0 # higher = remote players snap faster to where they really are

const EYE_HEIGHT := 1.6
const THIRD_PERSON_OFFSET := Vector3(0.0, 0.6, 5.0) # camera sits up and behind you
const THIRD_PERSON_PITCH := Vector2(-1.2, 0.3) # how far down/up you can look
const FIRST_PERSON_PITCH := Vector2(-1.5, 1.5)

var gravity: float = ProjectSettings.get_setting("physics/3d/default_gravity")
var settings # shared settings object, set by main.gd before the player is added

var body_pivot: Node3D # turns to face the way you walk (in third person)
var body_mesh: MeshInstance3D
var visor: MeshInstance3D
var name_tag: Label3D
var cam_yaw: Node3D
var cam_pitch: Node3D
var camera: Camera3D
var first_person := false

# Latest position/facing we got over the network (only used for other people's players)
var target_position := Vector3.ZERO
var target_yaw := 0.0


func _ready() -> void:
	_build_body()
	target_position = position
	if is_multiplayer_authority():
		_build_camera()
		_set_first_person(settings.camera_first_person)


func _process(_delta: float) -> void:
	if not is_multiplayer_authority():
		return
	# Pick up changes made in the Settings menu
	camera.fov = settings.fov
	if settings.camera_first_person != first_person:
		_set_first_person(settings.camera_first_person)


func _physics_process(delta: float) -> void:
	if is_multiplayer_authority():
		_move_from_keyboard(delta)
		# Tell everyone else where we are, every physics tick (60 times a second).
		_receive_state.rpc(position, body_pivot.rotation.y)
	else:
		var t := clampf(delta * REMOTE_SMOOTHING, 0.0, 1.0)
		position = position.lerp(target_position, t)
		body_pivot.rotation.y = lerp_angle(body_pivot.rotation.y, target_yaw, t)


# Runs on everyone else's computer when the owner calls _receive_state.rpc(...).
# "authority" = only this player's owner is allowed to send it.
# "unreliable_ordered" = fast, and old/late updates get thrown away.
@rpc("authority", "call_remote", "unreliable_ordered")
func _receive_state(new_position: Vector3, new_yaw: float) -> void:
	target_position = new_position
	target_yaw = new_yaw


func _move_from_keyboard(delta: float) -> void:
	if not is_on_floor():
		velocity.y -= gravity * delta

	# Physical keys = the WASD positions, even on non-QWERTY layouts.
	# While the pause menu is open we ignore the keyboard (but still fall, etc.).
	var input_dir := Vector2.ZERO
	var jump := false
	if not settings.menu_open:
		if Input.is_physical_key_pressed(KEY_W):
			input_dir.y -= 1.0
		if Input.is_physical_key_pressed(KEY_S):
			input_dir.y += 1.0
		if Input.is_physical_key_pressed(KEY_A):
			input_dir.x -= 1.0
		if Input.is_physical_key_pressed(KEY_D):
			input_dir.x += 1.0
		jump = Input.is_physical_key_pressed(KEY_SPACE)
	input_dir = input_dir.normalized()

	# Make "forward" mean the way the camera is looking.
	var direction := cam_yaw.global_transform.basis * Vector3(input_dir.x, 0.0, input_dir.y)
	direction.y = 0.0
	direction = direction.normalized()

	if direction != Vector3.ZERO:
		velocity.x = direction.x * SPEED
		velocity.z = direction.z * SPEED
	else:
		velocity.x = move_toward(velocity.x, 0.0, SPEED)
		velocity.z = move_toward(velocity.z, 0.0, SPEED)

	# Which way the body faces (this is what the other player sees)
	if first_person:
		body_pivot.rotation.y = cam_yaw.rotation.y # face where you look
	elif direction != Vector3.ZERO:
		var facing := atan2(-direction.x, -direction.z) # face where you walk
		body_pivot.rotation.y = lerp_angle(body_pivot.rotation.y, facing, clampf(delta * 12.0, 0.0, 1.0))

	if jump and is_on_floor():
		velocity.y = JUMP_VELOCITY

	move_and_slide()

	# Walked off the edge of the world? Put them back in the middle.
	if position.y < -30.0:
		position = Vector3(0.0, 3.0, 0.0) # back on top of the white spawn box
		velocity = Vector3.ZERO


func _unhandled_input(event: InputEvent) -> void:
	if not is_multiplayer_authority() or settings.menu_open:
		return

	var click := event as InputEventMouseButton
	if click and click.pressed and click.button_index == MOUSE_BUTTON_LEFT:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		return

	var key := event as InputEventKey
	if key and key.pressed and not key.echo and key.keycode == KEY_F5:
		settings.camera_first_person = not settings.camera_first_person
		settings.save()
		return

	var motion := event as InputEventMouseMotion
	if motion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var sensitivity: float = MOUSE_SENSITIVITY * settings.mouse_sensitivity
		var y_direction := -1.0 if settings.invert_y else 1.0
		cam_yaw.rotate_y(-motion.relative.x * sensitivity)
		var limits := FIRST_PERSON_PITCH if first_person else THIRD_PERSON_PITCH
		cam_pitch.rotation.x = clampf(cam_pitch.rotation.x - motion.relative.y * sensitivity * y_direction, limits.x, limits.y)


# Switches between first and third person (F5, or the Settings menu).
func _set_first_person(on: bool) -> void:
	first_person = on
	camera.position = Vector3.ZERO if on else THIRD_PERSON_OFFSET
	# In first person your own body is invisible to you but still casts a shadow.
	var shadow_mode := GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY if on else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	body_mesh.cast_shadow = shadow_mode
	visor.cast_shadow = shadow_mode
	name_tag.visible = not on
	var limits := FIRST_PERSON_PITCH if on else THIRD_PERSON_PITCH
	cam_pitch.rotation.x = clampf(cam_pitch.rotation.x, limits.x, limits.y)


# ---------------------------------------------------------------------------
# Building the player out of simple shapes (no 3D model files needed yet)
# ---------------------------------------------------------------------------

func _build_body() -> void:
	var owner_id := get_multiplayer_authority()
	var is_me := is_multiplayer_authority()

	# Collision: what actually bumps into the floor and other players
	var shape := CollisionShape3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.4
	capsule.height = 1.8
	shape.shape = capsule
	shape.position.y = 0.9 # so the player's origin is at their feet
	add_child(shape)

	# Visuals: a colored capsule with a dark visor on the front
	body_pivot = Node3D.new()
	add_child(body_pivot)

	body_mesh = MeshInstance3D.new()
	var capsule_mesh := CapsuleMesh.new()
	capsule_mesh.radius = 0.4
	capsule_mesh.height = 1.8
	body_mesh.mesh = capsule_mesh
	body_mesh.position.y = 0.9
	var body_material := StandardMaterial3D.new()
	body_material.albedo_color = _color_for(owner_id)
	body_mesh.material_override = body_material
	body_pivot.add_child(body_mesh)

	visor = MeshInstance3D.new()
	var visor_box := BoxMesh.new()
	visor_box.size = Vector3(0.5, 0.15, 0.2)
	visor.mesh = visor_box
	visor.position = Vector3(0.0, 1.45, -0.35) # -Z is "forward" in Godot
	var visor_material := StandardMaterial3D.new()
	visor_material.albedo_color = Color(0.08, 0.08, 0.1)
	visor.material_override = visor_material
	body_pivot.add_child(visor)

	# Name tag floating above the head, always facing the camera
	name_tag = Label3D.new()
	name_tag.text = ("Host" if owner_id == 1 else "Guest") + (" (you)" if is_me else "")
	name_tag.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	name_tag.font_size = 48
	name_tag.outline_size = 12
	name_tag.position.y = 2.2
	add_child(name_tag)


func _build_camera() -> void:
	# yaw pivot (left/right) -> pitch pivot (up/down) -> camera
	cam_yaw = Node3D.new()
	cam_yaw.position.y = EYE_HEIGHT
	add_child(cam_yaw)

	cam_pitch = Node3D.new()
	cam_pitch.rotation.x = -0.35 # look slightly down to start
	cam_yaw.add_child(cam_pitch)

	camera = Camera3D.new()
	camera.position = THIRD_PERSON_OFFSET
	cam_pitch.add_child(camera)
	camera.make_current()


func _color_for(id: int) -> Color:
	if id == 1:
		return Color(0.25, 0.55, 1.0) # host is blue
	# everyone else gets a color picked from their ID
	return Color.from_hsv(fmod(float(id) * 0.618034, 1.0), 0.75, 0.95)
