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

const MannequinLook := preload("res://scripts/avatars/mannequin_look.gd")
const PlayerLook := preload("res://scripts/player/player_look.gd")
const PlayerStride := preload("res://scripts/player/player_stride.gd")
const PlayerMotion := preload("res://scripts/player/player_motion.gd")
const PlayerReach := preload("res://scripts/player/player_reach.gd")
const PlayerGrip := preload("res://scripts/player/player_grip.gd")
const AvatarRig := preload("res://scripts/avatars/avatar_rig.gd")
const AvatarModel := preload("res://scripts/avatars/avatar_model.gd")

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
const REMOTE_SNAP := 5.0 # further than this (m) from where they really are, a remote player was moved there (not walking), and is put there

const EYE_HEIGHT := 1.6
const CROUCH_EYE_HEIGHT := 0.98
const SHOULDER_OFFSET := Vector3(0.55, 0.25, 1.9) # third person while aiming a gun
const PLANE_FOLLOW := Vector3(0.0, 1.0, 11.5) # where the camera rides behind an aeroplane
const THIRD_PERSON_PITCH := Vector2(-1.2, 0.3) # how far down/up you can look
const FIRST_PERSON_PITCH := Vector2(-1.5, 1.5)

const GRAB_RANGE := 25.0
const GRAB_MIN_DISTANCE := 1.0
const GRAB_ROTATE_SENSITIVITY := 0.008
const GRAB_SNAP := PI / 4.0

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
var motion: PlayerMotion
var current_anim := PlayerMotion.State.GROUND
var motion_velocity := Vector2.ZERO
var blast_kick := Vector3.ZERO
var stride: PlayerStride
var look_modifier: SkeletonModifier3D
var reach: PlayerReach
var grab_pose: PlayerGrip
var view_arms: Skeleton3D
var avatar: AvatarRig
var avatar_arms: Skeleton3D
var remote_holding := false
var remote_look := Vector2.ZERO
var target_look := Vector2.ZERO
var target_aim := 0.0
var name_tag: Label3D
var cam_yaw: Node3D
var cam_pitch: Node3D
var camera: Camera3D
var _third_person_offset: Vector3
var first_person := false
var clip_follow_camera := false
var use_baked_light_probes := false
var _follow_distance := 1.0
var was_on_floor := true
var land_timer := 0.0
var takeoff_timer := 0.0
var capsule_node: CollisionShape3D
var standing_capsule: CapsuleShape3D
@export var crouching_capsule: CapsuleShape3D
var crouched := false

# Grabbing and beam rendering
const GrabOutline := preload("res://scripts/props/grab_outline.gd")
const Inventory := preload("res://scripts/items/inventory.gd")
const InventoryScene := preload("res://scenes/ui/inventory.tscn")
const ResizeTool := preload("res://scripts/props/resize_tool.gd")
var resizer: ResizeTool
const GRAB_BEAM_EDGE := Vector3(1.0, 0.48, 0.14) # same as grab_beam.gdshader's defaults
const GRAB_BEAM_CORE := Vector3(1.0, 0.88, 0.62)
const LAUNCH_BEAM := [Vector3(0.15, 0.55, 1.0), Vector3(0.70, 0.90, 1.0)] # edge, core
const REMOVE_BEAM := [Vector3(1.0, 0.15, 0.15), Vector3(1.0, 0.65, 0.60)]

const Car := preload("res://scripts/vehicles/cars/car.gd")
const Aircraft := preload("res://scripts/vehicles/aircraft/plane.gd")
const Catalog := preload("res://scripts/props/prop_catalog.gd")
const Items := preload("res://scripts/items/items.gd")
const Sfx := preload("res://scripts/audio/sfx.gd")
const Guns := preload("res://scripts/items/guns.gd")
const GunModel := preload("res://scripts/items/gun_model.gd")
const WeaponPose := preload("res://scripts/player/player_weapon_pose.gd")
const Viewmodel := preload("res://scripts/items/viewmodel.gd")
const Protogen := preload("res://scripts/avatars/protogen.gd")
const INTERACT_RANGE := 3.5 # how close you must be to press E on something

var weld_selection := ""
var jump_held := false
var step_camera_offset := 0.0
var _on_step := false # this frame _step_up is carrying the body up over a step's edge
var _stepping_down := false # walked off a tread with the next one just below: still walking
var _stood_at := 0.0 # height of the last floor stood on
var footstep_skeleton: Skeleton3D
var footstep_bones := Vector2i(-1, -1)
var fall_speed := 0.0
var inventory # tool slots and HUD (inventory.gd), only on your own player
var seated_prop := ""
var leaving_seat := "" # Ignore the old seat while the host catches up to a respawn.
var chair_seat := {} # sitting: where the hips go (above the feet) and how far the back leans
var seat_floor := Vector3.ZERO # where the feet are, in the chair's or the car's own space
var driving := false # the seat is a car's, or an aeroplane's
var flying := false # the seat is an aeroplane's
var _plane_lever := 0.0 # where you have the throttle lever, 0..1
var _plane_flap := 0 # the notch you have the flap lever in, 0..3 (in the jet: its undercarriage lever, 1 down)
var _plane_spec: Dictionary = Aircraft.SPEC # the seat and views of the aeroplane you are in
var _jet := false # and whether it is the jet
var _plane_heading := 0.0 # which way the aeroplane pointed last frame: the camera turns with it
var _camera_locked := false # the camera is being carried by an aeroplane
var _dash_gear := 0 # gear on the driver's readout
var grab_mode := "" # "gravity" or "launcher": which gun is holding the prop. "ball": a basketball in your hands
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
var _stepped_out := 0.0 # (a copy of someone else) seconds it still stays where it stepped out of a seat
var _capsule_wait := 0 # physics ticks until the body is solid again after a jump (_arrive)
var _placed := false # a copy of another player: its owner has said where it is
var target_yaw := 0.0
var spawn_position: Vector3
var spawn_revision := 0
var combat: Node3D
var health := 100
var photo_view := false
var _gun := "" # the gun or tool in your hands ("" = none)
var _gun_model: GunModel
var _body_weapon_pose: WeaponPose
var _avatar_weapon_pose: WeaponPose
var _view_weapon_pose: WeaponPose
var _fire_held := false
var _fire_after := 0
var _ammo := {} # gun id -> rounds left (your own player only)
var _reload_until := 0 # magazine goes in at this time (msec)
var _shells_to_load := 0 # shotgun shells still to push in
var _next_shell := 0
var _pump_needed := false # loaded an empty shotgun: pump once the shells are in
var _pump_at := 0
var _last_shot := 0
var _aim := 0.0 # 0 at the hip, 1 looking down the sights
var _lowered := 0.0 # clearance against a wall
var _equip := 1.0 # 0 when the gun comes out, 1 once it's up
var _reload_pose := 0.0
var _kick := Vector2.ZERO # recoil spring: x back, y up
var _kick_speed := Vector2.ZERO
var _shove := 0.0 # seconds left of the bare-hands shove animation
var _ball_charge := -1.0 # winding up a basketball throw: 0 to 1, or -1 when not
var _ball_arc: MultiMeshInstance3D # dots along the path the throw would take
var _sway := Vector2.ZERO
var _sway_input := Vector2.ZERO
var _bob_phase := 0.0
var _bob := Vector2.ZERO
var _climb := 0.0 # how much recoil lifted the view, eased back after you stop
var _scope := 0 # which zoom step a scoped gun is on (0 = not looking through it)
var _scope_zoom := 1.0
var _unscoped_until := 0 # working the bolt: back on the scope at this time (msec)
var _scope_view := false # scoped in third person: the camera sits at the eye
var _scope_overlay: CanvasLayer
var _spray_charge := 0.0 # rounds the Admin Gun still owes this tick
var _spray_count := 0
var _menu_pose := 0.0 # Ctrl held with the Multi-Tool: it comes up so you can read its screen
var _head_bone := -1
var _shake := 0.0 # the camera trembles after a huge blast
var _shake_fade := 1.0


func _ready() -> void:
	_setup_body()
	spawn_position = position
	target_position = position
	grab_line = $GrabLine
	grab_line_material = grab_line.material_override
	if grab_pose:
		grab_pose.modification_processed.connect(_on_reach_pose)
	if is_multiplayer_authority():
		cam_yaw = $Yaw
		cam_pitch = $Yaw/Pitch
		camera = $Yaw/Pitch/Camera
		_third_person_offset = camera.position
		camera.make_current()
		if reach:
			view_arms = reach.build_view_arms(model_meshes, camera)
			Viewmodel.apply(view_arms, true)
			_build_view_weapon_pose()
		props.prop_frozen.connect(_on_prop_frozen)
		props.tool_received.connect(_on_tool_received)
		grab_outline = GrabOutline.new()
		add_child(grab_outline)
		inventory = InventoryScene.instantiate()
		inventory.settings = settings
		inventory.tool_changed.connect(_on_tool_changed)
		add_child(inventory)
		resizer = ResizeTool.new()
		add_child(resizer)
		_set_first_person(settings.camera_first_person)
	else:
		var unused_camera := $Yaw
		remove_child(unused_camera)
		unused_camera.queue_free()


