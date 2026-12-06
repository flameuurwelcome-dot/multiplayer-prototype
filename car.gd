extends RefCounted

## Cars. The host simulates each one as a rigid body on four sprung wheels with a powertrain:
## an engine with its own speed and inertia, a clutch that can slip, a gearbox with neutral
## and reverse, differentials, and four wheels that each spin at their own speed. A tyre's
## push depends on how much it slips over the ground, so wheelspin, locked brakes, understeer
## and oversteer all come out of the same forces. Nothing is scripted: a car drifts because
## its rear tyres are sliding more than its front tyres.
##
## The models this follows:
## - Powertrain as rotating shafts joined by torque-limited couplings and gear ratios, solved
##   together: Project Chrono's shaft powertrain (ChEngineShafts, ChAutomaticTransmissionShafts,
##   ChShaftsDriveline4WD: a differential is a planetary with ratio -1 and a locking clutch).
## - Differential kinds (open, limited slip with a preload and a share of the input torque,
##   spool) and the automatic clutch: TORCS / Speed Dreams simuv2 (differential.cpp, engine.cpp).
## - Tyres: one curve for combined slip, as in Pacejka's Magic Formula and TORCS's wheel.cpp:
##   forward and sideways slip are scaled by where each peaks, added as a vector, and the
##   curve's force points against that vector.
##
## Guests get the chassis pose and a few numbers for the wheels, the engine and the tyres
## (wheel_state) and animate and play sounds from those.

const PropEffects := preload("res://prop_effects.gd")
const Surfaces := preload("res://surfaces.gd")
const CarAudio := preload("res://car_audio.gd")

const SCENES := {
	"car": preload("res://scenes/props/car.scn"),
	"drift_car": preload("res://scenes/props/drift_car.scn"),
}
# mass kg; com: center of mass in the body; ride: spring frequency Hz [front, rear];
# travel: wheel travel up and down from standing (m); damping: share of critical [squeezing,
# stretching]; roll_bar: anti-roll bar as a share of the spring [front, rear].
# grip: tyre hold per load on dry asphalt [front, rear]; peak_slip: wheelspin (share of road
# speed) at the most push; peak_angle: slip angle (degrees) at the most sideways hold;
# slide: share of the hold a fully sliding tyre keeps.
# engine: idle and redline rpm, inertia kg m2, friction [N m, N m per rad/s] (engine braking),
# torque [[rpm, N m], ...] at full throttle. launch: rpm by which the clutch has fully bitten.
# drive: which wheels the engine turns. split: share of the torque to the front (awd).
# diff: [preload N m, lock under power, lock on the overrun] per axle and between the axles;
# the lock is a share of the torque going through it. 0, 0, 0 is an open differential.
# brake: N m per wheel [front, rear]; handbrake: N m on each rear wheel. tcs: wheelspin the
# traction control allows, where 1 is the slip that grips best. stable: it also eases off when
# the tail slides (otherwise it switches itself off in a slide). aero: [drag area, downforce area] m2.
# lock: full steering lock (rad). drift: how far the tail may hang out (rad) before the
# steering stops helping it round.
const SPECS := {
	"car": {
		"name": "Sports Car", "hubs": ["FL Wheel", "FR Wheel", "BL Wheel", "BR Wheel"],
		"mass": 1420.0, "com": Vector3(0.0, -0.02, 0.2),
		"radius": [0.3215, 0.3479], "wheel_inertia": [1.2, 1.7],
		"ride": [2.0, 2.2], "travel": [0.085, 0.09], "damping": [0.42, 0.72], "roll_bar": [0.75, 0.45],
		"grip": [1.12, 1.18], "peak_slip": 0.09, "peak_angle": 7.0, "slide": 0.84,
		"engine": {"idle": 900.0, "redline": 7800.0, "inertia": 0.2, "friction": [16.0, 0.05],
			"torque": [[0, 180], [1000, 300], [2000, 390], [3200, 440], [4500, 455], [6000, 440], [7000, 405], [7800, 350], [8600, 150]],
			"sound": "v8", "turbo": false},
		"gears": [3.15, 2.05, 1.48, 1.14, 0.92, 0.76], "reverse": 2.9, "final": 3.9, "shift": 0.16, "launch": 4200.0,
		"drive": "rwd", "split": 0.0, "diff": {"front": [0.0, 0.0, 0.0], "rear": [60.0, 0.35, 0.2], "center": [0.0, 0.0, 0.0]},
		"brake": [2900.0, 1700.0], "handbrake": 2600.0, "abs": true, "tcs": 1.15, "stable": true,
		"aero": [0.66, 0.9], "lock": 0.6, "drift": 0.32,
		"seat": Vector3(-0.38, -0.41, -0.17), "floor": -0.4, "recline": 34.0, "exit": Vector3(-1.95, -0.4, -0.1), "eye": 0.88,
	},
	"drift_car": {
		"name": "Drift Car", "hubs": ["FL Wheel", "FR Wheel", "BL Wheel", "BR Wheel"],
		"mass": 1340.0, "com": Vector3(0.0, -0.01, -0.04),
		"radius": [0.361, 0.361], "wheel_inertia": [1.5, 1.7],
		"ride": [1.9, 1.8], "travel": [0.09, 0.1], "damping": [0.4, 0.7], "roll_bar": [0.5, 0.75],
		"grip": [1.25, 1.2], "peak_slip": 0.1, "peak_angle": 8.0, "slide": 0.88,
		"engine": {"idle": 950.0, "redline": 7200.0, "inertia": 0.17, "friction": [18.0, 0.05],
			"torque": [[0, 200], [1000, 360], [2000, 470], [3000, 540], [4400, 570], [5600, 545], [6500, 490], [7200, 420], [8000, 150]],
			"sound": "i6", "turbo": true},
		"gears": [3.2, 2.1, 1.5, 1.15, 0.92, 0.75], "reverse": 3.0, "final": 3.7, "shift": 0.14, "launch": 4800.0,
		"drive": "rwd", "split": 0.0, "diff": {"front": [0.0, 0.0, 0.0], "rear": [220.0, 2.5, 1.6], "center": [0.0, 0.0, 0.0]},
		"brake": [2900.0, 1600.0], "handbrake": 5200.0, "abs": true, "tcs": 2.0, "stable": false,
		"aero": [0.7, 0.5], "lock": 0.92, "drift": 0.72,
		"seat": Vector3(0.0, -0.38, -0.22), "floor": -0.38, "recline": 32.0, "exit": Vector3(-1.9, -0.4, -0.1), "eye": 0.85,
	},
}
const SUBSTEPS := 4 # the powertrain and the wheels are stepped this often per physics tick
const ITERATIONS := 4
const GRAVITY := 9.8
const AIR_DENSITY := 1.225
const RPM := PI / 30.0 # rad/s per rpm
const CRAWL := 0.5 # m/s: slower than this a tyre's slip is measured against this speed
const FORCE_HEIGHT := 0.1 # tyre forces act this far above the ground (stands in for the suspension's roll centers)
const STEER_SPEED := 2.6
const STEER_LEAD := 0.16 # seconds the steering looks ahead
const SMOKE_SLIP := 0.45 # how hard the tyres must be sliding to smoke
const FLIP_RESET_TIME := 2.5
const STATE_SIZE := 15
const DENTS := 6 # how many dents a car's body can show (car_body.gdshader)
const DENT_SPEED := 2.2 # m/s into the body that leaves a mark


