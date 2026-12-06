extends RefCounted

## Cars. Everything a car does comes out of forces; nothing is scripted.
##
## The body is one of Godot's own vehicle bodies (VehicleBody3D) and each wheel has one of
## Godot's vehicle wheels (VehicleWheel3D) under it, which finds the ground the tyre stands
## on. Godot's own spring and grip for those wheels are switched off: they know nothing of
## wheel weight, slip curves or a drivetrain, so this file does that part, a few short steps
## per physics tick (the host only):
##
## - Suspension: every wheel is a weight of its own between its tyre (a stiff spring) and its
##   spring, damper, bump stop and anti-roll bar. The links carry part of the tyre's push up
##   into the body (roll centres, anti-dive, anti-squat), and the wheels lean and toe as they
##   move.
## - Tyres: grip depends on slip, load, lean and the ground. Forward and sideways slip are
##   scaled by where each peaks and added as a vector, one curve (Pacejka's Magic Formula
##   shape) says how much of the load the tyre holds at that slip, and a sliding tyre's force
##   points against the way it slides. So wheelspin costs sideways grip, locked wheels do not
##   steer, and a car oversteers because its rear tyres are saturated, not because of a mode.
##   The tyre's carcass takes a moment to build its force (relaxation length), which is also
##   what holds a parked car on a slope.
## - Steering: the front wheels turn on their own inertia. The tyres' self-aligning torque
##   (caster and pneumatic trail) pulls them towards the way the car is travelling, so with
##   no key held they steer into a slide by themselves, the way a wheel runs through a
##   driver's hands. A or D is the driver's hands asking the front tyres for sideways force.
## - Powertrain: engine (torque curve, inertia, friction, idle, rev limiter, starter, turbo
##   lag), a clutch that slips, a gearbox with neutral and reverse, differentials (open,
##   limited slip, nearly locked) and four wheels with their own speeds, solved together as
##   shafts joined by torque-limited couplings (after Project Chrono's shaft powertrain and
##   TORCS / Speed Dreams' differentials).
## - Driver aids are the real ones and only on cars that have them: anti-lock brakes that
##   cycle the pressure, traction control, stability control that brakes single wheels.
## - The body is a soft structure (car_structure.gd): it crumples, and what crumples matters.
##   Wheels move and point where the bent body puts them, hard landings bend suspension and
##   burst tyres, wheels break off, a crushed engine loses power and dies, a holed radiator
##   boils it, glass cracks and falls out.
##
## Guests get the body's pose, a few numbers for the wheels and the engine (wheel_state) and
## the damage (damage_state), and draw and play sounds from those.

const PropEffects := preload("res://prop_effects.gd")
const Surfaces := preload("res://surfaces.gd")
const CarAudio := preload("res://car_audio.gd")
const Structure := preload("res://car_structure.gd")

static var wheel_scenes := {} # "car_0" -> that wheel's model as a scene of its own, for when it comes off

const SCENES := {
	"car": preload("res://scenes/props/car.scn"),
	"drift_car": preload("res://scenes/props/drift_car.scn"),
}
# mass kg, everything; com: centre of mass in the body; unsprung: kg of wheel, hub and brake
# [front, rear]; ride: spring frequency Hz; travel: wheel travel up and down from standing (m);
# damping: share of critical [squeezing, stretching]; roll_bar: anti-roll bar as a share of
# the spring. roll_center: height above the ground (m); anti: how much of a braking or
# driving force the links carry into the body (tangent of the side-view link angle);
# camber and toe in degrees standing still (negative camber leans the top in, positive toe
# points the fronts of the wheels in); camber_gain: degrees per metre the wheel rises.
# grip: tyre hold per load on dry asphalt [front, rear]; peak_slip: wheelspin (share of the
# wheel's speed) at the most push; peak_angle: slip angle (degrees) at the most sideways
# hold; shape: how far the hold falls once the tyre slides (Magic Formula C: 1.3 falls to
# 0.89 of the peak, 1.5 to 0.71).
# engine: idle and redline rpm, inertia kg m2, friction [N m, N m per rad/s] (engine
# braking), torque [[rpm, N m], ...] at full throttle, at: where it sits in the body.
# launch: rpm by which the clutch has fully bitten. drive: which wheels the engine turns.
# split: share of the torque to the front (awd). diff: [preload N m, lock under power, lock
# on the overrun] per axle and between the axles; the lock is a share of the torque going
# through it. 0, 0, 0 is an open differential.
# brake: N m per wheel [front, rear]; handbrake: N m on each rear wheel. abs: anti-lock
# brakes. tcs: wheelspin the traction control allows, where 1 is the slip that grips best
# (0: the car has none). esc: stability control. aero: [drag area, downforce area] m2.
# lock: full steering lock (rad). cabin: where the stiff middle of the body starts and ends
# along the car. glass: [front of the windows, where the windscreen ends, where the rear
# glass starts, rear of the windows, height, half the width].
const SPECS := {
	"car": {
		"name": "Sports Car", "hubs": ["FL Wheel", "FR Wheel", "BL Wheel", "BR Wheel"],
		"mass": 1420.0, "com": Vector3(0.0, -0.02, 0.2), "unsprung": [36.0, 40.0],
		"radius": [0.3215, 0.3479], "wheel_inertia": [1.2, 1.7],
		"ride": [2.0, 2.2], "travel": [0.085, 0.09], "damping": [0.36, 0.7], "roll_bar": [0.75, 0.45],
		"roll_center": [0.04, 0.1], "anti": [0.1, 0.14], "camber": [-1.3, -1.5], "camber_gain": [-14.0, -12.0], "toe": [0.0, 0.14],
		"grip": [1.12, 1.18], "peak_slip": 0.09, "peak_angle": 7.0, "shape": 1.42,
		"engine": {"idle": 900.0, "redline": 7800.0, "inertia": 0.2, "friction": [16.0, 0.05],
			"torque": [[0, 180], [1000, 300], [2000, 390], [3200, 440], [4500, 455], [6000, 440], [7000, 405], [7800, 350], [8600, 150]],
			"sound": "v8", "turbo": false, "at": Vector3(0.0, 0.0, 1.05)},
		"radiator": Vector3(0.0, -0.05, -2.05),
		"gears": [3.15, 2.05, 1.48, 1.14, 0.92, 0.76], "reverse": 2.9, "final": 3.9, "shift": 0.16, "launch": 4200.0,
		"drive": "rwd", "split": 0.0, "diff": {"front": [0.0, 0.0, 0.0], "rear": [60.0, 0.35, 0.2], "center": [0.0, 0.0, 0.0]},
		"brake": [2900.0, 1700.0], "handbrake": 2600.0, "abs": true, "tcs": 1.15, "esc": true,
		"aero": [0.66, 0.9], "lock": 0.6,
		"cabin": Vector2(-1.3, 0.85), "glass": [-1.55, -0.69, 0.6, 2.0, 0.42, 0.62],
		"seat": Vector3(-0.38, -0.41, -0.17), "floor": -0.4, "recline": 34.0, "exit": Vector3(-1.95, -0.4, -0.1), "eye": 0.88,
	},
	"drift_car": {
		"name": "Drift Car", "hubs": ["FL Wheel", "FR Wheel", "BL Wheel", "BR Wheel"],
		"mass": 1340.0, "com": Vector3(0.0, -0.01, -0.04), "unsprung": [38.0, 40.0],
		"radius": [0.361, 0.361], "wheel_inertia": [1.5, 1.7],
		"ride": [1.9, 1.8], "travel": [0.09, 0.1], "damping": [0.36, 0.68], "roll_bar": [0.75, 0.5],
		"roll_center": [0.05, 0.09], "anti": [0.08, 0.1], "camber": [-2.6, -0.8], "camber_gain": [-12.0, -10.0], "toe": [-0.1, 0.1],
		"grip": [1.16, 1.2], "peak_slip": 0.1, "peak_angle": 8.0, "shape": 1.36,
		"engine": {"idle": 950.0, "redline": 7200.0, "inertia": 0.17, "friction": [18.0, 0.05],
			"torque": [[0, 200], [1000, 360], [2000, 470], [3000, 540], [4400, 570], [5600, 545], [6500, 490], [7200, 420], [8000, 150]],
			"sound": "i6", "turbo": true, "at": Vector3(0.0, -0.05, -1.4)},
		"radiator": Vector3(0.0, -0.05, -1.95),
		"gears": [3.2, 2.1, 1.5, 1.15, 0.92, 0.75], "reverse": 3.0, "final": 3.7, "shift": 0.14, "launch": 4800.0,
		"drive": "rwd", "split": 0.0, "diff": {"front": [0.0, 0.0, 0.0], "rear": [220.0, 2.5, 1.6], "center": [0.0, 0.0, 0.0]},
		"brake": [2900.0, 1600.0], "handbrake": 5200.0, "abs": true, "tcs": 0.0, "esc": false,
		"aero": [0.7, 0.5], "lock": 0.92,
		"cabin": Vector2(-1.15, 1.0), "glass": [-1.5, -0.5, 0.6, 1.62, 0.46, 0.72],
		"seat": Vector3(0.0, -0.38, -0.22), "floor": -0.38, "recline": 32.0, "exit": Vector3(-1.9, -0.4, -0.1), "eye": 0.85,
	},
}
const SUBSTEPS := 4 # the wheels, the tyres and the powertrain are stepped this often per physics tick
const ITERATIONS := 3
const GRAVITY := 9.8
const AIR_DENSITY := 1.225
const RPM := PI / 30.0 # rad/s per rpm
const STATE_SIZE := 15
const SMOKE_SLIP := 0.45 # how hard the tyres must be sliding to smoke
const FLIP_RESET_TIME := 2.5
# Tyres.
const TYRE_SPRING := 250000.0 # N per metre a tyre is squashed
const TYRE_DAMPING := 700.0
const RIM_SPRING := 1600000.0 # a tyre squashed flat onto its rim
const SIDEWALL := 0.27 # of the wheel's radius is rubber and air
const RELAX_ALONG := 0.2 # m a tyre rolls before most of its push has built up
const RELAX_ACROSS := 0.42
const LOAD_FADE := 0.1 # grip per load lost for each further share of the standing load
const SPEED_FADE := 0.006 # grip lost per m/s a tyre slides (hard ground)
const CAMBER_THRUST := 0.045 # sideways push of a leaning tyre, as the slip angle it is worth per radian
const SLOW := 14.0 # m/s: slower than this a tyre's carcass is damped like the spring it is
const SLOW_DAMPING := 0.014
const TRAIL := 0.034 # m behind the middle of the contact patch that a gripping tyre's side force acts
const CASTER_TRAIL := 0.026 # m ahead of it that the steering axis meets the ground
# Steering: the two front wheels and everything that turns with them, about the steering axes.
const STEER_INERTIA := 5.0 # kg m2
const STEER_DAMPING := 150.0 # N m per rad/s
const HAND_STIFFNESS := 9000.0 # N m per radian the wheels are away from where the driver wants them
const HAND_DAMPING := 240.0
const HAND_TORQUE := 900.0 # the most the driver and the power steering turn the wheels with
const HAND_SPEED := 1.5 # rad/s the driver's aim moves
const LOOSE := 0.4 # of that with no key held: the wheel runs through the driver's hands
const CATCH := 0.2 # rad of steering against each rad/s the tail swings out
const KINGPIN := 0.012 # m: the car's weight straightens the wheels a little
# Dampers go soft above this speed (m/s), like a real blow-off valve.
const KNEE := 0.16
const SOFTER := 0.45
const CRANK := 26.0 # rad/s the starter turns a stopped engine to before it fires
const STARTER := 46.0 # N m
const DEAD := 0.22 # engine health below which it will not run
const WHEEL_BREAKS := 0.3 # m a hub can be pushed out of place before the wheel comes off
const DENT_SPEED := 2.2 # m/s into the body that leaves a mark
# What a blow does to a wheel, by how many times its standing load the tyre took for a
# tick. (A flat landing from half a metre is 6 times, from 1.5 m about 22, from 3 m about
# 55, from 6 m about 90.)
const TYRE_BURSTS := 30.0 # (and squashed onto its rim)
const ARM_BENDS := 36.0
const WHEEL_TEARS_OFF := 78.0


