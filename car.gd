extends RefCounted

## Host-side suspension and tire forces on one chassis. Guests receive the chassis
## pose, steering, and four wheel heights through the regular prop snapshots.

const PropEffects := preload("res://prop_effects.gd")
const SCENES := {
	"car": preload("res://scenes/props/car.tscn"),
	"drift_car": preload("res://scenes/props/drift_car.tscn"),
}
# What differs between the cars. grip: how much of a tyre's load it can hold before it
# slides, [front, rear]. ease: sideways acceleration (m/s^2) the steering allows at speed.
# handbrake: Space locks only the rear wheels, which then drag with this much of their
# load, so the tail steps out (without it Space brakes all four wheels). power: the share
# of the rear tyres' sideways hold that full throttle takes away once the car is sliding,
# so a slide lasts while you keep your foot down. drift: how far (radians) the tail may hang out; the front
# wheels turn into the slide by themselves to hold it there.
const TUNING := {
	"car": {"engine": 7900.0, "top_speed": 37.0, "grip": [1.08, 1.13], "steer": 0.51, "ease": 8.3},
	"drift_car": {"engine": 15000.0, "top_speed": 62.0, "grip": [1.2, 1.45], "steer": 0.64, "ease": 9.0,
			"handbrake": 0.55, "power": 0.85, "drift": 0.62},
}
const HANDBRAKE_TURN := 5.0 # how hard Space + steering swings the tail round (per kg)
const HANDBRAKE_CALM := 5.0 # and how firmly it stops swinging once it is out
const WHEEL_NAMES := ["FL Wheel", "FR Wheel", "BL Wheel", "BR Wheel"]
const WHEEL_RADIUS := 0.3044
const WHEELBASE := 2.61
const HALF_TRACK := 0.708
const MOUNT_Y := -0.035
const REST_LENGTH := 0.33
const BUMP_STOP := 0.09
const SPRING := 38000.0
const COMPRESSION_DAMPING := 5200.0
const REBOUND_DAMPING := 6400.0
const REVERSE_SPEED := 9.0
const STEER_SPEED := 2.5
const SKID_SPEED := 3.2 # rear tyres sliding sideways this fast (m/s) leave smoke
const FLIP_RESET_TIME := 2.5

const SEAT := Vector3(-0.39, -0.69, 0.12) # mannequin root when seated
const EXIT_SPOT := Vector3(-1.85, -0.54, 0.12)
const SEATED_EYE_HEIGHT := 1.24


static func is_car(kind: String) -> bool:
	return TUNING.has(kind)


static func build(prop: Node3D, where: Transform3D, simulate: bool) -> Array:
	var car := (SCENES[prop.get_meta("kind")] as PackedScene).instantiate() as RigidBody3D
	car.transform = where * car.transform
	if not simulate:
		car.contact_monitor = false
		car.max_contacts_reported = 0
		car.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
		car.freeze = true

	var wheels: Array[MeshInstance3D] = []
	for wheel_name in WHEEL_NAMES:
		wheels.append(car.get_node(wheel_name))
	prop.set_meta("wheels", wheels)
	prop.set_meta("steering", 0.0)
	prop.set_meta("wheel_spin", PackedFloat32Array([0.0, 0.0, 0.0, 0.0]))

	prop.add_child(car)
	return [car]


