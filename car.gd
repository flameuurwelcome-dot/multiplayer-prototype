extends RefCounted

## The car. On the host it is a real vehicle (Godot's VehicleBody3D): one heavy body
## on four sprung wheels with tire grip, an engine on the rear wheels, steering on the
## front ones and brakes on all four. Everyone else gets a frozen copy of the body that
## follows the host (like every prop), with its wheels turned and spun to match.
##
## props.gd owns cars like any other prop. The driver sends throttle/steer/brake to the
## host every frame (see props.gd), and the host calls apply_drive().
## Only one body goes over the network (the car); the wheels' steering and suspension
## ride along as wheel_state().
##
## The front of the car is -Z.

const CHASSIS_SIZE := Vector3(1.6, 0.45, 3.4)
const CHASSIS_Y := 0.85 # center height when sitting on its wheels
const MASS := 900.0
const WHEEL_RADIUS := 0.42
const WHEEL_X := 1.0 # half the distance between left and right wheels
const WHEEL_Y := -0.2 # where the suspension is attached, below the chassis center
const AXLE_Z := 1.25 # how far the axles sit in front of / behind the middle
const SEAT := Vector3(-0.35, -0.2, 0.25) # driver's feet, relative to the chassis center
const EXIT_SPOT := Vector3(-2.1, -0.75, 0.25) # where the driver steps out (left side)

const ENGINE_FORCE := 5500.0 # newtons at the rear wheels, fading out toward top speed
const TOP_SPEED := 26.0 # m/s (about 95 km/h)
const REVERSE_SPEED := 8.0
const BRAKE := 40.0 # Space, or S/W against the way it's rolling
const COAST_BRAKE := 1.5 # engine braking with no keys pressed
const PARK_BRAKE := 60.0 # nobody in it
const MAX_STEER := 0.55 # radians at a standstill...
const STEER_FALLOFF_SPEED := 8.0 # ...halved by this speed (m/s) and much less at top speed, like a real car
const STEER_SPEED := 2.2 # radians per second the steering wheel turns
const FLIP_RESET_TIME := 2.5 # seconds on its roof (and nearly still) before it rights itself

# Wheel spots: front-left, front-right, rear-left, rear-right (chassis space).
const WHEELS := [Vector3(-WHEEL_X, WHEEL_Y, -AXLE_Z), Vector3(WHEEL_X, WHEEL_Y, -AXLE_Z),
		Vector3(-WHEEL_X, WHEEL_Y, AXLE_Z), Vector3(WHEEL_X, WHEEL_Y, AXLE_Z)]


static func build(prop: Node3D, where: Transform3D, simulate: bool) -> Array:
	var paint := Color(0.85, 0.18, 0.16)
	var dark := Color(0.12, 0.12, 0.13)
	var metal := Color(0.55, 0.56, 0.58)

	var chassis: RigidBody3D = VehicleBody3D.new() if simulate else RigidBody3D.new()
	chassis.name = "chassis"
	chassis.mass = MASS
	chassis.continuous_cd = true
	if simulate:
		# Weight low down, like a real car with its engine and floor at the bottom.
		chassis.center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
		chassis.center_of_mass = Vector3(0, -0.35, 0)
		chassis.contact_monitor = true # for crash sounds (props.gd)
		chassis.max_contacts_reported = 1
	else:
		chassis.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
		chassis.freeze = true
	var collision := CollisionShape3D.new()
	collision.shape = _box_shape(CHASSIS_SIZE)
	chassis.add_child(collision)
	var body_mesh := MeshInstance3D.new()
	body_mesh.mesh = _box_mesh(CHASSIS_SIZE)
	body_mesh.material_override = _material(paint)
	chassis.add_child(body_mesh)
	_add_trim(chassis, dark, metal)

	var wheels := []
	for i in WHEELS.size():
		var wheel: Node3D
		if simulate:
			var real := VehicleWheel3D.new()
			real.use_as_steering = i < 2
			real.use_as_traction = i >= 2 # rear-wheel drive
			real.wheel_radius = WHEEL_RADIUS
			real.wheel_rest_length = 0.3
			real.suspension_travel = 0.25
			real.suspension_stiffness = 32.0
			real.suspension_max_force = 30000.0
			real.damping_compression = 2.2
			real.damping_relaxation = 2.8
			real.wheel_friction_slip = 3.2 if i < 2 else 3.6 # a little more grip at the back: steady, not twitchy
			real.wheel_roll_influence = 0.08 # leans in corners without tipping over
			wheel = real
		else:
			wheel = Node3D.new() # turned and spun by animate_copy()
		wheel.name = "wheel_%d" % i
		wheel.position = WHEELS[i]
		_add_tire(wheel, dark, metal)
		chassis.add_child(wheel)
		wheels.append(wheel)
	prop.set_meta("wheels", wheels)

	prop.add_child(chassis)
	chassis.global_transform = where * Transform3D(Basis(), Vector3(0, CHASSIS_Y, 0))
	return [chassis]