# One car's moving parts. Kept on the prop as the meta "drive".
class Drive extends RefCounted:
	var kind := ""
	var spec := {}
	var curve := PackedFloat32Array() # engine torque every 50 rpm
	var peak_torque := 0.0
	var hubs: Array[Node3D] = [] # steered and sprung; front left, front right, rear left, rear right
	var spins: Array[Node3D] = [] # what turns with the wheel
	var tyres: Array[MeshInstance3D] = []
	var probes: Array[VehicleWheel3D] = [] # Godot's wheels: what each tyre stands on (host)
	var probe_at := PackedVector3Array() # where each was last put
	var terrain: Object # the map's Terrain3D, if it has one
	var hub0 := PackedVector3Array() # the hubs as modelled, in the body
	var shift := PackedVector3Array([Vector3.ZERO, Vector3.ZERO, Vector3.ZERO, Vector3.ZERO]) # how far the bent body has carried each
	var bend := PackedVector2Array([Vector2.ZERO, Vector2.ZERO, Vector2.ZERO, Vector2.ZERO]) # [toe, lean] a knock has added to each wheel (rad)
	var toe := PackedFloat32Array([0.0, 0.0, 0.0, 0.0]) # each wheel's turn to the left, on top of the steering (rad)
	var lean := PackedFloat32Array([0.0, 0.0, 0.0, 0.0]) # each wheel's top towards the car's right, standing (rad)
	var lean_gain := PackedFloat32Array([0.0, 0.0, 0.0, 0.0]) # more of that per metre the wheel rises
	var stiffness := PackedFloat32Array() # N/m
	var squeezing := PackedFloat32Array() # damper, N s/m, the wheel coming up
	var stretching := PackedFloat32Array() # and going down
	var bar := PackedFloat32Array() # anti-roll bar N/m, per axle
	var carried := PackedFloat32Array() # N of the body each spring holds up standing still
	var standing := PackedFloat32Array() # N each tyre carries standing still
	var unsprung := PackedFloat32Array() # kg
	var radius := PackedFloat32Array()
	var inertia := PackedFloat32Array()
	var share := PackedFloat32Array() # of the gearbox's output each wheel gets
	var jack := PackedFloat32Array() # share of a sideways tyre force the links carry up into the body
	var anti := PackedFloat32Array() # and of a forward one
	var sprung_share := 1.0 # how much of the car's weight is the body
	var gone := [false, false, false, false] # the wheel has broken off
	var flat := [false, false, false, false]
	var rise := PackedFloat32Array([0.0, 0.0, 0.0, 0.0]) # how far each wheel is up from standing (m)
	var climb := PackedFloat32Array([0.0, 0.0, 0.0, 0.0]) # m/s each hub is moving up
	var squash := PackedFloat32Array([0.0, 0.0, 0.0, 0.0]) # m each tyre is squashed
	var pull := PackedFloat32Array([0.0, 0.0, 0.0, 0.0]) # m each tyre's carcass is wound up forwards
	var sway := PackedFloat32Array([0.0, 0.0, 0.0, 0.0]) # and sideways
	var slid := PackedFloat32Array([0.0, 0.0, 0.0, 0.0]) # each tyre's combined slip, where 1 grips best
	var spin := PackedFloat32Array([0.0, 0.0, 0.0, 0.0]) # rad/s, forwards is positive
	var angle := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
	var slip := PackedFloat32Array([0.0, 0.0, 0.0, 0.0]) # wheelspin (+) or lock-up (-), where 1 is the slip that grips best
	var load := PackedFloat32Array([0.0, 0.0, 0.0, 0.0]) # N on each tyre
	var hold := PackedFloat32Array([1.0, 1.0, 1.0, 1.0]) # anti-lock: how much of the brake pressure each wheel is getting
	var tail := 0.0 # how far the rear axle is sliding sideways (rad)
	var swing := 0.0 # how fast that is growing (rad/s), as the driver feels it in the seat
	var engine := 0.0 # rad/s
	var running := false # somebody has the ignition on
	var gas := 0.0 # throttle after the pedal's travel and the driver aids
	var boost := 0.0 # 0..1 of the turbo's pressure
	var easing := 1.0 # traction control: how much of the throttle it lets through
	var gear := 0 # -1 reverse, 0 neutral, 1.. forward gears
	var next_gear := 0
	var shifting := 0.0 # seconds left of a gear change
	var clutch := 0.0 # 0 open, 1 closed
	var locked := false # the clutch has stopped slipping
	var fuel_cut := 0.0 # seconds left of the rev limiter's cut
	var still := 0.0 # seconds stopped with no pedal
	var lifted := 0.0 # seconds since the throttle was last pressed
	var pressed := 0.0 # how hard the brakes are on, 0..1
	var calm := 0.0 # seconds the car has stood still with nobody touching the controls
	var resting := false # its ground probes are out, so that the body can fall asleep
	var steering := 0.0 # rad, left is positive
	var steer_speed := 0.0
	var aim := 0.0 # where the driver's hands are taking the wheels
	var skid := 0.0 # 0..1, how hard the tyres are sliding
	var surface := Surfaces.CONCRETE
	var torque := 0.0 # N m through the clutch, + driving the wheels
	var flipped := 0.0
	var braking := false # brake lamps
	var lit := false # brake lamps as drawn
	var health := 1.0 # the engine: 1 sound, below DEAD it will not run
	var leaking := false # the radiator
	var coolant := 1.0
	var heat := 0.0 # 1 and over: boiling
	var glass_state := PackedFloat32Array([0.0, 0.0, 0.0, 0.0]) # windscreen, rear, left, right: 0 whole, 1 gone
	var frame: Structure.Frame
	var shell: MeshInstance3D # the body and the glass
	var glass: MeshInstance3D
	var sound: CarAudio
	var events := [] # host: what has just happened to the car, for props.gd to tell everyone
	var left_known := false # host: the next two are from the tick before
	var left_at := Vector3.ZERO # how the body was moving when the physics took over
	var left_spinning := Vector3.ZERO
	var dirty := false # host: the damage changed and the other players have not been told
	var told := 0 # host: when they last were (ms)
	var drawn := PackedFloat32Array([-1.0, -1.0, -1.0, -1.0]) # each tyre's flat spot as drawn
	var drawn_down := Vector3.ZERO
	var last_velocity := Vector3.ZERO
	var last_position := Vector3.ZERO
	var puff_wait := 0.0
	var smoke_wait := 0.0


static func is_car(kind: String) -> bool:
	return SPECS.has(kind)


static func spec_of(kind: String) -> Dictionary:
	return SPECS.get(kind, SPECS.car)


# A wheel that has come off a car lies about as a prop: "wheel_<car kind>_<which wheel>".
static func is_wheel(kind: String) -> bool:
	return kind.begins_with("wheel_") and SPECS.has(kind.trim_prefix("wheel_").rsplit("_", true, 1)[0])


