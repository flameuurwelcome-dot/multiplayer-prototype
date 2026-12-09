extends RefCounted

## Cars. The driving is the physics of Shift (shift_physics.gd, by Kakoii Hito, MIT): its
## brush tyres, its springs, dampers and anti-roll bars, its engine, clutch, gearbox,
## differentials and brakes, its Ackermann steering and its air drag and downforce. This
## file sets this game's two cars up with those parts, runs them, and does what Shift does
## not: the driver's feet and hands, the damage, and what guests see and hear.
##
## The body is one of Godot's own vehicle bodies (VehicleBody3D) and each wheel has one of
## Godot's vehicle wheels (VehicleWheel3D) under it, which finds the ground the tyre stands
## on; that stands in for the ray Shift casts down from each wheel. Godot's own spring and
## grip for those wheels are switched off. Shift steps its cars 240 times a second, so the
## host steps a car SUBSTEPS times inside each physics tick, carrying the body's motion and
## the springs' squeeze along from step to step, and hands Godot the sum.
##
## - The driver. Shift has a manual gearbox and a clutch pedal and leaves both to the
##   player; this game's cars have no gear lever, so a driver in here works them: first or
##   reverse from a standstill, up and down by the revs, the clutch let in by the revs and
##   pressed for each change. W and S are a foot on a pedal that takes a moment to go down
##   (PEDAL_DOWN). The engine idles (Shift's does not). Space is a handbrake on the rear
##   wheels (Shift has none).
## - The steering keys. A or D asks for the wheels turned towards the lock, and Shift turns
##   them there at its tire_turn_speed. With "Limit steering at speed" on (the player's
##   setting, on unless switched off) a key is a hand that takes a moment to turn the
##   wheel (STEER_KEY) and turns it no further than the front tyres can use: a little past
##   the way the front of the car is going, which in a slide is as far into the slide as
##   it takes (_steer_reach). That only changes what the keys ask for: nothing steers,
##   brakes or lifts off for the driver. Shift's anti-lock brakes and traction control are
##   in shift_physics.gd, switched off.
## - The body is a soft structure (car_structure.gd): it crumples, and what crumples matters.
##   Wheels move and point where the bent body puts them, hard landings bend suspension and
##   burst tyres, wheels break off, a crushed engine loses power and dies, a holed radiator
##   boils it, glass cracks and falls out.
##
## Guests get the body's pose, a few numbers for the wheels and the engine (wheel_state) and
## the damage (damage_state), and draw and play sounds from those.

const PropEffects := preload("res://scripts/props/prop_effects.gd")
const Surfaces := preload("res://scripts/world/surfaces.gd")
const CarAudio := preload("res://scripts/vehicles/cars/car_audio.gd")
const Structure := preload("res://scripts/vehicles/cars/car_structure.gd")
const Shift := preload("res://scripts/vehicles/cars/shift_physics.gd")

static var wheel_scenes := {} # "car_0" -> that wheel's model as a scene of its own, for when it comes off

