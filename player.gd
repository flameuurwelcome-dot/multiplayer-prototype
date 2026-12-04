extends CharacterBody3D

var vclip := false
var vclip_start := Vector3.ZERO

## One player. Every copy of the game has one of these per connected person.
## Only the person who owns it (its "multiplayer authority") moves it with
## their keyboard. Everyone else just receives its position over the network
## and glides it there.
##
## Looks: a mannequin model (CC0, by Quaternius) with idle/walk/run/sprint/jump
## animations. Grabbing: hold left mouse on a physics object (see props.gd).

const MannequinScene := preload("res://assets/mannequin.glb")
const PlayerLook := preload("res://player_look.gd")

const RUN_SPEED := 5.5
const SPRINT_SPEED := 8.5 # hold Shift
const WALK_SPEED := 2.2 # hold Ctrl
const JUMP_VELOCITY := 5.0
const MOUSE_SENSITIVITY := 0.003 # multiplied by the "Mouse sensitivity" setting
const REMOTE_SMOOTHING := 15.0 # higher = remote players snap faster to where they really are

const EYE_HEIGHT := 1.6
const THIRD_PERSON_OFFSET := Vector3(0.0, 0.6, 5.0) # camera sits up and behind you
const THIRD_PERSON_PITCH := Vector2(-1.2, 0.3) # how far down/up you can look
const FIRST_PERSON_PITCH := Vector2(-1.5, 1.5)

const GRAB_RANGE := 25.0
const GRAB_MIN_DISTANCE := 1.0
const GRAB_MAX_DISTANCE := 20.0

# Animation names inside mannequin.glb (Godot drops the "_Loop" ending when importing).
# Index numbers are what gets sent over the network.
const ANIMATIONS := ["Idle", "Walk", "Jog_Fwd", "Sprint", "Jump", "Jump_Land"]
const LOOPING_ANIMATIONS := ["Idle", "Walk", "Jog_Fwd", "Sprint", "Jump"]
enum Anim { IDLE, WALK, RUN, SPRINT, AIR, LAND }

var gravity: float = ProjectSettings.get_setting("physics/3d/default_gravity")
var settings # shared settings object, set by main.gd before the player is added
var props # the props manager (props.gd), set by main.gd before the player is added

var body_pivot: Node3D # turns to face the way you walk (in third person)
var model: Node3D
var model_meshes: Array[MeshInstance3D] = []
var anim_player: AnimationPlayer
var current_anim := -1
var look_modifier: SkeletonModifier3D
var walking_backwards := false
var remote_look := Vector2.ZERO
var target_look := Vector2.ZERO
var name_tag: Label3D
var cam_yaw: Node3D
var cam_pitch: Node3D
var camera: Camera3D
var first_person := false
var was_on_floor := true
var land_timer := 0.0

# Grabbing (only used by the player who owns this body)
const GrabOutline := preload("res://grab_outline.gd")
const Inventory := preload("res://inventory.gd")
const GRAB_LINE_COLOR := Color("#ffc16a")

var inventory # tool slots and HUD (inventory.gd), only on your own player
var grab_line: MeshInstance3D
var grab_line_material: StandardMaterial3D
var grab_body: Node3D
var grab_outline: CanvasLayer
var grabbing := false
var grab_prop := ""
var grab_part := 0
var grab_local_point := Vector3.ZERO
var grab_distance := 3.0

# Latest position/facing/animation we got over the network (other people's players)
var target_position := Vector3.ZERO
var target_yaw := 0.0


func _ready() -> void:
	_build_body()
	target_position = position
	if is_multiplayer_authority():
		_build_camera()
		_build_grab_line()
		grab_outline = GrabOutline.new()
		add_child(grab_outline)
		inventory = Inventory.new()
		inventory.settings = settings
		inventory.tool_changed.connect(_on_tool_changed)
		add_child(inventory)
		_set_first_person(settings.camera_first_person)
	_play_animation(Anim.IDLE)


func _process(delta: float) -> void:
	var look: Vector2
	if is_multiplayer_authority():
		camera.fov = settings.fov
		if settings.camera_first_person != first_person:
			_set_first_person(settings.camera_first_person)
		_update_grab_visuals()
		look = Vector2(cam_yaw.rotation.y, cam_pitch.rotation.x)
	else:
		var weight := 1.0 - exp(-REMOTE_SMOOTHING * delta)
		remote_look.x = lerp_angle(remote_look.x, target_look.x, weight)
		remote_look.y = lerpf(remote_look.y, target_look.y, weight)
		look = remote_look

	if look_modifier:
		var body_basis := body_pivot.get_global_transform_interpolated().basis.orthonormalized()
		look_modifier.facing = body_basis
		look_modifier.yaw = angle_difference(body_basis.get_euler().y, look.x)
		look_modifier.pitch = look.y