static func build(prop: Node3D, where: Transform3D, simulate: bool) -> Array:
	var kind: String = prop.get_meta("kind")
	var spec: Dictionary = SPECS[kind]
	var car := (SCENES[kind] as PackedScene).instantiate() as VehicleBody3D
	car.transform = where * car.transform
	var unsprung: Array = spec.unsprung
	var sprung := float(spec.mass) - 2.0 * (float(unsprung[0]) + float(unsprung[1]))
	car.mass = sprung
	car.center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	car.center_of_mass = spec.com
	car.linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	car.linear_damp = 0.0 # the air and the tyres slow it down
	car.angular_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	car.angular_damp = 0.0
	var skin := PhysicsMaterial.new() # bare bodywork scraping along
	skin.friction = 0.55
	skin.bounce = 0.0
	car.physics_material_override = skin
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
		drive.tyres.append(hub.find_child("Tyre", true, false) as MeshInstance3D)
		drive.hub0.append(hub.position)
	# How the weight sits on the axles, and from that the springs: as stiff as the ride
	# frequency asks for the weight each carries.
	var front_z := drive.hub0[0].z
	var rear_z := drive.hub0[2].z
	var wheelbase := rear_z - front_z
	var on_front: float = (rear_z - float(spec.com.z)) / wheelbase
	var track := absf(drive.hub0[1].x - drive.hub0[0].x)
	# The body's resistance to being turned: a car's weight sits closer in than a brick's.
	var to_front := float(spec.com.z) - front_z
	var to_rear := rear_z - float(spec.com.z)
	var yaw := sprung * to_front * to_rear * 0.92
	car.inertia = Vector3(yaw * 0.9, yaw, sprung * pow(track * 0.34, 2.0))
	drive.sprung_share = sprung / float(spec.mass)
	for i in 4:
		var axle := i >> 1
		var side := -1.0 if i % 2 == 0 else 1.0
		var corner: float = sprung * (on_front if axle == 0 else 1.0 - on_front) * 0.5
		var stiffness: float = corner * pow(TAU * float(spec.ride[axle]), 2.0)
		var critical := 2.0 * sqrt(stiffness * corner)
		drive.stiffness.append(stiffness)
		drive.squeezing.append(critical * float(spec.damping[0]))
		drive.stretching.append(critical * float(spec.damping[1]))
		drive.carried.append(corner * GRAVITY)
		drive.unsprung.append(unsprung[axle])
		drive.standing.append((corner + float(unsprung[axle])) * GRAVITY)
		drive.radius.append(spec.radius[axle])
		drive.inertia.append(spec.wheel_inertia[axle])
		drive.jack.append(-side * 2.0 * float(spec.roll_center[axle]) / track)
		drive.anti.append(-float(spec.anti[0]) if axle == 0 else float(spec.anti[1]))
		drive.lean_gain.append(deg_to_rad(float(spec.camber_gain[axle])) * side)
		drive.squash[i] = drive.standing[i] / TYRE_SPRING
		if i % 2 == 0:
			drive.bar.append(stiffness * float(spec.roll_bar[axle]) * 0.5)
	var driven: float = {"fwd": 1.0, "rwd": 0.0}.get(spec.drive, spec.split)
	drive.share = PackedFloat32Array([driven * 0.5, driven * 0.5, (1.0 - driven) * 0.5, (1.0 - driven) * 0.5])
	drive.shell = car.get_node_or_null("Body") as MeshInstance3D
	drive.glass = car.get_node_or_null("Glass") as MeshInstance3D
	var glass: Array = spec.glass
	if drive.glass:
		drive.glass.set_instance_shader_parameter(&"pane_split", Vector2(glass[1], glass[2]))
	drive.frame = Structure.build(car, [car.get_node("Collision"), car.get_node("Cabin")], [drive.shell, drive.glass],
			spec.cabin, float(spec.mass) / 1400.0, simulate)
	car.set_meta(&"frame", drive.frame)
	_align(drive)
	if simulate:
		var maps := prop.get_tree().root.find_children("*", "Terrain3D", true, false)
		drive.terrain = maps[0] if not maps.is_empty() else null
		for i in 4:
			# Godot's vehicle wheel, used for what it is good at: finding the ground under the
			# tyre. Its own spring and grip stay off.
			var probe := VehicleWheel3D.new()
			probe.name = "Probe %d" % i
			probe.wheel_radius = drive.radius[i]
			probe.suspension_stiffness = 0.0
			probe.damping_compression = 0.0
			probe.damping_relaxation = 0.0
			probe.wheel_friction_slip = 0.0
			probe.suspension_travel = 5.0
			drive.probes.append(probe)
			drive.probe_at.append(Vector3.ZERO)
			_place_probe(drive, car, i)
		# (A resting car's probes are out of the tree, and would be left behind with it.)
		car.tree_exiting.connect(func() -> void:
			for probe in drive.probes:
				if not probe.get_parent():
					probe.free())
	drive.sound = CarAudio.new()
	drive.sound.setup(spec.engine.sound, spec.engine.turbo)
	car.add_child(drive.sound)
	prop.set_meta("drive", drive)

	prop.add_child(car)
	drive.last_position = car.global_position
	return [car]


# Godot's wheel looks straight down from where it was when it joined the body, so a hub
# that the bent body has carried somewhere else gets its wheel put in again there.
static func _place_probe(d: Drive, car: VehicleBody3D, index: int) -> void:
	var probe := d.probes[index]
	var top := d.hub0[index] + d.shift[index] + Vector3(0.0, 0.22, 0.0)
	if probe.get_parent():
		car.remove_child(probe)
	probe.position = top
	probe.wheel_rest_length = 0.22 + float(d.spec.travel[1]) + 0.1
	d.probe_at[index] = top
	if not d.gone[index] and not d.resting:
		car.add_child(probe)


# A lone wheel as a prop (see is_wheel).
static func build_wheel(prop: Node3D, where: Transform3D, simulate: bool) -> Array:
	var parts := String(prop.get_meta("kind")).trim_prefix("wheel_").rsplit("_", true, 1)
	var spec: Dictionary = SPECS[parts[0]]
	var index := clampi(int(parts[1]), 0, 3)
	var key := "%s_%d" % [parts[0], index]
	if not wheel_scenes.has(key):
		# The wheels' models are taken out of the car's scene once, and kept.
		var car := (SCENES[parts[0]] as PackedScene).instantiate()
		for each in 4:
			var model := car.get_node(String(spec.hubs[each]) + "/Spin")
			model.get_parent().remove_child(model)
			model.owner = null
			for part in model.find_children("*", "", true, false):
				part.owner = model
			var scene := PackedScene.new()
			scene.pack(model)
			wheel_scenes["%s_%d" % [parts[0], each]] = scene
			model.free()
		car.free()
	var spin: Node3D = (wheel_scenes[key] as PackedScene).instantiate()
	var radius: float = spec.radius[index >> 1]
	var body := RigidBody3D.new()
	body.name = "wheel"
	body.mass = float(spec.unsprung[index >> 1]) * 0.6
	body.continuous_cd = true
	body.linear_damp = 0.05
	body.angular_damp = 0.5 # a loose wheel rolls a long way, but not for ever
	var rubber := PhysicsMaterial.new()
	rubber.friction = 0.9
	rubber.bounce = 0.35
	body.physics_material_override = rubber
	var drum := CylinderShape3D.new()
	drum.radius = radius
	drum.height = 0.26
	var collision := CollisionShape3D.new()
	collision.name = "Collision"
	collision.shape = drum
	collision.basis = Basis(Vector3.BACK, PI * 0.5) # the cylinder's axis along the axle
	body.add_child(collision)
	spin.transform = Transform3D.IDENTITY
	body.add_child(spin)
	if simulate:
		body.max_contacts_reported = 4
		body.contact_monitor = true
	else:
		body.contact_monitor = false
		body.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
		body.freeze = true
	body.transform = where
	prop.add_child(body)
	return [body]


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


# Host: one physics tick of a car. `pedal` is W minus S, `steer` is D minus A, `handbrake`
# is Space. A parked car (nobody in it) has its engine off and its handbrake on.
static func apply_drive(prop: Node3D, pedal: float, steer: float, handbrake: bool, parked: bool, delta: float) -> void:
	var car: VehicleBody3D = prop.get_meta("bodies")[0]
	if car.freeze:
		return
	var drive: Drive = prop.get_meta("drive")
	if drive.left_known:
		_knocked(drive, car)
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
	var alive := drive.running and drive.health > DEAD
	var idle: float = float(drive.spec.engine.idle) * RPM if alive else 0.0
	drive.engine = move_toward(drive.engine, idle, delta * (260.0 if alive else 140.0))
	drive.gas = 0.0
	drive.gear = 0
	drive.next_gear = 0
	drive.shifting = 0.0
	drive.clutch = 0.0
	drive.skid = 0.0
	drive.torque = 0.0
	drive.steer_speed = 0.0
	_wear_engine(drive, 0.0, delta)
	for i in 4:
		drive.spin[i] = 0.0
		drive.slip[i] = 0.0
		drive.climb[i] = 0.0