const SCENES := {
	"car": preload("res://scenes/props/car.scn"),
	"drift_car": preload("res://scenes/props/drift_car.scn"),
}
# Each car, in the terms of Shift's tuning values (_values turns one into the other).
# mass kg; com: centre of mass in the body (the share of the weight on each axle comes from
# it); radius and wheel_inertia [front, rear]. ride: spring frequency Hz; bump: how far a
# wheel can come up from standing (m; it hangs down as far as its spring is squeezed
# standing); damping: share of critical; roll_bar: anti-roll bar as a share of the spring.
# camber and camber_gain (degrees, and degrees per metre the wheel rises) are only how the
# wheels are drawn: Shift's tyres do not know lean.
# grip: the tyres' friction on dry asphalt [front, rear] (brush_mu); bite: the wheelspin
# (as a share of the road speed) and the slip angle (degrees) at which a tyre's whole
# contact patch slides under the load it stands with: the tyre's stiffness along and across
# (brush_Csx, brush_Csy) follows from them.
# engine: idle and redline rpm, inertia kg m2, friction [N m, more at the redline, more
# still by the square], torque [[rpm, N m], ...] at full throttle, at: where it sits in the
# body. launch: rpm by which the driver has the clutch fully in. drive: which wheels the
# engine turns; split: share of the torque to the front (awd). diff: ["open"],
# ["torsen", torque bias ratio] or ["clutch", preload N m, ramp].
# brake: N m per wheel [front, rear] with the pedal on the floor; handbrake: N m on each rear
# wheel. aero: [drag area, downforce area] m2. lock: full steering lock at the wheels (rad);
# steer_speed: how fast they turn (rad/s); wheel_turns: turns of the steering wheel from lock
# to lock. cabin: where the stiff middle of the body starts and ends along
# the car. glass: [front of the windows, where the windscreen ends, where the rear glass
# starts, rear of the windows, height, half the width]; the middle of each pane is where the
# body is watched for the crush that cracks it. A car with no rear window has its last two
# the same. seat: the top of the driver's seat cushion, from the middle of the body (the
# hips come to rest a hand above it); floor: the height of the cabin floor; recline: how far
# the back leans (degrees); eye and head: the first-person camera's height above the floor
# and how far behind the hips it is; exit: where the driver steps out.
const SPECS := {
	"car": {
		"name": "Sports Car", "hubs": ["FL Wheel", "FR Wheel", "BL Wheel", "BR Wheel"],
		"mass": 1560.0, "com": Vector3(0.0, -0.01, 0.19),
		"radius": [0.33, 0.355], "wheel_inertia": [1.3, 2.0],
		"ride": [2.3, 2.5], "bump": [0.07, 0.07], "damping": [0.65, 0.65], "roll_bar": [0.4, 0.25],
		"camber": [-1.0, -1.6], "camber_gain": [-14.0, -12.0],
		"grip": [1.3, 1.5], "bite": [[0.12, 10.0], [0.12, 8.0]],
		"engine": {"idle": 950.0, "redline": 8300.0, "inertia": 0.22, "friction": [20.0, 43.0, 0.0],
			"torque": [[0, 300], [1000, 420], [2000, 520], [3000, 590], [4000, 640], [5500, 690], [6500, 680], [7500, 640], [8300, 585]],
			"sound": "v8", "turbo": false, "at": Vector3(0.0, 0.0, 0.95)},
		"radiator": Vector3(0.0, -0.1, -1.95),
		"gears": [3.91, 2.44, 1.81, 1.46, 1.19, 0.97, 0.84], "reverse": 2.93, "final": 2.86, "shift": 0.12, "launch": 6000.0,
		"drive": "awd", "split": 0.2, "diff": ["torsen", 2.5],
		"brake": [1900.0, 1250.0], "handbrake": 3200.0,
		"aero": [0.72, 1.2], "lock": 0.56, "steer_speed": 3.5, "wheel_turns": 2.4,
		"cabin": Vector2(-1.05, 0.75), "glass": [-1.6, -0.75, -0.25, -0.25, 0.42, 0.7],
		"seat": Vector3(-0.425, -0.3, -0.4), "floor": -0.25, "recline": 45.0, "exit": Vector3(-1.95, -0.4, -0.2), "eye": 0.7, "head": 0.2,
	},
	"drift_car": {
		"name": "Drift Car", "hubs": ["FL Wheel", "FR Wheel", "BL Wheel", "BR Wheel"],
		"mass": 1390.0, "com": Vector3(0.0, 0.05, -0.08),
		"radius": [0.34, 0.34], "wheel_inertia": [1.5, 1.6],
		"ride": [1.9, 1.8], "bump": [0.09, 0.09], "damping": [0.6, 0.6], "roll_bar": [0.375, 0.2],
		"camber": [-2.6, -0.8], "camber_gain": [-12.0, -10.0],
		"grip": [1.1, 1.18], "bite": [[0.12, 10.0], [0.12, 10.0]],
		"engine": {"idle": 950.0, "redline": 7200.0, "inertia": 0.17, "friction": [18.0, 38.0, 0.0],
			"torque": [[0, 160], [1000, 290], [2000, 375], [3000, 430], [4400, 455], [5600, 435], [6500, 390], [7200, 335]],
			"sound": "i6", "turbo": true, "at": Vector3(0.0, 0.05, -1.5)},
		"radiator": Vector3(0.0, 0.0, -1.95),
		"gears": [3.2, 2.1, 1.5, 1.15, 0.92, 0.75], "reverse": 3.0, "final": 3.9, "shift": 0.14, "launch": 4800.0,
		"drive": "rwd", "split": 0.0, "diff": ["clutch", 400.0, 1.0],
		"brake": [1600.0, 600.0], "handbrake": 5200.0,
		"aero": [0.72, 0.25], "lock": 0.95, "steer_speed": 3.5, "wheel_turns": 2.2,
		"cabin": Vector2(-0.95, 1.25), "glass": [-1.0, -0.2, 1.4, 2.0, 0.72, 0.72],
		"seat": Vector3(-0.39, -0.08, -0.05), "floor": -0.17, "recline": 30.0, "exit": Vector3(-1.85, -0.4, 0.0), "eye": 0.9, "head": 0.12,
	},
}
const SUBSTEPS := 4 # Shift's whole car is stepped this often per physics tick: 240 times a second, as Shift does
const GRAVITY := 9.8
const RPM := PI / 30.0 # rad/s per rpm
const STATE_SIZE := 15
const SMOKE_SLIP := 0.45 # how hard the tyres must be sliding to smoke
const FLIP_RESET_TIME := 2.5
const TYRE_SPRING := 250000.0 # N per metre a tyre is squashed (only how flat its foot is drawn)
const SIDEWALL := 0.27 # of the wheel's radius is rubber and air
const PEDAL_DOWN := 3.5 # per second: a key is a foot on a pedal, and a foot takes this long to push one to the floor
const PEDAL_UP := 7.0 # and comes off it quicker
const NO_PANE := Vector3(INF, INF, INF) # where a window is that the car does not have
const STEER_BITE := 0.9 # of the slip angle at which a front tyre's whole contact patch slides: how far the limited steering points the wheels away from where they are going
const STEER_KEY := 6.0 # per second: with the limit on, A or D is a hand that takes this long to turn the wheel as far as it may go
const TURNING := 26.0 # rad/s: an engine slower than this is not running
const DEAD := 0.22 # engine health below which it will not run
const WHEEL_BREAKS := 0.3 # m a hub can be pushed out of place before the wheel comes off
const DENT_SPEED := 2.2 # m/s into the body that leaves a mark
# What a blow does to a wheel whose spring is squeezed as far as it goes, by how many times
# its standing load its spring and damper pushed back with for a tick.
# (Shift's spring has no bump stop: squeezed right up, it is the damper that pushes back,
# by how fast the car came down. The stiff Sports Car reaches these from lower than the
# Drift Car: dropped 3 m its tyres burst and from 6 m its wheels come off; the Drift
# Car's burst from 6 m and its wheels come off from 12 m.)
const TYRE_BURSTS := 12.0
const ARM_BENDS := 15.0
const WHEEL_TEARS_OFF := 18.0


