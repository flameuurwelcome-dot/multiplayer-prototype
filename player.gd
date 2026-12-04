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
const PlayerStride := preload("res://player_stride.gd")
const PlayerReach := preload("res://player_reach.gd")
const PlayerGrip := preload("res://player_grip.gd")
const AvatarRig := preload("res://avatar_rig.gd")
const AvatarModel := preload("res://avatar_model.gd")
const GrabBeam := preload("res://grab_beam.gdshader")

const WALK_SPEED := 3.35
const JOG_CLIP_SPEED := 5.5
const SPRINT_SPEED := 8.5 # hold Shift
const CROUCH_SPEED := 1.4
const JUMP_VELOCITY := 5.15
const PLAYER_GRAVITY_SCALE := 1.40
const GROUND_ACCELERATION := 14.0
const GROUND_FRICTION := 8.2
const STOP_SPEED := 2.0
const AIR_ACCELERATION := 5.0
const AIR_SPEED_CAP := 1.15
const STEP_HEIGHT := 0.28
const MOUSE_SENSITIVITY := 0.003 # multiplied by the "Mouse sensitivity" setting
const REMOTE_SMOOTHING := 15.0 # higher = remote players snap faster to where they really are

const EYE_HEIGHT := 1.6
const CROUCH_EYE_HEIGHT := 0.98
const STAND_HEIGHT := 1.8
const CROUCH_HEIGHT := 1.16
const THIRD_PERSON_OFFSET := Vector3(0.0, 0.6, 5.0) # camera sits up and behind you
const THIRD_PERSON_PITCH := Vector2(-1.2, 0.3) # how far down/up you can look
const FIRST_PERSON_PITCH := Vector2(-1.5, 1.5)

const GRAB_RANGE := 25.0
const GRAB_MIN_DISTANCE := 1.0
const GRAB_ROTATE_SENSITIVITY := 0.008
const GRAB_SNAP := PI / 4.0

# Animation names inside mannequin.glb (Godot drops the "_Loop" ending when importing).
# Index numbers are what gets sent over the network.
const ANIMATIONS := ["Idle", "Walk", "Jog_Fwd", "Sprint", "Jump", "Jump_Land", "Crouch_Idle", "Crouch_Fwd", "Fly", "Jump_Start"]
const LOOPING_ANIMATIONS := ["Idle", "Walk", "Jog_Fwd", "Sprint", "Jump", "Crouch_Idle", "Crouch_Fwd", "Fly"]
enum Anim { IDLE, WALK, RUN, SPRINT, AIR, LAND, CROUCH_IDLE, CROUCH_MOVE, FLY, TAKEOFF }

# Left/right foot-plant phases measured on the mannequin clips, for forward and reverse playback.
const FOOT_PLANTS := {
	Anim.WALK: [Vector2(0.985, 0.485), Vector2(0.54, 0.03)],
	Anim.RUN: [Vector2(0.029, 0.528), Vector2(0.178, 0.678)],
	Anim.SPRINT: [Vector2(0.05, 0.60), Vector2(0.202, 0.732)],
	Anim.CROUCH_MOVE: [Vector2(0.99, 0.555), Vector2(0.65, 0.125)],
}

var gravity: float = ProjectSettings.get_setting("physics/3d/default_gravity") * PLAYER_GRAVITY_SCALE
var settings # shared settings object, set by main.gd before the player is added
var props # the props manager (props.gd), set by main.gd before the player is added

var body_pivot: Node3D # turns to face the way you walk (in third person)
var model: Node3D
var model_meshes: Array[MeshInstance3D] = []
var body_material: StandardMaterial3D
var joint_material: StandardMaterial3D
var protogen := false # the secret look (settings.protogen), shown to everyone
var protogen_parts := {} # what Protogen.build added: {"nodes": [...], "meshes": [...]}
var anim_player: AnimationPlayer
var current_anim := -1
var animation_blend_left := 0.0
var animation_target_speed := 1.0
var blast_kick := Vector3.ZERO
var move_input_active := false
var stride: PlayerStride
var look_modifier: SkeletonModifier3D
var reach: PlayerReach
var grab_pose: PlayerGrip
var view_arms: Skeleton3D
var avatar: AvatarRig
var avatar_arms: Skeleton3D
var remote_holding := false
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
var takeoff_timer := 0.0
var target_jump_tuck := 0.0
var capsule_node: CollisionShape3D
var standing_capsule: CapsuleShape3D
var crouching_capsule: CapsuleShape3D
var crouched := false

# Grabbing and beam rendering
const GrabOutline := preload("res://grab_outline.gd")
const Inventory := preload("res://inventory.gd")
const ResizeTool := preload("res://resize_tool.gd")
var resizer: ResizeTool
const GRAB_BEAM_EDGE := Vector3(1.0, 0.48, 0.14) # same as grab_beam.gdshader's defaults
const GRAB_BEAM_CORE := Vector3(1.0, 0.88, 0.62)
const LAUNCH_BEAM := [Vector3(0.15, 0.55, 1.0), Vector3(0.70, 0.90, 1.0)] # edge, core
const REMOVE_BEAM := [Vector3(1.0, 0.15, 0.15), Vector3(1.0, 0.65, 0.60)]

const Car := preload("res://car.gd")
const Items := preload("res://items.gd")
const Sfx := preload("res://sfx.gd")
const Blasters := preload("res://blasters.gd")
const Protogen := preload("res://protogen.gd")
const INTERACT_RANGE := 3.5 # how close you must be to press E on something

var weld_selection := ""
var jump_held := false
var step_camera_offset := 0.0
var footstep_skeleton: Skeleton3D
var footstep_bones := Vector2i(-1, -1)
var footstep_anim := -1
var footstep_phase := 0.0
var fall_speed := 0.0
var inventory # tool slots and HUD (inventory.gd), only on your own player
var driving_car := "" # the car prop we're sitting in ("" = on foot)
var leaving_car := "" # respawned out of this car; waiting for the host to agree
var grab_mode := "" # "gravity" or "launcher": which gun is holding the prop
var grab_line: MeshInstance3D
var grab_line_material: ShaderMaterial
var grab_body: Node3D
var grab_outline: CanvasLayer
var grabbing := false
var grab_prop := ""
var grab_part := 0
var grab_local_point := Vector3.ZERO
var grab_distance := 3.0
var grab_rotating := false
var grab_rotation_start := Quaternion.IDENTITY
var grab_rotation_input := Vector2.ZERO
var grab_rotation_goal := Quaternion(0, 0, 0, 0)

# Latest position/facing/animation we got over the network (other people's players)
var target_position := Vector3.ZERO
var target_yaw := 0.0
var spawn_position: Vector3
var spawn_revision := 0
var combat: Node3D
var health := 100
var _blaster := ""
var _blaster_model: Node3D
var _fire_held := false
var _fire_after := 0
var _recoil := 0.0