static func _step(d: Drive, car: VehicleBody3D, pedal: float, steer: float, handbrake: bool, parked: bool, dt: float) -> void:
	var state := PhysicsServer3D.body_get_direct_state(car.get_rid())
	# (On the tick a car is made the physics has not taken its weight on yet, and forces
	# meant for a car would throw the 1 kg body it still has into the sky.)
	if state == null or absf(state.inverse_mass * car.mass - 1.0) > 0.01:
		return
	var spec := d.spec
	var engine: Dictionary = spec.engine
	var basis := car.global_basis.orthonormalized()
	var right := basis.x
	var up := basis.y
	var nose := -basis.z
	var origin := car.global_position
	var center := origin + basis * car.center_of_mass
	var velocity := car.linear_velocity
	var turning := car.angular_velocity
	# (Whether it has come to rest is judged by how it arrived at this tick: a wreck lying
	# on its body is held up by the ground, which this step knows nothing of.)
	var still := velocity.length_squared() < 0.01 and turning.length_squared() < 0.01
	var inverse_mass := 1.0 / car.mass
	var inverse_inertia := state.inverse_inertia_tensor
	var falling := state.total_gravity
	var speed := velocity.dot(nose)
	var idle: float = float(engine.idle) * RPM
	var redline: float = float(engine.redline) * RPM
	var alive := d.running and d.health > DEAD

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
	# The pedal takes a moment to go down, and the pressure a moment to build.
	d.pressed = move_toward(d.pressed, brake, dt * (9.0 if brake > d.pressed else 20.0))
	brake = d.pressed
	var gears: Array = spec.gears
	if d.shifting > 0.0:
		d.shifting -= dt
		gas_to = 0.0
		if d.shifting <= float(spec.shift) * 0.5:
			d.gear = d.next_gear # the new gear goes in half-way through
	elif d.gear > 0:
		# The automatic: change up near the redline under full throttle and earlier with a
		# light foot, change down when the engine labours. It goes by the revs the road
		# speed gives, so spinning wheels run into the rev limiter instead of changing up.
		var road_revs := absf(speed) * float(gears[d.gear - 1]) * float(spec.final) / d.radius[2]
		var on_limiter := d.engine > redline * 0.98 and road_revs > redline * 0.7
		# A foot that has only just come off the throttle may be about to go back on.
		d.lifted = 0.0 if gas_to > 0.0 else d.lifted + dt
		var foot := gas_to if d.lifted > 1.2 else 1.0
		if brake <= 0.0 and (road_revs > lerpf(0.5, 0.95, foot) * redline or on_limiter) and d.gear < gears.size():
			_change_gear(d, d.gear + 1, spec.shift)
		elif road_revs < lerpf(0.2, 0.4, gas_to) * redline and d.gear > 1:
			_change_gear(d, d.gear - 1, spec.shift)
	d.gas = move_toward(d.gas, gas_to, dt * (7.0 if gas_to > d.gas else 14.0))
	var gas := d.gas

	# ---- The car's own electronics, where it has them.
	var direction := -1.0 if d.gear < 0 else 1.0
	var tcs: float = spec.tcs if gas_to > 0.0 else 0.0
	if tcs > 0.0:
		gas *= d.easing # traction control: see the brakes below
	else:
		d.easing = 1.0
	var nudge := PackedFloat32Array([0.0, 0.0, 0.0, 0.0]) # N m the stability control brakes each wheel with
	var wheelbase := d.hub0[2].z - d.hub0[0].z
	var swinging := turning.dot(up)
	if spec.esc and speed > 8.0 and not handbrake:
		# Stability control: compares how fast the car is turning with how fast the
		# steering asks it to (a two-wheel model of the car), and brakes one wheel to pull
		# it back: the outside front against a spin, the inside rear against a plough.
		var most := 0.92 * GRAVITY * Surfaces.grip(d.surface) / speed
		var asked := clampf(speed * d.steering / (wheelbase * (1.0 + speed * speed / 1100.0)), -most, most)
		var off := swinging - asked
		var allowed := 0.1 + 0.12 * absf(asked)
		if absf(off) > allowed or absf(d.tail) > 0.16:
			var much := maxf(absf(off) - allowed, 0.0) + maxf(absf(d.tail) - 0.16, 0.0) * 1.5
			if off * swinging > 0.0 or absf(d.tail) > 0.16:
				nudge[1 if swinging > 0.0 else 0] = minf(much * 7000.0, 2600.0)
				gas *= clampf(1.0 - much * 2.2, 0.15, 1.0)
			elif absf(asked) > 0.05:
				nudge[2 if asked > 0.0 else 3] = minf(much * 2500.0, 900.0)
				gas *= clampf(1.0 - much * 1.5, 0.3, 1.0)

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
	# (With no throttle it lets go sooner, so the car rolls to a stop instead of creeping.)
	if d.gear == 0 or d.shifting > 0.0 or shaft < idle * (1.02 if gas_to > 0.0 else 1.5) or not alive:
		d.locked = false
	elif shaft >= d.engine * 0.97:
		d.locked = true
	if d.locked:
		bite = 1.0
	elif alive and d.gear != 0 and d.shifting <= 0.0 and gas_to > 0.0 and not (handbrake and absf(speed) < 1.5):
		bite = clampf((d.engine - idle * 0.9) / (launch - idle * 0.9), 0.0, 1.0)
	d.clutch = move_toward(d.clutch, bite, dt * (25.0 if bite < d.clutch else 14.0))

	# ---- The driver's hands. Below walking pace A and D turn the wheels to the lock. At
	# speed they ask the front tyres for the slip angle that grips best, to one side of the
	# way the front of the car is travelling: a driver feels where that is through the
	# wheel. As the tail comes round in the turn they stop asking for more, the way a driver
	# stops winding on lock when the car is already turning in on its own, and they catch a
	# tail that is swinging out by steering against it for as long as it swings. With no key
	# held they let the wheel run to where the car is going, which steers into a slide.
	var front := center + basis * (Vector3(0.0, 0.0, d.hub0[0].z) - car.center_of_mass)
	var front_velocity := (velocity + turning.cross(front - center)).slide(up)
	var travel := nose.signed_angle_to(front_velocity, up) if front_velocity.length() > 1.0 and speed > 0.0 else 0.0
	var rear := center + basis * (Vector3(0.0, 0.0, d.hub0[2].z) - car.center_of_mass)
	var rear_velocity := (velocity + turning.cross(rear - center)).slide(up)
	var tail := nose.signed_angle_to(rear_velocity, up) if rear_velocity.length() > 3.0 and speed > 0.0 else 0.0
	d.swing = lerpf(d.swing, clampf((tail - d.tail) / dt, -4.0, 4.0) if tail != 0.0 and d.tail != 0.0 else 0.0, 0.5)
	d.tail = tail
	# (A slide worth catching: the tail well out, or coming round quickly.)
	var sliding := maxf(smoothstep(0.08, 0.3, absf(tail)), smoothstep(0.15, 0.6, absf(d.swing)))
	# (With Space held the driver wants the tail round, and lets it come.)
	var catch := CATCH * d.swing * sliding * (0.35 if handbrake else 1.0)
	var lock: float = spec.lock
	var loose_ground: float = Surfaces.TYPES[d.surface].loose
	var grips_at := deg_to_rad(float(spec.peak_angle)) * (1.0 + 0.9 * loose_ground)
	var moving := smoothstep(2.0, 9.0, speed)
	var asked := (travel + catch) * moving
	if steer != 0.0:
		# (How far round they let it come goes by how much lock there is to catch it with.)
		var keep := 1.0 - smoothstep(0.35 * lock, 0.95 * lock, tail * steer)
		asked = lerpf(-steer * lock, travel - steer * grips_at * 1.15 * keep + catch, moving)
	d.aim = move_toward(d.aim, clampf(asked, -lock, lock), HAND_SPEED * (1.0 + 2.0 * moving) * dt)

	# ---- What each tyre stands on. Godot's wheel looks straight down from the top of the
	# spring; two more rays, ahead of the tyre and behind it, find kerbs, steps and ramps
	# before the middle of the tyre is on them.
	var space := car.get_world_3d().direct_space_state
	var query := PhysicsRayQueryParameters3D.create(Vector3.ZERO, Vector3.ZERO, car.collision_mask, [car.get_rid()])
	var bump: float = spec.travel[0]
	var droop: float = spec.travel[1]
	var touching := [false, false, false, false]
	var arm := PackedVector3Array([Vector3.ZERO, Vector3.ZERO, Vector3.ZERO, Vector3.ZERO]) # hub from the centre of mass
	var spot := PackedVector3Array([Vector3.ZERO, Vector3.ZERO, Vector3.ZERO, Vector3.ZERO]) # contact patch from it
	var normal := PackedVector3Array([up, up, up, up])
	var along := PackedVector3Array([nose, nose, nose, nose])
	var across := PackedVector3Array([right, right, right, right])
	var ground_velocity := PackedVector3Array([Vector3.ZERO, Vector3.ZERO, Vector3.ZERO, Vector3.ZERO])
	var ground: Array[RigidBody3D] = [null, null, null, null]
	var surface := PackedInt32Array([d.surface, d.surface, d.surface, d.surface])
	var grip := PackedFloat32Array([0.0, 0.0, 0.0, 0.0]) # hold per load at the peak
	var peak_slip := PackedFloat32Array([0.1, 0.1, 0.1, 0.1])
	var peak_side := PackedFloat32Array([0.1, 0.1, 0.1, 0.1])
	var shape := PackedFloat32Array([1.4, 1.4, 1.4, 1.4])
	var shape_reach := PackedFloat32Array([2.0, 2.0, 2.0, 2.0])
	var fades := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
	var tilt := PackedFloat32Array([0.0, 0.0, 0.0, 0.0]) # each wheel's lean against the ground, as slip
	var drag := PackedFloat32Array([0.0, 0.0, 0.0, 0.0]) # N m of rolling resistance
	var squash := d.squash.duplicate()
	for i in 4:
		var local := d.hub0[i] + d.shift[i]
		local.y += d.rise[i]
		var at := origin + basis * local
		arm[i] = at - center
		spot[i] = arm[i] - up * d.radius[i]
		squash[i] = 0.0
		if d.gone[i]:
			continue
		var yaw := _wheel_yaw(d, i)
		var heading := nose * cos(yaw) - right * sin(yaw)
		var deepest := 0.0
		var point := Vector3.ZERO
		var under: Object = null
		var probe := d.probes[i]
		var probed := false
		if not d.resting and probe.is_in_contact():
			var seen := probe.get_contact_normal()
			var from_hub := probe.get_contact_point() - at
			# (A car that has just been put somewhere else still knows the ground it left.)
			if (from_hub - up * from_hub.dot(up)).length_squared() < 0.02:
				probed = true
				var depth := d.radius[i] + from_hub.dot(seen)
				if depth > -0.04:
					deepest = depth
					point = probe.get_contact_point()
					normal[i] = seen
					under = probe.get_contact_body()
					if under == null:
						under = d.terrain
					touching[i] = true
		if not probed:
			# Godot's wheel is out (the car was resting) or has nothing to say yet: look
			# straight down for the ground instead.
			query.from = at + up * 0.25
			query.to = at - up * (d.radius[i] + 0.06)
			var hit := space.intersect_ray(query)
			if not hit.is_empty():
				var depth: float = d.radius[i] + (hit.position - at).dot(hit.normal)
				if depth > -0.04:
					deepest = depth
					point = hit.position
					normal[i] = hit.normal
					under = hit.collider
					touching[i] = true
		if absf(speed) > 0.5:
			for way: float in [0.62, -0.62]:
				var spoke := (heading * way - up * 0.785).normalized()
				query.from = at
				query.to = at + spoke * d.radius[i]
				var hit := space.intersect_ray(query)
				if not hit.is_empty():
					var depth := d.radius[i] - at.distance_to(hit.position)
					if depth > deepest + 0.004 or not touching[i]:
						deepest = depth
						point = hit.position
						normal[i] = -spoke
						under = hit.collider
						touching[i] = true
		if not touching[i]:
			continue
		squash[i] = deepest
		spot[i] = point - center
		ground[i] = under as RigidBody3D
		if ground[i]:
			ground_velocity[i] = ground[i].linear_velocity + ground[i].angular_velocity.cross(point - ground[i].global_position)
		surface[i] = Surfaces.of(under, point)
		var kind: Dictionary = Surfaces.TYPES[surface[i]]
		var loose: float = kind.loose
		grip[i] = float(spec.grip[i >> 1]) * float(kind.grip) * (0.6 if d.flat[i] else 1.0)
		peak_slip[i] = float(spec.peak_slip) * (1.0 + 1.6 * loose)
		peak_side[i] = tan(deg_to_rad(float(spec.peak_angle))) * (1.0 + 0.9 * loose) * (1.8 if d.flat[i] else 1.0)
		shape[i] = lerpf(spec.shape, 1.06, loose)
		shape_reach[i] = tan(PI / (2.0 * shape[i]))
		fades[i] = SPEED_FADE * (1.0 - loose)
		drag[i] = d.standing[i] * float(kind.roll) * d.radius[i] * (9.0 if d.flat[i] else 1.0)
		along[i] = (heading - normal[i] * heading.dot(normal[i])).normalized()
		across[i] = along[i].cross(normal[i])
		# The wheel's lean against the ground: its own, more as it rises, and the body's roll.
		var leaning := d.lean[i] + d.lean_gain[i] * d.rise[i]
		var axle := (right * cos(yaw) + nose * sin(yaw)) * cos(leaning) - up * sin(leaning)
		tilt[i] = -asin(clampf(axle.dot(normal[i]), -1.0, 1.0)) * CAMBER_THRUST

	# ---- The air: drag against the way the car moves, downforce on both axles.
	var aero: Array = spec.aero
	var wind := velocity.length()
	var air := (-velocity * (0.5 * AIR_DENSITY * float(aero[0]) * wind) - up * (0.5 * AIR_DENSITY * float(aero[1]) * speed * speed)) * (dt / SUBSTEPS)

	# ---- The wheels, the tyres and the powertrain, a few short steps per tick, with the
	# body's own motion carried along so that the forces answer it at once. Every coupling
	# in the powertrain is solved as "these speeds should match, with at most this much
	# torque": the clutch, the differentials' locks, the brakes.
	var h := dt / SUBSTEPS
	var revs := d.engine
	var engine_inertia: float = engine.inertia
	var loss: Array = engine.friction
	var power := clampf((d.health - DEAD) / (1.0 - DEAD), 0.0, 1.0)
	power = sqrt(power) * (0.35 if randf() > 0.4 + 0.6 * d.health else 1.0) # a hurt engine misfires
	if engine.turbo:
		var blowing := gas * clampf((revs / RPM - 2000.0) / 2400.0, 0.0, 1.0)
		d.boost = move_toward(d.boost, blowing, dt * (1.6 if blowing > d.boost else 4.0))
		power *= 0.7 + 0.3 * d.boost
	var wheel := d.spin.duplicate()
	var rise := d.rise.duplicate()
	var climb := d.climb.duplicate()
	var pull := d.pull.duplicate()
	var sway := d.sway.duplicate()
	var slid := d.slid.duplicate()
	var hold := d.hold.duplicate()
	var pressed := PackedFloat32Array([0.0, 0.0, 0.0, 0.0]) # N s each tyre pressed on the ground
	var pushed := PackedVector3Array([Vector3.ZERO, Vector3.ZERO, Vector3.ZERO, Vector3.ZERO]) # N s each pushed it sideways
	var clutch_limit := d.peak_torque * 1.7 * d.clutch * h if ratio != 0.0 else 0.0
	var drive_mass := 1.0 / engine_inertia
	for i in 4:
		drive_mass += ratio * ratio * d.share[i] * d.share[i] / d.inertia[i]
	var diff: Dictionary = spec.diff
	var front_diff: Array = diff.front
	var rear_diff: Array = diff.rear
	var center_diff: Array = diff.center
	var brakes: Array = spec.brake
	var through := d.torque # N m through the clutch, from the step before
	var passed := 0.0
	var push := Vector3.ZERO # N s on the body this tick
	var twist := Vector3.ZERO # N m s about its centre of mass
	var steering := d.steering
	var steer_speed := d.steer_speed
	var grasp := 1.0 if steer != 0.0 else lerpf(LOOSE, 1.0, sliding) # how firmly the driver holds the wheel
	var gravity_up := -falling.dot(up)
	var worst := 0.0
	var spun := PackedFloat32Array([0.0, 0.0, 0.0, 0.0]) # m/s each driven wheel turned faster than the traction control allows
	# The tyre has just slowed or sped each wheel and the brakes and the engine have not
	# answered yet; the anti-lock and the traction control go by the speed before that.
	var taken := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
	for step in SUBSTEPS:
		# The engine: full-throttle torque scaled by the pedal, less its own friction. A
		# stopped engine is turned by the starter until it fires.
		if revs > redline:
			d.fuel_cut = 0.07 # the rev limiter
		d.fuel_cut = maxf(d.fuel_cut - h, 0.0)
		var friction: float = float(loss[0]) + float(loss[1]) * revs
		var turns := -friction
		if alive and revs >= CRANK:
			var pedal_now := gas if d.fuel_cut <= 0.0 else 0.0
			pedal_now = maxf(pedal_now, clampf((idle - revs) * 0.03, 0.0, 0.5)) # keeps it ticking over
			turns += pedal_now * (_torque_at(d.curve, revs) * power + friction)
		elif alive:
			turns += STARTER
		elif not d.running:
			turns -= friction * 3.0
		var revs_before := revs
		revs = maxf(revs + turns * h / engine_inertia, 0.0)

		velocity += falling * h + air * inverse_mass
		push += air
		# The front wheels' frames turn with the steering inside the tick.
		var turned := steering - d.steering
		var cos_turned := cos(turned)
		var sin_turned := sin(turned)
		var aligning := 0.0
		var front_load := 0.0
		for i in 4:
			taken[i] = 0.0
			var body_velocity := velocity + turning.cross(arm[i])
			var closing := climb[i] - body_velocity.dot(up) # m/s the spring is being squeezed
			# The spring, the damper and the stops, between the hub and the body.
			var spring := maxf(d.carried[i] + d.stiffness[i] * rise[i], 0.0)
			var rate := d.squeezing[i] if closing > 0.0 else d.stretching[i]
			spring += rate * (closing if absf(closing) < KNEE else signf(closing) * (KNEE + (absf(closing) - KNEE) * SOFTER))
			var over := rise[i] - (bump - 0.025)
			if over > 0.0:
				spring += d.stiffness[i] * over * (8.0 + over * 600.0)
			spring += d.bar[i >> 1] * (rise[i] - rise[i ^ 1])
			var lift := 0.0
			var onto_hub := 0.0
			if touching[i]:
				var hub_velocity := body_velocity + up * closing - ground_velocity[i]
				var squeezing := -hub_velocity.dot(normal[i])
				squash[i] += squeezing * h
				var pressing := 0.0
				if squash[i] > 0.0:
					var wall := d.radius[i] * SIDEWALL
					pressing = TYRE_SPRING * (0.12 if d.flat[i] else 1.0) * squash[i] + TYRE_DAMPING * squeezing
					if squash[i] > wall:
						pressing += (squash[i] - wall) * RIM_SPRING
					pressing = maxf(pressing, 0.0)
				if pressing > 0.0:
					var forward := along[i]
					var sideways := across[i]
					if i < 2 and turned != 0.0:
						forward = along[i] * cos_turned - across[i] * sin_turned
						sideways = across[i] * cos_turned + along[i] * sin_turned
					var rolling := hub_velocity.dot(forward)
					var drifting := hub_velocity.dot(sideways)
					var rim := wheel[i] * d.radius[i]
					var slipping := rim - rolling
					var pace := maxf(absf(rolling), absf(rim))
					# The carcass winds up with the slip and unwinds as fresh tread rolls in.
					var eased := maxf(1.0 - 0.8 * minf(slid[i], 1.0), 0.2)
					var relax_along := RELAX_ALONG * eased
					var relax_across := RELAX_ACROSS * eased
					pull[i] = (pull[i] + slipping * h) / (1.0 + pace * h / relax_along)
					sway[i] = (sway[i] - drifting * h) / (1.0 + pace * h / relax_across)
					var slow := SLOW_DAMPING * clampf(1.0 - pace / SLOW, 0.0, 1.0)
					var slip_along := pull[i] / relax_along + slipping * slow
					var slip_across := sway[i] / relax_across - drifting * slow + tilt[i]
					# Grip per load falls a little as the load goes up; the slip angle that
					# grips best rises with it.
					var loaded := pressing / d.standing[i]
					var holds := grip[i] * clampf(1.0 - LOAD_FADE * (loaded - 1.0), 0.6, 1.15)
					var by_slip := slip_along / peak_slip[i]
					var by_angle := slip_across / (peak_side[i] * clampf(0.55 + 0.45 * loaded, 0.6, 1.7))
					var total := sqrt(by_slip * by_slip + by_angle * by_angle)
					slid[i] = total
					var forward_push := 0.0
					var side_push := 0.0
					if total > 0.00001:
						var slide_speed := sqrt(slipping * slipping + drifting * drifting)
						holds /= 1.0 + fades[i] * slide_speed * minf(total, 1.0)
						var force := holds * pressing * sin(shape[i] * atan(shape_reach[i] * total))
						var share_along := by_slip / total
						var share_across := by_angle / total
						if total > 1.0 and slide_speed > 0.1:
							# Sliding: the force turns to point against the way the rubber slides.
							var blend := minf((total - 1.0) * 0.5, 1.0)
							share_along = lerpf(share_along, slipping / slide_speed, blend)
							share_across = lerpf(share_across, -drifting / slide_speed, blend)
							var size := sqrt(share_along * share_along + share_across * share_across)
							share_along /= size
							share_across /= size
						forward_push = force * share_along
						side_push = force * share_across
						if step == SUBSTEPS - 1:
							worst = maxf(worst, clampf((total - 0.9) / 1.3, 0.0, 1.0) * clampf(slide_speed / 5.0, 0.0, 1.0))
					taken[i] = forward_push * d.radius[i] * h / d.inertia[i]
					wheel[i] -= taken[i]
					if i < 2:
						aligning += side_push * (CASTER_TRAIL + TRAIL * maxf(1.0 - total, 0.0))
						front_load += pressing
					# The tyre's push on the ground reaches the body through the links.
					var shove := (forward * forward_push + sideways * side_push) * d.sprung_share
					lift = shove.dot(right) * d.jack[i] + shove.dot(nose) * d.anti[i]
					onto_hub = pressing * normal[i].dot(up)
					var through_links := (shove + (normal[i] - up * normal[i].dot(up)) * pressing) * h
					velocity += through_links * inverse_mass
					turning += inverse_inertia * spot[i].cross(through_links)
					push += through_links
					twist += spot[i].cross(through_links)
					pressed[i] += pressing * h
					pushed[i] += (forward * forward_push + sideways * side_push) * h
				else:
					slid[i] = 0.0
			# The body feels the spring; the hub feels the spring, the tyre and its own weight.
			var onto_body := up * ((spring + lift) * h)
			velocity += onto_body * inverse_mass
			turning += inverse_inertia * arm[i].cross(onto_body)
			push += onto_body
			twist += arm[i].cross(onto_body)
			climb[i] += (onto_hub - spring - lift - d.unsprung[i] * gravity_up) * h / d.unsprung[i]
			var body_rising := (velocity + turning.cross(arm[i])).dot(up)
			rise[i] += (climb[i] - body_rising) * h
			if rise[i] > bump + 0.012: # metal to metal
				rise[i] = bump + 0.012
				climb[i] = minf(climb[i], body_rising)
			elif rise[i] < -droop:
				rise[i] = -droop
				climb[i] = maxf(climb[i], body_rising)

		# The powertrain's couplings.
		var locked_front := (float(front_diff[0]) + absf(through * ratio * (d.share[0] + d.share[1])) * float(front_diff[1 if through >= 0.0 else 2])) * h
		var locked_rear := (float(rear_diff[0]) + absf(through * ratio * (d.share[2] + d.share[3])) * float(rear_diff[1 if through >= 0.0 else 2])) * h
		var locked_center := (float(center_diff[0]) + absf(through * ratio) * float(center_diff[1 if through >= 0.0 else 2])) * h
		var stopping := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
		for i in 4:
			var squeezed := brake * float(brakes[i >> 1])
			if spec["abs"] and squeezed > 0.0:
				# Anti-lock: lets the pressure off a wheel that is locking and brings it
				# back once the wheel has spun up again, a dozen times a second.
				var road := (velocity + turning.cross(arm[i])).dot(along[i])
				if absf(road) > 2.5:
					var locking := (road - (wheel[i] + taken[i]) * d.radius[i]) / absf(road) * signf(road) / peak_slip[i]
					if locking > 1.5:
						hold[i] = maxf(hold[i] - 30.0 * h, 0.03)
					elif locking < 1.0:
						hold[i] = minf(hold[i] + 6.0 * h, 1.0)
				else:
					hold[i] = 1.0
				squeezed *= hold[i]
			else:
				hold[i] = 1.0
			if handbrake and i >= 2:
				squeezed += float(spec.handbrake)
			if tcs > 0.0 and d.share[i] > 0.0:
				# Traction control: brakes a driven wheel that turns faster than grips best,
				# and eases the throttle for as long as it has to.
				var road := (velocity + turning.cross(arm[i]) - ground_velocity[i]).dot(along[i])
				var excess := ((wheel[i] + taken[i]) * d.radius[i] - road) * direction - tcs * peak_slip[i] * maxf(absf(road), 5.0)
				if excess > 0.0:
					squeezed += minf(excess * 500.0, 2000.0)
				spun[i] += excess / SUBSTEPS
			stopping[i] = (squeezed + nudge[i] + drag[i]) * h
		var clutch_sum := 0.0
		var front_sum := 0.0
		var rear_sum := 0.0
		var center_sum := 0.0
		var brake_sum := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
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
				if stopping[i] > 0.0:
					var before := brake_sum[i]
					brake_sum[i] = clampf(before - wheel[i] * d.inertia[i], -stopping[i], stopping[i])
					wheel[i] += (brake_sum[i] - before) / d.inertia[i]
		through = -clutch_sum / h
		passed += through
		# Spinning the engine up or down twists the body the other way on its mounts.
		twist += basis.z * (engine_inertia * (revs_before - revs) * 0.5)

		# The steering: the driver's hands, the tyres' self-aligning torque and the car's
		# weight straightening the wheels.
		var hands := clampf((d.aim - steering) * HAND_STIFFNESS * grasp - steer_speed * HAND_DAMPING * grasp, -HAND_TORQUE, HAND_TORQUE)
		steer_speed += (hands + aligning - front_load * KINGPIN * steering - steer_speed * STEER_DAMPING) * h / STEER_INERTIA
		steering += steer_speed * h
		if absf(steering) > lock:
			steering = clampf(steering, -lock, lock)
			steer_speed = 0.0

	if tcs > 0.0:
		var most := maxf(maxf(spun[0], spun[1]), maxf(spun[2], spun[3]))
		d.easing = clampf(d.easing + (-clampf(most * 3.0, 0.4, 5.0) if most > 0.0 else 3.0) * dt, 0.3, 1.0)

	# ---- Hand the tick's forces to the physics, and remember where everything got to.
	car.apply_central_impulse(push)
	car.apply_torque_impulse(twist)
	d.engine = revs
	d.torque = passed / SUBSTEPS
	d.steering = steering
	d.steer_speed = steer_speed
	d.spin = wheel
	d.rise = rise
	d.climb = climb
	d.pull = pull
	d.sway = sway
	d.slid = slid
	d.hold = hold
	d.squash = squash
	for i in 4:
		d.load[i] = pressed[i] / dt
		if not touching[i]:
			d.slip[i] = 0.0
			d.pull[i] = 0.0
			d.sway[i] = 0.0
			continue
		var road := (velocity + turning.cross(arm[i]) - ground_velocity[i]).dot(along[i])
		# For the driver aids, slip is measured against no less than a jogging pace.
		d.slip[i] = (wheel[i] * d.radius[i] - road) / maxf(absf(road), 5.0) / peak_slip[i]
		if ground[i] and not ground[i].freeze:
			ground[i].apply_impulse(-(normal[i] * pressed[i] + pushed[i]), spot[i] + center - ground[i].global_position)
		if i >= 2:
			d.surface = surface[i]
	d.skid = lerpf(d.skid, worst, clampf(dt * 12.0, 0.0, 1.0))
	_wear_engine(d, gas, dt)
	# Godot's vehicle wheels keep their body awake. A car that has come to rest gives them
	# up, so that it can fall asleep like any other prop, and takes them back when it moves.
	var calm := pedal == 0.0 and steer == 0.0 and still and velocity.length_squared() < 0.09 and turning.length_squared() < 0.09
	d.calm = d.calm + dt if calm else 0.0
	if (d.calm > 0.25) != d.resting:
		d.resting = not d.resting
		for i in 4:
			if not d.resting:
				_place_probe(d, car, i)
			elif d.probes[i].get_parent():
				car.remove_child(d.probes[i])
	_overloads(d, car, squash, dt)

	# ---- The body against whatever it is about to hit.
	var crushed := Structure.crumple(d.frame, car, velocity, turning, inverse_inertia, dt)
	if not crushed.is_empty():
		d.events.append(["crash", crushed[0], crushed[1]])
		_bent(d, car, true)
		var other := crushed[2] as Node
		if other and other.has_meta(&"frame") and other.get_parent().has_meta("drive"):
			_bent(other.get_parent().get_meta("drive"), other, true)
	# How the body is moving as the physics takes over for this tick. Whatever it is doing
	# differently afterwards, something it ran into did: see _knocked().
	d.left_at = PhysicsServer3D.body_get_state(car.get_rid(), PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY) + falling * dt
	d.left_spinning = PhysicsServer3D.body_get_state(car.get_rid(), PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY)
	d.left_known = true