# Host only, every physics frame: turn the driver's keys into engine, brake and steering.
# throttle: -1 (reverse) .. 1 (forward), steer: -1 (left) .. 1 (right). parked: nobody in it.
static func apply_drive(prop: Node3D, throttle: float, steer: float, brake: bool, parked: bool, delta: float) -> void:
	var bodies: Array = prop.get_meta("bodies", [])
	if bodies.is_empty() or not bodies[0] is VehicleBody3D:
		return
	var car: VehicleBody3D = bodies[0]
	if car.freeze:
		return
	var forward_speed := forward_speed_of(car)
	if throttle != 0.0 or steer != 0.0:
		car.sleeping = false

	var engine := 0.0
	var braking := COAST_BRAKE
	if parked:
		braking = PARK_BRAKE
	elif brake:
		braking = BRAKE
	elif throttle > 0.0:
		if forward_speed < -1.0:
			braking = BRAKE # rolling backwards: W brakes first
		else:
			engine = throttle * ENGINE_FORCE * clampf(1.0 - forward_speed / TOP_SPEED, 0.0, 1.0)
			braking = 0.0
	elif throttle < 0.0:
		if forward_speed > 1.0:
			braking = BRAKE # S brakes first, then reverses
		else:
			engine = throttle * ENGINE_FORCE * 0.6 * clampf(1.0 + forward_speed / REVERSE_SPEED, 0.0, 1.0)
			braking = 0.0
	car.engine_force = -engine # the vehicle's own forward is +Z, ours is -Z
	car.brake = braking

	# The steering wheel turns at a steady rate, and less far the faster you go.
	var reach := MAX_STEER / (1.0 + pow(forward_speed / STEER_FALLOFF_SPEED, 2.0))
	car.steering = move_toward(car.steering, -steer * reach, STEER_SPEED * delta)

	# Stuck on its roof or side: after a moment, flip it back onto its wheels.
	var flipped := car.global_basis.y.y < 0.3 and car.linear_velocity.length() < 2.0
	var flipped_for: float = prop.get_meta("flipped_for", 0.0) + delta if flipped else 0.0
	prop.set_meta("flipped_for", flipped_for)
	if flipped_for > FLIP_RESET_TIME:
		prop.set_meta("flipped_for", 0.0)
		var facing := -car.global_basis.z
		facing.y = 0.0
		var yaw := atan2(-facing.x, -facing.z) if facing.length() > 0.01 else 0.0
		car.global_transform = Transform3D(Basis(Vector3.UP, yaw), car.global_position + Vector3.UP * 1.2)
		car.linear_velocity = Vector3.ZERO
		car.angular_velocity = Vector3.ZERO


# Speed along the car's nose (m/s, negative when reversing).
static func forward_speed_of(car: RigidBody3D) -> float:
	return -(car.global_basis.orthonormalized().inverse() * car.linear_velocity).z


# Host: what the copies need to draw the wheels: [steering, wheel heights x4].
static func wheel_state(prop: Node3D) -> Array:
	var bodies: Array = prop.get_meta("bodies", [])
	if bodies.is_empty() or not bodies[0] is VehicleBody3D:
		return []
	var state := [(bodies[0] as VehicleBody3D).steering]
	for wheel: Node3D in prop.get_meta("wheels", []):
		state.append(wheel.position.y)
	return state