func _ready() -> void:
	_build_body()
	spawn_position = position
	target_position = position
	_build_grab_line()
	if grab_pose:
		grab_pose.modification_processed.connect(_on_reach_pose)
	if is_multiplayer_authority():
		_build_camera()
		if reach:
			view_arms = reach.build_view_arms(model_meshes, camera)
		props.prop_frozen.connect(_on_prop_frozen)
		props.tool_received.connect(_on_tool_received)
		grab_outline = GrabOutline.new()
		add_child(grab_outline)
		inventory = Inventory.new()
		inventory.settings = settings
		inventory.tool_changed.connect(_on_tool_changed)
		add_child(inventory)
		resizer = ResizeTool.new()
		add_child(resizer)
		_set_first_person(settings.camera_first_person)
	_play_animation(Anim.IDLE)


func _process(delta: float) -> void:
	if health == 0:
		return
	_recoil = move_toward(_recoil, 0.0, delta * 9.0)
	if anim_player:
		if animation_blend_left > 0.0:
			animation_blend_left = maxf(animation_blend_left - delta * absf(anim_player.speed_scale), 0.0)
		anim_player.speed_scale = move_toward(anim_player.speed_scale, animation_target_speed, 17.0 * delta)
	_update_footsteps()
	if stride:
		var grounded_pose := not is_multiplayer_authority() or is_on_floor()
		stride.walking = current_anim == Anim.WALK and grounded_pose
		stride.standing = current_anim in [Anim.IDLE, Anim.CROUCH_IDLE] and grounded_pose and driving_car.is_empty() and props.car_of_driver(get_multiplayer_authority()).is_empty()
	var look: Vector2
	if is_multiplayer_authority():
		camera.fov = settings.fov
		camera.far = settings.view_distance
		var eye_height := CROUCH_EYE_HEIGHT if crouched else EYE_HEIGHT
		if not driving_car.is_empty():
			eye_height = Car.SEATED_EYE_HEIGHT
		step_camera_offset *= exp(-18.0 * delta)
		cam_yaw.position.y = move_toward(cam_yaw.position.y, eye_height + step_camera_offset, 5.0 * delta)
		if settings.camera_first_person != first_person:
			_set_first_person(settings.camera_first_person)
		if settings.protogen != protogen:
			set_protogen(settings.protogen)
		look = Vector2(cam_yaw.rotation.y, cam_pitch.rotation.x)
	else:
		var weight := 1.0 - exp(-REMOTE_SMOOTHING * delta)
		remote_look.x = lerp_angle(remote_look.x, target_look.x, weight)
		remote_look.y = lerpf(remote_look.y, target_look.y, weight)
		look = remote_look

	if reach:
		var aim := Basis.from_euler(Vector3(look.y, look.x, 0.0))
		var holding := grabbing if is_multiplayer_authority() else remote_holding
		var armed := not _blaster.is_empty()
		reach.update_pose(aim, health > 0 and (holding or armed), delta, armed)
		grab_pose.aim = aim
		grab_pose.holding_tool = armed
		grab_pose.target = grab_body.to_global(grab_local_point) if is_instance_valid(grab_body) else Vector3.INF
		grab_pose.influence = reach.influence
	if view_arms:
		var showing := health > 0 and first_person and (grabbing or not _blaster.is_empty())
		view_arms.visible = showing and not avatar_arms
		if avatar_arms:
			avatar_arms.visible = showing
	if not weld_selection.is_empty():
		if props.has_prop(weld_selection):
			grab_outline.sync_camera(camera, camera.global_position + get_global_transform_interpolated().origin - global_position)
		else:
			_clear_weld_selection()

	name_tag.position.y = move_toward(name_tag.position.y, 1.5 if crouched else 2.2, 5.0 * delta)
	if look_modifier:
		var body_basis := body_pivot.get_global_transform_interpolated().basis.orthonormalized()
		look_modifier.facing = body_basis
		look_modifier.yaw = angle_difference(body_basis.get_euler().y, look.x)
		look_modifier.pitch = look.y
		look_modifier.jump_tuck = lerpf(look_modifier.jump_tuck, target_jump_tuck, 1.0 - exp(-16.0 * delta))


func _on_reach_pose() -> void:
	if health > 0 and is_instance_valid(_blaster_model):
		_update_blaster_pose()
		return
	if not grabbing and not remote_holding:
		return
	var skeleton := reach.get_skeleton()
	var hand_pose := skeleton.get_bone_global_pose(reach.get_end_bone(0))
	var grip := skeleton.global_transform * (hand_pose * Vector3(0.0, 0.08, 0.0))
	if avatar:
		var look := Vector2(cam_yaw.rotation.y, cam_pitch.rotation.x) if is_multiplayer_authority() else remote_look
		grip = avatar.world_grip(-Basis.from_euler(Vector3(look.y, look.x, 0.0)).z)
	if first_person:
		# Frame the animated pose low in camera space without changing its joint rotations.
		var camera_grip := camera.to_local(grip)
		var depth := clampf(0.57 + (-camera_grip.z - 0.55) * 0.18, 0.49, 0.65)
		var half_height := depth * tan(deg_to_rad(camera.fov * 0.5))
		var vertical_motion := clampf((camera_grip.y + 0.4) * 0.13, -0.04, 0.04)
		var height := -half_height * 0.69 + vertical_motion
		var framing := Vector3(0.0, height - camera_grip.y, -depth - camera_grip.z)
		_frame_arms(framing)
		grip += camera.global_basis * framing
	_update_grab_visuals(grip)


func _physics_process(delta: float) -> void:
	# Whoever is in a car doesn't collide (on any computer), so they can't shove it.
	var seat_car: String = props.car_of_driver(get_multiplayer_authority())
	capsule_node.disabled = seat_car != "" or health == 0
	if health == 0:
		return
	if is_multiplayer_authority():
		if leaving_car != "":
			if seat_car == leaving_car:
				seat_car = ""
			else:
				leaving_car = ""
		if seat_car != driving_car:
			_seat_changed(seat_car)
		if driving_car != "":
			_drive()
		else:
			_move_from_keyboard(delta)
		var anim := _choose_animation(delta)
		target_jump_tuck = 0.0
		if anim == Anim.TAKEOFF or anim == Anim.AIR:
			target_jump_tuck = 0.35 + 0.65 * (1.0 - smoothstep(0.15, 4.6, absf(velocity.y)))
		var playback := _locomotion_playback(anim)
		_play_animation(anim, playback)
		_update_grab()
		if _fire_held and _blaster == "repeater":
			if Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
				_try_fire_blaster()
			else:
				_fire_held = false
		if inventory.current_tool() == "resizer" and driving_car.is_empty() and not settings.menu_open and not settings.spawn_menu_open:
			resizer.aim(_aim_ray(ResizeTool.RANGE))
			resizer.send_size(props)
		else:
			resizer.clear()
		var look := Vector2(cam_yaw.rotation.y, cam_pitch.rotation.x)
		var held_prop := grab_prop if grabbing else ""
		_receive_state.rpc(position, body_pivot.rotation.y, current_anim, animation_target_speed, look, crouched, held_prop, grab_part, grab_local_point, spawn_revision, target_jump_tuck, protogen, vclip)
	else:
		var t := clampf(delta * REMOTE_SMOOTHING, 0.0, 1.0)
		position = position.lerp(target_position, t)
		body_pivot.rotation.y = lerp_angle(body_pivot.rotation.y, target_yaw, t)