# The engine's troubles: a holed radiator loses its water, an engine without water boils,
# and a boiling engine wears out.
static func _wear_engine(d: Drive, gas: float, dt: float) -> void:
	var firing := d.running and d.health > DEAD and d.engine > CRANK
	if d.leaking:
		d.coolant = maxf(d.coolant - dt / 35.0, 0.0)
	if firing and d.coolant < 0.35:
		d.heat += dt * (0.006 + 0.03 * gas * d.engine / (float(d.spec.engine.redline) * RPM))
	else:
		d.heat = maxf(d.heat - dt * 0.02, 0.0)
	if d.heat > 1.0 and firing:
		var before := d.health
		d.health = maxf(d.health - dt * 0.035, 0.0)
		if int(before * 20.0) != int(d.health * 20.0):
			d.dirty = true


# Hard landings and kerbs: a tyre squashed onto its rim bursts, a harder blow bends the
# suspension, and a harder one still takes the wheel off.
static func _overloads(d: Drive, car: VehicleBody3D, squash: PackedFloat32Array, dt: float) -> void:
	for i in 4:
		if d.gone[i]:
			continue
		var blow := d.load[i] / d.standing[i]
		if blow > ARM_BENDS:
			var side := -1.0 if i % 2 == 0 else 1.0
			# The lower arm gives: the top of the wheel leans out, and it toes whichever way it went.
			d.bend[i] += Vector2(randf_range(-0.03, 0.03), -side * 0.022) * minf(blow / ARM_BENDS - 1.0, 1.0) * dt * 60.0
			d.bend[i] = d.bend[i].clamp(Vector2(-0.3, -0.3), Vector2(0.3, 0.3))
			_align(d)
			d.dirty = true
			if blow > WHEEL_TEARS_OFF or absf(d.bend[i].y) > 0.26:
				_lose_wheel(d, car, i)
				continue
		if not d.flat[i] and blow > TYRE_BURSTS and squash[i] > d.radius[i] * SIDEWALL * 0.97:
			burst(d, car, i)