# One car's moving parts. Kept on the prop as the meta "drive".
class Drive extends RefCounted:
	var kind := ""
	var spec := {}
	var curve := PackedFloat32Array() # engine torque every 50 rpm
	var peak_torque := 0.0
	var hubs: Array[Node3D] = [] # steered and sprung; front left, front right, rear left, rear right
	var spins: Array[Node3D] = [] # what turns with the wheel
	var mount := PackedVector3Array() # top of each spring, in the body
	var standing := PackedFloat32Array() # spring length with the car standing still
	var stiffness := PackedFloat32Array() # N/m
	var damper := PackedFloat32Array() # N s/m at critical damping
	var weight := PackedFloat32Array() # N each wheel carries standing still
	var radius := PackedFloat32Array()
	var inertia := PackedFloat32Array()
	var share := PackedFloat32Array() # of the gearbox's output each wheel gets
	var reach := PackedFloat32Array() # spring length now
	var spin := PackedFloat32Array([0.0, 0.0, 0.0, 0.0]) # rad/s, forwards is positive
	var angle := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
	var slip := PackedFloat32Array([0.0, 0.0, 0.0, 0.0]) # wheelspin (+) or lock-up (-), where 1 is the slip that grips best
	var tail := 0.0 # how far the rear axle is sliding sideways (rad)
	var travel := 0.0 # which way the front axle is going, seen from the nose (rad)
	var swing := 0.0 # how fast that is changing (rad/s)
	var engine := 0.0 # rad/s
	var running := false
	var gas := 0.0 # throttle after the pedal's travel and the traction control
	var gear := 0 # -1 reverse, 0 neutral, 1.. forward gears
	var next_gear := 0
	var shifting := 0.0 # seconds left of a gear change
	var clutch := 0.0 # 0 open, 1 closed
	var locked := false # the clutch has stopped slipping
	var fuel_cut := 0.0 # seconds left of the rev limiter's cut
	var still := 0.0 # seconds stopped with no pedal
	var steering := 0.0
	var skid := 0.0 # 0..1, how hard the tyres are sliding
	var surface := Surfaces.CONCRETE
	var torque := 0.0 # N m through the clutch, + driving the wheels
	var flipped := 0.0
	var braking := false # brake lamps
	var lit := false # brake lamps as drawn
	var shell: MeshInstance3D # the body and the glass: what dents
	var glass: MeshInstance3D
	var dents := [] # each [where on the body mesh, how wide, which way and how deep]
	var sound: CarAudio
	var next_dent := 0


static func is_car(kind: String) -> bool:
	return SPECS.has(kind)


static func spec_of(kind: String) -> Dictionary:
	return SPECS.get(kind, SPECS.car)