@rpc("authority", "call_remote", "unreliable_ordered")
func _receive_state(new_position: Vector3, new_yaw: float, anim: int, playback: float, look: Vector2,
		new_crouched: bool, held_prop: String, held_part: int, held_point: Vector3, revision: int, jump_tuck: float,
		new_protogen: bool, flying: bool) -> void:
	if health == 0:
		return
	vclip = flying and props.session_rules.vclip
	set_protogen(new_protogen)
	target_position = new_position
	target_yaw = new_yaw
	target_look = look
	target_jump_tuck = clampf(jump_tuck, 0.0, 1.0) if is_finite(jump_tuck) else 0.0
	if spawn_revision != revision:
		spawn_revision = revision
		if stride:
			stride.reset()
		position = new_position
		body_pivot.rotation.y = new_yaw
		reset_physics_interpolation()
	if held_prop != grab_prop or held_part != grab_part:
		grab_body = null
	if remote_holding and held_prop.is_empty():
		grab_line.hide()
	remote_holding = not held_prop.is_empty() and held_point.is_finite()
	grab_prop = held_prop
	grab_part = held_part
	grab_local_point = held_point
	_set_crouched(new_crouched)
	_play_animation(anim, playback)


func respawn() -> void:
	if is_multiplayer_authority():
		combat.request_respawn()


func set_player_health(next_health: int, respawned: bool) -> void:
	health = next_health
	body_pivot.visible = health > 0
	name_tag.visible = health > 0 and (not is_multiplayer_authority() or not first_person)
	if respawned:
		if anim_player and not anim_player.is_playing():
			anim_player.play()
		if is_multiplayer_authority():
			_respawn_at_spawn()
		else:
			position = spawn_position
			target_position = spawn_position
			reset_physics_interpolation()
	elif health == 0:
		_fire_held = false
		remote_holding = false
		grab_line.hide()
		if view_arms:
			view_arms.hide()
		if avatar_arms:
			avatar_arms.hide()
		if anim_player:
			anim_player.pause()
		if is_multiplayer_authority():
			_release_grab()
			_clear_weld_selection()
			resizer.clear()


func _respawn_at_spawn() -> void:
	if not is_multiplayer_authority():
		return
	if driving_car != "":
		props.request_exit_car()
		leaving_car = driving_car # don't climb back in while the host catches up
		driving_car = "" # and don't step out next to the car: go to spawn
	_release_grab()
	_clear_weld_selection()
	_set_crouched(false)
	vclip = false
	velocity = Vector3.ZERO
	blast_kick = Vector3.ZERO
	land_timer = 0.0
	takeoff_timer = 0.0
	step_camera_offset = 0.0
	footstep_anim = -1
	fall_speed = 0.0
	if stride:
		stride.reset()
	position = spawn_position
	spawn_revision += 1
	reset_physics_interpolation()


func apply_blast_kick(kick: Vector3) -> void:
	if not is_multiplayer_authority() or health == 0 or vclip or not driving_car.is_empty() or not kick.is_finite():
		return
	var combined := blast_kick + kick
	if combined.is_finite():
		blast_kick = combined


func _move_from_keyboard(delta: float) -> void:
	var space := Input.is_physical_key_pressed(KEY_SPACE)
	var jump_pressed := space and not jump_held
	jump_held = space
	if vclip:
		if not settings.menu_open:
			var horizontal := Vector2(
				float(Input.is_physical_key_pressed(KEY_D)) - float(Input.is_physical_key_pressed(KEY_A)),
				float(Input.is_physical_key_pressed(KEY_S)) - float(Input.is_physical_key_pressed(KEY_W))
			)
			var lift := float(Input.is_physical_key_pressed(KEY_SPACE)) - float(Input.is_key_pressed(KEY_CTRL) and not _wants_grab_rotation())
			var direction := cam_yaw.global_basis.x * horizontal.x + cam_pitch.global_basis.z * horizontal.y + Vector3.UP * lift
			var fly_speed := SPRINT_SPEED * (2.0 if Input.is_key_pressed(KEY_SHIFT) else 1.0)
			global_position += direction.normalized() * fly_speed * delta
		blast_kick = Vector3.ZERO
		_update_body_facing(Vector3.ZERO, delta)
		return
	var launched := blast_kick.length_squared() > 0.0
	var kicked_velocity := velocity + blast_kick
	if kicked_velocity.is_finite():
		velocity = kicked_velocity
	blast_kick = Vector3.ZERO
	if not is_on_floor():
		velocity.y -= gravity * delta

	# Physical keys = the WASD positions, even on non-QWERTY layouts.
	# While the pause menu is open we ignore the keyboard (but still fall, etc.).
	var input_dir := Vector2.ZERO
	var jump := false
	var speed := WALK_SPEED
	var wants_crouch: bool = not settings.menu_open and not settings.spawn_menu_open and Input.is_key_pressed(KEY_CTRL) and not _wants_grab_rotation()
	if wants_crouch:
		_set_crouched(true)
	elif crouched and _has_headroom():
		_set_crouched(false)
	if not settings.menu_open:
		if Input.is_physical_key_pressed(KEY_W):
			input_dir.y -= 1.0
		if Input.is_physical_key_pressed(KEY_S):
			input_dir.y += 1.0
		if Input.is_physical_key_pressed(KEY_A):
			input_dir.x -= 1.0
		if Input.is_physical_key_pressed(KEY_D):
			input_dir.x += 1.0
		jump = jump_pressed and not crouched
		if crouched:
			speed = CROUCH_SPEED
		elif Input.is_key_pressed(KEY_SHIFT):
			speed = SPRINT_SPEED
	move_input_active = input_dir != Vector2.ZERO
	input_dir = input_dir.normalized()

	# Make "forward" mean the way the camera is looking.
	var direction := cam_yaw.global_transform.basis * Vector3(input_dir.x, 0.0, input_dir.y)
	direction.y = 0.0
	direction = direction.normalized()

	var grounded := is_on_floor() and not launched
	var jumping := jump and grounded
	var horizontal_velocity := Vector3(velocity.x, 0.0, velocity.z)
	if grounded and not jumping:
		var current_speed := horizontal_velocity.length()
		var loss := maxf(current_speed, STOP_SPEED) * GROUND_FRICTION * delta
		horizontal_velocity = horizontal_velocity.move_toward(Vector3.ZERO, loss)
	var wish_cap := speed if grounded else AIR_SPEED_CAP
	var acceleration := GROUND_ACCELERATION if grounded else AIR_ACCELERATION
	var remaining := maxf(wish_cap - horizontal_velocity.dot(direction), 0.0)
	horizontal_velocity += direction * minf(remaining, acceleration * speed * delta)
	velocity.x = horizontal_velocity.x
	velocity.z = horizontal_velocity.z

	# Follow momentum through reversals. For lateral travel, reversing the stride keeps
	# the torso from whipping through 180 degrees on every A/D change.
	if horizontal_velocity.length_squared() > 0.16:
		var travel := horizontal_velocity.normalized()
		var camera_alignment := travel.dot(-cam_yaw.global_basis.z)
		var facing_alignment := travel.dot(-body_pivot.global_basis.z)
		if absf(camera_alignment) > 0.38:
			walking_backwards = camera_alignment < 0.0
		elif absf(facing_alignment) > 0.35:
			walking_backwards = facing_alignment < 0.0
		_update_body_facing(-travel if walking_backwards else travel, delta)
	elif not move_input_active:
		_update_body_facing(Vector3.ZERO, delta)

	if jumping:
		velocity.y = JUMP_VELOCITY
		takeoff_timer = 0.18

	if grounded and not jumping:
		_step_up(horizontal_velocity * delta)
	fall_speed = maxf(-velocity.y, 0.0)
	move_and_slide()

	# Walked off the edge of the world? Put them back in the middle.
	if position.y < -30.0:
		respawn()