# Host: a tyre goes flat.
static func burst(d: Drive, car: Node3D, index: int) -> void:
	if d.flat[index] or d.gone[index]:
		return
	d.flat[index] = true
	d.dirty = true
	d.events.append(["burst", car.to_global(d.hub0[index] + d.shift[index])])


static func _lose_wheel(d: Drive, car: VehicleBody3D, index: int) -> void:
	if d.gone[index]:
		return
	d.gone[index] = true
	d.dirty = true
	var at := d.hub0[index] + d.shift[index] + Vector3(0.0, d.rise[index], 0.0)
	var where := Transform3D(car.global_basis.orthonormalized(), car.to_global(at))
	var moving := car.linear_velocity + car.angular_velocity.cross(where.origin - car.global_position)
	d.events.append(["wheel", index, where, moving, car.global_basis.x * d.spin[index]])
	d.spin[index] = 0.0
	_show_damage(d)
	if index < d.probes.size() and d.probes[index].get_parent():
		car.remove_child(d.probes[index])


# The structure has changed shape: everything fastened to it goes with it. The host also
# works out what broke.
static func _bent(d: Drive, car: Node3D, host: bool) -> void:
	for i in 4:
		d.shift[i] = Structure.moved(d.frame, d.hub0[i])
	_align(d)
	if host:
		d.dirty = true
		var vehicle := car as VehicleBody3D
		for i in 4:
			if not d.gone[i] and d.shift[i].length() > WHEEL_BREAKS:
				_lose_wheel(d, vehicle, i)
			elif not d.gone[i] and i < d.probes.size() and d.probe_at[i].distance_to(d.hub0[i] + d.shift[i] + Vector3(0.0, 0.22, 0.0)) > 0.03:
				_place_probe(d, vehicle, i)
		# The engine is hurt by how far the body around it has been pushed in; the radiator
		# sits at one end and is holed long before that.
		var crushed := Structure.moved(d.frame, d.spec.engine.at).length()
		var left := 1.0 - smoothstep(0.1, 0.45, crushed)
		if left < d.health:
			d.health = left
		if not d.leaking and Structure.moved(d.frame, d.spec.radiator).length() > 0.16:
			d.leaking = true
		var panes := _panes(d)
		for pane in 4:
			var cracked := clampf((Structure.moved(d.frame, panes[pane]).length() - 0.025) / 0.11, 0.0, 1.0)
			if cracked > d.glass_state[pane]:
				if cracked >= 1.0 and d.glass_state[pane] < 1.0:
					d.events.append(["glass", car.to_global(panes[pane])])
				d.glass_state[pane] = cracked
	_show_damage(d)