static func build(prop: Node3D, where: Transform3D, simulate: bool) -> Array:
	var kind: String = prop.get_meta("kind")
	var spec: Dictionary = SPECS[kind]
	var car := (SCENES[kind] as PackedScene).instantiate() as RigidBody3D
	car.transform = where * car.transform
	car.mass = spec.mass
	car.center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	car.center_of_mass = spec.com
	car.linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	car.linear_damp = 0.0 # the air and the tyres slow it down
	car.angular_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	car.angular_damp = 0.5
	if not simulate:
		car.contact_monitor = false
		car.max_contacts_reported = 0
		car.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
		car.freeze = true

	var drive := Drive.new()
	drive.kind = kind
	drive.spec = spec
	drive.curve = _torque_curve(spec.engine)
	for torque in drive.curve:
		drive.peak_torque = maxf(drive.peak_torque, torque)
	for hub_name: String in spec.hubs:
		var hub: Node3D = car.get_node(hub_name)
		var spin := hub.get_node_or_null("Spin") as Node3D
		drive.hubs.append(hub)
		drive.spins.append(spin if spin else hub)
	# Springs: as stiff as the ride frequency asks for the weight each wheel carries, and
	# fixed so that the car stands at the height it was modelled at.
	var front_z := drive.hubs[0].position.z
	var rear_z := drive.hubs[2].position.z
	var on_front: float = (rear_z - float(spec.com.z)) / (rear_z - front_z)
	for i in 4:
		var axle := i >> 1
		var carried: float = float(spec.mass) * (on_front if axle == 0 else 1.0 - on_front) * 0.5
		var stiffness: float = carried * pow(TAU * float(spec.ride[axle]), 2.0)
		var hub := drive.hubs[i]
		var standing: float = float(spec.travel[0]) + 0.05
		drive.mount.append(Vector3(hub.position.x, hub.position.y + standing, hub.position.z))
		drive.standing.append(standing)
		drive.stiffness.append(stiffness)
		drive.damper.append(2.0 * sqrt(stiffness * carried))
		drive.weight.append(carried * GRAVITY)
		drive.radius.append(spec.radius[axle])
		drive.inertia.append(spec.wheel_inertia[axle])
		drive.reach.append(standing)
	drive.shell = car.get_node_or_null("Body") as MeshInstance3D
	drive.glass = car.get_node_or_null("Glass") as MeshInstance3D
	drive.sound = CarAudio.new()
	drive.sound.setup(spec.engine.sound, spec.engine.turbo)
	car.add_child(drive.sound)
	var to_front: float = {"fwd": 1.0, "rwd": 0.0}.get(spec.drive, spec.split)
	drive.share = PackedFloat32Array([to_front * 0.5, to_front * 0.5, (1.0 - to_front) * 0.5, (1.0 - to_front) * 0.5])
	prop.set_meta("drive", drive)

	prop.add_child(car)
	return [car]


static func _torque_curve(engine: Dictionary) -> PackedFloat32Array:
	var points: Array = engine.torque
	var curve := PackedFloat32Array()
	var last: Array = points[points.size() - 1]
	var at := 0
	for step in int(float(last[0]) / 50.0) + 1:
		var rpm := step * 50.0
		while at < points.size() - 2 and rpm > float(points[at + 1][0]):
			at += 1
		var from: Array = points[at]
		var to: Array = points[at + 1]
		curve.append(lerpf(from[1], to[1], clampf((rpm - float(from[0])) / (float(to[0]) - float(from[0])), 0.0, 1.0)))
	return curve


# Full-throttle torque at an engine speed in rad/s.
static func _torque_at(curve: PackedFloat32Array, speed: float) -> float:
	var spot := clampf(speed / RPM / 50.0, 0.0, curve.size() - 1.001)
	var low := int(spot)
	return lerpf(curve[low], curve[low + 1], spot - low)


# How much of its load a tyre holds at a combined slip of `slip`, where 1 is the slip that
# holds the most: it rises to that peak and then falls away to what a sliding tyre keeps.
static func _hold(slip: float, sliding: float) -> float:
	if slip <= 1.0:
		return sin(slip * PI * 0.5)
	var past := (slip - 1.0) / 1.6
	return sliding + (1.0 - sliding) / (1.0 + past * past)


# Host: one physics tick of a car. `pedal` is W minus S, `steer` is D minus A, `handbrake`
# is Space. A parked car (nobody in it) has its engine off and its handbrake on.
static func apply_drive(prop: Node3D, pedal: float, steer: float, handbrake: bool, parked: bool, delta: float) -> void:
	var car: RigidBody3D = prop.get_meta("bodies")[0]
	if car.freeze:
		return
	var drive: Drive = prop.get_meta("drive")
	if _recover_upside_down(drive, car, delta):
		return
	drive.running = not parked
	if car.sleeping:
		if pedal == 0.0 and steer == 0.0:
			_rest(drive, delta)
			return
		car.sleeping = false
	_step(drive, car, pedal, steer, handbrake, parked, delta)


# A car standing asleep: only the engine ticks over (or stops when nobody is in it).
static func _rest(drive: Drive, delta: float) -> void:
	var idle: float = float(drive.spec.engine.idle) * RPM if drive.running else 0.0
	drive.engine = move_toward(drive.engine, idle, delta * (260.0 if drive.running else 140.0))
	drive.gas = 0.0
	drive.gear = 0
	drive.next_gear = 0
	drive.shifting = 0.0
	drive.clutch = 0.0
	drive.skid = 0.0
	drive.torque = 0.0
	for i in 4:
		drive.spin[i] = 0.0
		drive.slip[i] = 0.0