func _step_up(motion: Vector3) -> void:
	if motion.length_squared() < 0.0001:
		return
	var hit := KinematicCollision3D.new()
	if not test_move(global_transform, motion, hit) or hit.get_normal().y >= cos(floor_max_angle):
		return
	if not hit.get_collider() is StaticBody3D:
		return
	var lift := Vector3.UP * STEP_HEIGHT
	if test_move(global_transform, lift):
		return
	var raised := global_transform.translated(lift)
	if test_move(raised, motion):
		return
	# Probe beyond the rounded capsule so its contact with a square edge doesn't look like a ramp.
	var probe := raised.origin + motion + motion.normalized() * standing_capsule.radius
	var ray := PhysicsRayQueryParameters3D.create(probe, probe - lift, collision_mask, [get_rid()])
	var landing := get_world_3d().direct_space_state.intersect_ray(ray)
	if landing.is_empty() or landing.collider != hit.get_collider() or landing.normal.y < cos(floor_max_angle):
		return
	var rise: float = landing.position.y - global_position.y
	if rise <= 0.025:
		return
	global_position.y += rise + safe_margin * 2.0
	step_camera_offset -= rise


func _set_crouched(value: bool) -> void:
	if crouched == value:
		return
	crouched = value
	capsule_node.shape = crouching_capsule if crouched else standing_capsule
	capsule_node.position.y = CROUCH_HEIGHT * 0.5 if crouched else STAND_HEIGHT * 0.5


func _has_headroom() -> bool:
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = standing_capsule
	query.transform.origin = global_position + Vector3.UP * (STAND_HEIGHT * 0.5 + 0.02)
	query.collision_mask = collision_mask
	query.exclude = [get_rid()]
	return get_world_3d().direct_space_state.intersect_shape(query, 1).is_empty()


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
	if driving_car != "":
		return Anim.CROUCH_IDLE # close enough to sitting
	if vclip:
		return Anim.FLY
	var on_floor := is_on_floor()
	if on_floor and not was_on_floor:
		land_timer = 0.19
		if fall_speed > 2.0:
			Sfx.play(self, "step", global_position, clampf(fall_speed / 13.0, 0.3, 0.6))
	was_on_floor = on_floor
	land_timer = maxf(land_timer - delta, 0.0)
	takeoff_timer = maxf(takeoff_timer - delta, 0.0)

	var speed := _ground_speed()
	if not on_floor:
		return Anim.TAKEOFF if takeoff_timer > 0.0 else Anim.AIR
	if land_timer > 0.0 and not crouched:
		return Anim.LAND
	if crouched:
		return Anim.CROUCH_MOVE if speed >= 0.2 else Anim.CROUCH_IDLE
	if speed < 0.2 and not (move_input_active and FOOT_PLANTS.has(current_anim)):
		return Anim.IDLE
	if speed < 3.5:
		return Anim.WALK
	if speed < 7.0 or walking_backwards:
		return Anim.RUN
	return Anim.SPRINT


func _update_footsteps() -> void:
	if not footstep_skeleton or not FOOT_PLANTS.has(current_anim) or not anim_player.is_playing():
		footstep_anim = -1
		return
	if is_multiplayer_authority() and not is_on_floor():
		footstep_anim = -1
		return
	var phase := anim_player.current_animation_position / anim_player.current_animation_length
	var previous := footstep_phase
	footstep_phase = phase
	if footstep_anim != current_anim:
		footstep_anim = current_anim
		return
	var backwards := anim_player.get_playing_speed() < 0.0
	var direction := -1.0 if backwards else 1.0
	var travelled := fposmod((phase - previous) * direction, 1.0)
	if travelled <= 0.0 or travelled > 0.5:
		return
	var plants: Vector2 = FOOT_PLANTS[current_anim][int(backwards)]
	for foot in 2:
		var distance := fposmod((plants[foot] - previous) * direction, 1.0)
		if distance > travelled or distance == 0.0 or footstep_bones[foot] < 0:
			continue
		var pose := footstep_skeleton.get_bone_global_pose(footstep_bones[foot])
		var point := footstep_skeleton.to_global(pose.origin)
		Sfx.play(self, "step", point, 0.23 if current_anim == Anim.CROUCH_MOVE else 0.40)


func _ground_speed() -> float:
	var movement := get_real_velocity()
	return Vector2(movement.x, movement.z).length()


func _locomotion_playback(anim: int) -> float:
	var pace: float
	match anim:
		Anim.TAKEOFF, Anim.LAND:
			return 2.8
		Anim.FLY:
			return 0.5
		Anim.WALK:
			pace = 1.1
		Anim.CROUCH_MOVE:
			pace = 0.78
		Anim.RUN:
			pace = JOG_CLIP_SPEED
		Anim.SPRINT:
			pace = SPRINT_SPEED
		_:
			return 1.0
	var fastest := 2.15 if anim in [Anim.WALK, Anim.CROUCH_MOVE] else 1.5
	return clampf(_ground_speed() / pace, 0.12, fastest) * (-1.0 if walking_backwards else 1.0)


func _play_animation(anim: int, playback := 1.0) -> void:
	if anim_player == null or anim < 0 or anim >= ANIMATIONS.size():
		return
	if anim != current_anim:
		var next_stride := FOOT_PLANTS.has(anim)
		var current_grounded := FOOT_PLANTS.has(current_anim) or current_anim in [Anim.IDLE, Anim.CROUCH_IDLE]
		var next_grounded := next_stride or anim in [Anim.IDLE, Anim.CROUCH_IDLE]
		# Let the current crossfade finish before another quick ground input changes the pose.
		if current_grounded and next_grounded and animation_blend_left > 0.0:
			animation_target_speed = _locomotion_playback(current_anim) if is_multiplayer_authority() else animation_target_speed
			return
		var stride_phase := -1.0
		if FOOT_PLANTS.has(current_anim) and next_stride and anim_player.is_playing():
			stride_phase = _matching_stride_phase(anim, playback)
		current_anim = anim
		var blend_time := 0.075 if anim in [Anim.TAKEOFF, Anim.AIR, Anim.LAND] else 0.14
		if stride_phase >= 0.0:
			# AnimationPlayer advances its fade in clip time, so fast walks need a longer fade.
			blend_time *= maxf(0.8, absf(anim_player.speed_scale))
		animation_blend_left = blend_time if anim_player.is_playing() else 0.0
		anim_player.play(ANIMATIONS[anim], blend_time, 1.0, playback < 0.0)
		if stride_phase >= 0.0:
			anim_player.seek(stride_phase * anim_player.current_animation_length)
			footstep_anim = anim
			footstep_phase = stride_phase
	if not FOOT_PLANTS.has(anim):
		anim_player.speed_scale = playback
	animation_target_speed = playback