func _process(delta: float) -> void:
	if health == 0:
		if is_multiplayer_authority():
			_watch_fallen_body(delta)
		return
	var look: Vector2
	if is_multiplayer_authority():
		_update_gun_motion(delta)
		var held_spec: Dictionary = Guns.held(_gun)
		var zoom: float = held_spec.get("zoom", 1.0)
		var eased_aim := smoothstep(0.0, 1.0, _aim)
		if held_spec.has("scope"):
			# A scope snaps between its zoom steps instead of easing in with the gun.
			var step: float = held_spec.scope[_scope - 1] if _scope > 0 and _aim > 0.5 else 1.0
			_scope_zoom = lerpf(_scope_zoom, step, 1.0 - exp(-26.0 * delta))
			camera.fov = settings.fov / _scope_zoom
		else:
			_scope_zoom = 1.0
			camera.fov = settings.fov / lerpf(1.0, zoom, eased_aim)
		var scope_view := held_spec.has("scope") and _aim > 0.5 and not first_person
		if scope_view != _scope_view:
			_scope_view = scope_view
			_update_body_visibility()
		_show_scope(_scoped())
		if not first_person:
			var offset := _third_person_offset.lerp(Vector3.ZERO if held_spec.has("scope") else SHOULDER_OFFSET, eased_aim)
			if flying:
				offset = _plane_spec.get("follow", PLANE_FOLLOW)
			elif driving:
				offset *= 1.45 # stand further back from a car than from a person
			if clip_follow_camera:
				var origin := cam_pitch.global_position
				var end := cam_pitch.to_global(offset)
				# The garage ceiling can cut across the normal shoulder camera on ramps.
				var ray := PhysicsRayQueryParameters3D.create(origin, end, collision_mask, [get_rid()])
				var hit := get_world_3d().direct_space_state.intersect_ray(ray)
				var space := 1.0 if hit.is_empty() else clampf((origin.distance_to(hit.position) - 0.24) / maxf(offset.length(), 0.01), 0.08, 1.0)
				_follow_distance = minf(space, _follow_distance + 2.8 * delta)
				offset *= _follow_distance
			camera.position = offset
		camera.far = settings.view_distance
		if _shake > 0.0:
			_shake = maxf(_shake - delta * _shake_fade, 0.0)
			camera.h_offset = randf_range(-1.0, 1.0) * _shake * 0.09
			camera.v_offset = randf_range(-1.0, 1.0) * _shake * 0.09
		var eye_height := CROUCH_EYE_HEIGHT if crouched else EYE_HEIGHT
		if not seated_prop.is_empty():
			if driving:
				# From outside, the camera looks over the roof of a low car.
				eye_height = float(_vehicle_spec(props.kind_of(seated_prop)).eye) + (0.0 if first_person else 1.6 if flying else 0.4)
			else:
				eye_height = float(chair_seat.get("seat", Vector3.ZERO).y) + 0.74
		step_camera_offset *= exp(-18.0 * delta)
		cam_yaw.position.y = move_toward(cam_yaw.position.y, eye_height + step_camera_offset, 5.0 * delta)
		# Leaning back in a car's seat puts the eyes behind the hips.
		var behind := Vector3.ZERO
		if driving and first_person and not flying:
			var cabin: RigidBody3D = props.car_chassis(seated_prop)
			if cabin:
				behind = global_basis.inverse() * cabin.global_basis.z * float(_vehicle_spec(props.kind_of(seated_prop)).get("head", 0.0))
		cam_yaw.position.x = behind.x
		cam_yaw.position.z = behind.z
		_fly_camera()
		if settings.camera_first_person != first_person:
			_set_first_person(settings.camera_first_person)
		if settings.protogen != protogen:
			set_protogen(settings.protogen)
		look = Vector2(cam_yaw.rotation.y, cam_pitch.rotation.x)
	else:
		var weight := 1.0 - exp(-REMOTE_SMOOTHING * delta)
		remote_look.x = lerp_angle(remote_look.x, target_look.x, weight)
		remote_look.y = lerpf(remote_look.y, target_look.y, weight)
		_aim = lerpf(_aim, target_aim, weight)
		look = remote_look

	var body_basis := body_pivot.get_global_transform_interpolated().basis.orthonormalized()
	var posing := motion and motion.static_pose != &""
	var armed := not _gun.is_empty() and is_instance_valid(_gun_model)
	if reach:
		reach.facing = body_basis
		var aim := Basis.from_euler(Vector3(look.y, look.x, 0.0))
		var holding := grabbing if is_multiplayer_authority() else remote_holding
		if armed: # put away while knocked out, driving or posing
			_gun_model.visible = health > 0 and seated_prop.is_empty() and not posing
			armed = _gun_model.visible
			if not armed:
				_equip = 0.0 # drawn again when it comes back out
		if armed:
			_place_gun(look, delta)
			_gun_model.model.visible = not _scoped() # looking through the scope, not at it
		else:
			_body_weapon_pose.weapon = null
			if _avatar_weapon_pose:
				_avatar_weapon_pose.weapon = null
		reach.update_pose(aim, not posing and holding and not armed, delta)
		grab_pose.aim = reach.active_aim
		grab_pose.target = grab_body.to_global(grab_local_point) if is_instance_valid(grab_body) else Vector3.INF
		grab_pose.influence = 0.0 if posing else reach.influence
	if view_arms:
		var showing := health > 0 and first_person and not photo_view and not posing and (grabbing or (not _gun.is_empty() and seated_prop.is_empty()))
		showing = showing and not _scoped()
		view_arms.visible = showing and not avatar_arms
		if avatar_arms:
			avatar_arms.visible = showing
	if not weld_selection.is_empty():
		if props.has_prop(weld_selection):
			grab_outline.sync_camera(camera, camera.global_position + get_global_transform_interpolated().origin - global_position)
		else:
			_clear_weld_selection()

	var name_height := 1.5 if crouched else 2.2
	if not chair_seat.is_empty():
		name_height = float(chair_seat.seat.y) + 1.10
	name_tag.position.y = move_toward(name_tag.position.y, name_height, 5.0 * delta)
	if look_modifier:
		var twist: float = float(Guns.held(_gun).get("twist", 0.0)) * lerpf(0.55, 1.0, _aim) if armed else 0.0
		look_modifier.twist = move_toward(look_modifier.twist, twist, delta * 2.5)
		look_modifier.influence = 0.0 if posing else 1.0
		look_modifier.facing = body_basis
		look_modifier.yaw = angle_difference(body_basis.get_euler().y, look.x)
		look_modifier.pitch = look.y
		if not chair_seat.is_empty():
			look_modifier.yaw = clampf(look_modifier.yaw, -0.85, 0.85)
			look_modifier.pitch -= deg_to_rad(chair_seat.recline) * 0.62
	if motion:
		var feet := avatar.stride if avatar and avatar.stride else stride
		if feet:
			feet.influence = 0.0 if posing else 1.0
		motion.holding_weapon = armed
		var in_chair := not chair_seat.is_empty()
		motion.update(PlayerMotion.State.SEATED if in_chair else current_anim, motion_velocity, crouched, delta, chair_seat)
		_update_footsteps()


func _on_reach_pose() -> void:
	if health > 0 and is_instance_valid(_gun_model) and _gun_model.visible:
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
	# Disable the standing capsule so that riders don't shove their own seat.
	var seat: String = props.seat_of_player(get_multiplayer_authority())
	if seat == leaving_seat:
		seat = ""
	else:
		leaving_seat = ""
	if _capsule_wait > 0:
		_capsule_wait -= 1
	# A copy of another player is at the spawn until its owner's first message, which may be where
	# this computer's own player stands: it is not solid before then.
	capsule_node.disabled = seat != "" or health == 0 or _capsule_wait > 0 or not (_placed or is_multiplayer_authority())
	if health == 0:
		return
	if seat != seated_prop:
		_seat_changed(seat)
	if not chair_seat.is_empty():
		var chair: RigidBody3D = props.get_prop_body(seated_prop, 0)
		if chair:
			global_position = chair.to_global(seat_floor)
			body_pivot.basis = chair.global_basis.orthonormalized()
	if is_multiplayer_authority():
		if seated_prop.is_empty():
			_move_from_keyboard(delta)
		elif driving:
			_drive()
		current_anim = _choose_animation(delta)
		var actual := body_pivot.global_basis.inverse() * get_real_velocity()
		motion_velocity = Vector2(actual.x, -actual.z) if current_anim <= PlayerMotion.State.LAND else Vector2.ZERO
		if motion and motion.static_pose != &"" and (motion_velocity.length_squared() > 0.04 or crouched \
				or current_anim not in [PlayerMotion.State.GROUND, PlayerMotion.State.FLY]):
			motion.static_pose = &""
		_update_grab()
		_update_ball_aim(delta)
		_update_reload()
		if Guns.DATA.has(_gun) and Guns.DATA[_gun].has("rate"):
			_update_spray(delta)
		elif _fire_held and Guns.DATA.has(_gun) and Guns.DATA[_gun].auto:
			if Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
				_try_fire()
			else:
				_fire_held = false
		if inventory.current_tool() == "resizer" and seated_prop.is_empty() and not settings.menu_open and not settings.spawn_menu_open:
			resizer.aim(_aim_ray(ResizeTool.RANGE))
			resizer.send_size(props)
		else:
			resizer.clear()
		var look := Vector2(cam_yaw.rotation.y, cam_pitch.rotation.x)
		var held_prop := grab_prop if grabbing else ""
		_receive_state.rpc(position, body_pivot.rotation.y, current_anim, motion_velocity, look, crouched, held_prop, grab_part, grab_local_point, spawn_revision, motion.phase if motion else 0.0, protogen, vclip, motion.static_pose if motion else &"", _aim)
	elif chair_seat.is_empty():
		_stepped_out = maxf(_stepped_out - delta, 0.0)
		if position.distance_squared_to(target_position) > REMOTE_SNAP * REMOTE_SNAP:
			# Moved a long way at once (a teleport): go straight there. Gliding across would, on
			# the host, shove every car and crate in between.
			position = target_position
			body_pivot.rotation.y = target_yaw
			_arrive()
		var t := clampf(delta * REMOTE_SMOOTHING, 0.0, 1.0)
		position = position.lerp(target_position, t)
		body_pivot.rotation.y = lerp_angle(body_pivot.rotation.y, target_yaw, t)


@rpc("authority", "call_remote", "unreliable_ordered")
func _receive_state(new_position: Vector3, new_yaw: float, anim: int, travel: Vector2, look: Vector2,
		new_crouched: bool, held_prop: String, held_part: int, held_point: Vector3, revision: int, gait_phase: float,
		new_protogen: bool, flying: bool, pose: StringName, aim_fraction: float) -> void:
	if health == 0:
		return
	vclip = flying and props.session_rules.vclip
	set_protogen(new_protogen)
	if _stepped_out <= 0.0 or new_position.distance_squared_to(position) < 0.25:
		target_position = new_position
		_stepped_out = 0.0
	target_yaw = new_yaw
	target_look = look
	target_aim = clampf(aim_fraction, 0.0, 1.0) if is_finite(aim_fraction) else 0.0
	if spawn_revision != revision or not _placed:
		_placed = true
		target_position = new_position
		spawn_revision = revision
		_reset_motion()
		position = new_position
		body_pivot.rotation.y = new_yaw
		_arrive()
	if held_prop != grab_prop or held_part != grab_part:
		grab_body = null
	if remote_holding and held_prop.is_empty():
		grab_line.hide()
	remote_holding = not held_prop.is_empty() and held_point.is_finite()
	grab_prop = held_prop
	grab_part = held_part
	grab_local_point = held_point
	_set_crouched(new_crouched and seated_prop.is_empty())
	current_anim = clampi(anim, PlayerMotion.State.GROUND, PlayerMotion.State.STRIKE)
	motion_velocity = travel if travel.is_finite() else Vector2.ZERO
	if motion:
		motion.sync_phase(gait_phase)
		motion.static_pose = pose if PlayerMotion.STATIC_POSES.has(pose) else &""


func set_static_pose(pose: StringName) -> void:
	if not motion or health == 0 or not seated_prop.is_empty():
		return
	motion.static_pose = pose if PlayerMotion.STATIC_POSES.has(pose) else &""
	if motion.static_pose != &"":
		_release_grab()
		_fire_held = false


func respawn() -> void:
	if is_multiplayer_authority():
		combat.request_respawn()


func set_player_health(next_health: int, respawned: bool) -> void:
	health = next_health
	body_pivot.visible = health > 0
	_update_name_tag_visibility()
	if respawned:
		_reset_motion()
		if is_multiplayer_authority():
			_respawn_at_spawn()
		else:
			position = spawn_position
			target_position = spawn_position
			_arrive()
	elif health == 0:
		_fire_held = false
		remote_holding = false
		if is_instance_valid(_gun_model):
			_gun_model.hide()
		grab_line.hide()
		if view_arms:
			view_arms.hide()
		if avatar_arms:
			avatar_arms.hide()
		if is_multiplayer_authority():
			_release_grab()
			_clear_weld_selection()
			resizer.clear()