# One car's moving parts. Kept on the prop as the meta "drive".
class Drive extends RefCounted:
	var kind := ""
	var spec := {}
	# Shift's car: its tuning, and its state from step to step (host).
	var values: Shift.Values
	var wheels := Shift.Wheels.new()
	var springs := Shift.Suspension.new()
	var motor := Shift.Motor.new()
	var gearbox := Shift.Transmission.new()
	var brakes := Shift.Brake.new()
	var rack := Shift.Steering.new()
	var assists := Shift.Assists.new()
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
	var standing := PackedFloat32Array() # N each tyre carries standing still
	var rest_drop := PackedFloat32Array() # m each spring is squeezed standing still: how far the wheel can hang down
	var radius := PackedFloat32Array()
	var driven := [false, false, false, false] # the engine turns this wheel
	var gone := [false, false, false, false] # the wheel has broken off
	var flat := [false, false, false, false]
	var rise := PackedFloat32Array([0.0, 0.0, 0.0, 0.0]) # how far each wheel is up from standing (m)
	var squash := PackedFloat32Array([0.0, 0.0, 0.0, 0.0]) # m each tyre is squashed, as drawn
	var spin := PackedFloat32Array([0.0, 0.0, 0.0, 0.0]) # rad/s, forwards is positive
	var angle := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
	var slip := PackedFloat32Array([0.0, 0.0, 0.0, 0.0]) # each tyre's slip, where 1 and over is the whole contact patch sliding (Shift's theta)
	var load := PackedFloat32Array([0.0, 0.0, 0.0, 0.0]) # N on each tyre
	var engine := 0.0 # rad/s
	var running := false # somebody has the ignition on
	var gas := 0.0 # the throttle the engine gets: the pedal, shut while a gear goes in
	var hand := 0.0 # how far the driver's hand has turned the steering wheel of what it may be turned, -1 to 1 (with the steering limit on)
	var foot := 0.0 # how far down the throttle pedal is, 0 to 1
	var brake_foot := 0.0 # and the brake pedal
	var gear := 0 # -1 reverse, 0 neutral, 1.. forward gears
	var want_gear := 0 # the gear the driver is going for
	var clutch := 0.0 # the driver's clutch foot: 0 pedal down (open), 1 pedal up (closed)
	var locked := false # the clutch has stopped slipping
	var still := 0.0 # seconds stopped with no pedal
	var lifted := 0.0 # seconds since the throttle was last pressed
	var calm := 0.0 # seconds the car has stood still with nobody touching the controls
	var resting := false # its ground probes are out, so that the body can fall asleep
	var steering := 0.0 # rad at the front wheels, left is positive
	var steering_wheel: Node3D # the one in the cabin
	var column := Vector3.FORWARD # the axis it turns about
	var skid := 0.0 # 0..1, how hard the tyres are sliding
	var surface := Surfaces.CONCRETE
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
	var mass: float = spec.mass
	car.mass = mass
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
	for hub_name: String in spec.hubs:
		var hub: Node3D = car.get_node(hub_name)
		var spin := hub.get_node_or_null("Spin") as Node3D
		drive.hubs.append(hub)
		drive.spins.append(spin if spin else hub)
		drive.tyres.append(hub.find_child("Tyre", true, false) as MeshInstance3D)
		drive.hub0.append(hub.position)
	# How the weight sits on the axles: Shift's springs are as stiff as the ride frequency
	# asks for the weight each carries.
	var front_z := drive.hub0[0].z
	var rear_z := drive.hub0[2].z
	var wheelbase := rear_z - front_z
	var on_front: float = (rear_z - float(spec.com.z)) / wheelbase
	var track := absf(drive.hub0[1].x - drive.hub0[0].x)
	# The body's resistance to being turned: a car's weight sits closer in than a brick's.
	var to_front := float(spec.com.z) - front_z
	var to_rear := rear_z - float(spec.com.z)
	var yaw := mass * to_front * to_rear * 0.92
	car.inertia = Vector3(yaw * 0.9, yaw, mass * pow(track * 0.34, 2.0))
	var values := _values(spec, wheelbase, track, on_front)
	drive.values = values
	drive.driven = [values.fl_torque_engine, values.fr_torque_engine, values.rl_torque_engine, values.rr_torque_engine]
	for i in 4:
		var axle := i >> 1
		var side := -1.0 if i % 2 == 0 else 1.0
		drive.standing.append(mass * GRAVITY * values.weight_distribution[i])
		drive.rest_drop.append(GRAVITY / pow(TAU * values.ride_frequency[i], 2.0))
		drive.radius.append(spec.radius[axle])
		drive.lean_gain.append(deg_to_rad(float(spec.camber_gain[axle])) * side)
		drive.squash[i] = drive.standing[i] / TYRE_SPRING
		drive.springs.compression[i] = drive.rest_drop[i]
	drive.shell = car.get_node_or_null("Body") as MeshInstance3D
	drive.steering_wheel = car.get_node_or_null("Steering") as Node3D
	if drive.steering_wheel:
		drive.column = drive.steering_wheel.get_meta(&"column", Vector3.FORWARD)
	drive.glass = car.get_node_or_null("Glass") as MeshInstance3D
	drive.frame = Structure.build(car, [car.get_node("Collision"), car.get_node("Cabin")], [drive.shell, drive.glass],
			spec.cabin, mass / 1400.0, simulate)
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