static func apply_drive(prop: Node3D, throttle: float, steer: float, brake: bool, parked: bool, delta: float) -> void:
	var car: RigidBody3D = prop.get_meta("bodies")[0]
	if car.freeze:
		return
	if _recover_upside_down(prop, car, delta):
		return
	if car.sleeping:
		if throttle == 0.0 and steer == 0.0:
			return
		car.sleeping = false

	var tune: Dictionary = TUNING[prop.get_meta("kind")]
	var velocity := car.linear_velocity
	var forward_speed := forward_speed_of(car)
	var handbrake := brake and not parked and tune.has("handbrake")
	var brake_requested := parked or (brake and not handbrake) or throttle * forward_speed < -0.65
	var drive_force := 0.0
	if not brake_requested and not handbrake:
		var max_speed: float = tune.top_speed if throttle >= 0.0 else REVERSE_SPEED
		var push: float = tune.engine if throttle >= 0.0 else float(tune.engine) * 0.65
		drive_force = throttle * push * maxf(0.0, 1.0 - absf(forward_speed) / max_speed)
	car.apply_central_force(-velocity * (19.0 + 0.84 * velocity.length()))

	# Keep the full steering range for parking and limit lateral acceleration at speed.
	var turning_speed := absf(forward_speed)
	var steering_limit := minf(float(tune.steer), atan(WHEELBASE * float(tune.ease) / maxf(1.0, turning_speed * turning_speed)))
	var basis := car.global_basis.orthonormalized()
	var steer_to := -steer * steering_limit
	var steer_speed := STEER_SPEED
	var slip := 0.0
	var sliding := 0.0
	if tune.has("drift") and forward_speed > 1.0:
		# Sliding: how far the car's travel has swung off its nose. The wheels follow the
		# travel (opposite lock) and steer into the turn less the wider the slide gets.
		slip = (-basis.z).signed_angle_to(velocity.slide(basis.y), basis.y)
		sliding = smoothstep(0.14, 0.35, absf(slip)) * clampf((velocity.length() - 3.0) / 3.0, 0.0, 1.0)
		steer_to = -steer * lerpf(steering_limit, float(tune.steer), sliding) * (1.0 - absf(slip) / float(tune.drift))
		steer_to = clampf(steer_to + slip * sliding, -float(tune.steer), float(tune.steer))
		steer_speed *= 1.0 + 2.0 * sliding
	var steering := move_toward(steering_of(prop), steer_to, steer_speed * delta)
	prop.set_meta("steering", steering)

	var space := car.get_world_3d().direct_space_state
	var query := PhysicsRayQueryParameters3D.create(Vector3.ZERO, Vector3.ZERO, car.collision_mask, [car.get_rid()])
	var wheels: Array[MeshInstance3D] = prop.get_meta("wheels")
	var spin: PackedFloat32Array = prop.get_meta("wheel_spin")
	var rear_down := false
	for i in wheels.size():
		var wheel := wheels[i]
		var mount := car.to_global(Vector3(wheel.position.x, MOUNT_Y, wheel.position.z))
		query.from = mount
		query.to = mount - basis.y * (REST_LENGTH + WHEEL_RADIUS)
		var hit := space.intersect_ray(query)
		var extension := REST_LENGTH
		var wheel_forward := -basis.z.rotated(basis.y, _wheel_yaw(i, steering))
		var rolling_speed := forward_speed if i >= 2 and not brake_requested and throttle != 0.0 else 0.0
		if not hit.is_empty():
			var ground: Vector3 = hit.position
			var normal: Vector3 = hit.normal
			extension = maxf(BUMP_STOP, mount.distance_to(ground) - WHEEL_RADIUS)
			var contact_offset := ground - car.global_position
			var tire_velocity := velocity + car.angular_velocity.cross(ground - car.to_global(car.center_of_mass))
			var hit_body := hit.collider as RigidBody3D
			if hit_body:
				tire_velocity -= hit_body.linear_velocity + hit_body.angular_velocity.cross(ground - hit_body.global_position)
			var compression_rate := -tire_velocity.dot(normal)
			var damper := COMPRESSION_DAMPING if compression_rate >= 0.0 else REBOUND_DAMPING
			var load := clampf((REST_LENGTH - extension) * SPRING + compression_rate * damper, 0.0, car.mass * 12.0)
			var forward := wheel_forward.slide(normal).normalized()
			var lateral := forward.cross(normal)
			rolling_speed = tire_velocity.dot(forward)
			var drive := drive_force * 0.5 if i >= 2 else 0.0
			var locked := brake_requested or (handbrake and i >= 2)
			if locked:
				drive = -rolling_speed * car.mass / (4.0 * delta)
			elif is_zero_approx(throttle):
				drive = -rolling_speed * 60.0
			var slip_force := lateral * (-tire_velocity.dot(lateral) * car.mass / 0.42)
			# A tyre has one budget for pushing forward and holding sideways.
			var budget: float = load * float(tune.grip[0 if i < 2 else 1])
			var slide := tire_velocity.slide(normal)
			var grip: Vector3
			if handbrake and i >= 2 and slide.length_squared() > 1.0:
				# A locked wheel just drags, straight against the way it is sliding: little
				# sideways hold while the car runs straight, more as the tail comes round.
				grip = -slide.normalized() * load * float(tune.handbrake)
			else:
				if tune.has("power") and not locked:
					grip = forward * drive + slip_force.limit_length(budget * (1.0 - float(tune.power) * absf(throttle) * sliding))
				else:
					grip = (forward * drive + slip_force).limit_length(budget)
			var force := normal * load + grip
			car.apply_force(force, contact_offset)
			if hit_body and not hit_body.freeze:
				hit_body.apply_force(-force, ground - hit_body.global_position)
			if handbrake and i >= 2:
				rolling_speed = 0.0 # locked wheels don't turn
			rear_down = rear_down or i >= 2
		wheel.position.y = MOUNT_Y - extension
		spin[i] = wrapf(spin[i] - rolling_speed * delta / WHEEL_RADIUS, -PI, PI)
		_pose_wheel(wheel, i, steering, spin[i])
	prop.set_meta("wheel_spin", spin)
	if rear_down and steer != 0.0 and (handbrake or (throttle > 0.0 and sliding > 0.5 and slip * steer > 0.0)):
		# Space + steering throws the tail out as far as the widest slide and holds it
		# there. Once it is out, throttle + steering keeps it out without Space.
		var out := slip * signf(steer) / float(tune.drift)
		var turn := -steer * HANDBRAKE_TURN * clampf(1.0 - out, -1.5, 1.0) * clampf(forward_speed / 6.0, 0.0, 1.0)
		var calm := -car.angular_velocity.dot(basis.y) * HANDBRAKE_CALM * clampf(out, 0.0, 1.0)
		car.apply_torque(basis.y * (car.mass * (turn + calm)))