func _physics_process(delta: float) -> void:
	if is_multiplayer_authority():
		_move_from_keyboard(delta)
		var anim := _choose_animation(delta)
		var playback := _locomotion_playback(anim)
		_play_animation(anim, playback)
		_update_grab()
		var look := Vector2(cam_yaw.rotation.y, cam_pitch.rotation.x)
		_receive_state.rpc(position, body_pivot.rotation.y, anim, playback, look)
	else:
		var t := clampf(delta * REMOTE_SMOOTHING, 0.0, 1.0)
		position = position.lerp(target_position, t)
		body_pivot.rotation.y = lerp_angle(body_pivot.rotation.y, target_yaw, t)


@rpc("authority", "call_remote", "unreliable_ordered")
func _receive_state(new_position: Vector3, new_yaw: float, anim: int, playback: float, look: Vector2) -> void:
	target_position = new_position
	target_yaw = new_yaw
	target_look = look
	_play_animation(anim, playback)


func _move_from_keyboard(delta: float) -> void:
	if vclip:
		if not settings.menu_open:
			var horizontal := Vector2(
				float(Input.is_physical_key_pressed(KEY_D)) - float(Input.is_physical_key_pressed(KEY_A)),
				float(Input.is_physical_key_pressed(KEY_S)) - float(Input.is_physical_key_pressed(KEY_W))
			)
			var lift := float(Input.is_physical_key_pressed(KEY_SPACE)) - float(Input.is_key_pressed(KEY_CTRL))
			var direction := cam_yaw.global_basis * Vector3(horizontal.x, lift, horizontal.y).normalized()
			global_position += direction * SPRINT_SPEED * delta
		_update_body_facing(Vector3.ZERO, delta)
		return
	if not is_on_floor():
		velocity.y -= gravity * delta

	# Physical keys = the WASD positions, even on non-QWERTY layouts.
	# While the pause menu is open we ignore the keyboard (but still fall, etc.).
	var input_dir := Vector2.ZERO
	var jump := false
	var speed := RUN_SPEED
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
		if Input.is_key_pressed(KEY_SHIFT):
			speed = SPRINT_SPEED
		elif Input.is_key_pressed(KEY_CTRL):
			speed = WALK_SPEED
	input_dir = input_dir.normalized()

	# Make "forward" mean the way the camera is looking.
	var direction := cam_yaw.global_transform.basis * Vector3(input_dir.x, 0.0, input_dir.y)
	direction.y = 0.0
	direction = direction.normalized()

	if direction != Vector3.ZERO:
		velocity.x = direction.x * speed
		velocity.z = direction.z * speed
	else:
		velocity.x = move_toward(velocity.x, 0.0, speed)
		velocity.z = move_toward(velocity.z, 0.0, speed)

	# Keep the foot cycle aligned with travel, reversing the stride when backpedaling.
	if direction == Vector3.ZERO or input_dir.y < 0.0:
		walking_backwards = false
	elif input_dir.y > 0.0:
		walking_backwards = true
	_update_body_facing(-direction if walking_backwards else direction, delta)

	if jump and is_on_floor():
		velocity.y = JUMP_VELOCITY

	move_and_slide()

	# Walked off the edge of the world? Put them back in the middle.
	if position.y < -30.0:
		position = Vector3(0.0, 3.0, 0.0) # back on top of the white spawn box
		velocity = Vector3.ZERO
		reset_physics_interpolation()


func _update_body_facing(stride: Vector3, delta: float) -> void:
	var facing := body_pivot.rotation.y
	var turn := angle_difference(facing, cam_yaw.rotation.y)
	if stride != Vector3.ZERO:
		facing = atan2(-stride.x, -stride.z)
	elif absf(turn) > 0.95:
		facing += turn - signf(turn) * 0.6
	body_pivot.rotation.y = lerp_angle(body_pivot.rotation.y, facing, 1.0 - exp(-14.0 * delta))


# ---------------------------------------------------------------------------
# Animations
# ---------------------------------------------------------------------------