# One of this game's cars as Shift's tuning values.
static func _values(spec: Dictionary, wheelbase: float, track: float, on_front: float) -> Shift.Values:
	var v := Shift.Values.new()
	var mass: float = spec.mass
	v.wheel_base = wheelbase
	v.track = track
	for i in 4:
		var axle := i >> 1
		v.weight_distribution[i] = (on_front if axle == 0 else 1.0 - on_front) * 0.5
		v.ride_frequency[i] = spec.ride[axle]
		v.damper_ratio[i] = spec.damping[axle]
		var standing := mass * GRAVITY * v.weight_distribution[i]
		# (Shift's spring pushes with nothing when the wheel hangs right down, so standing
		# still it is squeezed by the weight it carries.)
		v.max_compression[i] = GRAVITY / pow(TAU * v.ride_frequency[i], 2.0) + float(spec.bump[axle])
		v.wheel_radius[i] = spec.radius[axle]
		v.wheel_inertia[i] = spec.wheel_inertia[axle]
		v.brush_mu[i] = spec.grip[axle]
		v.brush_Csx[i] = 3.0 * v.brush_mu[i] * standing / float(spec.bite[axle][0])
		v.brush_Csy[i] = 3.0 * v.brush_mu[i] * standing / tan(deg_to_rad(float(spec.bite[axle][1])))
	v.front_antiroll_bar_stiffness = Shift._spring_rate_calc(mass, v, 0) * float(spec.roll_bar[0])
	v.rear_antiroll_bar_stiffness = Shift._spring_rate_calc(mass, v, 2) * float(spec.roll_bar[1])
	v.max_tire_turn_angle = rad_to_deg(float(spec.lock))
	v.steering_wheel_travel = float(spec.wheel_turns) * 180.0 # degrees from the middle to the lock
	v.steering_ratio = v.steering_wheel_travel / v.max_tire_turn_angle
	v.tire_turn_speed = spec.steer_speed
	var brakes: Array = spec.brake
	v.max_brake_torque = 2.0 * (float(brakes[0]) + float(brakes[1]))
	for i in 4:
		v.brake_balance[i] = float(brakes[i >> 1]) * 4.0 / v.max_brake_torque
	var engine: Dictionary = spec.engine
	v.max_rpm = engine.redline
	v.idle_rpm = engine.idle
	v.engine_inertia = engine.inertia
	v.friction_c0 = engine.friction[0]
	v.friction_c1 = engine.friction[1]
	v.friction_c2 = engine.friction[2]
	v.max_torque = 0.0
	for point: Array in engine.torque:
		v.max_torque = maxf(v.max_torque, point[1])
	v.torque_curve = Curve.new()
	for point: Array in engine.torque:
		v.torque_curve.add_point(Vector2(float(point[0]) / v.max_rpm, float(point[1]) / v.max_torque), 0.0, 0.0, Curve.TANGENT_LINEAR, Curve.TANGENT_LINEAR)
	v.fl_torque_engine = spec.drive != "rwd"
	v.fr_torque_engine = spec.drive != "rwd"
	v.rl_torque_engine = spec.drive != "fwd"
	v.rr_torque_engine = spec.drive != "fwd"
	v.center_diff_split = spec.split
	var diff: Array = spec.diff
	match diff[0]:
		"torsen":
			v.differential = Shift.DifferentialType.TORSEN_LSD
			v.TBR = diff[1]
		"clutch":
			v.differential = Shift.DifferentialType.CLUTCH_LSD
			v.minimum_clutch_lsd_force = diff[1]
			v.clutch_lsd_ramp_factor = diff[2]
		_:
			v.differential = Shift.DifferentialType.OPEN
	v.gear_ratio = [-float(spec.reverse), 0.0]
	for gear: float in spec.gears:
		v.gear_ratio.append(gear)
	v.final_drive = spec.final
	v.max_clutch_torque = v.max_torque * 1.7
	v.time_per_shift = spec.shift
	# (Shift has a drag coefficient and an area: here the first holds their product.)
	var aero: Array = spec.aero
	v.drag_coefficient = aero[0]
	v.drag_frontal_area = 1.0
	v.downforce_lift_coefficient = -float(aero[1])
	v.downforce_lift_area = 1.0
	v.aero_balance_front = on_front # the downforce sits on the wheels as the weight does
	return v