# Knocked out: the camera pulls back and follows your ragdoll until you respawn.
func _watch_fallen_body(delta: float) -> void:
	var fallen: Node3D = props.player_body(get_multiplayer_authority())
	if fallen == null:
		return
	var pelvis: Node3D = fallen.get_meta("bodies")[0]
	var focus := pelvis.get_global_transform_interpolated().origin + Vector3.UP * 0.3
	var behind := cam_yaw.global_basis.z
	var eye := focus + Vector3(behind.x, 0.0, behind.z).normalized() * 3.4 + Vector3.UP * 1.6
	camera.global_position = camera.global_position.lerp(eye, 1.0 - exp(-5.0 * delta))
	camera.look_at(focus)


func _respawn_at_spawn() -> void:
	if not is_multiplayer_authority():
		return
	camera.rotation = Vector3.ZERO # back from watching the fallen body
	camera.position = Vector3.ZERO if first_person else _third_person_offset
	if seated_prop != "":
		props.request_exit_seat()
		leaving_seat = seated_prop # don't climb back in while the host catches up
		seated_prop = "" # Go straight to spawn without stepping out beside the seat.
		chair_seat = {}
		body_pivot.rotation = Vector3(0, body_pivot.rotation.y, 0)
	_release_grab()
	_clear_weld_selection()
	_set_crouched(false)
	vclip = false
	velocity = Vector3.ZERO
	blast_kick = Vector3.ZERO
	land_timer = 0.0
	takeoff_timer = 0.0
	step_camera_offset = 0.0
	fall_speed = 0.0
	_reset_motion()
	position = spawn_position
	spawn_revision += 1
	_arrive()
	inventory.reset_loadout()


# The ground shakes: `strength` 0..1, gone after `seconds`.
func shake(strength: float, seconds: float) -> void:
	if is_multiplayer_authority() and strength > _shake:
		_shake = strength
		_shake_fade = strength / maxf(seconds, 0.1)


func apply_blast_kick(kick: Vector3) -> void:
	if not is_multiplayer_authority() or health == 0 or vclip or not seated_prop.is_empty() or not kick.is_finite():
		return
	var combined := blast_kick + kick
	if combined.is_finite():
		blast_kick = combined


func _move_from_keyboard(delta: float) -> void:
	var typing: bool = settings.spawn_menu_open and get_viewport().gui_get_focus_owner() is LineEdit
	var space := not typing and Input.is_physical_key_pressed(KEY_SPACE)
	var jump_pressed := space and not jump_held
	jump_held = space
	if vclip:
		if not settings.menu_open and not typing:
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
	if not is_on_floor() and not _on_step:
		velocity.y -= gravity * delta

	# Physical keys = the WASD positions, even on non-QWERTY layouts.
	# While the pause menu is open we ignore the keyboard (but still fall, etc.).
	var input_dir := Vector2.ZERO
	var jump := false
	var wants_crouch: bool = not settings.menu_open and not settings.spawn_menu_open and Input.is_key_pressed(KEY_CTRL) and not _wants_grab_rotation()
	if wants_crouch:
		_set_crouched(true)
	elif crouched and _has_headroom():
		_set_crouched(false)
	if not settings.menu_open and not typing:
		if Input.is_physical_key_pressed(KEY_W):
			input_dir.y -= 1.0
		if Input.is_physical_key_pressed(KEY_S):
			input_dir.y += 1.0
		if Input.is_physical_key_pressed(KEY_A):
			input_dir.x -= 1.0
		if Input.is_physical_key_pressed(KEY_D):
			input_dir.x += 1.0
		jump = jump_pressed and not crouched
	input_dir = input_dir.normalized()
	var speed := PlayerMotion.walk_speed(Vector2(input_dir.x, -input_dir.y))
	if crouched:
		speed = CROUCH_SPEED
	elif not settings.menu_open and Input.is_key_pressed(KEY_SHIFT):
		speed = SPRINT_SPEED
	# A long rifle slows you down, most of all while you look through its scope.
	speed *= float(Guns.held(_gun).get("scoped_walk" if _scope > 0 and _aim > 0.5 else "walk", 1.0))

	# Make "forward" mean the way the camera is looking.
	var direction := cam_yaw.global_transform.basis * Vector3(input_dir.x, 0.0, input_dir.y)
	direction.y = 0.0
	direction = direction.normalized()

	var grounded := _stands() and not launched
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

	var travel := horizontal_velocity.normalized() if horizontal_velocity.length_squared() > 0.10 else Vector3.ZERO
	_update_body_facing(travel, delta)

	if jumping:
		velocity.y = JUMP_VELOCITY
		takeoff_timer = 0.18
	elif _stepping_down:
		velocity.y = minf(velocity.y, -horizontal_velocity.length()) # keep to the stairs

	if grounded and not jumping:
		_step_up(horizontal_velocity * delta)
	else:
		_on_step = false
	fall_speed = maxf(-velocity.y, 0.0)
	var height_before := global_position.y
	move_and_slide()
	# Walking down stairs the floor snap drops you a tread at a time: ease the camera down.
	var dropped := height_before - global_position.y
	if grounded and not jumping and is_on_floor() and dropped > horizontal_velocity.length() * delta * 1.2 + 0.02:
		step_camera_offset += minf(dropped, STEP_HEIGHT * 1.3)
	if is_on_floor() or _on_step:
		_stood_at = global_position.y
	_stepping_down = (grounded and not jumping and not is_on_floor() and velocity.y <= 0.0
			and _stood_at - global_position.y < STEP_HEIGHT + 0.06 and _tread_below())

	# Walked off the edge of the world? Put them back in the middle.
	if position.y < -30.0:
		respawn()


# Walking into a step no taller than STEP_HEIGHT carries you up over its edge, along the
# curve the capsule's round bottom would roll over it, so stairs are climbed without
# leaving the ground or slowing down. The step is found by looking ahead, before the body
# touches it: on stairs with treads narrower than the capsule the body is still coming over
# one edge when it meets the next, and bumping into that one stopped it on every step.
func _step_up(motion: Vector3) -> void:
	_on_step = false
	if motion.length_squared() < 0.000001:
		return
	var radius := standing_capsule.radius
	var along := motion.normalized()
	var space := get_world_3d().direct_space_state
	# Resting on an edge, the round bottom hangs a little below the tread it is on.
	var ray := PhysicsRayQueryParameters3D.create(global_position + Vector3.UP * 0.05,
		global_position + Vector3.DOWN * radius * 0.2, collision_mask, [get_rid()])
	var under := space.intersect_ray(ray)
	var hang: float = radius * 0.2 if under.is_empty() else maxf(global_position.y - under.position.y, 0.0)
	var reach := STEP_HEIGHT + hang
	# Probe beyond the rounded capsule so its contact with a square edge doesn't look like a ramp.
	var probe := global_position + Vector3.UP * reach + motion + along * radius
	ray.from = probe
	ray.to = probe + Vector3.DOWN * reach
	var landing := space.intersect_ray(ray)
	if landing.is_empty() or not landing.collider is StaticBody3D or landing.normal.y < cos(floor_max_angle):
		return
	var rise: float = landing.position.y - global_position.y
	if rise <= 0.025:
		return
	# How far the step's front face will be from the middle of the capsule after this
	# move: the nearer it is, the higher over the edge the round bottom has rolled.
	var level := Vector3(global_position.x, landing.position.y - 0.02, global_position.z)
	ray.from = level
	ray.to = level + along * (radius * 1.5 + motion.length())
	var face := space.intersect_ray(ray)
	var sink := 0.0
	if not face.is_empty() and face.normal.y < cos(floor_max_angle):
		var away: float = clampf((level - face.position).dot(face.normal) + motion.dot(face.normal), 0.0, radius)
		sink = radius - sqrt(radius * radius - away * away)
	elif not _walled(motion):
		return # a slope, or nothing in the way
	var height: float = landing.position.y - sink + safe_margin * 2.0
	if height <= global_position.y:
		return # not at the edge yet
	var lift := Vector3.UP * (rise + safe_margin * 2.0)
	if test_move(global_transform, lift) or test_move(global_transform.translated(lift), motion):
		return # no room above the step
	step_camera_offset -= height - global_position.y
	global_position.y = height
	velocity.y = 0.0
	_on_step = true


# Something too steep to walk up stops this move.
func _walled(motion: Vector3) -> bool:
	var hit := KinematicCollision3D.new()
	if not test_move(global_transform, motion, hit, safe_margin, false, 4):
		return false
	for i in hit.get_collision_count():
		var normal := hit.get_normal(i)
		if hit.get_collider(i) is StaticBody3D and normal.y > -0.1 and normal.y < cos(floor_max_angle):
			return true
	return false


# Standing on something: on the floor, or being carried up over a step's edge.
# Coming off a tread's edge the capsule leaves the floor for a moment before it reaches the
# next tread. That is still walking: the legs keep stepping and the body keeps to the
# stairs (at walking speed a free fall would sail over the next few treads).
func _tread_below() -> bool:
	var ray := PhysicsRayQueryParameters3D.create(global_position + Vector3.UP * 0.1,
		global_position + Vector3.DOWN * (STEP_HEIGHT * 2.0 + 0.06), collision_mask, [get_rid()])
	var tread := get_world_3d().direct_space_state.intersect_ray(ray)
	return not tread.is_empty() and tread.normal.y >= cos(floor_max_angle)


func _stands() -> bool:
	return is_on_floor() or _on_step or _stepping_down


func _set_crouched(value: bool) -> void:
	if crouched == value:
		return
	crouched = value
	capsule_node.shape = crouching_capsule if crouched else standing_capsule
	capsule_node.position.y = crouching_capsule.height * 0.5 if crouched else standing_capsule.height * 0.5


func _has_headroom() -> bool:
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = standing_capsule
	query.transform.origin = global_position + Vector3.UP * (standing_capsule.height * 0.5 + 0.02)
	query.collision_mask = collision_mask
	query.exclude = [get_rid()]
	return get_world_3d().direct_space_state.intersect_shape(query, 1).is_empty()


func _update_body_facing(travel: Vector3, delta: float) -> void:
	var facing := body_pivot.rotation.y
	var camera_yaw := cam_yaw.rotation.y
	if travel != Vector3.ZERO:
		# Keep reverse and lateral movement oriented toward the camera's heading.
		var travel_yaw := atan2(-travel.x, -travel.z)
		var offset := angle_difference(camera_yaw, travel_yaw)
		facing = camera_yaw + clampf(offset, -0.68, 0.68) * (1.0 - smoothstep(1.15, PI, absf(offset)))
	else:
		var turn := angle_difference(facing, camera_yaw)
		if absf(turn) > 0.72:
			facing += turn - signf(turn) * 0.48
	if _shove > 0.0:
		facing = camera_yaw # shove where you are looking
	body_pivot.rotation.y = lerp_angle(body_pivot.rotation.y, facing, 1.0 - exp(-11.0 * delta))