static func _step(d: Drive, car: RigidBody3D, pedal: float, steer: float, handbrake: bool, parked: bool, dt: float) -> void:
	var spec := d.spec
	var engine: Dictionary = spec.engine
	var basis := car.global_basis.orthonormalized()
	var up := basis.y
	var nose := -basis.z
	var center := car.to_global(car.center_of_mass)
	var velocity := car.linear_velocity
	var turning := car.angular_velocity
	var speed := velocity.dot(nose)
	var mass := car.mass
	var idle: float = float(engine.idle) * RPM
	var redline: float = float(engine.redline) * RPM

	# ---- The driver: what W and S mean to the pedals and the gearbox.
	var gas_to := 0.0
	var brake := 0.0
	if parked:
		d.gear = 0
		d.next_gear = 0
		d.shifting = 0.0
		handbrake = true
	else:
		var want := int(signf(pedal))
		var going := d.next_gear if d.shifting > 0.0 else d.gear
		if want != 0 and want * speed < -0.5:
			brake = absf(pedal) # rolling the other way: the pedal is the brake
		elif want != 0 and signi(going) != want:
			_change_gear(d, want, 0.1) # stopped: first or reverse
		elif want != 0:
			gas_to = absf(pedal)
		d.still = d.still + dt if want == 0 and absf(speed) < 0.4 else 0.0
		if want == 0 and absf(speed) < 0.6:
			brake = maxf(brake, 0.4) # holds the car on a slope
			if d.still > 1.2 and d.shifting <= 0.0:
				d.gear = 0
				d.next_gear = 0
	d.braking = not parked and (brake > 0.05 or handbrake)
	var gears: Array = spec.gears
	if d.shifting > 0.0:
		d.shifting -= dt
		gas_to = 0.0
		if d.shifting <= float(spec.shift) * 0.5:
			d.gear = d.next_gear # the new gear goes in half-way through
	elif d.gear > 0:
		# The automatic: change up near the redline under full throttle and earlier with a
		# light foot, change down when the engine labours. It goes by the revs the road
		# speed gives, so spinning wheels don't make it change up.
		# A change of gear cuts the drive, which would end a slide: it holds the gear in one.
		var road_revs := absf(speed) * float(gears[d.gear - 1]) * float(spec.final) / d.radius[2]
		var sliding_now := absf(d.tail) > 0.12 and gas_to > 0.5
		var on_limiter := d.engine > redline * 0.98 and road_revs > redline * 0.7
		if (road_revs > lerpf(0.5, 0.95, gas_to) * redline or on_limiter) and d.gear < gears.size() and not sliding_now:
			_change_gear(d, d.gear + 1, spec.shift)
		elif road_revs < lerpf(0.2, 0.4, gas_to) * redline and d.gear > 1 and not (sliding_now and d.engine > redline * 0.45):
			_change_gear(d, d.gear - 1, spec.shift)
	d.gas = move_toward(d.gas, gas_to, dt * (7.0 if gas_to > d.gas else 14.0))
	var gas := d.gas
	if float(spec.tcs) > 0.0:
		# Traction and stability control: ease off the throttle while a driven wheel spins
		# faster than grips best, or while the tail is sliding out.
		var spinning := 0.0
		for i in 4:
			if d.share[i] > 0.0:
				spinning = maxf(spinning, d.slip[i] * signf(ratio_sign(d)))
		if spec.stable:
			gas *= clampf(1.0 - (spinning - float(spec.tcs)) / 0.9, 0.0, 1.0)
			gas *= clampf(1.0 - (absf(d.tail) - 0.14) / 0.12, 0.0, 1.0)
		elif not handbrake:
			# A drift car's lets the tyres spin, and lets go altogether once the tail is out.
			gas *= clampf(1.0 - (spinning - float(spec.tcs)) / 2.0, 0.0, 1.0) if absf(d.tail) < 0.1 else 1.0

	var ratio := 0.0
	if d.gear > 0:
		ratio = float(gears[d.gear - 1]) * float(spec.final)
	elif d.gear < 0:
		ratio = -float(spec.reverse) * float(spec.final)
	# The clutch works itself. Pulling away, it slips to hold the engine near its launch
	# revs until the car has caught up; after that it is closed, down to where the engine
	# would stall. Space held at a standstill keeps it open, so the engine can be revved
	# for a quick start.
	var shaft := ratio * (d.share[0] * d.spin[0] + d.share[1] * d.spin[1] + d.share[2] * d.spin[2] + d.share[3] * d.spin[3])
	var launch: float = float(spec.launch) * RPM
	var bite := 0.0
	if d.gear == 0 or d.shifting > 0.0 or shaft < idle * 1.15:
		d.locked = false
	elif shaft >= d.engine * 0.97:
		d.locked = true
	if d.locked:
		bite = 1.0
	elif d.gear != 0 and d.shifting <= 0.0 and gas_to > 0.0 and not (handbrake and absf(speed) < 1.5):
		bite = clampf((d.engine - idle * 1.3) / (launch - idle * 1.3), 0.0, 1.0)
	d.clutch = move_toward(d.clutch, bite, dt * (25.0 if bite < d.clutch else 14.0))

	# ---- Steering. At a crawl A and D turn the wheels; at speed they ask the front tyres
	# for a slip angle, so the wheels follow the way the car is travelling (which is what a
	# steering wheel does when you let it run through your hands) and turn in from there.
	var front := car.to_global(Vector3(0.0, 0.0, d.mount[0].z))
	var front_velocity := (velocity + turning.cross(front - center)).slide(up)
	var travel := nose.signed_angle_to(front_velocity, up) if front_velocity.length() > 1.0 and speed > 0.0 else 0.0
	# The wheels are pointed where the car will be going in a moment, the way a driver
	# catches a slide early. Without that lead the tail swings out, back and out again.
	d.swing = lerpf(d.swing, clampf(angle_difference(d.travel, travel) / dt, -4.0, 4.0), 0.35)
	d.travel = travel
	travel += d.swing * STEER_LEAD
	var rear := car.to_global(Vector3(0.0, 0.0, d.mount[2].z))
	var rear_velocity := (velocity + turning.cross(rear - center)).slide(up)
	d.tail = nose.signed_angle_to(rear_velocity, up) if rear_velocity.length() > 3.0 and speed > 0.0 else 0.0
	var moving := smoothstep(2.0, 6.0, speed)
	var out := travel * signf(steer) / float(spec.drift) # 1 = the tail is as far out as it may go
	var ask := -steer * deg_to_rad(float(spec.peak_angle)) * 1.25 * clampf(1.0 - out, -1.5, 1.0)
	var lock: float = spec.lock
	var steer_to := clampf(lerpf(-steer * lock, travel + ask, moving), -lock, lock)
	d.steering = move_toward(d.steering, steer_to, STEER_SPEED * (1.0 + 2.0 * moving) * dt)

	# ---- Springs, and what each tyre stands on.
	var space := car.get_world_3d().direct_space_state
	var query := PhysicsRayQueryParameters3D.create(Vector3.ZERO, Vector3.ZERO, car.collision_mask, [car.get_rid()])
	var bump: float = spec.travel[0]
	var droop: float = spec.travel[1]
	var load := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
	var squeeze := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
	var spot := PackedVector3Array([Vector3.ZERO, Vector3.ZERO, Vector3.ZERO, Vector3.ZERO])
	var along := PackedVector3Array([Vector3.ZERO, Vector3.ZERO, Vector3.ZERO, Vector3.ZERO])
	var across := PackedVector3Array([Vector3.ZERO, Vector3.ZERO, Vector3.ZERO, Vector3.ZERO])
	var normal := PackedVector3Array([up, up, up, up])
	var rolling := PackedFloat32Array([0.0, 0.0, 0.0, 0.0]) # road speed along each wheel
	var sideways := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
	var ground: Array[RigidBody3D] = [null, null, null, null]
	var surface := PackedInt32Array([d.surface, d.surface, d.surface, d.surface])
	for i in 4:
		var top := car.to_global(d.mount[i])
		var longest := d.standing[i] + droop
		query.from = top
		query.to = top - up * (longest + d.radius[i])
		var hit := space.intersect_ray(query)
		if hit.is_empty():
			d.reach[i] = longest
			continue
		var point: Vector3 = hit.position
		normal[i] = hit.normal
		var length := top.distance_to(point) - d.radius[i]
		d.reach[i] = clampf(length, d.standing[i] - bump, longest)
		var patch_velocity := velocity + turning.cross(point - center)
		ground[i] = hit.collider as RigidBody3D
		if ground[i]:
			patch_velocity -= ground[i].linear_velocity + ground[i].angular_velocity.cross(point - ground[i].global_position)
		var closing := -patch_velocity.dot(normal[i])
		var damping: float = spec.damping[0] if closing >= 0.0 else spec.damping[1]
		squeeze[i] = d.standing[i] - length
		var spring := d.weight[i] + squeeze[i] * d.stiffness[i] + closing * d.damper[i] * damping
		if squeeze[i] > bump:
			spring += (squeeze[i] - bump) * d.stiffness[i] * 6.0 # the bump stop
		load[i] = spring
		spot[i] = point
		var wheel_nose := nose.rotated(up, _wheel_yaw(d, i))
		along[i] = wheel_nose.slide(normal[i]).normalized()
		across[i] = along[i].cross(normal[i])
		rolling[i] = patch_velocity.dot(along[i])
		sideways[i] = patch_velocity.dot(across[i])
		surface[i] = Surfaces.of(hit.collider, point)
	for axle in 2:
		# The anti-roll bar pushes down on the wheel that is squeezed more than its partner.
		var left := axle * 2
		if load[left] > 0.0 or load[left + 1] > 0.0:
			# It can take no more off the lighter wheel than that wheel carries.
			var bar := (squeeze[left] - squeeze[left + 1]) * d.stiffness[left] * float(spec.roll_bar[axle]) * 0.5
			bar = clampf(bar, -maxf(load[left], 0.0), maxf(load[left + 1], 0.0))
			load[left] += bar
			load[left + 1] -= bar
	for i in 4:
		load[i] = clampf(load[i], 0.0, mass * GRAVITY * 3.0)

	# ---- Tyres: how much each can hold, and how stiffly it grips before that.
	var grip := PackedFloat32Array([0.0, 0.0, 0.0, 0.0]) # N it can hold at its peak
	var peak_slip := PackedFloat32Array([0.1, 0.1, 0.1, 0.1])
	var side_slip := PackedFloat32Array([0.0, 0.0, 0.0, 0.0]) # sideways slip as a share of its peak
	var peak_side := PackedFloat32Array([0.1, 0.1, 0.1, 0.1])
	var sliding := PackedFloat32Array([0.8, 0.8, 0.8, 0.8])
	var drag := PackedFloat32Array([0.0, 0.0, 0.0, 0.0]) # N m of rolling resistance and brake
	var patch := mass * 0.25 # the mass a tyre has to shift, as it sees it
	for i in 4:
		if load[i] <= 0.0:
			continue
		var kind: Dictionary = Surfaces.TYPES[surface[i]]
		var loose: float = kind.loose
		# A tyre holds a little less per newton the harder it is pressed down.
		var pressed := clampf(1.0 - 0.1 * (load[i] / d.weight[i] - 1.0), 0.75, 1.1)
		grip[i] = load[i] * float(spec.grip[i >> 1]) * float(kind.grip) * pressed
		peak_slip[i] = float(spec.peak_slip) * (1.0 + 1.6 * loose)
		peak_side[i] = tan(deg_to_rad(float(spec.peak_angle))) * (1.0 + 0.9 * loose)
		sliding[i] = lerpf(spec.slide, 0.97, loose)
		side_slip[i] = sideways[i] / (maxf(absf(rolling[i]), CRAWL) * peak_side[i])
		drag[i] = load[i] * float(kind.roll) * d.radius[i]
	var brakes: Array = spec.brake
	for i in 4:
		var squeezed := brake * float(brakes[i >> 1])
		if spec["abs"] and squeezed > 0.0 and absf(rolling[i]) > 2.5:
			# Anti-lock: squeeze no harder than the tyre can hold (the rear a little less, so
			# the tail stays put), and let go of a wheel that starts to lock all the same.
			squeezed = minf(squeezed, grip[i] * d.radius[i] * (0.97 if i < 2 else 0.9))
			var locking := -d.slip[i] * signf(rolling[i])
			if locking > 1.2:
				squeezed *= clampf(2.2 - locking, 0.08, 1.0)
		if handbrake and i >= 2:
			squeezed += float(spec.handbrake)
		drag[i] += squeezed

	# ---- The powertrain and the wheels, a few short steps per tick. Every coupling is
	# solved as "these speeds should match, with at most this much torque": the clutch
	# between the engine and the gearbox, the differentials' locks, the brakes, and each
	# tyre against the ground.
	var h := dt / SUBSTEPS
	var revs := d.engine
	var engine_inertia: float = engine.inertia
	var loss: Array = engine.friction
	var w0 := d.spin[0]
	var w1 := d.spin[1]
	var w2 := d.spin[2]
	var w3 := d.spin[3]
	var wheel := PackedFloat32Array([w0, w1, w2, w3])
	var road := PackedFloat32Array([rolling[0], rolling[1], rolling[2], rolling[3]])
	var push := PackedFloat32Array([0.0, 0.0, 0.0, 0.0]) # N s each tyre pushed the car along
	var clutch_limit := d.peak_torque * 1.7 * d.clutch * h if ratio != 0.0 else 0.0
	var drive_mass := 1.0 / engine_inertia
	for i in 4:
		drive_mass += ratio * ratio * d.share[i] * d.share[i] / d.inertia[i]
	var diff: Dictionary = spec.diff
	var front_diff: Array = diff.front
	var rear_diff: Array = diff.rear
	var center_diff: Array = diff.center
	var through := d.torque # N m through the clutch, from the step before
	var passed := 0.0
	for step in SUBSTEPS:
		# The engine: full-throttle torque scaled by the pedal, less its own friction.
		if revs > redline:
			d.fuel_cut = 0.07 # the rev limiter
		d.fuel_cut = maxf(d.fuel_cut - h, 0.0)
		var pedal_now := gas if d.fuel_cut <= 0.0 else 0.0
		if d.running:
			pedal_now = maxf(pedal_now, clampf((idle - revs) * 0.03, 0.0, 0.5)) # keeps it ticking over
		else:
			pedal_now = 0.0
		var friction: float = float(loss[0]) + float(loss[1]) * revs
		if not d.running:
			friction *= 4.0
		revs = maxf(revs + (pedal_now * (_torque_at(d.curve, revs) + friction) - friction) * h / engine_inertia, 0.0)

		# How stiff each tyre is right now: its hold at the slip it had a moment ago,
		# over that slip. Stepping the wheel against that stays steady at any speed.
		var soft := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
		var most := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
		for i in 4:
			if grip[i] <= 0.0:
				continue
			var pace := maxf(absf(road[i]), CRAWL)
			var forward_slip := (wheel[i] * d.radius[i] - road[i]) / pace / peak_slip[i]
			var total := maxf(sqrt(forward_slip * forward_slip + side_slip[i] * side_slip[i]), 0.0001)
			var stiff := grip[i] * _hold(total, sliding[i]) / total / (peak_slip[i] * pace) # N per m/s of slip
			soft[i] = 1.0 / (h * stiff)
			most[i] = grip[i] * 1.05 * h
		var locked_front := (float(front_diff[0]) + absf(through * ratio * (d.share[0] + d.share[1])) * float(front_diff[1 if through >= 0.0 else 2])) * h
		var locked_rear := (float(rear_diff[0]) + absf(through * ratio * (d.share[2] + d.share[3])) * float(rear_diff[1 if through >= 0.0 else 2])) * h
		var locked_center := (float(center_diff[0]) + absf(through * ratio) * float(center_diff[1 if through >= 0.0 else 2])) * h
		var clutch_sum := 0.0
		var front_sum := 0.0
		var rear_sum := 0.0
		var center_sum := 0.0
		var brake_sum := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
		var tyre_sum := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
		for pass_ in ITERATIONS:
			if clutch_limit > 0.0:
				# Engine speed against the gearbox's, through the gear and the differentials.
				var apart := revs - ratio * (d.share[0] * wheel[0] + d.share[1] * wheel[1] + d.share[2] * wheel[2] + d.share[3] * wheel[3])
				var before := clutch_sum
				clutch_sum = clampf(clutch_sum - apart / drive_mass, -clutch_limit, clutch_limit)
				var kick := clutch_sum - before
				revs += kick / engine_inertia
				for i in 4:
					wheel[i] -= ratio * d.share[i] * kick / d.inertia[i]
			if locked_front > 0.0:
				var before := front_sum
				front_sum = clampf(front_sum - (wheel[0] - wheel[1]) / (1.0 / d.inertia[0] + 1.0 / d.inertia[1]), -locked_front, locked_front)
				wheel[0] += (front_sum - before) / d.inertia[0]
				wheel[1] -= (front_sum - before) / d.inertia[1]
			if locked_rear > 0.0:
				var before := rear_sum
				rear_sum = clampf(rear_sum - (wheel[2] - wheel[3]) / (1.0 / d.inertia[2] + 1.0 / d.inertia[3]), -locked_rear, locked_rear)
				wheel[2] += (rear_sum - before) / d.inertia[2]
				wheel[3] -= (rear_sum - before) / d.inertia[3]
			if locked_center > 0.0:
				var apart := (wheel[0] + wheel[1] - wheel[2] - wheel[3]) * 0.5
				var before := center_sum
				center_sum = clampf(center_sum - apart / (0.25 / d.inertia[0] + 0.25 / d.inertia[1] + 0.25 / d.inertia[2] + 0.25 / d.inertia[3]), -locked_center, locked_center)
				var kick := (center_sum - before) * 0.5
				wheel[0] += kick / d.inertia[0]
				wheel[1] += kick / d.inertia[1]
				wheel[2] -= kick / d.inertia[2]
				wheel[3] -= kick / d.inertia[3]
			for i in 4:
				if drag[i] > 0.0:
					var before := brake_sum[i]
					brake_sum[i] = clampf(before - wheel[i] * d.inertia[i], -drag[i] * h, drag[i] * h)
					wheel[i] += (brake_sum[i] - before) / d.inertia[i]
				if most[i] > 0.0:
					# The tyre: pulls the wheel's rim speed and the road speed together.
					var slipping := wheel[i] * d.radius[i] - road[i]
					var give := d.radius[i] * d.radius[i] / d.inertia[i] + 1.0 / patch + soft[i]
					var before := tyre_sum[i]
					tyre_sum[i] = clampf(before + (slipping - soft[i] * before) / give, -most[i], most[i])
					var kick := tyre_sum[i] - before
					road[i] += kick / patch
					wheel[i] -= d.radius[i] * kick / d.inertia[i]
		for i in 4:
			push[i] += tyre_sum[i]
		through = -clutch_sum / h
		passed += through
	d.engine = revs
	d.torque = passed / SUBSTEPS

	# ---- Forces on the body: the springs, each tyre's push and sideways hold, and the air.
	var worst := 0.0
	for i in 4:
		d.spin[i] = wheel[i]
		if load[i] <= 0.0:
			d.slip[i] = 0.0
			continue
		var pace := maxf(absf(rolling[i]), CRAWL)
		var forward_slip := (wheel[i] * d.radius[i] - road[i]) / maxf(absf(road[i]), CRAWL) / peak_slip[i]
		# For the driver aids, slip is measured against no less than walking pace.
		d.slip[i] = (wheel[i] * d.radius[i] - road[i]) / maxf(absf(road[i]), 3.0) / peak_slip[i]
		var total := maxf(sqrt(forward_slip * forward_slip + side_slip[i] * side_slip[i]), 0.0001)
		var stiff := grip[i] * _hold(total, sliding[i]) / total / (peak_side[i] * pace) # N per m/s sideways
		var side := clampf(-sideways[i] / (dt / patch + 1.0 / stiff), -grip[i], grip[i])
		var force := normal[i] * load[i] + along[i] * (push[i] / dt) + across[i] * side
		car.apply_force(normal[i] * load[i], spot[i] - car.global_position)
		car.apply_force(along[i] * (push[i] / dt) + across[i] * side, spot[i] + up * FORCE_HEIGHT - car.global_position)
		if ground[i] and not ground[i].freeze:
			ground[i].apply_force(-force, spot[i] - ground[i].global_position)
		var slide_speed := Vector2(wheel[i] * d.radius[i] - rolling[i], sideways[i]).length()
		worst = maxf(worst, clampf((total - 0.9) / 1.3, 0.0, 1.0) * clampf(slide_speed / 5.0, 0.0, 1.0))
		if i >= 2:
			d.surface = surface[i]
	d.skid = lerpf(d.skid, worst, clampf(dt * 12.0, 0.0, 1.0))
	var aero: Array = spec.aero
	var wind := velocity.length()
	car.apply_central_force(-velocity * (0.5 * AIR_DENSITY * float(aero[0]) * wind))
	car.apply_central_force(-up * (0.5 * AIR_DENSITY * float(aero[1]) * speed * speed))