# Godot's wheel looks straight down from where it was when it joined the body, so a hub
# that the bent body has carried somewhere else gets its wheel put in again there.
static func _place_probe(d: Drive, car: VehicleBody3D, index: int) -> void:
	var probe := d.probes[index]
	var top := d.hub0[index] + d.shift[index] + Vector3(0.0, 0.22, 0.0)
	if probe.get_parent():
		car.remove_child(probe)
	probe.position = top
	probe.wheel_rest_length = 0.22 + d.rest_drop[index] + 0.1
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
	body.mass = 26.0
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


# Host: one physics tick of a car. `pedal` is W minus S, `steer` is D minus A, `handbrake`
# is Space, `limit` is the driver's "Limit steering at speed" setting. A parked car (nobody
# in it) has its engine off and its handbrake on.
static func apply_drive(prop: Node3D, pedal: float, steer: float, handbrake: bool, parked: bool, limit: bool, delta: float) -> void:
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
	_step(drive, car, pedal, steer, handbrake, parked, limit, delta)


# A car standing asleep: only the engine ticks over (or stops when nobody is in it).
static func _rest(drive: Drive, delta: float) -> void:
	var alive := drive.running and drive.health > DEAD
	var idle: float = drive.values.idle_rpm * RPM if alive else 0.0
	drive.engine = move_toward(drive.engine, idle, delta * (260.0 if alive else 140.0))
	drive.motor.engine_angular_velocity = drive.engine
	drive.motor.engine_rpm = drive.engine / RPM
	drive.gas = 0.0
	drive.hand = 0.0
	drive.foot = 0.0
	drive.brake_foot = 0.0
	drive.gear = 0
	drive.want_gear = 0
	drive.gearbox.current_gear = 1
	drive.gearbox.current_gear_ratio = 0.0
	drive.gearbox.is_shifting = false
	drive.clutch = 0.0
	drive.locked = false
	drive.skid = 0.0
	drive.rack.fl = move_toward(drive.rack.fl, 0.0, drive.values.tire_turn_speed * delta)
	drive.rack.fr = move_toward(drive.rack.fr, 0.0, drive.values.tire_turn_speed * delta)
	drive.steering = move_toward(drive.steering, 0.0, drive.values.tire_turn_speed * delta)
	_wear_engine(drive, 0.0, delta)
	for i in 4:
		drive.spin[i] = 0.0
		drive.slip[i] = 0.0
		drive.wheels.wheel_angular_velocity[i] = 0.0


# How far the front wheels may be asked to turn (rad) towards `way` (+1 left, -1 right)
# with "Limit steering at speed" on: no further from the way the front of the car is
# going than the slip angle at which the front tyres give nearly all they have (less of it
# on slippery ground). Turning them further only makes them slide. In a corner the front
# of the car is already going round it, so the wheels may turn that much more; and a car
# whose tail is out is going off to one side of where it points, so they may turn as far
# as that into the slide: opposite lock is never held back. Under 11 km/h it is the full
# lock, and all of the limit is there by 29 km/h. `moving` is how the front axle moves.
static func _steer_reach(d: Drive, way: float, moving: Vector3, nose: Vector3, right: Vector3) -> float:
	var v := d.values
	var lock := deg_to_rad(v.max_tire_turn_angle)
	var along := moving.dot(nose)
	if along < 3.0:
		return lock
	var grip := (v.brush_mu[0] * d.wheels.ground_grip[0] + v.brush_mu[1] * d.wheels.ground_grip[1]) * 0.5
	var bite := atan(STEER_BITE * 3.0 * grip * d.standing[0] / v.brush_Csy[0])
	var going := atan2(-moving.dot(right), along) # the front of the car goes this far to the left of where the car points
	return lerpf(lock, clampf(way * going + bite, 0.0, lock), clampf((along - 3.0) / 5.0, 0.0, 1.0))