func _choose_animation(delta: float) -> int:
	if seated_prop != "":
		return PlayerMotion.State.SEATED
	if vclip:
		return PlayerMotion.State.FLY
	var on_floor := _stands()
	if on_floor and not was_on_floor:
		land_timer = 0.20 if fall_speed > 3.2 else 0.13
		if fall_speed > 2.0:
			Sfx.play(self, "step", global_position, clampf(fall_speed / 13.0, 0.3, 0.6))
	was_on_floor = on_floor
	land_timer = maxf(land_timer - delta, 0.0)
	takeoff_timer = maxf(takeoff_timer - delta, 0.0)
	if not on_floor:
		return PlayerMotion.State.TAKEOFF if takeoff_timer > 0.0 else PlayerMotion.State.AIR
	if land_timer > 0.0 and not crouched:
		return PlayerMotion.State.LAND
	_shove = maxf(_shove - delta, 0.0)
	if _shove > 0.0 and not crouched and velocity.length() < 3.0:
		return PlayerMotion.State.STRIKE # shoving with bare hands
	return PlayerMotion.State.GROUND


func _update_footsteps() -> void:
	if not footstep_skeleton or motion.steps == 0:
		return
	var feet := avatar.stride if avatar and avatar.stride else stride
	for foot in 2:
		if (motion.steps & (1 << foot)) == 0 or footstep_bones[foot] < 0:
			continue
		var contact := feet.foot_contact(foot, feet.get_skeleton().global_transform)
		Sfx.play(self, "step", contact, 0.23 if crouched else 0.40)


func _reset_motion() -> void:
	current_anim = PlayerMotion.State.GROUND
	motion_velocity = Vector2.ZERO
	if motion:
		motion.reset()
	if stride:
		stride.reset()
	if avatar and avatar.stride:
		avatar.stride.reset()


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
			if Input.is_key_pressed(KEY_CTRL) and inventory.selected == "tool" and not grabbing:
				inventory.cycle_mode(-wheel) # Ctrl + scroll: the Multi-Tool's menu
			elif grabbing and grab_mode == "launcher":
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
		if flying and _jet:
			# The undercarriage lever. It is locked while the jet stands on its wheels.
			var jet: Node3D = props.get_node_or_null(seated_prop)
			if jet and not Aircraft.dash_of(jet).grounded:
				_plane_flap = 1 - _plane_flap
		else:
			_drop_tool()
		get_viewport().set_input_as_handled()
		return
	if flying and key and key.pressed and not key.echo and key.physical_keycode in [KEY_F, KEY_R, KEY_Z, KEY_C]:
		# The flap lever, a notch at a time. (Z and C are the pedals in here, not Undo.)
		# (The jet's flaps are its flight computer's.)
		if key.physical_keycode == KEY_F and not _jet:
			_plane_flap = mini(_plane_flap + 1, 3)
		elif key.physical_keycode == KEY_R and not _jet:
			_plane_flap = maxi(_plane_flap - 1, 0)
		get_viewport().set_input_as_handled()
		return
	if key and key.pressed and not key.echo and key.physical_keycode == KEY_R and Guns.DATA.has(_gun):
		_start_reload()
		get_viewport().set_input_as_handled()
		return
	if key and key.pressed and not key.echo and key.physical_keycode == KEY_Z:
		props.request_undo()
		get_viewport().set_input_as_handled()
		return
	if key and key.pressed and not key.echo and (key.physical_keycode == KEY_V or key.keycode == KEY_V) and seated_prop == "":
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
		var sensitivity: float = MOUSE_SENSITIVITY * settings.mouse_sensitivity * camera.fov / settings.fov
		_sway_input += motion.relative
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
		_arrive()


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
const SHOVE_TIME := 0.46 # how long the shove animation plays
const LAUNCH_RANGE := 40.0 # punting something you aren't holding
const LAUNCH_SPEED := 30.0
const LAUNCHER_PICKUP_RANGE := 10.0
const LAUNCHER_HOLD_DISTANCE := 2.5
const REMOVE_RANGE := 60.0
const WELD_RANGE := 20.0
const BALL_HOLD := Vector3(0.18, -0.42, -0.78) # a held basketball, from your eyes along where you look
const BALL_CHARGE_TIME := 1.1 # seconds of holding the button for the hardest throw
const BALL_SPEED := Vector2(4.5, 13.5) # a tap, a full wind-up (m/s)
const BALL_LOFT := 0.42 # how far above the crosshair a throw leaves
const BALL_ARC_DOTS := 40
const BALL_ARC_STEP := 0.045 # seconds of flight between dots


# Left mouse button pressed (or let go).
func _use_tool(pressed: bool) -> void:
	if seated_prop != "":
		return
	if pressed and motion:
		motion.static_pose = &""
	if grabbing and grab_mode == "ball":
		# Basketball: hold to wind up, let go to throw.
		if pressed:
			_ball_charge = 0.0
		elif _ball_charge >= 0.0:
			_throw_ball()
		return
	var tool_id: String = inventory.current_tool()
	if Guns.DATA.has(tool_id):
		_fire_held = pressed
		if pressed:
			_try_fire()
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
			_shove = SHOVE_TIME # everyone sees the push, whether or not it lands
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
				_kick_speed += Vector2(1.5, 4.0) # the tool bucks as it fires
				return
			var hit := _aim_at_prop(LAUNCH_RANGE)
			if not hit.is_empty():
				var heavy: String = props.kind_of(hit.collider.get_meta("prop_name"))
				var speed := LAUNCH_SPEED * (0.3 if Car.is_car(heavy) or Aircraft.is_plane(heavy) else 1.0)
				props.request_push(hit.collider.get_meta("prop_name"), direction * speed)
				_flash_beam(hit.position)
				_kick_speed += Vector2(1.1, 2.8)
		"welder":
			_use_welder(false)
		"remover":
			var hit := _aim_at_prop(REMOVE_RANGE)
			if not hit.is_empty():
				props.request_remove(hit.collider.get_meta("prop_name"))
				_kick_speed += Vector2(0.5, 1.2)
				_flash_beam(hit.position, true)


# Right mouse button pressed.
func _use_tool_secondary() -> void:
	if seated_prop != "":
		return
	if motion:
		motion.static_pose = &""
	var scope: Array = Guns.held(_gun).get("scope", [])
	if not scope.is_empty():
		# Right click steps through the scope: in, closer, out.
		if _reload_until == 0 and health > 0 and not vclip:
			_scope = (_scope + 1) % (scope.size() + 1)
			Sfx.play(self, "scope", camera.global_position, 0.5)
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


# E: interact with the object you're looking at.
func _interact() -> void:
	if seated_prop != "":
		props.request_exit_seat()
		return
	if grabbing and grab_mode == "ball":
		_release_grab() # put the ball down
		return
	var hit := _aim_ray(INTERACT_RANGE + (5.0 if not first_person else 0.0)) # third-person camera sits back
	if hit.is_empty() or hit.position.distance_to(global_position + Vector3.UP) > INTERACT_RANGE:
		return
	if hit.collider.has_meta("studio_console"):
		hit.collider.get_parent().open(self)
		return
	if not hit.collider.has_meta("prop_name"):
		return
	var prop_name: String = hit.collider.get_meta("prop_name")
	var kind: String = props.kind_of(prop_name)
	if Car.is_car(kind) or Aircraft.is_plane(kind) or Catalog.CHAIRS.has(kind):
		props.request_enter_seat(prop_name)
		return
	if kind == "basketball":
		# Pick it up in your bare hands: click (hold for power) throws it.
		inventory.select_slot(Items.TOOLS.hands.slot)
		_try_grab("ball", INTERACT_RANGE + (5.0 if not first_person else 0.0))
		return
	var tool_id := Items.tool_of_pickup(kind)
	if tool_id != "" and not inventory.has_tool(tool_id):
		props.request_pickup(prop_name)


func _on_tool_received(tool_id: String) -> void:
	inventory.add_tool(tool_id)
	Sfx.play(self, "pop", global_position + Vector3.UP, 0.6)


# G: drop the tool you're holding (not your Hands) in front of you.
func _drop_tool() -> void:
	var tool_id: String = inventory.selected
	if tool_id != "hands" and seated_prop.is_empty():
		if Guns.DATA.has(tool_id):
			_cancel_reload()
			_ammo.erase(tool_id)
		combat.request_drop_item(tool_id)


# ---------------------------------------------------------------------------
# Seats and driving
# ---------------------------------------------------------------------------

func _seat_changed(seat: String) -> void:
	var old_body: RigidBody3D = props.get_prop_body(seated_prop, 0) if seated_prop != "" else null
	var old_kind: String = props.kind_of(seated_prop)
	var was_in_chair := not chair_seat.is_empty() and not driving
	seated_prop = seat
	chair_seat = {}
	flying = Aircraft.is_plane(props.kind_of(seat)) if not seat.is_empty() else false
	driving = flying or (Car.is_car(props.kind_of(seat)) if not seat.is_empty() else false)
	_jet = flying and props.kind_of(seat) == Aircraft.Jet.KIND
	if flying:
		_plane_spec = Aircraft.spec_of(props.kind_of(seat))
	if flying and is_multiplayer_authority():
		# Throttle closed, the flap lever where the flaps are, looking out over the nose.
		_plane_lever = 0.0
		_plane_flap = Aircraft.flap_notch_of(props.get_node(seat))
		var nose: Vector3 = -props.car_chassis(seat).global_basis.z
		_plane_heading = atan2(-nose.x, -nose.z)
		cam_yaw.rotation.y = _plane_heading
		cam_pitch.rotation.x = 0.0 if first_person else -0.12
	if driving:
		# Sits the way a chair is sat in: hips in the seat, leaning back, feet on the floor.
		var spec := _vehicle_spec(props.kind_of(seat))
		var hips: Vector3 = spec.seat
		seat_floor = Vector3(hips.x, spec.floor, hips.z)
		chair_seat = {"seat": Vector3(0.0, hips.y - float(spec.floor), 0.0), "recline": spec.recline}
	elif not seat.is_empty() and Catalog.CHAIRS.has(props.kind_of(seat)):
		var chair: RigidBody3D = props.get_prop_body(seat, 0)
		if chair:
			chair_seat = Catalog.seat_pose(chair)
			seat_floor = -Catalog.CHAIR_BODY_CENTER
	velocity = Vector3.ZERO
	if seat != "":
		if is_multiplayer_authority():
			_release_grab()
			_clear_weld_selection()
			_fire_held = false
			_cancel_reload()
			vclip = false
			blast_kick = Vector3.ZERO
		_set_crouched(false)
		if motion:
			motion.static_pose = &""
		return
	body_pivot.rotation = Vector3(0, body_pivot.rotation.y, 0)
	if is_multiplayer_authority():
		_refresh_ammo() # the driver's readout goes
	# Every computer steps them out, not only their own. Left in the seat until its owner's
	# new place arrived, a copy would turn solid inside the car and, on the host, throw it.
	if was_in_chair and old_body:
		global_position = _stand_position(old_body)
	elif old_body:
		# Step out on the driver's side, or onto the roof if blocked.
		global_position = old_body.to_global(_vehicle_spec(old_kind).exit)
		if test_move(global_transform, Vector3.ZERO):
			global_position = old_body.global_position + Vector3.UP
	if not is_multiplayer_authority():
		# Places sent from the seat are still on their way: stay here until one from close by comes.
		target_position = position
		_stepped_out = 1.0
	_arrive()