func _choose_animation(delta: float) -> int:
	if vclip:
		return Anim.IDLE
	var on_floor := is_on_floor()
	if on_floor and not was_on_floor:
		land_timer = 0.35 # just landed: show the landing pose briefly
	was_on_floor = on_floor
	land_timer = maxf(land_timer - delta, 0.0)

	var speed := _ground_speed()
	if not on_floor:
		return Anim.AIR
	if speed < 0.2:
		return Anim.LAND if land_timer > 0.0 else Anim.IDLE
	if speed < 3.5:
		return Anim.WALK
	if speed < 7.0 or walking_backwards:
		return Anim.RUN
	return Anim.SPRINT


func _ground_speed() -> float:
	var movement := get_real_velocity()
	return Vector2(movement.x, movement.z).length()


func _locomotion_playback(anim: int) -> float:
	var pace: float
	match anim:
		Anim.WALK:
			pace = WALK_SPEED
		Anim.RUN:
			pace = RUN_SPEED
		Anim.SPRINT:
			pace = SPRINT_SPEED
		_:
			return 1.0
	return clampf(_ground_speed() / pace, 0.5, 1.5) * (-1.0 if walking_backwards else 1.0)


func _play_animation(anim: int, playback := 1.0) -> void:
	if anim_player == null or anim < 0 or anim >= ANIMATIONS.size():
		return
	if anim != current_anim:
		current_anim = anim
		anim_player.play(ANIMATIONS[anim], 0.18, 1.0, playback < 0.0)
	anim_player.speed_scale = playback


# ---------------------------------------------------------------------------
# Input: mouse look, grabbing, F5 camera
# ---------------------------------------------------------------------------

func _unhandled_input(event: InputEvent) -> void:
	if not is_multiplayer_authority():
		return
	if settings.menu_open or settings.spawn_menu_open:
		_release_grab()
		return

	var click := event as InputEventMouseButton
	if click and click.button_index == MOUSE_BUTTON_LEFT:
		if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
			if click.pressed:
				Input.mouse_mode = Input.MOUSE_MODE_CAPTURED # first click just grabs the mouse
			return
		_use_tool(click.pressed)
		return
	if click and click.button_index == MOUSE_BUTTON_RIGHT and click.pressed and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		_use_tool_secondary()
		return
	if click and click.pressed and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var wheel := 0
		if click.button_index == MOUSE_BUTTON_WHEEL_UP:
			wheel = 1
		elif click.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			wheel = -1
		if wheel != 0:
			if grabbing: # mouse wheel pulls/pushes whatever you're holding
				grab_distance = clampf(grab_distance + wheel * 0.5, GRAB_MIN_DISTANCE, GRAB_MAX_DISTANCE)
			else: # otherwise it switches tools (down = next)
				inventory.cycle(-wheel)
			return

	var key := event as InputEventKey
	if key and key.pressed and not key.echo and (key.physical_keycode == KEY_V or key.keycode == KEY_V):
		_toggle_vclip()
		get_viewport().set_input_as_handled()
		return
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


func _toggle_vclip() -> void:
	vclip = not vclip
	velocity = Vector3.ZERO
	if vclip:
		vclip_start = global_position
	elif global_position.y < -30.0 or test_move(global_transform, Vector3.ZERO, null, safe_margin, true):
		global_position = vclip_start
		reset_physics_interpolation()


# What's in the middle of the screen? Returns the ray hit (or {} if nothing).
func _aim_ray(max_distance: float) -> Dictionary:
	var from := camera.global_position
	var forward := -camera.global_transform.basis.z
	var query := PhysicsRayQueryParameters3D.create(from, from + forward * max_distance)
	query.exclude = [get_rid()]
	return get_world_3d().direct_space_state.intersect_ray(query)


# ---------------------------------------------------------------------------
# Tools (number keys / mouse wheel pick one, see inventory.gd)
# ---------------------------------------------------------------------------

const SHOVE_RANGE := 3.0
const SHOVE_SPEED := 5.0
const LAUNCH_RANGE := 40.0
const LAUNCH_SPEED := 30.0
const PULL_SPEED := 14.0
const REMOVE_RANGE := 60.0


