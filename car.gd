extends RefCounted

## A very basic car made of real physics parts: a chassis, a front and a rear axle,
## and four wheels. The rear axle is bolted to the chassis; the front axle swings on
## a pin to steer (like a go-kart / wagon); each wheel spins on its axle with a motor.
##
## props.gd owns cars like any other prop: the host simulates them, everyone else gets
## copies that follow. The driver sends throttle/steer to the host (see props.gd).
##
## Part order (also what goes over the network):
##   0 chassis, 1 front axle, 2 rear axle, 3 front-left, 4 front-right, 5 rear-left, 6 rear-right wheel

const CHASSIS_SIZE := Vector3(1.6, 0.45, 3.4)
const CHASSIS_Y := 0.85 # center height when sitting on its wheels
const WHEEL_RADIUS := 0.42
const WHEEL_X := 1.25 # half the distance between left and right wheels
const AXLE_Z := 1.25 # how far the axles sit in front of / behind the middle
const SEAT := Vector3(-0.35, -0.2, 0.25) # driver's feet, relative to the chassis center
const EXIT_SPOT := Vector3(-2.1, -0.75, 0.25) # where the driver steps out (left side)

const MAX_STEER := 0.45 # radians the front axle can swing either way
const STEER_RATE := 10.0
const MAX_WHEEL_SPIN := 36.0 # radians/second, about 15 m/s
const DRIVE_IMPULSE := 4.0
const BRAKE_IMPULSE := 6.0
const ROLL_IMPULSE := 0.15 # light rolling resistance when coasting

# Which way the hinge motors turn (found by testing; flip if the car drives backwards).
const SPIN_SIGN := 1.0
const STEER_SIGN := -1.0


static func build(prop: Node3D, where: Transform3D, simulate: bool, make_body: Callable) -> Array:
	var paint := Color(0.85, 0.18, 0.16)
	var dark := Color(0.12, 0.12, 0.13)
	var metal := Color(0.55, 0.56, 0.58)
	var sideways := Basis(Vector3.BACK, PI / 2.0) # turns a cylinder (Y axis) to lie along X

	var chassis: RigidBody3D = make_body.call(prop, "chassis", where * Transform3D(Basis(), Vector3(0, CHASSIS_Y, 0)),
			_box_shape(CHASSIS_SIZE), _box_mesh(CHASSIS_SIZE), paint, 140.0, simulate)
	_add_trim(chassis, dark)

	var axle_shape := CylinderShape3D.new()
	axle_shape.radius = 0.07
	axle_shape.height = WHEEL_X * 2.0
	var axle_mesh := CylinderMesh.new()
	axle_mesh.top_radius = 0.07
	axle_mesh.bottom_radius = 0.07
	axle_mesh.height = WHEEL_X * 2.0
	var front_axle: RigidBody3D = make_body.call(prop, "front_axle", where * Transform3D(sideways, Vector3(0, WHEEL_RADIUS, -AXLE_Z)),
			axle_shape, axle_mesh, metal, 15.0, simulate)
	var rear_axle: RigidBody3D = make_body.call(prop, "rear_axle", where * Transform3D(sideways, Vector3(0, WHEEL_RADIUS, AXLE_Z)),
			axle_shape, axle_mesh, metal, 15.0, simulate)

	# Wheels: round (sphere) collision so they roll smoothly, drawn as a tire.
	var wheel_shape := SphereShape3D.new()
	wheel_shape.radius = WHEEL_RADIUS
	var tire := CylinderMesh.new()
	tire.top_radius = WHEEL_RADIUS
	tire.bottom_radius = WHEEL_RADIUS
	tire.height = 0.3
	tire.radial_segments = 20
	var grip := PhysicsMaterial.new()
	grip.friction = 1.3
	var wheels := []
	var spots := [Vector2(-WHEEL_X, -AXLE_Z), Vector2(WHEEL_X, -AXLE_Z), Vector2(-WHEEL_X, AXLE_Z), Vector2(WHEEL_X, AXLE_Z)]
	for spot in [Vector2(-WHEEL_X, -AXLE_Z), Vector2(WHEEL_X, -AXLE_Z), Vector2(-WHEEL_X, AXLE_Z), Vector2(WHEEL_X, AXLE_Z)]:
		var wheel: RigidBody3D = make_body.call(prop, "wheel", where * Transform3D(sideways, Vector3(spot.x, WHEEL_RADIUS, spot.y)),
				wheel_shape, tire, dark, 12.0, simulate)
		wheel.physics_material_override = grip
		_add_hubcap(wheel, metal)
		wheels.append(wheel)

	if simulate:
		var up_axis := Basis(Vector3.RIGHT, -PI / 2.0) # hinge axis (joint Z) pointing up
		var side_axis := Basis(Vector3.UP, PI / 2.0) # hinge axis pointing along X
		# Rear axle: bolted on.
		var bolt := Generic6DOFJoint3D.new()
		prop.add_child(bolt)
		bolt.global_transform = where * Transform3D(Basis(), Vector3(0, WHEEL_RADIUS, AXLE_Z))
		bolt.node_a = bolt.get_path_to(chassis)
		bolt.node_b = bolt.get_path_to(rear_axle)
		# Front axle: swings left/right on a vertical pin to steer.
		var steer := _hinge(prop, chassis, front_axle, where * Transform3D(up_axis, Vector3(0, WHEEL_RADIUS, -AXLE_Z)))
		steer.set_flag(HingeJoint3D.FLAG_USE_LIMIT, true)
		steer.set_param(HingeJoint3D.PARAM_LIMIT_LOWER, -MAX_STEER)
		steer.set_param(HingeJoint3D.PARAM_LIMIT_UPPER, MAX_STEER)
		steer.set_flag(HingeJoint3D.FLAG_ENABLE_MOTOR, true)
		steer.set_param(HingeJoint3D.PARAM_MOTOR_MAX_IMPULSE, 60.0)
		prop.set_meta("steer_joint", steer)
		# Wheels spin on their axles, each with its own motor (four-wheel drive).
		var spin_joints := []
		for i in 4:
			var axle := front_axle if i < 2 else rear_axle
			var spin := _hinge(prop, axle, wheels[i], where * Transform3D(side_axis, Vector3(spots[i].x, WHEEL_RADIUS, spots[i].y)))
			spin.set_flag(HingeJoint3D.FLAG_ENABLE_MOTOR, true)
			spin_joints.append(spin)
		prop.set_meta("spin_joints", spin_joints)

	return [chassis, front_axle, rear_axle, wheels[0], wheels[1], wheels[2], wheels[3]]