func _matching_stride_phase(next_anim: int, next_playback: float) -> float:
	var backwards := anim_player.get_playing_speed() < 0.0 and next_playback < 0.0
	var previous: Vector2 = FOOT_PLANTS[current_anim][int(backwards)]
	var next: Vector2 = FOOT_PLANTS[next_anim][int(backwards)]
	var phase := anim_player.current_animation_position / anim_player.current_animation_length
	var since_left := fposmod(phase - previous.x, 1.0)
	var previous_right := fposmod(previous.y - previous.x, 1.0)
	var next_right := fposmod(next.y - next.x, 1.0)
	# Match progress between foot plants so the crossfade keeps the same leg leading.
	var offset := remap(since_left, 0.0, previous_right, 0.0, next_right) if since_left <= previous_right \
			else remap(since_left, previous_right, 1.0, next_right, 1.0)
	return fposmod(next.x + offset, 1.0)


# ---------------------------------------------------------------------------
# Input: mouse look, grabbing, F5 camera
# ---------------------------------------------------------------------------

func _unhandled_input(event: InputEvent) -> void:
	if not is_multiplayer_authority():
		return
	if settings.menu_open or settings.spawn_menu_open:
		_release_grab()
		return

	if health == 0:
		var respawn_key := event as InputEventKey
		if respawn_key and respawn_key.pressed and not respawn_key.echo and respawn_key.physical_keycode in [KEY_E, KEY_SPACE]:
			respawn()
			get_viewport().set_input_as_handled()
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
			if grabbing and grab_mode == "launcher":
				pass # the Launcher holds things at a fixed distance
			elif grabbing: # mouse wheel pulls/pushes whatever you're holding
				grab_distance = maxf(grab_distance + wheel * 0.5, GRAB_MIN_DISTANCE)
			else: # otherwise it switches tools (down = next)
				inventory.cycle(-wheel)
			return

	var key := event as InputEventKey
	if key and key.pressed and not key.echo and (key.physical_keycode == KEY_E or key.keycode == KEY_E):
		_interact()
		get_viewport().set_input_as_handled()
		return
	if key and key.pressed and not key.echo and (key.physical_keycode == KEY_G or key.keycode == KEY_G):
		_drop_tool()
		get_viewport().set_input_as_handled()
		return
	if key and key.pressed and not key.echo and key.physical_keycode == KEY_Z:
		props.request_undo()
		get_viewport().set_input_as_handled()
		return
	if key and key.pressed and not key.echo and (key.physical_keycode == KEY_V or key.keycode == KEY_V) and driving_car == "":
		_toggle_vclip()
		get_viewport().set_input_as_handled()
		return
	if key and key.pressed and not key.echo and key.keycode == KEY_F5:
		settings.camera_first_person = not settings.camera_first_person
		settings.save()
		return

	var motion := event as InputEventMouseMotion
	if motion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		if resizer.dragging:
			resizer.drag(motion.relative)
			return
		if _wants_grab_rotation():
			_begin_grab_rotation()
			grab_rotation_input -= motion.relative * GRAB_ROTATE_SENSITIVITY
			return
		var sensitivity: float = MOUSE_SENSITIVITY * settings.mouse_sensitivity
		var y_direction := -1.0 if settings.invert_y else 1.0
		cam_yaw.rotate_y(-motion.relative.x * sensitivity)
		var limits := FIRST_PERSON_PITCH if first_person else THIRD_PERSON_PITCH
		cam_pitch.rotation.x = clampf(cam_pitch.rotation.x - motion.relative.y * sensitivity * y_direction, limits.x, limits.y)


func _toggle_vclip() -> void:
	if not vclip and not props.session_rules.vclip:
		return
	vclip = not vclip
	velocity = Vector3.ZERO
	if vclip:
		vclip_start = global_position
		_set_crouched(false)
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
const LAUNCH_RANGE := 40.0 # punting something you aren't holding
const LAUNCH_SPEED := 30.0
const LAUNCHER_PICKUP_RANGE := 10.0
const LAUNCHER_HOLD_DISTANCE := 2.5
const REMOVE_RANGE := 60.0
const WELD_RANGE := 20.0


# Left mouse button pressed (or let go).
func _use_tool(pressed: bool) -> void:
	if driving_car != "":
		return # hands on the wheel
	var tool_id: String = inventory.current_tool()
	if Blasters.DATA.has(tool_id):
		_fire_held = pressed
		if pressed:
			_try_fire_blaster()
		return
	if tool_id == "resizer":
		if pressed:
			resizer.aim(_aim_ray(ResizeTool.RANGE))
			resizer.begin(camera)
		else:
			resizer.finish(props)
		return
	if tool_id == "gravity":
		# Gravity Gun: hold to drag things around (scroll = distance, R = rotate).
		if pressed:
			_try_grab("gravity", GRAB_RANGE)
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
			# Launcher: fire whatever you're holding, or punt what you're aiming at.
			var direction := (-camera.global_basis.z + Vector3.UP * 0.08).normalized()
			if grabbing:
				var held := grab_prop
				_release_grab()
				props.request_push(held, direction * LAUNCH_SPEED)
				return
			var hit := _aim_at_prop(LAUNCH_RANGE)
			if not hit.is_empty():
				var speed := LAUNCH_SPEED * (0.3 if props.kind_of(hit.collider.get_meta("prop_name")) == "car" else 1.0)
				props.request_push(hit.collider.get_meta("prop_name"), direction * speed)
				_flash_beam(hit.position)
		"welder":
			_use_welder(false)
		"remover":
			var hit := _aim_at_prop(REMOVE_RANGE)
			if not hit.is_empty():
				props.request_remove(hit.collider.get_meta("prop_name"))
				_flash_beam(hit.position, true)


# Right mouse button pressed.
func _use_tool_secondary() -> void:
	if driving_car != "":
		return
	match inventory.current_tool():
		"welder":
			_use_welder(true)
		"gravity":
			if grabbing: # freeze it right where it is
				_release_grab(true)
		"launcher":
			# Pick up what you're aiming at and hold it in front of you; again to drop it.
			if grabbing:
				_release_grab()
			else:
				_try_grab("launcher", LAUNCHER_PICKUP_RANGE)