# Left mouse button pressed (or let go).
func _use_tool(pressed: bool) -> void:
	var tool_id: String = inventory.current_tool()
	if tool_id == "grabber":
		if pressed:
			_try_grab()
		else:
			_release_grab()
		return
	if not pressed:
		return
	match tool_id:
		"hands":
			var hit := _aim_at_prop(SHOVE_RANGE)
			if not hit.is_empty():
				props.request_push(hit.collider.get_meta("prop_name"), -camera.global_basis.z * SHOVE_SPEED)
		"launcher":
			var hit := _aim_at_prop(LAUNCH_RANGE)
			if not hit.is_empty():
				var direction := (-camera.global_basis.z + Vector3.UP * 0.15).normalized()
				props.request_push(hit.collider.get_meta("prop_name"), direction * LAUNCH_SPEED)
				_flash_beam(hit.position, Color("#7fd7ff"))
		"remover":
			var hit := _aim_at_prop(REMOVE_RANGE)
			if not hit.is_empty():
				props.request_remove(hit.collider.get_meta("prop_name"))
				_flash_beam(hit.position, Color("#ff6a6a"))


# Right mouse button pressed.
func _use_tool_secondary() -> void:
	match inventory.current_tool():
		"grabber":
			if grabbing: # freeze it right where it is
				var prop_name := grab_prop
				_release_grab()
				props.request_freeze(prop_name)
		"launcher":
			var hit := _aim_at_prop(LAUNCH_RANGE)
			if not hit.is_empty():
				var toward_me: Vector3 = camera.global_position - hit.position
				props.request_push(hit.collider.get_meta("prop_name"), toward_me.normalized() * PULL_SPEED + Vector3.UP * 2.0)
				_flash_beam(hit.position, Color("#7fd7ff"))


func _on_tool_changed(_tool: String) -> void:
	_release_grab()


func _aim_at_prop(max_distance: float) -> Dictionary:
	var hit := _aim_ray(max_distance)
	if hit.is_empty() or not hit.collider.has_meta("prop_name"):
		return {}
	return hit


# A quick beam from your hand to what you hit, so you can see the tool fire.
func _flash_beam(to: Vector3, color: Color) -> void:
	if grabbing:
		return # the grab line is busy
	var origin := cam_yaw.to_global(Vector3(0.32, -0.37, -0.28))
	var line := to - origin
	var length := line.length()
	if length < 0.01:
		return
	grab_line.global_transform = Transform3D(Basis(Quaternion(Vector3.UP, line / length)).scaled_local(Vector3(1.0, length, 1.0)), origin.lerp(to, 0.5))
	grab_line_material.albedo_color = color
	grab_line.show()
	var flash_id := Time.get_ticks_msec()
	grab_line.set_meta("flash", flash_id)
	await get_tree().create_timer(0.08).timeout
	if is_instance_valid(grab_line) and grab_line.get_meta("flash", 0) == flash_id and not grabbing:
		grab_line.hide()


func _try_grab() -> void:
	var hit := _aim_ray(GRAB_RANGE)
	if hit.is_empty() or not hit.collider.has_meta("prop_name"):
		return
	grab_body = hit.collider
	grab_prop = grab_body.get_meta("prop_name")
	grab_part = grab_body.get_meta("part")
	grab_local_point = grab_body.to_local(hit.position) # the exact spot you clicked on
	grab_distance = clampf(camera.global_position.distance_to(hit.position), GRAB_MIN_DISTANCE, GRAB_MAX_DISTANCE)
	grabbing = true
	grab_line_material.albedo_color = GRAB_LINE_COLOR
	grab_outline.show_prop(grab_body.get_parent())


func _release_grab() -> void:
	if grabbing:
		grabbing = false
		grab_line.hide()
		grab_outline.clear()
		grab_body = null
		props.end_grab()


# While holding: keep telling the host where we want the object to be.
func _update_grab() -> void:
	if not grabbing:
		return
	if settings.menu_open or settings.spawn_menu_open or not is_instance_valid(grab_body) or not props.has_prop(grab_prop):
		_release_grab()
		return
	var target := camera.global_position - camera.global_transform.basis.z * grab_distance
	props.update_grab(grab_prop, grab_part, grab_local_point, target)


func _update_grab_visuals() -> void:
	if not grabbing or not is_instance_valid(grab_body):
		return

	var render_offset := get_global_transform_interpolated().origin - global_position
	grab_outline.sync_camera(camera, camera.global_position + render_offset)
	var origin := cam_yaw.to_global(Vector3(0.32, -0.37, -0.28)) + render_offset
	var attachment := grab_body.get_global_transform_interpolated() * grab_local_point
	var line := attachment - origin
	var length := line.length()
	if length < 0.01:
		grab_line.hide()
		return
	var basis := Basis(Quaternion(Vector3.UP, line / length)).scaled_local(Vector3(1.0, length, 1.0))
	grab_line.global_transform = Transform3D(basis, origin.lerp(attachment, 0.5))
	grab_line.show()