# 1 in a forward gear, -1 in reverse.
static func ratio_sign(d: Drive) -> float:
	return -1.0 if d.gear < 0 else 1.0


static func _change_gear(d: Drive, to: int, time: float) -> void:
	d.next_gear = to
	d.shifting = time


static func _recover_upside_down(drive: Drive, car: RigidBody3D, delta: float) -> bool:
	var flipped := car.global_basis.y.y < 0.25 and car.linear_velocity.length_squared() < 4.0
	drive.flipped = drive.flipped + delta if flipped else 0.0
	if drive.flipped <= FLIP_RESET_TIME:
		return false
	drive.flipped = 0.0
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


static func steering_of(prop: Node3D) -> float:
	return (prop.get_meta("drive") as Drive).steering


# For the driver's readout: [gear, engine rpm, m/s over the ground (by the front wheels)].
static func dash_of(prop: Node3D) -> Array:
	var d: Drive = prop.get_meta("drive")
	return [d.gear, d.engine / RPM, (absf(d.spin[0]) * d.radius[0] + absf(d.spin[1]) * d.radius[1]) * 0.5]


# What guests need besides the body's pose: steering, the four wheel heights and speeds,
# engine rpm, throttle, gear, how hard the tyres slide and what they are on.
static func wheel_state(prop: Node3D) -> PackedFloat32Array:
	var d: Drive = prop.get_meta("drive")
	var state := PackedFloat32Array()
	state.resize(STATE_SIZE)
	state[0] = d.steering
	for i in 4:
		state[1 + i] = snappedf(d.reach[i], 0.002)
		state[5 + i] = snappedf(d.spin[i], 0.25)
	state[9] = snappedf(d.engine / RPM, 20.0)
	state[10] = snappedf(0.0 if d.fuel_cut > 0.0 else d.gas, 0.05)
	state[11] = d.gear
	state[12] = snappedf(d.skid, 0.05)
	state[13] = d.surface
	state[14] = float(d.braking)
	return state