func _use_welder(secondary: bool) -> void:
	if secondary and not weld_selection.is_empty():
		_clear_weld_selection()
		return
	var hit := _aim_at_prop(WELD_RANGE)
	if hit.is_empty():
		return
	var target: String = hit.collider.get_meta("prop_name")
	if not props.can_weld(target):
		return
	if secondary:
		props.request_weld(target)
	elif weld_selection.is_empty():
		weld_selection = target
		grab_outline.show_prop(hit.collider.get_parent())
	elif weld_selection == target:
		_clear_weld_selection()
	else:
		props.request_weld(weld_selection, target)
		_clear_weld_selection()
		_flash_beam(hit.position)


func _clear_weld_selection() -> void:
	if not weld_selection.is_empty():
		weld_selection = ""
		grab_outline.clear()


# E: get in/out of a car, or pick up a tool you're looking at.
func _interact() -> void:
	if driving_car != "":
		props.request_exit_car()
		return
	var hit := _aim_at_prop(INTERACT_RANGE + (5.0 if not first_person else 0.0)) # third-person camera sits back
	if hit.is_empty() or hit.position.distance_to(global_position + Vector3.UP) > INTERACT_RANGE:
		return
	var prop_name: String = hit.collider.get_meta("prop_name")
	var kind: String = props.kind_of(prop_name)
	if kind == "car":
		props.request_enter_car(prop_name)
		return
	var tool_id := Items.tool_of_pickup(kind)
	if tool_id != "" and not inventory.has_tool(tool_id):
		props.request_pickup(prop_name)


func _on_tool_received(tool_id: String) -> void:
	inventory.add_tool(tool_id)
	Sfx.play(self, "pop", global_position + Vector3.UP, 0.6)


# G: drop the tool you're holding (not your Hands) in front of you.
func _drop_tool() -> void:
	var tool_id: String = inventory.current_tool()
	if driving_car != "" or not props.can_spawn(multiplayer.get_unique_id()):
		return
	if Blasters.DATA.has(tool_id):
		combat.request_drop_blaster(tool_id)
		return
	if not Items.DROPPABLE.has(tool_id):
		return
	_release_grab()
	inventory.remove_tool(tool_id)
	var spot := global_position + cam_yaw.global_basis * Vector3(0.0, 1.2, -1.2)
	props.request_spawn(Items.PICKUP_PREFIX + tool_id, Transform3D(Basis(Vector3.UP, cam_yaw.rotation.y), spot))


# ---------------------------------------------------------------------------
# Driving (see car.gd; the host runs the car, we just steer and ride along)
# ---------------------------------------------------------------------------

# The host told everyone we got in (car != "") or out (car == "").
func _seat_changed(car: String) -> void:
	var old_chassis: RigidBody3D = props.car_chassis(driving_car) if driving_car != "" else null
	driving_car = car
	velocity = Vector3.ZERO
	if car != "":
		_release_grab()
		if vclip:
			_toggle_vclip()
		_set_crouched(false)
		return
	# Out: step out on the driver's side, or on the roof if that's blocked.
	if old_chassis:
		global_position = old_chassis.global_transform * Car.EXIT_SPOT
		if test_move(global_transform, Vector3.ZERO):
			global_position = old_chassis.global_position + Vector3.UP * 1.0
	reset_physics_interpolation()


# While seated: sit in the seat, and send WASD/Space to the host as throttle/steer/brake.
func _drive() -> void:
	var chassis: RigidBody3D = props.car_chassis(driving_car)
	if chassis == null:
		_seat_changed("") # car was deleted
		return
	global_position = chassis.global_transform * Car.SEAT
	body_pivot.rotation.y = chassis.global_basis.get_euler().y
	var throttle := 0.0
	var steer := 0.0
	var brake := false
	if not settings.menu_open and not settings.spawn_menu_open:
		throttle = float(Input.is_physical_key_pressed(KEY_W)) - float(Input.is_physical_key_pressed(KEY_S))
		steer = float(Input.is_physical_key_pressed(KEY_D)) - float(Input.is_physical_key_pressed(KEY_A))
		brake = Input.is_physical_key_pressed(KEY_SPACE)
	props.send_drive_input(driving_car, throttle, steer, brake)


func _set_beam_colors(edge: Vector3, core: Vector3) -> void:
	grab_line_material.set_shader_parameter("edge_color", edge)
	grab_line_material.set_shader_parameter("core_color", core)


func _on_tool_changed(tool: String) -> void:
	_release_grab()
	_clear_weld_selection()
	if resizer:
		resizer.clear()
	_fire_held = false
	var id := tool if Blasters.DATA.has(tool) else ""
	if id != _blaster:
		set_blaster(id)
		combat.equip(id)


func set_blaster(id: String) -> void:
	if id == _blaster:
		return
	_blaster = id
	if is_instance_valid(_blaster_model):
		body_pivot.remove_child(_blaster_model)
		_blaster_model.queue_free()
		_blaster_model = null
	if id.is_empty():
		return
	_blaster_model = Blasters.model_for(id)
	_blaster_model.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	body_pivot.add_child(_blaster_model)
	_update_blaster_pose()


func blaster_eye() -> Vector3:
	return global_position + Vector3.UP * (CROUCH_EYE_HEIGHT if crouched else EYE_HEIGHT)


func blaster_muzzle(id: String, fallback: Vector3) -> Vector3:
	if _blaster != id or not is_instance_valid(_blaster_model) or not _blaster_model.is_visible_in_tree():
		return fallback
	return _blaster_model.to_global(Blasters.DATA[id].tip)


func _update_blaster_pose() -> void:
	var local := is_multiplayer_authority()
	var look := Vector2(cam_yaw.rotation.y, cam_pitch.rotation.x) if local else remote_look
	var aim := Basis.from_euler(Vector3(look.y, look.x, 0.0))
	var hand := blaster_eye() + aim * Vector3(0.26, -0.35, -0.40)
	if reach and reach.get_end_bone(0) >= 0:
		var skeleton := reach.get_skeleton()
		var pose := skeleton.get_bone_global_pose(reach.get_end_bone(0))
		hand = skeleton.to_global(pose * Vector3(0.0, 0.065, 0.0))
	if avatar:
		hand = avatar.world_grip(-aim.z)
	var model_scale := Blasters.MODEL_SCALE
	if local and first_person:
		var depth := 0.54
		var down := depth * tan(deg_to_rad(camera.fov * 0.5)) * 0.67
		var camera_hand := camera.to_local(hand)
		var framed := Vector3(0.18 + clampf(camera_hand.x * 0.16, -0.02, 0.04),
				-down + clampf(camera_hand.y * 0.12, -0.04, 0.0), -depth + _recoil * 0.04)
		if view_arms and reach:
			_frame_arms(framed - camera_hand)
		hand = camera.to_global(framed)
		aim = camera.global_basis * Basis(Vector3.RIGHT, _recoil * 0.08)
		model_scale *= 0.85
	var gripped: Vector3 = Blasters.DATA[_blaster].grip * model_scale
	_blaster_model.global_transform = Transform3D(aim.scaled(Vector3.ONE * model_scale), hand - aim * gripped)