# Host only, every physics frame: turn the driver's keys into motor commands.
# throttle: -1 (reverse) .. 1 (forward), steer: -1 (left) .. 1 (right).
static func apply_drive(prop: Node3D, throttle: float, steer: float, brake: bool) -> void:
	var bodies: Array = prop.get_meta("bodies", [])
	if bodies.size() < 7 or not prop.has_meta("steer_joint"):
		return
	var chassis: RigidBody3D = bodies[0]
	var front_axle: RigidBody3D = bodies[1]
	if throttle != 0.0 or steer != 0.0:
		for body: RigidBody3D in bodies:
			body.sleeping = false

	var relative := chassis.global_basis.orthonormalized().inverse() * front_axle.global_basis.orthonormalized()
	var current := (relative * Basis(Vector3.BACK, -PI / 2.0)).get_euler().y
	# Less steering at speed, so a sharp turn doesn't spin the car out.
	var speed := chassis.linear_velocity.length()
	var wanted := -steer * MAX_STEER * lerpf(1.0, 0.35, clampf(speed / 15.0, 0.0, 1.0))
	var steer_joint: HingeJoint3D = prop.get_meta("steer_joint")
	steer_joint.set_param(HingeJoint3D.PARAM_MOTOR_TARGET_VELOCITY, STEER_SIGN * clampf((wanted - current) * STEER_RATE, -4.0, 4.0))

	for spin: HingeJoint3D in prop.get_meta("spin_joints"):
		if brake:
			spin.set_param(HingeJoint3D.PARAM_MOTOR_TARGET_VELOCITY, 0.0)
			spin.set_param(HingeJoint3D.PARAM_MOTOR_MAX_IMPULSE, BRAKE_IMPULSE)
		elif throttle != 0.0:
			spin.set_param(HingeJoint3D.PARAM_MOTOR_TARGET_VELOCITY, SPIN_SIGN * throttle * MAX_WHEEL_SPIN)
			spin.set_param(HingeJoint3D.PARAM_MOTOR_MAX_IMPULSE, DRIVE_IMPULSE)
		else:
			spin.set_param(HingeJoint3D.PARAM_MOTOR_TARGET_VELOCITY, 0.0)
			spin.set_param(HingeJoint3D.PARAM_MOTOR_MAX_IMPULSE, ROLL_IMPULSE)


static func _hinge(prop: Node3D, a: RigidBody3D, b: RigidBody3D, where: Transform3D) -> HingeJoint3D:
	var joint := HingeJoint3D.new()
	prop.add_child(joint)
	joint.global_transform = where
	joint.node_a = joint.get_path_to(a)
	joint.node_b = joint.get_path_to(b)
	return joint


# Looks only (no collision): a dark band, a windshield and a seat.
static func _add_trim(chassis: RigidBody3D, dark: Color) -> void:
	var glass := StandardMaterial3D.new()
	glass.albedo_color = Color(0.55, 0.75, 0.9, 0.55)
	glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	var shield := MeshInstance3D.new()
	shield.mesh = _box_mesh(Vector3(1.5, 0.55, 0.05))
	shield.material_override = glass
	shield.position = Vector3(0, 0.45, -0.55)
	shield.rotation.x = -0.35
	chassis.add_child(shield)
	var seat_material := StandardMaterial3D.new()
	seat_material.albedo_color = dark
	var seat_back := MeshInstance3D.new()
	seat_back.mesh = _box_mesh(Vector3(0.6, 0.6, 0.12))
	seat_back.material_override = seat_material
	seat_back.position = Vector3(SEAT.x, 0.5, SEAT.z + 0.45)
	chassis.add_child(seat_back)
	var bumper := MeshInstance3D.new()
	bumper.mesh = _box_mesh(Vector3(1.7, 0.16, 0.12))
	bumper.material_override = seat_material
	bumper.position = Vector3(0, -0.1, -CHASSIS_SIZE.z * 0.5 - 0.05)
	chassis.add_child(bumper)


static func _add_hubcap(wheel: RigidBody3D, color: Color) -> void:
	var cap := MeshInstance3D.new()
	var mesh := CylinderMesh.new()
	mesh.top_radius = 0.2
	mesh.bottom_radius = 0.2
	mesh.height = 0.32
	cap.mesh = mesh
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	cap.material_override = material
	wheel.add_child(cap)


static func _box_shape(size: Vector3) -> BoxShape3D:
	var shape := BoxShape3D.new()
	shape.size = size
	return shape


static func _box_mesh(size: Vector3) -> BoxMesh:
	var mesh := BoxMesh.new()
	mesh.size = size
	return mesh