static func _recover_upside_down(prop: Node3D, car: RigidBody3D, delta: float) -> bool:
	var flipped := car.global_basis.y.y < 0.25 and car.linear_velocity.length_squared() < 4.0
	var flipped_for: float = prop.get_meta("flipped_for", 0.0) + delta if flipped else 0.0
	prop.set_meta("flipped_for", flipped_for)
	if flipped_for <= FLIP_RESET_TIME:
		return false
	prop.set_meta("flipped_for", 0.0)
	var facing := car.global_basis.z
	var yaw := atan2(facing.x, facing.z)
	var pose := Transform3D(Basis(Vector3.UP, yaw), car.global_position + Vector3.UP * 1.35)
	car.global_transform = pose
	PhysicsServer3D.body_set_state(car.get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM, pose)
	car.linear_velocity = Vector3.ZERO
	car.angular_velocity = Vector3.ZERO
	car.sleeping = false
	car.reset_physics_interpolation()
	return true


static func forward_speed_of(car: RigidBody3D) -> float:
	return -car.linear_velocity.dot(car.global_basis.z.normalized())


static func wheel_state(prop: Node3D) -> Array:
	var state := [steering_of(prop)]
	for wheel: Node3D in prop.get_meta("wheels"):
		state.append(wheel.position.y)
	return state


# Every computer: smoke from the rear tyres while the tail is sliding sideways. Worked out
# from how the body moved since the last physics frame, so guests' copies smoke too.
static func skid(prop: Node3D, delta: float) -> void:
	var car: Node3D = prop.get_meta("bodies")[0]
	var rear := car.to_global(Vector3(0.0, -0.55, WHEELBASE * 0.5))
	var last: Vector3 = prop.get_meta("last_rear", rear)
	prop.set_meta("last_rear", rear)
	var wait: float = maxf(float(prop.get_meta("skid_wait", 0.0)) - delta, 0.0)
	prop.set_meta("skid_wait", wait)
	var slide := absf((rear - last).dot(car.global_basis.x.normalized())) / maxf(delta, 0.001)
	if slide < SKID_SPEED or slide > 80.0 or wait > 0.0 or car.global_basis.y.y < 0.6:
		return
	var wheels: Array[MeshInstance3D] = prop.get_meta("wheels")
	var ground := wheels[2].global_position.y - WHEEL_RADIUS
	var query := PhysicsRayQueryParameters3D.create(rear + Vector3.UP * 0.3, rear + Vector3.DOWN * 0.5)
	if car is CollisionObject3D:
		query.exclude = [(car as CollisionObject3D).get_rid()]
	if car.get_world_3d().direct_space_state.intersect_ray(query).is_empty():
		return # in the air
	prop.set_meta("skid_wait", 0.07)
	for i in [2, 3]:
		var at := Vector3(wheels[i].global_position.x, ground + 0.08, wheels[i].global_position.z)
		PropEffects.puff(car, at, clampf(slide / 9.0, 0.5, 1.6))


static func animate_copy(prop: Node3D, delta: float) -> void:
	var car: Node3D = prop.get_meta("bodies")[0]
	var state: Array = prop.get_meta("wheel_state", [])
	var last: Vector3 = prop.get_meta("last_position", car.global_position)
	prop.set_meta("last_position", car.global_position)
	var travel := -(car.global_position - last).dot(car.global_basis.z.normalized())
	var spin: float = wrapf(prop.get_meta("spin", 0.0) - travel / WHEEL_RADIUS, -PI, PI)
	prop.set_meta("spin", spin)
	var wheels: Array[MeshInstance3D] = prop.get_meta("wheels")
	for i in wheels.size():
		var wheel := wheels[i]
		if state.size() == 5:
			wheel.position.y = lerpf(wheel.position.y, state[i + 1], clampf(delta * 18.0, 0.0, 1.0))
		_pose_wheel(wheel, i, state[0] if state.size() == 5 else 0.0, spin)


static func steering_of(prop: Node3D) -> float:
	return prop.get_meta("steering", 0.0)


static func _wheel_yaw(index: int, steering: float) -> float:
	# The inside front wheel follows a smaller circle than the outside wheel.
	if index >= 2 or is_zero_approx(steering):
		return 0.0
	var radius := WHEELBASE / tan(absf(steering))
	var side := -1.0 if index == 0 else 1.0
	return signf(steering) * atan(WHEELBASE / (radius + side * signf(steering) * HALF_TRACK))


static func _pose_wheel(wheel: Node3D, index: int, steering: float, spin: float) -> void:
	wheel.basis = Basis(Vector3.UP, _wheel_yaw(index, steering)) * Basis(Vector3.RIGHT, spin)