func _stand_position(chair: RigidBody3D) -> Vector3:
	var space := get_world_3d().direct_space_state
	var yaw := Basis(Vector3.UP, body_pivot.rotation.y)
	var clearance := PhysicsShapeQueryParameters3D.new()
	clearance.shape = standing_capsule
	clearance.collision_mask = collision_mask
	clearance.exclude = [get_rid()]
	var above := Vector3.UP * (standing_capsule.height * 0.5 + 0.04)
	var base := chair.to_global(-Catalog.CHAIR_BODY_CENTER)
	for direction in [Vector3.FORWARD, Vector3.RIGHT, Vector3.LEFT, Vector3.BACK, Vector3.UP]:
		var feet: Vector3 = base + yaw * direction * (0.95 if direction != Vector3.UP else 1.25)
		var path := PhysicsRayQueryParameters3D.create(base + above, feet + above,
				collision_mask, [get_rid(), chair.get_rid()])
		clearance.transform = Transform3D(Basis.IDENTITY, feet + above)
		if space.intersect_ray(path).is_empty() and space.intersect_shape(clearance, 1).is_empty():
			return feet
	return spawn_position


# The body has just been put somewhere else in one go (out of a seat, a respawn, a teleport).
# To the physics engine it travels there within the tick, and whatever it was touching where
# it stood (the car it sat in, the chair, a crate) would be flung away at that speed. So it
# is not solid until it has arrived.
func _arrive() -> void:
	capsule_node.disabled = true
	_capsule_wait = 2
	# To the physics engine a kinematic body that is put somewhere travelled there within the tick, and
	# whoever stood on it is carried along at that speed, capsule or no capsule (a guest who joined on
	# top of another player's copy, as it went from the spawn to where that player really was, landed
	# 9 km away). Starting the body afresh puts it there at rest.
	PhysicsServer3D.body_set_mode(get_rid(), PhysicsServer3D.BODY_MODE_STATIC)
	PhysicsServer3D.body_set_mode(get_rid(), PhysicsServer3D.BODY_MODE_KINEMATIC)
	PhysicsServer3D.body_set_state(get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM, global_transform)
	reset_physics_interpolation()


func _vehicle_spec(kind: String) -> Dictionary:
	return Aircraft.spec_of(kind) if Aircraft.is_plane(kind) else Car.spec_of(kind)


# In an aeroplane the view goes with it. The camera turns as the aeroplane turns, and from
# the pilot's seat it also climbs, dives and banks with the cabin; the mouse looks around.
func _fly_camera() -> void:
	var plane: RigidBody3D = props.car_chassis(seated_prop) if flying else null
	if plane == null:
		if _camera_locked:
			_camera_locked = false
			camera.transform = Transform3D(Basis.IDENTITY, Vector3.ZERO if first_person else _third_person_offset)
		return
	var cabin := plane.get_global_transform_interpolated()
	cabin.basis = cabin.basis.orthonormalized()
	var nose := -cabin.basis.z
	if absf(nose.y) < 0.98:
		var heading := atan2(-nose.x, -nose.z)
		cam_yaw.rotation.y += angle_difference(_plane_heading, heading)
		_plane_heading = heading
	_camera_locked = true
	if first_person:
		var look := Basis(Vector3.UP, cam_yaw.rotation.y - _plane_heading) * Basis(Vector3.RIGHT, cam_pitch.rotation.x)
		var seat: Vector3 = _plane_spec.seat
		# (Against where its parent is drawn this frame, which is between two physics ticks.)
		camera.transform = cam_pitch.get_global_transform_interpolated().affine_inverse() 				* cabin * Transform3D(look, Vector3(seat.x, float(_plane_spec.floor) + float(_plane_spec.eye), seat.z))
	else:
		camera.basis = Basis.IDENTITY


# In an aeroplane: W and S push and pull the yoke, A and D turn it, Z and C are the pedals,
# Shift and Ctrl move the throttle lever, F and R the flap lever, Space is the brakes. In
# the jet the last third of the throttle is the afterburner, G is the undercarriage lever
# and Space also opens the speed brakes. The host flies it from these (plane.gd, jet.gd):
# nothing here moves the aeroplane.
func _fly() -> void:
	var plane: RigidBody3D = props.car_chassis(seated_prop)
	if plane == null:
		_seat_changed("") # it was deleted
		return
	var pitch := 0.0
	var roll := 0.0
	var yaw := 0.0
	var brake := false
	if not settings.menu_open and not settings.spawn_menu_open:
		pitch = float(Input.is_physical_key_pressed(KEY_S)) - float(Input.is_physical_key_pressed(KEY_W))
		roll = float(Input.is_physical_key_pressed(KEY_D)) - float(Input.is_physical_key_pressed(KEY_A))
		yaw = float(Input.is_physical_key_pressed(KEY_C)) - float(Input.is_physical_key_pressed(KEY_Z))
		brake = Input.is_physical_key_pressed(KEY_SPACE)
		var push := float(Input.is_key_pressed(KEY_SHIFT)) - float(Input.is_key_pressed(KEY_CTRL))
		_plane_lever = clampf(_plane_lever + push * 0.6 * get_physics_process_delta_time(), 0.0, 1.0)
	props.send_flight_input(seated_prop, pitch, roll, yaw, _plane_lever, _plane_flap, brake)
	if combat:
		combat.show_flight(Aircraft.dash_of(plane.get_parent()), _plane_lever)


# While seated: sit in the seat, and send WASD/Space to the host as throttle/steer/brake.
func _drive() -> void:
	if flying:
		_fly()
		return
	var chassis: RigidBody3D = props.car_chassis(seated_prop)
	if chassis == null:
		_seat_changed("") # car was deleted
		return
	var throttle := 0.0
	var steer := 0.0
	var brake := false
	if not settings.menu_open and not settings.spawn_menu_open:
		throttle = float(Input.is_physical_key_pressed(KEY_W)) - float(Input.is_physical_key_pressed(KEY_S))
		steer = float(Input.is_physical_key_pressed(KEY_D)) - float(Input.is_physical_key_pressed(KEY_A))
		brake = Input.is_physical_key_pressed(KEY_SPACE)
	props.send_drive_input(seated_prop, throttle, steer, brake, settings.steering_limit)
	if combat:
		var dash := Car.dash_of(chassis.get_parent())
		# Between two gears the box is in neutral for a moment: keep showing the gear until the car stands.
		if dash[0] != 0 or dash[2] < 1.0:
			_dash_gear = dash[0]
		combat.show_dash(_dash_gear, dash[1], dash[2])


func _set_beam_colors(edge: Vector3, core: Vector3) -> void:
	grab_line_material.set_shader_parameter("edge_color", edge)
	grab_line_material.set_shader_parameter("core_color", core)


func _on_tool_changed(tool: String) -> void:
	_release_grab()
	_clear_weld_selection()
	if resizer:
		resizer.clear()
	_fire_held = false
	_cancel_reload()
	var id := tool if not Guns.held(tool).is_empty() else ""
	if id != _gun:
		set_gun(id)
		combat.equip(id)


func set_gun(id: String) -> void:
	if id == _gun:
		return
	if id in Guns.TOOL_IDS and _gun in Guns.TOOL_IDS and is_instance_valid(_gun_model):
		_gun = id # the Multi-Tool changed mode: same device, new colour and screen
		_gun_model.set_mode(id)
		Sfx.play(self, "pop", _gun_model.global_position, 0.35)
		return
	_gun = id
	_scope = 0
	_unscoped_until = 0
	_spray_charge = 0.0
	if is_instance_valid(_gun_model):
		_gun_model.get_parent().remove_child(_gun_model)
		_gun_model.queue_free()
		_gun_model = null
	if _body_weapon_pose:
		_body_weapon_pose.weapon = null
	if _avatar_weapon_pose:
		_avatar_weapon_pose.weapon = null
	if is_multiplayer_authority():
		settings.aiming = false
	if id.is_empty():
		_refresh_ammo()
		return
	_gun_model = Guns.model_for(id)
	_gun_model.process_priority = -1 # animate contacts before the arms solve to them
	_gun_model.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	for mesh: MeshInstance3D in _gun_model.find_children("*", "MeshInstance3D", true, false):
		mesh.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	_gun_holder().add_child(_gun_model)
	_gun_model.set_first_person(_gun_in_view())
	_equip = 0.0
	_aim = 0.0
	if is_multiplayer_authority() and Guns.DATA.has(id):
		if not _ammo.has(id):
			_ammo[id] = int(Guns.DATA[id].capacity)
		_gun_model.locked_open = _ammo[id] == 0 and not Guns.manual(Guns.DATA[id]) and not Guns.DATA[id].has("rate")
		Sfx.play(self, "casing_2", global_position + Vector3.UP, 0.25)
	_refresh_ammo()


func gun_eye() -> Vector3:
	return global_position + Vector3.UP * (CROUCH_EYE_HEIGHT if crouched else EYE_HEIGHT)


# The middle of the head, for headshots (combat.gd).
func head_point() -> Vector3:
	if footstep_skeleton and _head_bone >= 0:
		return footstep_skeleton.to_global(footstep_skeleton.get_bone_global_pose(_head_bone).origin) + Vector3.UP * 0.08
	return gun_eye() + Vector3.UP * 0.05


func gun_muzzle(fallback: Vector3) -> Vector3:
	if not is_instance_valid(_gun_model) or not _gun_model.is_visible_in_tree():
		return fallback
	return _gun_model.effect_point("Muzzle")


# Someone else fired (combat.gd): flash, bang and work the action on their gun.
func show_remote_shot(id: String) -> void:
	if not is_instance_valid(_gun_model) or _gun != id:
		return
	_gun_model.carrier_velocity = (target_position - position) * REMOTE_SMOOTHING
	var spraying: bool = Guns.DATA[id].has("rate")
	_gun_model.fire(false, spraying)
	_spray_count += 1
	if not spraying or _spray_count % 3 == 0:
		Sfx.play(self, Guns.DATA[id].sound, _gun_model.marker_global("Muzzle"))


@rpc("authority", "call_remote", "reliable")
func _show_reload(shell: bool) -> void:
	if not is_instance_valid(_gun_model) or not Guns.DATA.has(_gun):
		return
	if shell:
		_gun_model.load_shell()
	else:
		_gun_model.play_reload(float(Guns.DATA[_gun].reload), false)


@rpc("authority", "call_remote", "reliable")
func _show_pump() -> void:
	if is_instance_valid(_gun_model):
		_gun_model.pump(false)


# First-person shoulders, in camera space. A long gun's butt sits in the right shoulder, and the
# shoulders turn left one forward like a shooter's stance, so the support arm reaches. The values
# are the ones that leave both wrists nearest to straight from the hip and on the sights.
const VIEW_SHOULDERS := Vector3(0.04, -0.05, 0.06)
const VIEW_BLADE := 0.3
const VIEW_STOCK := Vector3(-0.06, 0.24, 0.13) # from the butt of the stock to the right shoulder
const VIEW_STOCK_BLADE := 0.7