# Host: breaks the glass nearest to a point in the world (a bullet, a blast).
static func smash_glass(prop: Node3D, at: Vector3, reach: float) -> void:
	var d: Drive = prop.get_meta("drive")
	var car: Node3D = prop.get_meta("bodies")[0]
	var spot := car.to_local(at)
	var panes := _panes(d)
	for pane in 4:
		if d.glass_state[pane] < 1.0 and spot.distance_to(panes[pane]) < reach:
			d.glass_state[pane] = 1.0
			d.dirty = true
			d.events.append(["glass", car.to_global(panes[pane])])
	_show_damage(d)


# The middle of the windscreen, the rear window and the left and right windows, in the body.
static func _panes(d: Drive) -> Array[Vector3]:
	var glass: Array = d.spec.glass
	var side := (float(glass[1]) + float(glass[2])) * 0.5
	return [Vector3(0.0, glass[4], (float(glass[0]) + float(glass[1])) * 0.5), Vector3(0.0, glass[4], (float(glass[2]) + float(glass[3])) * 0.5),
			Vector3(-float(glass[5]), glass[4], side), Vector3(float(glass[5]), glass[4], side)]


# Host: a bullet hit the car at `at` (in the world). A tyre it hits goes flat; a window
# cracks, and falls out after a few.
static func shot(prop: Node3D, at: Vector3) -> void:
	var d: Drive = prop.get_meta("drive")
	var car: Node3D = prop.get_meta("bodies")[0]
	var spot := car.to_local(at)
	for i in 4:
		var hub := d.hub0[i] + d.shift[i] + Vector3(0.0, d.rise[i], 0.0)
		if not d.gone[i] and absf(spot.x - hub.x) < 0.35 and Vector2(spot.y - hub.y, spot.z - hub.z).length() < d.radius[i] + 0.06:
			burst(d, car, i)
			return
	var glass: Array = d.spec.glass
	if spot.y < float(glass[4]) - 0.24 or spot.z < float(glass[0]) or spot.z > float(glass[3]):
		return
	var panes := _panes(d)
	var nearest := 0
	for pane in 4:
		if spot.distance_squared_to(panes[pane]) < spot.distance_squared_to(panes[nearest]):
			nearest = pane
	if d.glass_state[nearest] >= 1.0:
		return
	d.glass_state[nearest] = minf(d.glass_state[nearest] + 0.4, 1.0)
	d.dirty = true
	if d.glass_state[nearest] >= 1.0:
		d.events.append(["glass", car.to_global(panes[nearest])])
	_show_damage(d)


# Each wheel's toe and lean: as set up, as knocked about, and as the bent body turns it.
static func _align(d: Drive) -> void:
	for i in 4:
		var axle := i >> 1
		var side := -1.0 if i % 2 == 0 else 1.0
		var twisted := Structure.turned(d.frame, d.hub0[i]) if Structure.is_bent(d.frame) else Vector3.ZERO
		d.toe[i] = deg_to_rad(float(d.spec.toe[axle])) * side + d.bend[i].x + twisted.y
		d.lean[i] = deg_to_rad(float(d.spec.camber[axle])) * side + d.bend[i].y - twisted.z


static func _show_damage(d: Drive) -> void:
	for i in 4:
		d.hubs[i].visible = not d.gone[i]
	if d.glass:
		d.glass.set_instance_shader_parameter(&"cracks", Vector4(d.glass_state[0], d.glass_state[1], d.glass_state[2], d.glass_state[3]))


# Host: what the body ran into without its structure seeing it coming (a pole between two
# of its probes, a crate thrown at it, the ground under its belly) dents it afterwards, by
# how much the collision changed its speed at the places it touched.
static func _knocked(d: Drive, car: RigidBody3D) -> void:
	d.left_known = false
	var state := PhysicsServer3D.body_get_direct_state(car.get_rid())
	if state == null or state.get_contact_count() == 0:
		return
	var changed := state.linear_velocity - d.left_at
	var spun := state.angular_velocity - d.left_spinning
	if changed.length_squared() + spun.length_squared() * 2.0 < 0.25:
		return
	var center := state.transform.origin + state.center_of_mass
	var kicks := PackedFloat32Array()
	var worst := 0.0
	for i in state.get_contact_count():
		var kicked := (changed + spun.cross(state.get_contact_local_position(i) - center)).dot(state.get_contact_local_normal(i))
		kicks.append(kicked)
		worst = maxf(worst, kicked)
	var sharing := 0
	for kicked in kicks:
		if kicked > worst * 0.5:
			sharing += 1
	var into_body := car.global_basis.orthonormalized().inverse()
	var deepest := 0.0
	var spent := 0.0
	var where := Vector3.ZERO
	for i in kicks.size():
		var kicked := kicks[i]
		if kicked <= worst * 0.5:
			continue
		var normal := state.get_contact_local_normal(i) # from the other thing into the car
		var spot := state.get_contact_local_position(i)
		var arm := spot - center
		var gives := state.inverse_mass + normal.dot((state.inverse_inertia_tensor * arm.cross(normal)).cross(arm))
		var other := state.get_contact_collider_object(i) as RigidBody3D
		var loose := other != null and not other.freeze
		# (Something light hardly slows the car, however fast it came.)
		var closing := kicked * (1.0 + 1.0 / (gives * other.mass)) if loose else kicked
		if closing < DENT_SPEED:
			continue
		# A wall gives nothing, so the car takes it all; something loose takes its own share.
		var energy := 0.5 * kicked * closing / gives * (0.4 if loose else 0.7) / sharing
		var deep := Structure.strike(d.frame, car.to_local(spot), into_body * normal, energy, Structure.severity_of(closing))
		spent += energy
		if deep > deepest:
			deepest = deep
			where = spot
	if deepest > 0.0:
		d.events.append(["crash", spent, where])
		_bent(d, car, true)