static func _step(d: Drive, car: VehicleBody3D, pedal: float, steer: float, handbrake: bool, parked: bool, limit: bool, dt: float) -> void:
	var state := PhysicsServer3D.body_get_direct_state(car.get_rid())
	# (On the tick a car is made the physics has not taken its weight on yet, and forces
	# meant for a car would throw the 1 kg body it still has into the sky.)
	if state == null or absf(state.inverse_mass * car.mass - 1.0) > 0.01:
		return
	var spec := d.spec
	var v := d.values
	var wheels := d.wheels
	var springs := d.springs
	var motor := d.motor
	var box := d.gearbox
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
	var mass := car.mass
	var inverse_mass := 1.0 / mass
	var inverse_inertia := state.inverse_inertia_tensor
	var falling := state.total_gravity
	var speed := velocity.dot(nose)
	var idle := v.idle_rpm * RPM
	var redline := v.max_rpm * RPM
	var alive := d.running and d.health > DEAD

	# ---- The driver's feet and the gear lever. W is a foot pushing the throttle to the
	# floor and S one pushing the brake pedal there. W from a standstill takes first and S
	# takes reverse, and while the car still rolls the other way the key is the brake.
	var gas := 0.0
	var brake := 0.0
	var gear := box.current_gear - 1 # -1 reverse, 0 neutral, 1.. the forward gears
	if parked:
		d.want_gear = 0
		handbrake = true
	else:
		var want := int(signf(pedal))
		if want != 0 and want * speed < -0.5:
			brake = absf(pedal)
		elif want != 0 and signi(d.want_gear) != want:
			d.want_gear = want
		elif want != 0:
			gas = absf(pedal)
		d.still = d.still + dt if want == 0 and absf(speed) < 0.4 else 0.0
		if d.still > 1.2:
			d.want_gear = 0 # left standing: out of gear
	d.foot = move_toward(d.foot, gas, dt * (PEDAL_DOWN if gas > d.foot else PEDAL_UP))
	d.brake_foot = move_toward(d.brake_foot, brake, dt * (PEDAL_DOWN if brake > d.brake_foot else PEDAL_UP))
	gas = d.foot
	brake = d.brake_foot
	d.braking = not parked and (brake > 0.05 or handbrake)
	if gear > 0 and gear == d.want_gear and not box.is_shifting:
		# Which gear: up near the redline under full throttle and earlier with the foot off,
		# down when the engine labours. By the revs the road speed gives, so spinning wheels
		# run into the rev limiter instead of changing up.
		var road_revs := absf(speed) * v.gear_ratio[box.current_gear] * v.final_drive / v.wheel_radius[2]
		var on_limiter := motor.engine_angular_velocity > redline * 0.98 and road_revs > redline * 0.7
		# A foot that has only just come off the throttle may be about to go back on.
		d.lifted = 0.0 if gas > 0.0 else d.lifted + dt
		var foot := gas if d.lifted > 1.2 else 1.0
		if brake <= 0.0 and (road_revs > lerpf(0.5, 0.95, foot) * redline or on_limiter) and gear < v.gear_ratio.size() - 2:
			d.want_gear = gear + 1
		elif road_revs < lerpf(0.2, 0.4, gas) * redline and gear > 1:
			d.want_gear = gear - 1
	var changing := box.is_shifting or gear != d.want_gear
	if changing:
		gas = 0.0 # the foot comes off the throttle while a gear goes in
	d.gas = gas
	# The clutch foot. Pressed for a gear change; pulling away it comes up as the revs
	# rise, so the clutch slips until the car has caught up; and it goes down before the
	# engine would stall. Space held at a standstill keeps it down, so the engine can be
	# revved for a quick start.
	var shaft := 0.0 # what the engine would turn at with the clutch closed
	var turned := 0
	for i in 4:
		if d.driven[i]:
			shaft += wheels.wheel_angular_velocity[i]
			turned += 1
	shaft *= box.current_gear_ratio * v.final_drive / turned
	var launch: float = float(spec.launch) * RPM
	var bite := 0.0
	# (With no throttle it goes down sooner, so the car rolls to a stop instead of creeping.)
	if changing or gear == 0 or shaft < idle * (1.02 if gas > 0.0 else 1.5) or not alive:
		d.locked = false
	elif shaft >= motor.engine_angular_velocity * 0.97:
		d.locked = true
	if d.locked:
		bite = 1.0
	elif alive and not changing and gear != 0 and gas > 0.0 and not (handbrake and absf(speed) < 1.5):
		# (The harder the throttle is pressed, the later it bites: flat out, the engine is
		# let up to the revs where it pulls before the clutch loads it.)
		var from := lerpf(idle * 0.9, launch * 0.55, gas)
		bite = clampf((motor.engine_angular_velocity - from) / (launch - from), 0.0, 1.0)
	d.clutch = move_toward(d.clutch, bite, dt * (40.0 if bite < d.clutch else 14.0))
	var clutch_pedal := 1.0 - d.clutch # Shift's: 1 is pressed to the floor

	# ---- What each tyre stands on, as Shift's ray would find it: Godot's wheel looks
	# straight down from above the hub.
	var space := car.get_world_3d().direct_space_state
	var query := PhysicsRayQueryParameters3D.create(Vector3.ZERO, Vector3.ZERO, car.collision_mask, [car.get_rid()])
	var touching := [false, false, false, false] # there is ground within the wheel's reach
	var squeezed := PackedFloat32Array([0.0, 0.0, 0.0, 0.0]) # m each spring is squeezed (Shift: the ray's rest length less the way to the ground)
	var arm := PackedVector3Array([Vector3.ZERO, Vector3.ZERO, Vector3.ZERO, Vector3.ZERO]) # hub from the centre of mass
	var spot := PackedVector3Array([Vector3.ZERO, Vector3.ZERO, Vector3.ZERO, Vector3.ZERO]) # contact patch from it
	var ground_velocity := PackedVector3Array([Vector3.ZERO, Vector3.ZERO, Vector3.ZERO, Vector3.ZERO])
	var ground: Array[RigidBody3D] = [null, null, null, null]
	var surface := PackedInt32Array([d.surface, d.surface, d.surface, d.surface])
	for i in 4:
		var at := origin + basis * (d.hub0[i] + d.shift[i]) # the hub, standing
		arm[i] = at - center
		spot[i] = arm[i] - up * d.radius[i]
		if d.gone[i]:
			continue
		var tall := d.radius[i] * ((1.0 - SIDEWALL * 0.93) if d.flat[i] else 1.0) # a flat tyre sits on its rim
		var reach := tall + d.rest_drop[i]
		var point := Vector3.ZERO
		var under: Object = null
		var found := false
		var probe := d.probes[i]
		if not d.resting and probe.is_in_contact():
			var from_hub := probe.get_contact_point() - at
			# (A car that has just been put somewhere else still knows the ground it left.)
			if (from_hub - up * from_hub.dot(up)).length_squared() < 0.02:
				found = true
				point = probe.get_contact_point()
				under = probe.get_contact_body()
				if under == null:
					under = d.terrain
		if not found:
			# Godot's wheel is out (the car was resting) or has nothing to say yet: look
			# straight down for the ground instead.
			query.from = at + up * 0.25
			query.to = at - up * (reach + 0.1)
			var hit := space.intersect_ray(query)
			if not hit.is_empty():
				found = true
				point = hit.position
				under = hit.collider
		if not found:
			continue
		squeezed[i] = reach + (point - at).dot(up)
		if squeezed[i] < -0.1:
			continue
		touching[i] = true
		spot[i] = point - center
		ground[i] = under as RigidBody3D
		if ground[i]:
			ground_velocity[i] = ground[i].linear_velocity + ground[i].angular_velocity.cross(point - ground[i].global_position)
		surface[i] = Surfaces.of(under, point)
		var kind: Dictionary = Surfaces.TYPES[surface[i]]
		wheels.ground_grip[i] = float(kind.grip) * (0.6 if d.flat[i] else 1.0)
		wheels.ground_roll[i] = float(kind.roll) * (9.0 if d.flat[i] else 1.0)

	# ---- The steering keys.
	var asked := -steer # Shift: +1 is full left
	if limit:
		# A hand on the wheel instead of a switch: it turns the wheel at its own pace, and
		# only as far as the front tyres can use.
		d.hand = move_toward(d.hand, asked, STEER_KEY * dt)
		asked = d.hand
		if asked != 0.0:
			var front := (arm[0] + arm[1]) * 0.5
			asked *= _steer_reach(d, signf(asked), velocity + turning.cross(front), nose, right) / deg_to_rad(v.max_tire_turn_angle)
	else:
		d.hand = asked

	# ---- Shift's car, SUBSTEPS times, in the order its car.gd runs it. Each step's forces
	# move the body's own motion on here, so that the next step answers them at once.
	var h := dt / SUBSTEPS
	var power := clampf((d.health - DEAD) / (1.0 - DEAD), 0.0, 1.0)
	motor.power = sqrt(power) * (0.35 if randf() > 0.4 + 0.6 * d.health else 1.0) # a hurt engine misfires
	var push := Vector3.ZERO # N s on the body this tick
	var twist := Vector3.ZERO # N m s about its centre of mass
	var pressed := PackedFloat32Array([0.0, 0.0, 0.0, 0.0]) # N s each spring pushed with
	var pushed := PackedVector3Array([Vector3.ZERO, Vector3.ZERO, Vector3.ZERO, Vector3.ZERO]) # N s each tyre pushed the car with
	var bottomed := [false, false, false, false]
	var colliding := [false, false, false, false]
	var worst := 0.0
	var throttle := 0.0
	for step in SUBSTEPS:
		# The air.
		var force := Shift.drag(v, velocity)
		var lift := Shift.lift_and_downforce(v, velocity, d.hub0[0].z, d.hub0[2].z)
		var air_at := basis * (Vector3(0.0, 0.0, lift.y) - car.center_of_mass)
		var torque := air_at.cross(up * lift.x)
		force += up * lift.x
		# The gearbox, and the driver's hand on the lever.
		gear = box.current_gear - 1
		Shift.transmission_process(h, box, v, gear < d.want_gear, gear > d.want_gear, clutch_pedal)
		# The springs.
		for i in 4:
			colliding[i] = touching[i] and squeezed[i] > 0.0
			var rising := (velocity + turning.cross(spot[i]) - ground_velocity[i]).dot(up)
			Shift.suspension_proccess(i, colliding[i], squeezed[i], rising, springs, mass, v)
			var spring := up * springs.wheel_spring_force[i]
			force += spring
			torque += arm[i].cross(spring)
			pressed[i] += springs.wheel_spring_force[i] * h
			if squeezed[i] >= v.max_compression[i]:
				bottomed[i] = true
		# The steering and the brakes.
		Shift.steering_proccess(h, d.rack, v, asked)
		Shift.brake_process(h, d.brakes, d.assists, v, brake)
		if handbrake:
			d.brakes.wheel_brake_torque[2] += float(spec.handbrake)
			d.brakes.wheel_brake_torque[3] += float(spec.handbrake)
		# The tyres.
		for i in 4:
			var yaw := d.toe[i] + (0.0 if i >= 2 else d.rack.fl if i == 0 else d.rack.fr)
			var forward := nose * cos(yaw) - right * sin(yaw)
			var sideways := right * cos(yaw) + nose * sin(yaw)
			var grip := Shift.get_wheel_forces(i, colliding[i], velocity + turning.cross(arm[i]) - ground_velocity[i], forward, sideways, wheels, springs, v)
			force += grip
			torque += spot[i].cross(grip)
			pushed[i] += grip * h
			if step == SUBSTEPS - 1:
				d.slip[i] = wheels.theta[i] if colliding[i] else 0.0
			if step == SUBSTEPS - 1 and colliding[i]:
				var sliding := Vector2(wheels.wheel_surface_speed - wheels.forward_speed, wheels.side_velocity).length()
				worst = maxf(worst, clampf((wheels.theta[i] - 0.9) / 1.3, 0.0, 1.0) * clampf(sliding / 5.0, 0.0, 1.0))
		# The engine. It idles (Shift's would run down to a stop with the foot off).
		throttle = maxf(gas, clampf((idle - motor.engine_angular_velocity) * 0.03, 0.0, 0.5)) if alive else 0.0
		Shift.motor_process(h, motor, box, wheels, v, throttle, clutch_pedal)
		# The wheels.
		for i in 4:
			Shift.get_wheel_angular_velocity(i, colliding[i], h, wheels, motor, d.brakes, springs, v)
		Shift.abs_proccess(h, d.assists, d.brakes, wheels, v)
		Shift.tc_proccess(h, d.assists, d.brakes, motor, wheels, v)
		# The body moves on, and the springs with it.
		velocity += falling * h + force * (h * inverse_mass)
		turning += inverse_inertia * (torque * h)
		push += force * h
		twist += torque * h
		for i in 4:
			if touching[i]:
				squeezed[i] -= (velocity + turning.cross(spot[i]) - ground_velocity[i]).dot(up) * h

	# ---- Hand the tick's forces to the physics, and remember where everything got to.
	car.apply_central_impulse(push)
	car.apply_torque_impulse(twist)
	d.engine = motor.engine_angular_velocity
	d.gear = box.current_gear - 1
	d.steering = move_toward(d.steering, d.rack.steering_amount, v.tire_turn_speed * dt)
	for i in 4:
		d.spin[i] = wheels.wheel_angular_velocity[i]
		d.load[i] = pressed[i] / dt
		d.squash[i] = d.load[i] / TYRE_SPRING
		if not touching[i]:
			d.slip[i] = 0.0
			d.rise[i] = -d.rest_drop[i]
			continue
		d.rise[i] = clampf(squeezed[i], 0.0, v.max_compression[i]) - d.rest_drop[i]
		if ground[i] and not ground[i].freeze:
			ground[i].apply_impulse(-(up * pressed[i] + pushed[i]), spot[i] + center - ground[i].global_position)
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
	_overloads(d, car, bottomed, dt)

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
	var firing := d.running and d.health > DEAD and d.engine > TURNING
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