# In first person the gun is a child of the camera; otherwise the body carries it.
func _gun_holder() -> Node3D:
	return camera if _gun_in_view() else body_pivot


# Your own gun is drawn as a first-person viewmodel on the camera, except in photo mode.
func _gun_in_view() -> bool:
	return is_multiplayer_authority() and first_person and not photo_view


# Each visible rig solves against the weapon from its own shoulders.
func _place_gun(look: Vector2, delta: float) -> void:
	var spec: Dictionary = Guns.held(_gun)
	if not is_multiplayer_authority():
		_equip = move_toward(_equip, 1.0, delta / 0.42)
		_reload_pose = move_toward(_reload_pose, 1.0 if _gun_model.reloading() else 0.0, delta * 4.0)
	var world_pose := _avatar_weapon_pose if _avatar_weapon_pose and _avatar_weapon_pose.usable() else _body_weapon_pose
	world_pose.weapon = _gun_model
	world_pose.placement = _third_person_gun(spec, look)
	world_pose.move_weapon = not _gun_in_view()
	if world_pose.move_weapon:
		return

	var view := _gun_view_transform(spec)
	_gun_model.transform = view
	if _view_weapon_pose and _view_weapon_pose.usable():
		_frame_arms(Vector3.ZERO)
		var arms := _view_weapon_pose.get_skeleton()
		# Whatever the body's animation does to the torso (also when looking up or down), the view
		# shoulders keep one level stance, so both grips stay within reach.
		arms.basis = Basis(Vector3.RIGHT, look.y) * arms.basis
		var stocked := spec.has("stock_contact")
		var blade := VIEW_STOCK_BLADE if stocked else VIEW_BLADE
		var line := arms.basis * _view_weapon_pose.shoulder_line()
		var half := Vector3(cos(blade), 0.0, sin(blade)) * line.length() * 0.5
		arms.basis = Basis(Quaternion(line.normalized(), half.normalized())) * arms.basis
		var center := VIEW_SHOULDERS
		if stocked:
			center = _gun_view_rest(spec) * (spec.stock_contact as Vector3) + VIEW_STOCK - half
		# Neither shoulder may rise into what the camera sees.
		var right := center + half
		var left := center - half
		center.y -= maxf(maxf(right.y + maxf(-right.z, 0.0) * 0.55, left.y + maxf(-left.z, 0.0) * 0.55) + 0.12, 0.0)
		arms.position += center - arms.transform * _view_weapon_pose.shoulder_center()
		_view_weapon_pose.weapon = _gun_model
		_view_weapon_pose.placement = camera.global_transform * view
		_view_weapon_pose.hold()
	_update_tool_beam()


func _update_tool_beam() -> void:
	if (grabbing or remote_holding) and is_instance_valid(_gun_model) and _gun_model.visible:
		_update_grab_visuals(_gun_model.effect_point("Muzzle"))


# Orientation and world-space offset from the rig's shoulder anchor.
func _third_person_gun(spec: Dictionary, look: Vector2) -> Transform3D:
	var kick: float = _gun_model.kick
	var ready := maxf(smoothstep(0.0, 1.0, _aim), smoothstep(0.05, 0.6, kick))
	if grabbing or remote_holding:
		ready = 1.0
	var carry := 1.0 - ready
	var heading := Basis(Vector3.UP, look.x)
	var place := (spec.carry as Vector3).lerp(spec.third, ready)
	var down := smoothstep(0.1, 1.15, -look.y)
	var up := smoothstep(0.1, 1.15, look.y)
	var aim_pitch := clampf(look.y, -1.03, 1.03)
	# As the arms aim vertically, move the whole grip instead of swinging it about a fixed shoulder.
	if spec.has("stock_contact"):
		place += Vector3(0.054, 0.025, -0.09) * down + Vector3(0.065, 0.055, -0.075) * up
		aim_pitch = clampf(aim_pitch, -0.75, 0.87)
	else:
		place += Vector3(0.0, -0.13, -0.075) * down + Vector3(0.028, 0.20, 0.045) * up
	var carry_pitch := -0.29 - 0.24 * down + 0.60 * up
	var pitch := lerpf(carry_pitch, aim_pitch, ready)
	var turn := Basis.from_euler(Vector3(pitch, 0.15 * carry, -0.09 * carry))
	var reload := smoothstep(0.0, 1.0, _reload_pose)
	turn *= Basis.from_euler(Vector3(0.23, 0.18, 0.25) * reload)
	place += Vector3(-0.024, -0.07, -0.04) * reload
	var away := 1.0 - smoothstep(0.0, 1.0, _equip)
	place.y -= 0.075 * away
	turn *= Basis(Vector3.RIGHT, kick * 0.10 - 0.38 * away)
	return Transform3D(heading * turn, heading * place)


# Where the gun settles in camera space, between the hip and the sights.
func _gun_view_rest(spec: Dictionary) -> Transform3D:
	var aim := smoothstep(0.0, 1.0, _aim)
	var sights: Vector3 = Vector3(0.0, -float(spec.get("eye_lift", 0.0)), -float(spec.ads_depth)) - _gun_model.marker("Sight")
	return Transform3D(Basis(Vector3.UP, 0.06 * (1.0 - aim)), (spec.hip as Vector3).lerp(sights, aim))


# Where the gun sits in camera space: grip, sights, reloads, walking bob and recoil.
func _gun_view_transform(spec: Dictionary) -> Transform3D:
	var aim := smoothstep(0.0, 1.0, _aim)
	var rest := _gun_view_rest(spec)
	var place := rest.origin
	var turn := rest.basis
	var low := smoothstep(0.0, 1.0, _lowered) * (1.0 - aim)
	place += Vector3(-0.06, -0.07, 0.05) * low
	turn = turn * Basis.from_euler(Vector3(-0.5 * low, 0.6 * low, 0.35 * low))
	var reload := smoothstep(0.0, 1.0, _reload_pose)
	place += Vector3(-0.035, -0.015, 0.03) * reload
	turn = turn * Basis.from_euler(Vector3(0.2 * reload, 0.15 * reload, 0.42 * reload))
	var away := 1.0 - smoothstep(0.0, 1.0, _equip)
	place += Vector3(0.0, -0.24, 0.05) * away
	turn = turn * Basis(Vector3.RIGHT, -0.75 * away)
	var menu := smoothstep(0.0, 1.0, _menu_pose)
	place += Vector3(-0.05, 0.04, 0.13) * menu
	turn = turn * Basis.from_euler(Vector3(-0.1, 0.12, 0.0) * menu)
	var steady := lerpf(1.0, 0.18, aim)
	place += Vector3(_bob.x + _sway.x, _bob.y + _sway.y, 0.0) * steady
	turn = turn * Basis.from_euler(Vector3(_sway.y * 2.2, -_sway.x * 2.2, _sway.x * 1.6) * steady)
	place.z += _kick.x
	turn = turn * Basis(Vector3.RIGHT, _kick.y)
	return Transform3D(turn, place)


# Your own gun: aiming, lowering, sway, bob, recoil springs and the view climbing back.
func _update_gun_motion(delta: float) -> void:
	if _gun.is_empty() or health == 0:
		_aim = 0.0
		settings.aiming = false
		return
	var now := Time.get_ticks_msec()
	var busy := _reload_until > 0 or _shells_to_load > 0
	var speed := Vector2(velocity.x, velocity.z).length()
	var blocked := 0.0
	if first_person:
		var wall := _aim_ray(0.75)
		if not wall.is_empty():
			blocked = clampf((0.75 - camera.global_position.distance_to(wall.position)) / 0.35, 0.0, 1.0)
	_lowered = move_toward(_lowered, blocked, delta * 5.0)
	var spec: Dictionary = Guns.held(_gun)
	var can_aim: bool = Guns.DATA.has(_gun) and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED and not spec.has("rate") \
			and not settings.menu_open and not settings.spawn_menu_open and not busy and _lowered < 0.5 and seated_prop.is_empty() and not vclip
	var wants_aim := can_aim and Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT)
	if spec.has("scope"):
		if busy or not seated_prop.is_empty() or vclip:
			_scope = 0 # reloading takes your eye off the scope
		wants_aim = can_aim and _scope > 0 and now >= _unscoped_until
	_aim = move_toward(_aim, 1.0 if wants_aim else 0.0, delta / (0.16 if spec.has("scope") else 0.2))
	# A scoped rifle has no crosshair from the hip.
	settings.aiming = (_aim > 0.6 and first_person) or spec.has("scope")
	var reading: bool = _gun in Guns.TOOL_IDS and Input.is_key_pressed(KEY_CTRL) and not grabbing and first_person \
			and not settings.menu_open and not settings.spawn_menu_open
	_menu_pose = move_toward(_menu_pose, 1.0 if reading else 0.0, delta * 5.0)
	_equip = move_toward(_equip, 1.0, delta / 0.42)
	_reload_pose = move_toward(_reload_pose, 1.0 if busy else 0.0, delta * 4.0)

	# Recoil springs: the gun jumps back and up, then settles. Small fixed steps keep the
	# spring steady through a slow frame.
	var left := minf(delta, 0.1)
	while left > 0.0:
		var step := minf(left, 1.0 / 240.0)
		_kick_speed += (-_kick * 240.0 - _kick_speed * 21.0) * step
		_kick += _kick_speed * step
		left -= step
	_kick = _kick.clamp(Vector2(-0.05, -0.3), Vector2(0.12, 0.5))
	# The view climbs on each shot and eases most of the way back after you stop.
	if now - _last_shot > 110 and _climb > 0.0:
		var back := minf(_climb, delta * 0.55)
		cam_pitch.rotation.x -= back
		_climb -= back

	# The gun trails a little behind where you turn.
	_sway = _sway.lerp((Vector2(-_sway_input.x, _sway_input.y) * 0.00032).limit_length(0.03), 1.0 - exp(-14.0 * delta))
	_sway_input = _sway_input.lerp(Vector2.ZERO, 1.0 - exp(-16.0 * delta))
	if is_on_floor() and speed > 0.4:
		var walking_speed := minf(speed, PlayerMotion.WALK_FORWARD_SPEED)
		_bob_phase += delta * (5.0 + walking_speed * 1.05)
		var amount := walking_speed / 4.5
		_bob = _bob.lerp(Vector2(sin(_bob_phase) * 0.006, -absf(cos(_bob_phase)) * 0.008) * amount, 1.0 - exp(-12.0 * delta))
	else:
		_bob = _bob.lerp(Vector2(0.0, sin(Time.get_ticks_msec() * 0.0012) * 0.0015), 1.0 - exp(-6.0 * delta))
	if is_instance_valid(_gun_model):
		_gun_model.carrier_velocity = velocity


# Where a shot starts and which way it goes: out of the muzzle, toward the spot the barrel
# is pointing at. Recoil that has lifted the gun lifts the shot with it.
func _shot_line(distance: float) -> Array:
	var forward := -(camera.global_basis * Basis(Vector3.RIGHT, maxf(_kick.y, 0.0))).z
	var from := camera.global_position
	distance = Guns.reach(from, forward, distance)
	var query := PhysicsRayQueryParameters3D.create(from, from + forward * distance)
	query.exclude = [get_rid()]
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	var target: Vector3 = hit.get("position", from + forward * distance)
	var muzzle := _gun_model.marker_global("Muzzle")
	var travel := target - muzzle
	if travel.dot(forward) < 0.5: # something is nearer than the muzzle: shoot from the eye
		return [gun_eye(), forward]
	return [muzzle, travel.normalized()]