# Host: a blast at `center` that reaches `reach` metres caves in the side facing it.
static func blasted(prop: Node3D, center: Vector3, reach: float) -> void:
	var d: Drive = prop.get_meta("drive")
	var car: RigidBody3D = prop.get_meta("bodies")[0]
	var spot := car.to_local(center)
	var nearest := (car.center_of_mass - spot).normalized()
	var far := (car.global_position - center).length()
	var strength := clampf(1.0 - far / maxf(reach, 0.1), 0.0, 1.0)
	if strength <= 0.05:
		return
	var deep := 0.0
	for index in d.frame.now.size():
		var facing := -d.frame.probe_out[index].dot(nearest)
		if facing > 0.35:
			deep = maxf(deep, Structure.dent(d.frame, d.frame.now[index], nearest * (0.3 * strength * strength * facing)).length())
	if deep > 0.0:
		Structure.settle(d.frame)
		_bent(d, car, true)
	if strength > 0.25:
		smash_glass(prop, center, 100.0)


# Host: what has happened to the car since this was last asked, for props.gd to act on:
# ["crash", J, where], ["burst", where], ["glass", where],
# ["wheel", which, where it is, how fast it moves, how fast it spins].
static func take_events(prop: Node3D) -> Array:
	var d: Drive = prop.get_meta("drive")
	if d.events.is_empty():
		return d.events
	var events := d.events
	d.events = []
	return events


# Host: true when the damage has changed and it is time the other players heard (at most
# ten times a second while it is changing).
static func damage_to_send(prop: Node3D, now: int) -> bool:
	var d: Drive = prop.get_meta("drive")
	if not d.dirty or now - d.told < 100:
		return false
	d.dirty = false
	d.told = now
	return true


static func is_damaged(prop: Node3D) -> bool:
	var d: Drive = prop.get_meta("drive")
	return Structure.is_bent(d.frame) or d.health < 1.0 or d.leaking or true in d.gone or true in d.flat \
			or d.glass_state != PackedFloat32Array([0.0, 0.0, 0.0, 0.0]) or d.bend != PackedVector2Array([Vector2.ZERO, Vector2.ZERO, Vector2.ZERO, Vector2.ZERO])


# The car's damage as bytes: which wheels are gone or flat, how each is bent, the engine,
# the radiator, the glass, and the structure's shape.
static func damage_state(prop: Node3D) -> PackedByteArray:
	var d: Drive = prop.get_meta("drive")
	var bytes := PackedByteArray()
	bytes.resize(16)
	bytes[0] = 1
	for i in 4:
		bytes[1] |= (int(d.gone[i]) << i) | (int(d.flat[i]) << (4 + i))
		bytes.encode_s8(2 + i * 2, clampi(roundi(d.bend[i].x * 250.0), -127, 127))
		bytes.encode_s8(3 + i * 2, clampi(roundi(d.bend[i].y * 250.0), -127, 127))
		bytes[12 + i] = roundi(d.glass_state[i] * 255.0)
	bytes[10] = roundi(d.health * 255.0)
	bytes[11] = int(d.leaking)
	bytes.append_array(Structure.pack(d.frame))
	return bytes


# Guest: take the host's word for the damage.
static func receive_damage(prop: Node3D, bytes: PackedByteArray) -> void:
	if bytes.size() < 17 or bytes[0] != 1 or bytes.size() > 4096:
		return
	var d: Drive = prop.get_meta("drive")
	for i in 4:
		d.gone[i] = bytes[1] & (1 << i) != 0
		d.flat[i] = bytes[1] & (1 << (4 + i)) != 0
		d.bend[i] = Vector2(bytes.decode_s8(2 + i * 2), bytes.decode_s8(3 + i * 2)) / 250.0
		d.glass_state[i] = bytes[12 + i] / 255.0
	d.health = bytes[10] / 255.0
	d.leaking = bytes[11] != 0
	Structure.unpack(d.frame, bytes.slice(16))
	_bent(d, prop.get_meta("bodies")[0], false)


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
	var pose := Transform3D(Basis(Vector3.UP, yaw), car.global_position + Vector3.UP * 0.7)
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
	state[0] = snappedf(d.steering, 0.004)
	for i in 4:
		state[1 + i] = snappedf(d.rise[i], 0.002)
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
	d.steering = clampf(state[0], -1.5, 1.5)
	for i in 4:
		d.rise[i] = clampf(state[1 + i], -0.5, 0.5)
		d.spin[i] = clampf(state[5 + i], -400.0, 400.0)
	d.engine = clampf(state[9], 0.0, 20000.0) * RPM
	d.gas = clampf(state[10], 0.0, 1.0)
	d.gear = int(state[11])
	d.skid = clampf(state[12], 0.0, 1.0)
	d.surface = clampi(int(state[13]), 0, Surfaces.TYPES.size() - 1)
	d.braking = state[14] > 0.5
	d.running = d.engine > 1.0


# Every computer, every physics tick: turn and place the wheels, let the body sway, play
# the sounds, and throw up smoke, dust and steam.
static func animate(prop: Node3D, delta: float) -> void:
	var d: Drive = prop.get_meta("drive")
	var car: RigidBody3D = prop.get_meta("bodies")[0]
	var down := -car.global_basis.y.normalized()
	var redrawn := false
	for i in 4:
		if d.gone[i]:
			continue
		d.angle[i] = wrapf(d.angle[i] - d.spin[i] * delta, -PI, PI)
		var hub := d.hubs[i]
		var place := d.hub0[i] + d.shift[i]
		place.y = lerpf(hub.position.y, place.y + d.rise[i], clampf(delta * 30.0, 0.0, 1.0))
		hub.position = place
		var stance := Basis(Vector3.UP, _wheel_yaw(d, i)) * Basis(Vector3.BACK, -(d.lean[i] + d.lean_gain[i] * d.rise[i]))
		if d.spins[i] == hub:
			hub.basis = stance * Basis(Vector3.RIGHT, d.angle[i])
		else:
			hub.basis = stance
			d.spins[i].basis = Basis(Vector3.RIGHT, d.angle[i])
		# The tyre's flat spot on the ground (a flat tyre sits on its rim).
		var wall := d.radius[i] * SIDEWALL
		var flattened := wall * 0.93 if d.flat[i] else clampf(d.squash[i] if not car.freeze else d.standing[i] / TYRE_SPRING, 0.0, wall * 0.6)
		if d.tyres[i] and (absf(flattened - d.drawn[i]) > 0.002 or down.dot(d.drawn_down) < 0.9998):
			d.drawn[i] = flattened
			d.tyres[i].set_instance_shader_parameter(&"squash", Vector4(down.x, down.y, down.z, d.radius[i] - flattened))
			redrawn = true
	if redrawn:
		d.drawn_down = down
	if d.braking != d.lit and d.shell:
		d.lit = d.braking
		d.shell.set_instance_shader_parameter(&"braking", 1.0 if d.lit else 0.0)

	# The body sways on its own springiness when the car is jolted.
	var moving := car.linear_velocity if not car.freeze else (car.global_position - d.last_position) / delta
	var jolt := (moving - d.last_velocity) / delta
	d.last_velocity = moving
	d.last_position = car.global_position
	Structure.sway(d.frame, jolt * car.global_basis.orthonormalized(), Structure.WAKE if not car.freeze else 30.0, delta)

	var rolling := 0.0 # m/s, the wheels that are on the ground
	for i in 4:
		if not d.gone[i] and d.rise[i] > -float(d.spec.travel[1]) + 0.004:
			rolling += absf(d.spin[i]) * d.radius[i] * 0.25
	d.sound.drive(d.engine / RPM, d.spec.engine.redline, 0.0 if d.fuel_cut > 0.0 else d.gas, d.gear, d.skid,
			Surfaces.TYPES[d.surface], rolling, delta)

	# Steam from a holed radiator, smoke from a hurt engine.
	if d.engine > CRANK and (d.leaking or d.health < 0.7):
		d.smoke_wait -= delta
		if d.smoke_wait <= 0.0:
			d.smoke_wait = 0.16
			if d.leaking:
				PropEffects.puff(car, car.to_global(Vector3(d.spec.radiator) + Structure.moved(d.frame, d.spec.radiator) + Vector3(0, 0.25, 0)), 0.9, Color(0.95, 0.96, 0.97, 0.3))
			if d.health < 0.7:
				PropEffects.puff(car, car.to_global(Vector3(d.spec.engine.at) + Vector3(0, 0.45, 0)), 1.1, Color(0.12, 0.12, 0.12, 0.25 + 0.4 * (1.0 - d.health)))
	if d.skid < SMOKE_SLIP or car.global_basis.y.y < 0.6:
		return
	d.puff_wait = maxf(d.puff_wait - delta, 0.0)
	if d.puff_wait > 0.0:
		return
	d.puff_wait = 0.07
	var kind: Dictionary = Surfaces.TYPES[d.surface]
	for i in 4:
		if d.gone[i] or (d.share[i] <= 0.0 and i < 2):
			continue # undriven front wheels rarely smoke
		var at := d.hubs[i].global_position - car.global_basis.y * (d.radius[i] - 0.08)
		PropEffects.puff(car, at, clampf(d.skid * 1.6, 0.5, 1.6), kind.dust)


# Once a tick, after every car has been animated.
static func draw_structures() -> void:
	Structure.flush()


# A wheel's turn to the left (rad): the steering (the inside front wheel follows a smaller
# circle than the outside one) and its own toe.
static func _wheel_yaw(d: Drive, index: int) -> float:
	var steering := d.steering
	if index >= 2 or is_zero_approx(steering):
		return d.toe[index]
	var wheelbase := d.hub0[2].z - d.hub0[0].z
	var circle := wheelbase / tan(absf(steering))
	var side := -1.0 if index == 0 else 1.0
	return signf(steering) * atan(wheelbase / (circle + side * signf(steering) * absf(d.hub0[index].x))) + d.toe[index]