# Copies (not the host), every physics frame: steer, bounce and roll the wheels.
static func animate_copy(prop: Node3D, delta: float) -> void:
	var bodies: Array = prop.get_meta("bodies", [])
	if bodies.is_empty() or delta <= 0.0:
		return
	var car: Node3D = bodies[0]
	var state: Array = prop.get_meta("wheel_state", [])
	var last: Vector3 = prop.get_meta("last_position", car.global_position)
	prop.set_meta("last_position", car.global_position)
	var forward_speed := -(car.global_basis.orthonormalized().inverse() * (car.global_position - last) / delta).z
	var spin: float = prop.get_meta("spin", 0.0) - forward_speed / WHEEL_RADIUS * delta
	spin = wrapf(spin, -PI, PI)
	prop.set_meta("spin", spin)
	var wheels: Array = prop.get_meta("wheels", [])
	for i in wheels.size():
		var wheel: Node3D = wheels[i]
		if state.size() == 5:
			wheel.position.y = lerpf(wheel.position.y, state[i + 1], clampf(delta * 15.0, 0.0, 1.0))
		var steering: float = state[0] if state.size() == 5 and i < 2 else 0.0
		wheel.basis = Basis(Vector3.UP, steering) * Basis(Vector3.RIGHT, spin)


# Host: steering angle (for the car test).
static func steering_of(prop: Node3D) -> float:
	var bodies: Array = prop.get_meta("bodies", [])
	return (bodies[0] as VehicleBody3D).steering if not bodies.is_empty() and bodies[0] is VehicleBody3D else 0.0


static func _add_tire(wheel: Node3D, dark: Color, metal: Color) -> void:
	var sideways := Basis(Vector3.BACK, PI / 2.0) # a cylinder (Y axis) turned to lie along X
	var tire := MeshInstance3D.new()
	var tire_mesh := CylinderMesh.new()
	tire_mesh.top_radius = WHEEL_RADIUS
	tire_mesh.bottom_radius = WHEEL_RADIUS
	tire_mesh.height = 0.3
	tire_mesh.radial_segments = 24
	tire.mesh = tire_mesh
	tire.basis = sideways
	tire.material_override = _material(dark)
	wheel.add_child(tire)
	var cap := MeshInstance3D.new()
	var cap_mesh := CylinderMesh.new()
	cap_mesh.top_radius = 0.2
	cap_mesh.bottom_radius = 0.2
	cap_mesh.height = 0.32
	cap.mesh = cap_mesh
	cap.basis = sideways
	cap.material_override = _material(metal)
	wheel.add_child(cap)
	# A spoke, so you can see the wheel turning.
	var spoke := MeshInstance3D.new()
	spoke.mesh = _box_mesh(Vector3(0.34, 0.5, 0.08))
	spoke.material_override = _material(metal)
	wheel.add_child(spoke)


# Looks only (no collision): a windshield, a seat, bumpers and axles.
static func _add_trim(chassis: RigidBody3D, dark: Color, metal: Color) -> void:
	var glass := StandardMaterial3D.new()
	glass.albedo_color = Color(0.55, 0.75, 0.9, 0.55)
	glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	var shield := MeshInstance3D.new()
	shield.mesh = _box_mesh(Vector3(1.5, 0.55, 0.05))
	shield.material_override = glass
	shield.position = Vector3(0, 0.45, -0.55)
	shield.rotation.x = -0.35
	chassis.add_child(shield)
	var seat_back := MeshInstance3D.new()
	seat_back.mesh = _box_mesh(Vector3(0.6, 0.6, 0.12))
	seat_back.material_override = _material(dark)
	seat_back.position = Vector3(SEAT.x, 0.5, SEAT.z + 0.45)
	chassis.add_child(seat_back)
	for side in [-1.0, 1.0]:
		var bumper := MeshInstance3D.new()
		bumper.mesh = _box_mesh(Vector3(1.7, 0.16, 0.12))
		bumper.material_override = _material(dark)
		bumper.position = Vector3(0, -0.1, side * (CHASSIS_SIZE.z * 0.5 + 0.05))
		chassis.add_child(bumper)
		var axle := MeshInstance3D.new()
		var axle_mesh := CylinderMesh.new()
		axle_mesh.top_radius = 0.06
		axle_mesh.bottom_radius = 0.06
		axle_mesh.height = WHEEL_X * 2.0
		axle.mesh = axle_mesh
		axle.basis = Basis(Vector3.BACK, PI / 2.0)
		axle.position = Vector3(0, WHEEL_Y - 0.15, side * AXLE_Z)
		axle.material_override = _material(metal)
		chassis.add_child(axle)


static func _material(color: Color) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	return material


static func _box_shape(size: Vector3) -> BoxShape3D:
	var shape := BoxShape3D.new()
	shape.size = size
	return shape


static func _box_mesh(size: Vector3) -> BoxMesh:
	var mesh := BoxMesh.new()
	mesh.size = size
	return mesh