func _try_fire_blaster() -> void:
	var now := Time.get_ticks_msec()
	if now < _fire_after or health == 0 or vclip or not driving_car.is_empty() or settings.menu_open or settings.spawn_menu_open:
		return
	var spec: Dictionary = Blasters.DATA[_blaster]
	var hit := _aim_ray(spec.distance)
	var end: Vector3 = hit.get("position", camera.global_position - camera.global_basis.z * spec.distance)
	var aim := (end - blaster_eye()).normalized()
	if aim.is_zero_approx():
		return
	_fire_after = now + int(spec.wait)
	_recoil = 1.0
	combat.fire(aim)


func _aim_at_prop(max_distance: float) -> Dictionary:
	var hit := _aim_ray(max_distance)
	if hit.is_empty() or not hit.collider.has_meta("prop_name"):
		return {}
	return hit


# A quick beam from the hand to the object hit by a tool.
func _flash_beam(to: Vector3, removing := false) -> void:
	_play_beam_flash(to, removing)
	_receive_beam_flash.rpc(to, removing)


@rpc("authority", "call_remote", "unreliable")
func _receive_beam_flash(to: Vector3, removing: bool) -> void:
	if to.is_finite():
		_play_beam_flash(to, removing)


func _play_beam_flash(to: Vector3, removing: bool) -> void:
	var viewer := get_viewport().get_camera_3d()
	if grabbing or remote_holding or not reach or not viewer:
		return
	var origin := reach.hand.to_global(Vector3(0.0, 0.08, 0.0))
	if origin.distance_squared_to(to) < 0.0001:
		return
	var colors := REMOVE_BEAM if removing else LAUNCH_BEAM
	_set_beam_colors(colors[0], colors[1])
	var aim := camera.global_basis if camera else Basis.from_euler(Vector3(remote_look.y, remote_look.x, 0.0))
	var eye := camera.global_position if camera else global_position + Vector3.UP * EYE_HEIGHT
	_draw_grab_beam(origin, to - origin, eye, aim, viewer.global_position)
	var flash_id := Engine.get_process_frames()
	grab_line.set_meta("flash", flash_id)
	await get_tree().create_timer(0.08).timeout
	if is_instance_valid(grab_line) and grab_line.get_meta("flash", -1) == flash_id and not grabbing and not remote_holding:
		grab_line.hide()


func _try_grab(mode: String, max_range: float) -> void:
	var hit := _aim_ray(max_range)
	if hit.is_empty() or not hit.collider.has_meta("prop_name"):
		return
	if mode == "launcher" and props.kind_of(hit.collider.get_meta("prop_name")) == "car":
		return # too heavy to carry
	grab_mode = mode
	grab_body = hit.collider
	grab_prop = grab_body.get_meta("prop_name")
	grab_part = grab_body.get_meta("part")
	if mode == "launcher":
		# Hold it by its middle, a short way in front of you.
		grab_local_point = Vector3.ZERO
		grab_distance = LAUNCHER_HOLD_DISTANCE
		if not first_person:
			grab_distance += THIRD_PERSON_OFFSET.z
	else:
		grab_local_point = grab_body.to_local(hit.position) # the exact spot you clicked on
		grab_distance = maxf(camera.global_position.distance_to(hit.position), GRAB_MIN_DISTANCE)
	grabbing = true
	props.begin_grab(grab_prop, grab_part, grab_local_point, _grab_target())
	grab_rotation_goal = Quaternion(0, 0, 0, 0)
	if mode == "launcher":
		_set_beam_colors(LAUNCH_BEAM[0], LAUNCH_BEAM[1])
	else:
		_set_beam_colors(GRAB_BEAM_EDGE, GRAB_BEAM_CORE)
	grab_outline.show_prop(grab_body.get_parent())


func _release_grab(freeze_prop := false) -> void:
	if grabbing:
		grabbing = false
		grab_rotating = false
		grab_line.hide()
		if view_arms:
			view_arms.hide()
		grab_outline.clear()
		grab_body = null
		props.end_grab(freeze_prop)


func _on_prop_frozen(prop_name: String, holder: int) -> void:
	if grabbing and grab_prop == prop_name and holder != multiplayer.get_unique_id():
		_release_grab()


# While holding: keep telling the host where we want the object to be.
func _update_grab() -> void:
	if not grabbing:
		return
	if settings.menu_open or settings.spawn_menu_open or not is_instance_valid(grab_body) or not props.has_prop(grab_prop):
		_release_grab()
		return
	if _wants_grab_rotation():
		_begin_grab_rotation()
		grab_rotation_goal = _grab_rotation_target(Input.is_key_pressed(KEY_CTRL))
	else:
		grab_rotating = false
	props.update_grab(_grab_target(), grab_rotation_goal)


func _grab_target() -> Vector3:
	return camera.global_position - camera.global_basis.z * grab_distance


func _wants_grab_rotation() -> bool:
	return grabbing and grab_mode == "gravity" and is_instance_valid(grab_body) and Input.is_physical_key_pressed(KEY_R)


func _begin_grab_rotation() -> void:
	if grab_rotating:
		return
	grab_rotating = true
	grab_rotation_start = grab_rotation_goal if grab_rotation_goal.is_normalized() else grab_body.global_basis.get_rotation_quaternion()
	grab_rotation_input = Vector2.ZERO


func _grab_rotation_target(snap: bool) -> Quaternion:
	var aim := camera.global_basis
	var turn := Basis(aim.y, grab_rotation_input.x) * Basis(aim.x, grab_rotation_input.y)
	var orientation := turn * Basis(grab_rotation_start)
	if snap:
		orientation = Basis.from_euler(orientation.get_euler().snapped(Vector3.ONE * GRAB_SNAP))
	return orientation.get_rotation_quaternion()


func _update_grab_visuals(grip: Vector3) -> void:
	var viewer := get_viewport().get_camera_3d()
	if not viewer:
		return
	if not camera and not is_instance_valid(grab_body):
		grab_body = props.get_prop_body(grab_prop, grab_part)
	if not is_instance_valid(grab_body) or not grab_body.is_inside_tree():
		grab_line.hide()
		return

	var render_offset := get_global_transform_interpolated().origin - global_position
	var origin := grip + render_offset
	var attachment := grab_body.get_global_transform_interpolated() * grab_local_point
	var end := attachment - origin
	if end.length_squared() < 0.0001:
		grab_line.hide()
		return

	if camera:
		var eye := camera.global_position + render_offset
		grab_outline.sync_camera(camera, eye)
		_draw_grab_beam(origin, end, eye, camera.global_basis, eye)
	else:
		var eye := global_position + render_offset + Vector3.UP * (CROUCH_EYE_HEIGHT if crouched else EYE_HEIGHT)
		var aim := Basis.from_euler(Vector3(remote_look.y, remote_look.x, 0.0))
		_set_beam_colors(GRAB_BEAM_EDGE, GRAB_BEAM_CORE)
		_draw_grab_beam(origin, end, eye, aim, viewer.global_position)