func _build_grab_line() -> void:
	var beam := CylinderMesh.new()
	beam.top_radius = 0.013
	beam.bottom_radius = 0.013
	beam.height = 1.0
	beam.radial_segments = 8
	beam.rings = 0

	grab_line_material = StandardMaterial3D.new()
	var material := grab_line_material
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = GRAB_LINE_COLOR

	grab_line = MeshInstance3D.new()
	grab_line.top_level = true
	grab_line.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	grab_line.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	grab_line.mesh = beam
	grab_line.material_override = material
	grab_line.hide()
	add_child(grab_line)


# Where to put something from the spawn menu: where you're aiming, facing you.
func get_spawn_transform() -> Transform3D:
	var hit := _aim_ray(15.0)
	var point: Vector3
	if hit.is_empty():
		point = camera.global_position - camera.global_transform.basis.z * 4.0
	else:
		point = hit.position + hit.normal * 0.1
	return Transform3D(Basis(Vector3.UP, cam_yaw.rotation.y + PI), point)


# ---------------------------------------------------------------------------
# Camera mode
# ---------------------------------------------------------------------------

# Switches between first and third person (F5, or the Settings menu).
func _set_first_person(on: bool) -> void:
	first_person = on
	camera.position = Vector3.ZERO if on else THIRD_PERSON_OFFSET
	# In first person your own body is invisible to you but still casts a shadow.
	var shadow_mode := GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY if on else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	for mesh in model_meshes:
		mesh.cast_shadow = shadow_mode
	name_tag.visible = not on
	var limits := FIRST_PERSON_PITCH if on else THIRD_PERSON_PITCH
	cam_pitch.rotation.x = clampf(cam_pitch.rotation.x, limits.x, limits.y)


# ---------------------------------------------------------------------------
# Building the player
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

	# Visuals: the mannequin model, tinted with this player's color
	body_pivot = Node3D.new()
	add_child(body_pivot)

	model = MannequinScene.instantiate()
	model.rotation.y = PI # the model faces +Z; Godot's "forward" is -Z
	body_pivot.add_child(model)

	var body_material := StandardMaterial3D.new()
	body_material.albedo_color = _color_for(owner_id)
	body_material.roughness = 0.6
	var joint_material := StandardMaterial3D.new()
	joint_material.albedo_color = Color(0.12, 0.12, 0.14)
	for node in model.find_children("*", "MeshInstance3D", true, false):
		var mesh := node as MeshInstance3D
		model_meshes.append(mesh)
		if mesh.get_surface_override_material_count() > 0:
			mesh.set_surface_override_material(0, body_material) # body
		if mesh.get_surface_override_material_count() > 1:
			mesh.set_surface_override_material(1, joint_material) # joints

	anim_player = model.find_child("AnimationPlayer", true, false) as AnimationPlayer
	if anim_player:
		for anim_name in ANIMATIONS:
			if anim_player.has_animation(anim_name) and LOOPING_ANIMATIONS.has(anim_name):
				anim_player.get_animation(anim_name).loop_mode = Animation.LOOP_LINEAR

	var skeleton := model.find_child("Skeleton3D", true, false) as Skeleton3D
	if skeleton:
		look_modifier = PlayerLook.new()
		skeleton.add_child(look_modifier)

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
	# Interpolate body motion while applying mouse look at render speed.
	cam_yaw.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	cam_yaw.position.y = EYE_HEIGHT
	add_child(cam_yaw)

	cam_pitch = Node3D.new()
	cam_pitch.rotation.x = -0.35 # look slightly down to start
	cam_yaw.add_child(cam_pitch)

	camera = Camera3D.new()
	camera.set_cull_mask_value(GrabOutline.MASK_LAYER, false)
	camera.position = THIRD_PERSON_OFFSET
	cam_pitch.add_child(camera)
	camera.make_current()


func _color_for(id: int) -> Color:
	if id == 1:
		return Color(0.25, 0.55, 1.0) # host is blue
	# Everyone else gets one of these (picked from their network ID), never the host's blue.
	var palette := [Color(1.0, 0.55, 0.15), Color(0.35, 0.85, 0.35), Color(0.9, 0.25, 0.3),
			Color(0.75, 0.4, 0.95), Color(0.95, 0.85, 0.25)]
	return palette[id % palette.size()]