# Guest: take the host's numbers for this car.
static func receive_state(prop: Node3D, state: PackedFloat32Array) -> void:
	if state.size() != STATE_SIZE:
		return
	var d: Drive = prop.get_meta("drive")
	d.steering = state[0]
	for i in 4:
		d.reach[i] = clampf(state[1 + i], 0.0, 1.0)
		d.spin[i] = clampf(state[5 + i], -400.0, 400.0)
	d.engine = clampf(state[9], 0.0, 20000.0) * RPM
	d.gas = clampf(state[10], 0.0, 1.0)
	d.gear = int(state[11])
	d.skid = clampf(state[12], 0.0, 1.0)
	d.surface = clampi(int(state[13]), 0, Surfaces.TYPES.size() - 1)
	d.braking = state[14] > 0.5
	d.running = d.engine > 1.0


# Every computer, every physics tick: turn and place the wheels, and throw up smoke or
# dust from tyres that are sliding.
static func animate(prop: Node3D, delta: float) -> void:
	var d: Drive = prop.get_meta("drive")
	var car: Node3D = prop.get_meta("bodies")[0]
	for i in 4:
		d.angle[i] = wrapf(d.angle[i] - d.spin[i] * delta, -PI, PI)
		var hub := d.hubs[i]
		hub.position.y = lerpf(hub.position.y, d.mount[i].y - d.reach[i], clampf(delta * 30.0, 0.0, 1.0))
		if d.spins[i] == hub:
			hub.basis = Basis(Vector3.UP, _wheel_yaw(d, i)) * Basis(Vector3.RIGHT, d.angle[i])
		else:
			hub.basis = Basis(Vector3.UP, _wheel_yaw(d, i))
			d.spins[i].basis = Basis(Vector3.RIGHT, d.angle[i])
	if d.braking != d.lit and d.shell:
		d.lit = d.braking
		d.shell.set_instance_shader_parameter(&"braking", 1.0 if d.lit else 0.0)
	var rolling := 0.0 # m/s, the wheels that are on the ground
	for i in 4:
		if d.reach[i] < d.standing[i] + float(d.spec.travel[1]) - 0.004:
			rolling += absf(d.spin[i]) * d.radius[i] * 0.25
	d.sound.drive(d.engine / RPM, d.spec.engine.redline, 0.0 if d.fuel_cut > 0.0 else d.gas, d.gear, d.skid,
			Surfaces.TYPES[d.surface], rolling, delta)
	if d.skid < SMOKE_SLIP or car.global_basis.y.y < 0.6:
		return
	var wait: float = maxf(float(prop.get_meta("skid_wait", 0.0)) - delta, 0.0)
	prop.set_meta("skid_wait", wait)
	if wait > 0.0:
		return
	prop.set_meta("skid_wait", 0.07)
	var kind: Dictionary = Surfaces.TYPES[d.surface]
	for i in 4:
		if d.share[i] <= 0.0 and i < 2:
			continue # undriven front wheels rarely smoke
		var at := d.hubs[i].global_position - car.global_basis.y * (d.radius[i] - 0.08)
		PropEffects.puff(car, at, clampf(d.skid * 1.6, 0.5, 1.6), kind.dust)