func _try_fire() -> void:
	var now := Time.get_ticks_msec()
	if not Guns.DATA.has(_gun) or now < _fire_after or health == 0 or vclip or not seated_prop.is_empty() or settings.menu_open or settings.spawn_menu_open:
		return
	var spec: Dictionary = Guns.DATA[_gun]
	if spec.has("rate"):
		return # sprayed every physics tick instead (_update_spray)
	if _shells_to_load > 0: # stop loading the shotgun to shoot
		_shells_to_load = 0
		_gun_model.cancel_reload()
		if _pump_needed:
			_pump_needed = false
			_pump_at = now
		return
	if _reload_until > 0 or _equip < 0.7 or _pump_at > 0:
		return
	var rounds: int = _ammo.get(_gun, int(spec.capacity))
	if rounds <= 0:
		_fire_after = now + 300
		_fire_held = false
		Sfx.play(self, "dry_fire", camera.global_position, 0.5)
		_start_reload()
		return
	var line := _shot_line(float(spec.distance))
	var aim: Vector3 = line[1]
	var speed := Vector2(velocity.x, velocity.z).length()
	var spread := lerpf(float(spec.hip_spread), float(spec.ads_spread), smoothstep(0.0, 1.0, _aim))
	spread += float(spec.move_spread) * clampf(speed / 6.0, 0.0, 1.0) + (float(spec.get("air_spread", 0.035)) if not is_on_floor() else 0.0)
	var side := aim.cross(Vector3.UP).normalized() if absf(aim.y) < 0.99 else Vector3.RIGHT
	var error := Vector2.from_angle(randf() * TAU) * sqrt(randf()) * spread
	aim = (aim + side * error.x + side.cross(aim).normalized() * error.y).normalized()

	_fire_after = now + int(spec.wait)
	_last_shot = now
	_ammo[_gun] = rounds - 1
	# Feel: the gun jumps in your hands and the view climbs a little.
	var steady := lerpf(1.0, 0.6, smoothstep(0.0, 1.0, _aim))
	_kick_speed += Vector2(float(spec.push) * 0.9, float(spec.lift) * 3.2) * steady * randf_range(0.9, 1.1)
	var kick: Vector2 = spec.kick
	var climb := kick.x * randf_range(0.85, 1.15) * steady
	var limits := FIRST_PERSON_PITCH if first_person else THIRD_PERSON_PITCH
	var before := cam_pitch.rotation.x
	cam_pitch.rotation.x = clampf(before + climb, limits.x, limits.y)
	_climb += (cam_pitch.rotation.x - before) * 0.6
	cam_yaw.rotate_y(randf_range(-1.0, 1.0) * kick.y * steady)
	_gun_model.carrier_velocity = velocity
	_gun_model.fire(_ammo[_gun] == 0)
	Sfx.play(self, spec.sound, _gun_model.marker_global("Muzzle"))
	combat.fire(line[0], aim)
	_refresh_ammo()
	if spec.has("scope") and _scope > 0: # eye off the scope while the bolt is worked
		_unscoped_until = now + int((float(spec.pump_delay) + float(spec.pump_time) * 0.9) * 1000.0)
	if _ammo[_gun] == 0 and not Guns.manual(spec):
		_fire_held = false


# The Admin Gun: as long as a button is held, every physics tick sends the bullets that
# tick owes (200 a second) as one volley. Right click makes the volleys burst.
func _update_spray(delta: float) -> void:
	var spec: Dictionary = Guns.DATA[_gun]
	var free: bool = Input.mouse_mode == Input.MOUSE_MODE_CAPTURED and not settings.menu_open and not settings.spawn_menu_open
	var explosive := free and Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT)
	var firing := free and (explosive or (_fire_held and Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT)))
	if not firing or health == 0 or vclip or not seated_prop.is_empty() or _equip < 0.7 or not is_instance_valid(_gun_model):
		_spray_charge = 0.0
		return
	_spray_charge += float(spec.rate) * delta
	var rounds := mini(int(_spray_charge), 8)
	if rounds == 0:
		return
	_spray_charge -= rounds
	_last_shot = Time.get_ticks_msec()
	var line := _shot_line(float(spec.distance))
	_kick_speed += Vector2(float(spec.push), float(spec.lift)) * rounds * randf_range(0.7, 1.3)
	_gun_model.carrier_velocity = velocity
	_gun_model.fire(false, true)
	_spray_count += 1
	if _spray_count % 3 == 0:
		Sfx.play(self, spec.sound, _gun_model.marker_global("Muzzle"))
	combat.spray(line[0], line[1], rounds, explosive)


# R, or pulling the trigger on an empty gun.
func _start_reload() -> void:
	if not Guns.DATA.has(_gun) or _reload_until > 0 or _shells_to_load > 0 or health == 0 or not seated_prop.is_empty():
		return
	var spec: Dictionary = Guns.DATA[_gun]
	var rounds: int = _ammo.get(_gun, int(spec.capacity))
	if rounds >= int(spec.capacity):
		return
	var now := Time.get_ticks_msec()
	_fire_held = false
	_scope = 0
	if not spec.has("mag_in"): # no magazine: shells go in one at a time
		_shells_to_load = int(spec.capacity) - rounds
		_pump_needed = rounds == 0
		_next_shell = now + 260
	else:
		_reload_until = now + int(float(spec.reload) * 1000.0)
		_gun_model.play_reload(float(spec.reload), rounds == 0)
		_show_reload.rpc(false)
	_refresh_ammo()


func _update_reload() -> void:
	if not Guns.DATA.has(_gun):
		return
	var spec: Dictionary = Guns.DATA[_gun]
	var now := Time.get_ticks_msec()
	if _reload_until > 0 and now >= _reload_until:
		_reload_until = 0
		_ammo[_gun] = int(spec.capacity)
		_gun_model.locked_open = false
		_refresh_ammo()
	if _shells_to_load > 0 and now >= _next_shell:
		_gun_model.load_shell()
		_show_reload.rpc(true)
		_ammo[_gun] = mini(int(_ammo.get(_gun, 0)) + 1, int(spec.capacity))
		_shells_to_load -= 1
		_next_shell = now + int(float(spec.reload) * 1000.0)
		if _shells_to_load == 0 and _pump_needed:
			_pump_needed = false
			_pump_at = _next_shell
		_refresh_ammo()
	if _pump_at > 0 and now >= _pump_at:
		_pump_at = 0
		_gun_model.pump(false)
		_show_pump.rpc()
		_fire_after = now + int(float(spec.pump_time) * 1000.0)


func _cancel_reload() -> void:
	_reload_until = 0
	_shells_to_load = 0
	_pump_needed = false
	_pump_at = 0
	if is_instance_valid(_gun_model):
		_gun_model.cancel_reload()


func _refresh_ammo() -> void:
	if not is_multiplayer_authority() or combat == null:
		return
	if not Guns.DATA.has(_gun):
		combat.show_ammo("", 0, 0, false)
		return
	var spec: Dictionary = Guns.DATA[_gun]
	combat.show_ammo(spec.name, int(_ammo.get(_gun, spec.capacity)), int(spec.capacity), _reload_until > 0 or _shells_to_load > 0)


# Looking through a scope: the gun and arms are hidden and the scope picture is drawn.
func _scoped() -> bool:
	return is_multiplayer_authority() and health > 0 and _aim > 0.85 and Guns.held(_gun).has("scope") and not photo_view


func _show_scope(on: bool) -> void:
	if not on:
		if _scope_overlay:
			_scope_overlay.visible = false
		return
	if not _scope_overlay:
		_scope_overlay = CanvasLayer.new()
		_scope_overlay.layer = -1 # under the HUD
		var glass := ColorRect.new()
		glass.set_anchors_preset(Control.PRESET_FULL_RECT)
		glass.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var picture := ShaderMaterial.new()
		picture.shader = preload("res://scripts/items/scope.gdshader")
		glass.material = picture
		_scope_overlay.add_child(glass)
		add_child(_scope_overlay)
	_scope_overlay.visible = true
	var size := get_viewport().get_visible_rect().size
	((_scope_overlay.get_child(0) as ColorRect).material as ShaderMaterial).set_shader_parameter("aspect", size.x / maxf(size.y, 1.0))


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
	var origin := gun_muzzle(reach.hand.to_global(Vector3(0.0, 0.08, 0.0)))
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
	var carried: String = props.kind_of(hit.collider.get_meta("prop_name"))
	if mode == "launcher" and (Car.is_car(carried) or Aircraft.is_plane(carried)):
		return # too heavy to carry
	grab_mode = mode
	grab_body = hit.collider
	grab_prop = grab_body.get_meta("prop_name")
	grab_part = grab_body.get_meta("part")
	if mode == "ball":
		grab_local_point = Vector3.ZERO
		_ball_charge = -1.0
	elif mode == "launcher":
		# Hold it by its middle, a short way in front of you.
		grab_local_point = Vector3.ZERO
		grab_distance = LAUNCHER_HOLD_DISTANCE
		if not first_person:
			grab_distance += _third_person_offset.z
	else:
		grab_local_point = grab_body.to_local(hit.position) # the exact spot you clicked on
		grab_distance = maxf(camera.global_position.distance_to(hit.position), GRAB_MIN_DISTANCE)
	grabbing = true
	props.begin_grab(grab_prop, grab_part, grab_local_point, _grab_target())
	grab_rotation_goal = Quaternion(0, 0, 0, 0)
	if mode == "ball":
		return # no beam or outline: it is in your hands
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
	if grab_mode == "ball":
		var eye := global_position + Vector3.UP * (CROUCH_EYE_HEIGHT if crouched else EYE_HEIGHT)
		return eye + Basis.from_euler(Vector3(cam_pitch.rotation.x, cam_yaw.rotation.y, 0.0)) * BALL_HOLD
	return camera.global_position - camera.global_basis.z * grab_distance


# How a basketball leaves your hands: a little above the crosshair, harder the longer
# the button was held.
func _ball_velocity() -> Vector3:
	var aim := (-camera.global_basis.z + Vector3.UP * BALL_LOFT).normalized()
	return aim * lerpf(BALL_SPEED.x, BALL_SPEED.y, clampf(_ball_charge, 0.0, 1.0))


func _throw_ball() -> void:
	var held := grab_prop
	var velocity := _ball_velocity()
	_release_grab()
	props.request_push(held, velocity)
	_shove = SHOVE_TIME # the arms follow through