# Hard landings and kerbs: a tyre on a spring that has been squeezed as far as it goes
# bursts, a harder blow bends the suspension, and a harder one still takes the wheel off.
static func _overloads(d: Drive, car: VehicleBody3D, bottomed: Array, dt: float) -> void:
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
		if not d.flat[i] and blow > TYRE_BURSTS and bottomed[i]:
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
	d.wheels.wheel_angular_velocity[index] = 0.0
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
			if panes[pane] == NO_PANE:
				continue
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
	return [Vector3(0.0, glass[4], (float(glass[0]) + float(glass[1])) * 0.5),
			Vector3(0.0, glass[4], (float(glass[2]) + float(glass[3])) * 0.5) if glass[2] != glass[3] else NO_PANE,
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
		d.toe[i] = d.bend[i].x + twisted.y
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
	var rolling := 0.0
	var wheels := 0
	for i in 2:
		if not d.gone[i]:
			rolling += absf(d.spin[i]) * d.radius[i]
			wheels += 1
	return [d.gear, d.engine / RPM, rolling / maxi(wheels, 1)]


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
	state[10] = snappedf(d.gas, 0.05)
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
	if d.steering_wheel:
		# (Left is anticlockwise from the driver's seat; the column points away from it.)
		d.steering_wheel.basis = Basis(d.column, -d.steering / float(d.spec.lock) * float(d.spec.wheel_turns) * PI)

	# The body sways on its own springiness when the car is jolted.
	var moving := car.linear_velocity if not car.freeze else (car.global_position - d.last_position) / delta
	var jolt := (moving - d.last_velocity) / delta
	d.last_velocity = moving
	d.last_position = car.global_position
	Structure.sway(d.frame, jolt * car.global_basis.orthonormalized(), Structure.WAKE if not car.freeze else 30.0, delta)

	var rolling := 0.0 # m/s, the wheels that are on the ground
	for i in 4:
		if not d.gone[i] and d.rise[i] > -d.rest_drop[i] + 0.004:
			rolling += absf(d.spin[i]) * d.radius[i] * 0.25
	d.sound.drive(d.engine / RPM, d.spec.engine.redline, d.gas, d.gear, d.skid,
			Surfaces.TYPES[d.surface], rolling, delta)

	# Steam from a holed radiator, smoke from a hurt engine.
	if d.engine > TURNING and (d.leaking or d.health < 0.7):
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
		if d.gone[i] or (not d.driven[i] and i < 2):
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