# Host: something hit the body at `at` (in the world), moving `into` it at `speed`. Returns
# the dent to show, as [slot, where on the body mesh, how wide, which way and how deep]: a
# new one, or a deeper one where the body was already dented.
static func dent(prop: Node3D, at: Vector3, into: Vector3, speed: float) -> Array:
	var d: Drive = prop.get_meta("drive")
	if d.shell == null:
		return []
	var spot := d.shell.to_local(at)
	var push := (d.shell.global_basis.inverse() * into).normalized() * clampf((speed - 1.4) * 0.026, 0.02, 0.22)
	var radius := clampf(0.3 + speed * 0.03, 0.3, 0.7)
	for index in d.dents.size():
		var old: Array = d.dents[index]
		if old[1] > 0.0 and spot.distance_to(old[0]) < old[1] * 0.5:
			return [index, old[0], maxf(radius, old[1]), ((old[2] as Vector3) + push * 0.6).limit_length(0.3)]
	d.next_dent = (d.next_dent + 1) % DENTS
	return [d.next_dent, spot, radius, push]


# Everyone: show a dent.
static func set_dent(prop: Node3D, slot: int, spot: Vector3, radius: float, push: Vector3) -> void:
	var d: Drive = prop.get_meta("drive")
	while d.dents.size() < DENTS:
		d.dents.append([Vector3.ZERO, 0.0, Vector3.ZERO])
	d.dents[slot] = [spot, radius, push]
	for part: MeshInstance3D in [d.shell, d.glass]:
		if part:
			part.set_instance_shader_parameter("dent_%d" % slot, Vector4(spot.x, spot.y, spot.z, radius))
			part.set_instance_shader_parameter("push_%d" % slot, Vector4(push.x, push.y, push.z, 0.0))


static func dents_of(prop: Node3D) -> Array:
	return (prop.get_meta("drive") as Drive).dents


static func _wheel_yaw(d: Drive, index: int) -> float:
	# The inside front wheel follows a smaller circle than the outside wheel.
	var steering := d.steering
	if index >= 2 or is_zero_approx(steering):
		return 0.0
	var wheelbase := d.mount[2].z - d.mount[0].z
	var circle := wheelbase / tan(absf(steering))
	var side := -1.0 if index == 0 else 1.0
	return signf(steering) * atan(wheelbase / (circle + side * signf(steering) * absf(d.mount[index].x)))