func _draw_grab_beam(origin: Vector3, end: Vector3, eye: Vector3, aim: Basis, viewer: Vector3) -> void:
	var drift := (origin + end - eye).slide(aim.z)
	# Let small physics corrections settle without bending the beam.
	var bend := drift.limit_length(1.0) * smoothstep(0.12, 0.65, drift.length())
	var start_control := end / 3.0 - bend * 0.8
	var end_control := end * (2.0 / 3.0) - bend * 0.35

	var beam := grab_line.mesh as ImmediateMesh
	beam.clear_surfaces()
	beam.surface_begin(Mesh.PRIMITIVE_TRIANGLE_STRIP)
	for i in range(25):
		var t := float(i) / 24.0
		var point := Vector3.ZERO.bezier_interpolate(start_control, end_control, end, t)
		var tangent := Vector3.ZERO.bezier_derivative(start_control, end_control, end, t)
		var side := tangent.cross(viewer - origin - point)
		if side.length_squared() < 0.000001:
			side = aim.x
		var edge := side.normalized() * lerpf(0.026, 0.014, t)
		beam.surface_set_uv(Vector2(t, 0.0))
		beam.surface_add_vertex(point - edge)
		beam.surface_set_uv(Vector2(t, 1.0))
		beam.surface_add_vertex(point + edge)
	beam.surface_end()
	grab_line.global_position = origin
	grab_line.show()


func _build_grab_line() -> void:
	grab_line_material = ShaderMaterial.new()
	var material := grab_line_material
	material.shader = GrabBeam

	grab_line = MeshInstance3D.new()
	grab_line.top_level = true
	grab_line.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	grab_line.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	grab_line.mesh = ImmediateMesh.new()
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
	_update_body_visibility()
	name_tag.visible = not on and health > 0
	var limits := FIRST_PERSON_PITCH if on else THIRD_PERSON_PITCH
	cam_pitch.rotation.x = clampf(cam_pitch.rotation.x, limits.x, limits.y)


func _update_body_visibility() -> void:
	var shadow_mode := GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY if first_person else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	for mesh in model_meshes:
		mesh.visible = avatar == null
		mesh.cast_shadow = shadow_mode
	if avatar:
		for mesh: MeshInstance3D in avatar.meshes:
			mesh.cast_shadow = shadow_mode


func set_avatar(asset: Dictionary) -> void:
	if avatar_arms:
		camera.remove_child(avatar_arms)
		avatar_arms.queue_free()
		avatar_arms = null
	if avatar:
		body_pivot.remove_child(avatar)
		avatar.queue_free()
		avatar = null
	if not asset.is_empty() and footstep_skeleton:
		var appearance := AvatarRig.new()
		body_pivot.add_child(appearance)
		if appearance.fit(asset.rig, AvatarModel.DEFAULT_HEIGHT, asset.options.turn * PI / 2.0, footstep_skeleton):
			avatar = appearance
			if view_arms:
				var arms := reach.build_view_arms(avatar.meshes, camera, avatar.skeleton, avatar.arm_bones)
				if arms.get_child_count() > 0:
					avatar_arms = arms
				else:
					arms.queue_free()
		else:
			appearance.queue_free()
	_update_body_visibility()


func _frame_arms(framing: Vector3) -> void:
	var arms := avatar_arms if avatar_arms else view_arms
	var skeleton := avatar.skeleton if avatar_arms else reach.get_skeleton()
	arms.transform = camera.global_transform.affine_inverse() * skeleton.global_transform
	arms.position += framing
	for bone in skeleton.get_bone_count():
		arms.set_bone_pose(bone, skeleton.get_bone_pose(bone))


# ---------------------------------------------------------------------------
# Building the player
# ---------------------------------------------------------------------------

func _build_body() -> void:
	floor_snap_length = STEP_HEIGHT + 0.02
	var owner_id := get_multiplayer_authority()
	var is_me := is_multiplayer_authority()

	# Collision: what actually bumps into the floor and other players
	standing_capsule = CapsuleShape3D.new()
	standing_capsule.radius = 0.4
	standing_capsule.height = STAND_HEIGHT
	crouching_capsule = CapsuleShape3D.new()
	crouching_capsule.radius = standing_capsule.radius
	crouching_capsule.height = CROUCH_HEIGHT

	capsule_node = CollisionShape3D.new()
	capsule_node.shape = standing_capsule
	capsule_node.position.y = STAND_HEIGHT * 0.5
	add_child(capsule_node)

	# Visuals: the mannequin model, tinted with this player's color
	body_pivot = Node3D.new()
	add_child(body_pivot)

	model = MannequinScene.instantiate()
	model.rotation.y = PI # the model faces +Z; Godot's "forward" is -Z
	body_pivot.add_child(model)

	body_material = StandardMaterial3D.new()
	body_material.albedo_color = _color_for(owner_id)
	body_material.roughness = 0.6
	joint_material = StandardMaterial3D.new()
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
		footstep_skeleton = skeleton
		footstep_bones = Vector2i(skeleton.find_bone("DEF-toe.L"), skeleton.find_bone("DEF-toe.R"))
		stride = PlayerStride.new()
		stride.animation = anim_player
		stride.body = self
		skeleton.add_child(stride)
		look_modifier = PlayerLook.new()
		skeleton.add_child(look_modifier)
		reach = PlayerReach.new()
		skeleton.add_child(reach)
		grab_pose = PlayerGrip.new()
		skeleton.add_child(grab_pose)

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


# The secret protogen look: a dark suit with glowing joints in this player's color,
# plus the visor head, ears, fluff and tail from protogen.gd.
func set_protogen(on: bool) -> void:
	var skeleton := model.find_child("Skeleton3D", true, false) as Skeleton3D if model else null
	if on == protogen or skeleton == null:
		return
	protogen = on
	var color := _color_for(get_multiplayer_authority())
	body_material.albedo_color = Protogen.SUIT if on else color
	joint_material.albedo_color = color if on else Color(0.12, 0.12, 0.14)
	if on:
		protogen_parts = Protogen.build(skeleton, model, color)
		var hidden := is_multiplayer_authority() and first_person # your own body only casts a shadow
		for mesh: MeshInstance3D in protogen_parts["meshes"]:
			model_meshes.append(mesh)
			if hidden:
				mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
	else:
		for mesh in protogen_parts.get("meshes", []):
			model_meshes.erase(mesh)
		for node: Node in protogen_parts.get("nodes", []):
			node.queue_free()
		protogen_parts = {}
	_update_body_visibility()


func _color_for(id: int) -> Color:
	if id == 1:
		return Color(0.25, 0.55, 1.0) # host is blue
	# Everyone else gets one of these (picked from their network ID), never the host's blue.
	var palette := [Color(1.0, 0.55, 0.15), Color(0.35, 0.85, 0.35), Color(0.9, 0.25, 0.3),
			Color(0.75, 0.4, 0.95), Color(0.95, 0.85, 0.25)]
	return palette[id % palette.size()]