# While winding up: dots along the path the ball would take if let go now.
func _update_ball_aim(delta: float) -> void:
	var aiming := grabbing and grab_mode == "ball" and _ball_charge >= 0.0 and is_instance_valid(grab_body)
	if is_instance_valid(_ball_arc):
		_ball_arc.visible = aiming
	if not aiming:
		_ball_charge = -1.0
		return
	_ball_charge = minf(_ball_charge + delta / BALL_CHARGE_TIME, 1.0)
	if not is_instance_valid(_ball_arc):
		var dot := SphereMesh.new()
		dot.radius = 0.045
		dot.height = 0.09
		dot.radial_segments = 8
		dot.rings = 4
		var glow := StandardMaterial3D.new()
		glow.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		glow.albedo_color = Color(1.0, 0.78, 0.35)
		dot.material = glow
		var dots := MultiMesh.new()
		dots.transform_format = MultiMesh.TRANSFORM_3D
		dots.mesh = dot
		dots.instance_count = BALL_ARC_DOTS
		_ball_arc = MultiMeshInstance3D.new()
		_ball_arc.multimesh = dots
		_ball_arc.top_level = true
		_ball_arc.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(_ball_arc)
		_ball_arc.global_transform = Transform3D.IDENTITY
	var at := grab_body.global_position
	var velocity := _ball_velocity()
	var fall := Vector3.DOWN * float(ProjectSettings.get_setting("physics/3d/default_gravity"))
	var drag := 1.0 - BALL_ARC_STEP * (float(ProjectSettings.get_setting("physics/3d/default_linear_damp"))
			+ (grab_body as RigidBody3D).linear_damp)
	var query := PhysicsRayQueryParameters3D.create(at, at)
	query.exclude = [get_rid(), (grab_body as CollisionObject3D).get_rid()]
	var space := get_world_3d().direct_space_state
	var shown := 0
	for i in BALL_ARC_DOTS:
		velocity = (velocity + fall * BALL_ARC_STEP) * drag
		var next := at + velocity * BALL_ARC_STEP
		query.from = at
		query.to = next
		var hit := space.intersect_ray(query)
		_ball_arc.multimesh.set_instance_transform(i, Transform3D(Basis(), hit.position if hit else next))
		shown += 1
		if hit:
			break
		at = next
	_ball_arc.multimesh.visible_instance_count = shown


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
	if not is_instance_valid(grab_body) or not grab_body.is_inside_tree() or grab_body.get_meta("prop_kind", "") == "basketball":
		grab_line.hide() # nothing to tether, or a ball in the hands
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
	camera.position = Vector3.ZERO if on else _third_person_offset
	_update_body_visibility()
	_update_name_tag_visibility()
	var limits := FIRST_PERSON_PITCH if on else THIRD_PERSON_PITCH
	cam_pitch.rotation.x = clampf(cam_pitch.rotation.x, limits.x, limits.y)
	if is_instance_valid(_gun_model):
		_gun_model.reparent(_gun_holder(), false)
		_gun_model.set_first_person(_gun_in_view())


func _update_body_visibility() -> void:
	var shadow_mode := GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY if (first_person or _scope_view) and not photo_view else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	var gi_mode := GeometryInstance3D.GI_MODE_DYNAMIC if use_baked_light_probes else GeometryInstance3D.GI_MODE_DISABLED
	for mesh in model_meshes:
		mesh.visible = avatar == null
		mesh.cast_shadow = shadow_mode
		mesh.gi_mode = gi_mode
	if avatar:
		for mesh: MeshInstance3D in avatar.meshes:
			mesh.cast_shadow = shadow_mode
			mesh.gi_mode = gi_mode


func _update_name_tag_visibility() -> void:
	name_tag.visible = health > 0 and not photo_view and not settings.hud_hidden and (not is_multiplayer_authority() or not first_person)


func set_photo_view(active: bool) -> void:
	photo_view = active
	_update_name_tag_visibility()
	_update_body_visibility()
	if is_instance_valid(_gun_model):
		_gun_model.reparent(_gun_holder(), false)
		_gun_model.set_first_person(_gun_in_view())


func set_avatar(asset: Dictionary) -> void:
	if _body_weapon_pose:
		_body_weapon_pose.weapon = null
	_avatar_weapon_pose = null
	if avatar_arms:
		camera.remove_child(avatar_arms)
		avatar_arms.queue_free()
		avatar_arms = null
	if avatar:
		body_pivot.remove_child(avatar)
		avatar.queue_free()
		avatar = null
	if stride and motion:
		stride.active = true
		stride.reset()
		motion.set_model_profiles({})
	if not asset.is_empty() and footstep_skeleton:
		var appearance := AvatarRig.new()
		var turn: int = asset.options.turn
		var angle := turn * PI / 2.0
		body_pivot.add_child(appearance)
		if appearance.fit(asset.rig, AvatarModel.DEFAULT_HEIGHT, angle, footstep_skeleton):
			avatar = appearance
			var feet := PlayerStride.new()
			feet.motion = motion
			feet.body = self
			feet.body_frame = body_pivot
			feet.avatar_bones = asset.rig.bones
			avatar.skeleton.add_child(feet)
			if feet.active:
				avatar.stride = feet
				var profiles: Dictionary = asset.rig.get_or_add("gait_profiles", {})
				if not profiles.has(turn):
					profiles[turn] = avatar.measure_gaits(PlayerMotion.CLIPS, angle)
				motion.set_model_profiles(profiles[turn])
				stride.active = false
			else:
				feet.queue_free()
			_avatar_weapon_pose = WeaponPose.new()
			_avatar_weapon_pose.bone_map = asset.rig.bones
			_avatar_weapon_pose.shoulder_anchored = true
			avatar.skeleton.add_child(_avatar_weapon_pose)
			_avatar_weapon_pose.modification_processed.connect(_on_world_weapon_pose.bind(_avatar_weapon_pose))
			if view_arms:
				var arms := reach.build_view_arms(avatar.meshes, camera, avatar.skeleton, avatar.arm_bones)
				if arms.get_child_count() > 0:
					avatar_arms = arms
					Viewmodel.apply(arms, true)
				else:
					arms.queue_free()
		else:
			appearance.queue_free()
	_update_body_visibility()
	if view_arms:
		_build_view_weapon_pose(asset.rig.bones if avatar_arms else {})


func _build_view_weapon_pose(bones := {}) -> void:
	if is_instance_valid(_view_weapon_pose):
		_view_weapon_pose.queue_free()
	_view_weapon_pose = WeaponPose.new()
	_view_weapon_pose.bone_map = bones
	_view_weapon_pose.active = false
	_view_weapon_pose.move_weapon = true
	var arms := avatar_arms if avatar_arms else view_arms
	arms.add_child(_view_weapon_pose)


func _on_world_weapon_pose(pose: WeaponPose) -> void:
	if pose.move_weapon and is_instance_valid(pose.weapon):
		_update_tool_beam()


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

func _setup_body() -> void:
	var owner_id := get_multiplayer_authority()
	var is_me := is_multiplayer_authority()
	capsule_node = $Capsule
	standing_capsule = capsule_node.shape
	body_pivot = $Body
	model = $Body/Mannequin

	body_material = MannequinLook.shell(color_for(owner_id))
	joint_material = MannequinLook.joints()
	for node in model.find_children("*", "MeshInstance3D", true, false):
		var mesh := node as MeshInstance3D
		mesh.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		model_meshes.append(mesh)
		if mesh.get_surface_override_material_count() > 0:
			mesh.set_surface_override_material(0, body_material) # body
		if mesh.get_surface_override_material_count() > 1:
			mesh.set_surface_override_material(1, joint_material) # joints

	var animator := model.find_child("AnimationPlayer", true, false) as AnimationPlayer
	var skeleton := model.find_child("Skeleton3D", true, false) as Skeleton3D
	if animator:
		motion = $Motion
		motion.setup(animator)

	if skeleton:
		footstep_skeleton = skeleton
		footstep_bones = Vector2i(skeleton.find_bone("DEF-toe.L"), skeleton.find_bone("DEF-toe.R"))
		_head_bone = skeleton.find_bone("DEF-head")
		stride = PlayerStride.new()
		stride.motion = motion
		stride.body = self
		skeleton.add_child(stride)
		look_modifier = PlayerLook.new()
		look_modifier.motion = motion
		skeleton.add_child(look_modifier)
		reach = PlayerReach.new()
		skeleton.add_child(reach)
		grab_pose = PlayerGrip.new()
		skeleton.add_child(grab_pose)
		_body_weapon_pose = WeaponPose.new()
		_body_weapon_pose.shoulder_anchored = true
		skeleton.add_child(_body_weapon_pose)
		_body_weapon_pose.modification_processed.connect(_on_world_weapon_pose.bind(_body_weapon_pose))

	name_tag = $NameTag
	name_tag.text = ("Host" if owner_id == 1 else "Guest") + (" (you)" if is_me else "")
	_update_name_tag_visibility()


# The number the Esc menu and the console's "tp" know this player by (0: not known yet).
func set_number(number: int) -> void:
	var owner_id := get_multiplayer_authority()
	name_tag.text = ("Host" if owner_id == 1 else "Guest") + (" %d" % number if number > 1 else "") \
			+ (" (you)" if is_multiplayer_authority() else "")


# The console's "tp": go somewhere else in one go, facing `facing` if one is given. Not
# from a seat, and not while knocked out.
func teleport(to: Vector3, facing := NAN) -> bool:
	if not is_multiplayer_authority() or seated_prop != "" or not chair_seat.is_empty() or health <= 0:
		return false
	_release_grab()
	velocity = Vector3.ZERO
	blast_kick = Vector3.ZERO
	fall_speed = 0.0
	global_position = to
	vclip_start = to
	if not is_nan(facing):
		cam_yaw.rotation.y = facing
	_arrive()
	return true


# The first-person arms copy the body's colours (they keep their own fading copies).
func _recolor_view_arms() -> void:
	if not view_arms:
		return
	for mesh: MeshInstance3D in view_arms.find_children("*", "MeshInstance3D", true, false):
		for surface in mesh.get_surface_override_material_count():
			var copy := mesh.get_surface_override_material(surface) as ShaderMaterial
			if copy == null or not copy.has_meta(&"source"):
				continue
			var faded: StandardMaterial3D = copy.get_meta(&"source")
			var body: Material = faded.get_meta(&"from", null)
			if body is StandardMaterial3D:
				faded.albedo_color = body.albedo_color
				Viewmodel.refresh(copy)


# The secret protogen look: a dark suit with glowing joints in this player's color,
# plus the visor head, ears, fluff and tail from protogen.gd.
func set_protogen(on: bool) -> void:
	var skeleton := model.find_child("Skeleton3D", true, false) as Skeleton3D if model else null
	if on == protogen or skeleton == null:
		return
	protogen = on
	var color := color_for(get_multiplayer_authority())
	body_material.albedo_color = Protogen.SUIT if on else color
	joint_material.albedo_color = color if on else Color(0.12, 0.12, 0.14)
	_recolor_view_arms()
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


static func color_for(id: int) -> Color:
	if id == 1:
		return Color(0.25, 0.55, 1.0) # host is blue
	# Everyone else gets one of these (picked from their network ID), never the host's blue.
	var palette := [Color(1.0, 0.55, 0.15), Color(0.35, 0.85, 0.35), Color(0.9, 0.25, 0.3),
			Color(0.75, 0.4, 0.95), Color(0.95, 0.85, 0.25)]
	return palette[id % palette.size()]
