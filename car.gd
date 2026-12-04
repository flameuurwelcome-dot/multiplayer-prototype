extends RefCounted

## Host-side suspension and tire forces on one chassis. Guests receive the chassis
## pose, steering, and four wheel heights through the regular prop snapshots.

const SEDAN := preload("res://assets/vehicles/sedan.glb")
const WHEEL_NAMES := ["FL Wheel", "FR Wheel", "BL Wheel", "BR Wheel"]
const MASS := 1420.0
const MODEL_DROP := 0.58
const WHEEL_RADIUS := 0.3044
const WHEELBASE := 2.61
const HALF_TRACK := 0.708
const MOUNT_Y := -0.035
const REST_LENGTH := 0.33
const BUMP_STOP := 0.09
const SPRING := 38000.0
const COMPRESSION_DAMPING := 5200.0
const REBOUND_DAMPING := 6400.0
const ENGINE_FORCE := 7900.0
const TOP_SPEED := 37.0
const REVERSE_SPEED := 9.0
const MAX_STEER := 0.51
const STEER_SPEED := 2.5
const FLIP_RESET_TIME := 2.5

const SEAT := Vector3(-0.39, -0.69, 0.12) # mannequin root when seated
const EXIT_SPOT := Vector3(-1.85, -0.54, 0.12)
const SEATED_EYE_HEIGHT := 1.24


static func build(prop: Node3D, where: Transform3D, simulate: bool) -> Array:
	var car := RigidBody3D.new()
	car.name = "chassis"
	car.mass = MASS
	car.continuous_cd = true
	car.center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	car.center_of_mass = Vector3(0.0, -0.12, -0.13)
	car.angular_damp = 0.45
	if simulate:
		car.contact_monitor = true
		car.max_contacts_reported = 3
	else:
		car.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
		car.freeze = true

	var shape := ConvexPolygonShape3D.new()
	var points := PackedVector3Array()
	for side in [-1.0, 1.0]:
		for vertex: Vector3 in [
			Vector3(0.81, -0.40, -2.06), Vector3(0.83, -0.40, 2.06),
			Vector3(0.94, 0.10, -2.08), Vector3(0.94, 0.19, 2.05),
			Vector3(0.69, 0.71, -0.71), Vector3(0.68, 0.71, 0.79),
		]:
			points.append(Vector3(vertex.x * side, vertex.y, vertex.z))
	shape.points = points
	var collision := CollisionShape3D.new()
	collision.shape = shape
	car.add_child(collision)

	var model := SEDAN.instantiate() as Node3D
	var shell := model.get_node("Sedan") as MeshInstance3D
	shell.position.y = -MODEL_DROP
	car.add_child(model)

	var wheels: Array[MeshInstance3D] = []
	for wheel_name in WHEEL_NAMES:
		var wheel := shell.get_node(wheel_name) as MeshInstance3D
		var mounted := wheel.position + shell.position
		wheel.owner = null
		shell.remove_child(wheel)
		car.add_child(wheel)
		wheel.position = mounted
		wheels.append(wheel)
	prop.set_meta("wheels", wheels)
	prop.set_meta("steering", 0.0)
	prop.set_meta("wheel_spin", PackedFloat32Array([0.0, 0.0, 0.0, 0.0]))

	prop.add_child(car)
	car.global_transform = where.translated_local(Vector3.UP * 0.65)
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

	var velocity := car.linear_velocity
	var forward_speed := forward_speed_of(car)
	var brake_requested := parked or brake or throttle * forward_speed < -0.65
	var drive_force := 0.0
	if not brake_requested:
		var max_speed := TOP_SPEED if throttle >= 0.0 else REVERSE_SPEED
		var push := ENGINE_FORCE if throttle >= 0.0 else ENGINE_FORCE * 0.65
		drive_force = throttle * push * maxf(0.0, 1.0 - absf(forward_speed) / max_speed)
	car.apply_central_force(-velocity * (19.0 + 0.84 * velocity.length()))

	# Keep the full steering range for parking and limit lateral acceleration at speed.
	var turning_speed := absf(forward_speed)
	var steering_limit := minf(MAX_STEER, atan(WHEELBASE * 8.3 / maxf(1.0, turning_speed * turning_speed)))
	var steering := move_toward(steering_of(prop), -steer * steering_limit, STEER_SPEED * delta)
	prop.set_meta("steering", steering)

	var space := car.get_world_3d().direct_space_state
	var basis := car.global_basis.orthonormalized()
	var query := PhysicsRayQueryParameters3D.create(Vector3.ZERO, Vector3.ZERO, car.collision_mask, [car.get_rid()])
	var wheels: Array[MeshInstance3D] = prop.get_meta("wheels")
	var spin: PackedFloat32Array = prop.get_meta("wheel_spin")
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
			var load := clampf((REST_LENGTH - extension) * SPRING + compression_rate * damper, 0.0, MASS * 12.0)
			var forward := wheel_forward.slide(normal).normalized()
			var lateral := forward.cross(normal)
			rolling_speed = tire_velocity.dot(forward)
			var drive := drive_force * 0.5 if i >= 2 else 0.0
			if brake_requested:
				drive = -rolling_speed * MASS / (4.0 * delta)
			elif is_zero_approx(throttle):
				drive = -rolling_speed * 60.0
			var slip_force := lateral * (-tire_velocity.dot(lateral) * MASS / 0.42)
			var grip := (forward * drive + slip_force).limit_length(load * (1.08 if i < 2 else 1.13))
			var force := normal * load + grip
			car.apply_force(force, contact_offset)
			if hit_body and not hit_body.freeze:
				hit_body.apply_force(-force, ground - hit_body.global_position)
		wheel.position.y = MOUNT_Y - extension
		spin[i] = wrapf(spin[i] - rolling_speed * delta / WHEEL_RADIUS, -PI, PI)
		_pose_wheel(wheel, i, steering, spin[i])
	prop.set_meta("wheel_spin", spin)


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
