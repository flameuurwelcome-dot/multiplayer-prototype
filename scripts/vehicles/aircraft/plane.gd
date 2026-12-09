extends RefCounted

## The aeroplane: a Cessna 172. It flies because of the air on it; nothing is scripted, and
## there is no "flying mode". Each physics tick the host works out, from how every part of
## it is moving through the air:
##
## - Wing, tailplane and fin: 21 strips, each a piece of a lifting line (a horseshoe vortex:
##   a bound vortex on the quarter chord and two trailing ones, after Prandtl, in Phillips and
##   Snyder's numerical form). The circulation round each strip is what its aerofoil section
##   makes at the angle the air meets it, and that air includes what every other strip's
##   vortices do to it. So the downwash, the induced drag, the wing's wash on the tail, roll
##   and pitch damping, adverse yaw, the dihedral effect, the tip stalling after the root and
##   a spin all come out of the same sum. The force on a strip is Kutta and Joukowski's
##   (density x circulation x air speed), plus the section's own drag and twisting moment.
##   Past the stall a section is a flat plate. Ailerons, flaps, elevator and rudder change
##   their strips' sections the way thin-aerofoil theory says a hinged flap does.
## - Propeller: blade elements at four places round the disc and nine along the blade, with
##   the air they have already pushed back (momentum theory, ring by ring, Prandtl's tip
##   loss). Thrust, torque, the uneven pull of a disc meeting the air at an angle (P-factor),
##   the engine's twist on the airframe and the gyroscope the propeller is all come from it.
##   Its slipstream, with its swirl, blows on the wing roots and the tail.
## - Engine: a torque curve, a throttle, friction, a starter and the propeller's inertia.
## - Fuselage: slender-body theory for the push of air crossing it, plus the drag of
##   everything that sticks out.
## - Undercarriage: three sprung, damped legs found by rays, tyres that grip up to what the
##   ground gives (surfaces.gd), a nose wheel steered by the pedals and two wheel brakes.
## - The pilot: the keys are a pilot's hands and feet, which move the yoke, pedals, throttle,
##   flap lever, brakes and trim wheel. They are as strong as a person (less travel at speed),
##   and the feet keep the ball in the middle. They only ever move the controls.
##
## What comes from where: the plan of the wing and tail (where every strip is, its chord,
## how much of it is flap or aileron), the hinge lines, the propeller's size and blade
## widths, the fuselage's sections, the wheels and the collision shapes are measured from
## the model (FlightGear's Cessna 172P, see tools/build_plane.py). The aerofoil (NACA 2412),
## the angles the wing and tailplane are set at, the propeller's pitch, the weights, the
## inertia, the springs and the engine are the real aeroplane's, because the model's wing is
## drawn several degrees too steep and its propeller blades are twisted by eye.
##
## Guests get the body's pose and a few numbers (state_of) and draw and play sounds from them.

const Surfaces := preload("res://scripts/world/surfaces.gd")
const PlaneAudio := preload("res://scripts/vehicles/aircraft/plane_audio.gd")
const SCENE := preload("res://scenes/props/plane.scn")
# The other aeroplane, the F-16 (kind "jet"), has a script of its own. The game asks this
# one about either: the functions it calls from outside pass a jet on to jet.gd.
const Jet := preload("res://scripts/vehicles/aircraft/jet.gd")
const Damage := preload("res://scripts/vehicles/aircraft/plane_damage.gd")

const KIND := "plane"
# Where the pilot sits (hips), the cabin floor, how far the seat leans back, where they
# step out to (ahead of the wing strut, behind the propeller) and how high their eyes are.
const SPEC := {
	"name": "Cessna 172",
	"seat": Vector3(-0.24, -0.39, 0.3), "floor": -0.67, "recline": 12.0, "exit": Vector3(-1.45, -1.2, -0.75), "eye": 0.9,
}

# ---- The real aeroplane (Cessna 172P; the numbers FlightGear's flight model uses for it)
const INCH := 0.0254
const DATUM := Vector3(34.0, 0.0, 35.75) # the model's origin, in the maker's inches: [aft, right, up]
# The model sits three degrees nose-up of the aeroplane's own axes.
const AFT := Vector3(0.0, -0.052336, 0.99863)
const ABOVE := Vector3(0.0, 0.99863, 0.052336)
const NOSE := Vector3(0.0, 0.0, -1.0) # the propeller shaft
const EMPTY := 665.4 # kg
const EMPTY_AT := Vector3(39.06, 0.0, 25.0)
const INERTIA := Vector3(1742.0, 2584.0, 1285.0) # kg m2, empty: pitching, yawing, rolling
const FUEL := 72.0 # kg: both wing tanks a little over half full
const TANK_AT := Vector3(48.0, 44.0, 55.0)
const PILOT := 80.0
const PILOT_AT := Vector3(36.0, -14.0, 24.0)
const WING_SET := [1.5, -1.5] # degrees the wing is set at, root and tip
const TAIL_SET := -3.5
const AILERON_TRAVEL := [20.0, 15.0] # degrees up and down
const ELEVATOR_TRAVEL := [28.0, 23.0]
const RUDDER_TRAVEL := 16.0
const AILERON_RIG := 0.012 # of the ailerons' travel, to the right: set on the ground so that it cruises wings level against the engine's twist
const FLAP_NOTCH := 10.0 # degrees a notch; three notches
const FLAP_SPEED := 4.0 # degrees a second (an electric motor)
# Aerofoil sections. slope: lift per radian. zero: the angle of no lift. moment: twist about
# the quarter chord. stall, stall_down: degrees from `zero` where the flow lets go. drag,
# rise, least: drag when the flow holds = drag + rise x (lift - least) squared.
const WING_FOIL := {"slope": 6.0, "zero": -2.1, "moment": -0.047, "stall": 19.5, "stall_down": 13.5, "drag": 0.0075, "rise": 0.009, "least": 0.25}
const TAIL_FOIL := {"slope": 5.9, "zero": 0.0, "moment": 0.0, "stall": 14.5, "stall_down": 14.5, "drag": 0.008, "rise": 0.01, "least": 0.0}
const BLADE_FOIL := {"slope": 5.9, "zero": -4.0, "moment": 0.0, "stall": 15.0, "stall_down": 10.0, "drag": 0.013, "rise": 0.011, "least": 0.3}
const STALL_WIDTH := 0.035 # rad over which a section lets go
const PLATE := 1.8 # the push on a plate square to the air, as a share of the air's pressure
const CORE := 0.08 # m: a vortex is not a line
const LAG_CHORDS := 2.0 # chords of travel before a strip's lift has built up
const SWIRL_LEFT := 0.5 # of the slipstream's swirl gets past the cabin and the wing
const TAPER := 0.3 # of the ideal push is felt where the fuselage narrows: the flow there has let go
const CROSS_DRAG := 1.0
# How much of what thin-aerofoil theory promises a hinged surface really does at small angles
# (air leaks through the gap at an open hinge; a slotted flap uses its gap): none, ailerons,
# ailerons, flaps, elevator, rudder. All of them lose more as they are turned further.
const WORKS := [0.0, 0.65, 0.65, 0.95, 0.7, 0.8]
const CABIN := [0.56, -0.19] # the cabin as a cylinder under the wing: its radius, and how high its middle is
# Things that only drag: [where, flat-plate area m2, share of it in the slipstream]
const DRAG := [
	[Vector3(0.0, -0.2, 0.6), 0.17, 0.6], # fuselage
	[Vector3(0.0, -0.1, -1.3), 0.035, 1.0], # cooling air through the cowl
	[Vector3(0.0, -0.95, -1.1), 0.03, 1.0], # nose leg
	[Vector3(-0.95, -1.0, 0.53), 0.032, 0.0], [Vector3(0.95, -1.0, 0.53), 0.032, 0.0], # main legs
	[Vector3(-1.4, -0.2, 0.45), 0.012, 0.0], [Vector3(1.4, -0.2, 0.45), 0.012, 0.0], # wing struts
	[Vector3(0.0, 0.3, 1.0), 0.04, 0.3], # aerials, steps, gaps
]
# Engine (Lycoming O-320, 160 hp at 2700 rpm) and propeller (75 in across, 57 in pitch).
const RPM := PI / 30.0
const TORQUE := [[0, 200], [400, 330], [600, 380], [1000, 420], [1800, 447], [2000, 449], [2200, 447], [2400, 439], [2700, 422], [3000, 395], [3300, 350], [3800, 200]]
const FRICTION := [25.0, 0.08] # N m, and per rad/s
const IDLE := 0.0215 # how far the throttle is open with the lever back
const THROTTLE_FLOW := 500.0 # rad/s at which a wide-open throttle starts to hold the engine back
const ROTOR := 2.4 # kg m2: propeller and crankshaft
const PITCH := 1.4478 # m the propeller would screw forward in a turn
const CRANK := 26.0 # rad/s the starter turns the engine to before it fires
const STARTER := 75.0 # N m
# Undercarriage: nose, left, right.
const SPRING := [52500.0, 78800.0, 78800.0] # N/m
const DAMPER := [4500.0, 2900.0, 2900.0]
const TRAVEL := [0.2, 0.26, 0.26]
const STOP := 600000.0 # the leg is fully squashed
const REACH := 0.6
const BRAKE := 2600.0 # N a wheel brake can hold
const HOLD := 0.8
const TYRE_DRAG := 1.6 # an aeroplane's soft little tyres roll this much harder than a car's
const NOSE_STEER := [10.0, 30.0] # degrees by the pedals, and with a brake helping
const SUBSTEPS := 4
# The pilot.
const STICK_SPEED := 1.6 # of the yoke's travel a second
const STICK_AIR := 420.0 # N/m2 of air pressure up to which a person can pull the yoke right back
const ROLL_AIR := 1500.0
const PEDAL_AIR := 700.0
const TRIM_SPEED := 0.12
const TRIM := [-0.3, 0.55]
const LEVER_SPEED := 1.4
const HANDS := [3.0, 0.5, 0.3] # yoke per radian the wings have rolled from where they were left, per rad/s, and how far at most
const EASE := [0.087, 0.157, 0.5] # a pull on the yoke eases off between this far (rad) from the wing's stall and this far; seconds they look ahead
const SLOW := [0.95, 1.12, 0.2] # ... and from this many times the slowest speed it flies at just off the ground, this many higher up, over this much more
const MOST_LIFT := [1.29, 0.22] # the most the whole aeroplane lifts, as tools/test_plane.gd measures it: flaps up, and more with them right down
const STEADY := [8.0, 0.8] # of the yoke a person can pull at that speed: per rad/s the nose is rising, and at most
const FEET := 3.0 # pedal per radian the aeroplane is skidding sideways
const FEET_CALM := 1.2 # pedal per rad/s of yaw
const TURN_PUSH := 2.6 # m/s2 sideways a pilot steers for on the ground
const STATE_SIZE := 14

enum { WING, STABILISER, FIN }
enum { NONE, AILERON_L, AILERON_R, FLAP, ELEVATOR, RUDDER }
const CONTROLS := {"": NONE, "aileron_l": AILERON_L, "aileron_r": AILERON_R, "flap": FLAP, "elevator": ELEVATOR, "rudder": RUDDER}

# ---- What breaks (plane_damage.gd). First the seven parts that can come off, then the
# fuselage's three sections. For each: the strips of the lifting line it carries, the box of
# the model it is (with one slanted side for the fin, which stands on a sloping tail cone),
# the line it bends about, what it weighs, the controls on it, and `bears`: the energy (J)
# it soaks up before it tears off or is crushed flat.
# Weights: the real aeroplane's wing weighs 226 lb and its tail 57 lb (Roskam's table of
# component weights), so each side's wing is 51 kg, 19 of it outside the strut.
# Strength: it is certified to 3.8 g at 1089 kg (the handbook) and must not break below 1.5
# times that, which is 30 kN of lift a side. The outer wing carries about a third of it and
# folds after giving some 0.4 m (4 kJ); the root with its strut carries all of it over about
# half a metre (14 kJ). The tail's and the fin's figures are sized from their areas the same
# way. The nose is the engine's mount and cowl (30 kJ: it is crushed flat by a wall at about
# 30 km/h), and the cabin's 150 kJ with it is the aeroplane meeting a wall at 90 km/h.
const WRECK := {
	"kind": "plane", "loose": 7, "reach": 6.6, "thick": 0.12, "seat": Vector3(-0.24, -0.39, 0.3), "propeller": "Propeller",
	"fire": Vector3(0.0, -0.3, 0.4), "density": 720.0, "burns": 0.055, # petrol: kg/m3, and kg/m2 a second on a pool
	"pieces": [
		{"part": "wingtip", "side": "l", "on": 1, "strips": [0, 2], "kg": 19.0, "bears": 4000.0, "controls": [AILERON_L],
			"box": [Vector3(-9.0, 0.15, -1.0), Vector3(-2.615, 0.8, 2.0)], "hinge": Vector3(-2.615, 0.45, 0.6)},
		{"part": "wingroot", "whole": "wing", "side": "l", "on": -1, "strips": [3, 4], "kg": 32.0, "bears": 14000.0, "controls": [FLAP],
			"box": [Vector3(-2.615, 0.15, -1.0), Vector3(-0.56, 0.8, 2.0)], "hinge": Vector3(-0.56, 0.42, 0.6)},
		{"part": "wingtip", "side": "r", "on": 3, "strips": [9, 11], "kg": 19.0, "bears": 4000.0, "controls": [AILERON_R],
			"box": [Vector3(2.615, 0.15, -1.0), Vector3(9.0, 0.8, 2.0)], "hinge": Vector3(2.615, 0.45, 0.6)},
		{"part": "wingroot", "whole": "wing", "side": "r", "on": -1, "strips": [7, 8], "kg": 32.0, "bears": 14000.0, "controls": [FLAP],
			"box": [Vector3(0.56, 0.15, -1.0), Vector3(2.615, 0.8, 2.0)], "hinge": Vector3(0.56, 0.42, 0.6)},
		{"part": "tailplane", "side": "l", "on": -1, "strips": [12, 14], "kg": 7.0, "bears": 2500.0, "controls": [ELEVATOR],
			"box": [Vector3(-9.0, -0.62, 4.15), Vector3(-0.18, -0.28, 6.0)], "hinge": Vector3(-0.18, -0.41, 4.8)},
		{"part": "tailplane", "side": "r", "on": -1, "strips": [15, 17], "kg": 7.0, "bears": 2500.0, "controls": [ELEVATOR],
			"box": [Vector3(0.18, -0.62, 4.15), Vector3(9.0, -0.28, 6.0)], "hinge": Vector3(0.18, -0.41, 4.8)},
		{"part": "fin", "side": "", "on": -1, "strips": [18, 20], "kg": 9.0, "bears": 3000.0, "controls": [RUDDER],
			"box": [Vector3(-0.14, -0.7, 2.2), Vector3(0.14, 1.4, 6.4)], "slant": Vector4(0.0, 1.0, 0.125, -0.36), "hinge": Vector3(0.0, -0.2, 4.6)},
		{"part": "nose", "bears": 30000.0, "next": 8, "holds": ["engine", "prop"],
			"box": [Vector3(-9.0, -9.0, -9.0), Vector3(9.0, 9.0, -0.7)], "squash": Vector4(0.0, 0.0, -1.0, -0.7)},
		{"part": "cabin", "bears": 150000.0, "holds": ["glass"], "box": [Vector3(-9.0, -9.0, -0.7), Vector3(9.0, 9.0, 2.1)]},
		{"part": "rear", "bears": 20000.0, "next": 8, "box": [Vector3(-9.0, -9.0, 2.1), Vector3(9.0, 9.0, 9.0)]},
	],
	# The model's collision shapes that span parts: [its name, the parts under it, the strips that never come off].
	"shapes": [["Wing", [0, 1, 2, 3], [5, 6]], ["Stabiliser", [4, 5], []], ["Fin", [6], []]],
	# The tanks, in the order _load() weighs them: the part each is in, and where the wing parts from the cabin.
	"tanks": [
		{"kg": 36.0, "inside": 3, "at": Vector3(1.12, 0.45, 0.6), "root": Vector3(0.6, 0.45, 0.6)},
		{"kg": 36.0, "inside": 1, "at": Vector3(-1.12, 0.45, 0.6), "root": Vector3(-0.6, 0.45, 0.6)},
	],
}
# The load (N, averaged over a tick) at which a leg folds: nose, left, right. A light
# aeroplane's legs must take a drop at 1.2 times the hardest landing it is certified for
# without failing (14 CFR 23.473 and 23.723: 2.6 m/s for this one, so 3.1); these are what
# tools/test_plane.gd measures on each leg a little past that.
const LEG_BEARS := [15000.0, 16500.0, 16500.0]
const SEIZED := 4000.0 # N m: what stops the propeller of an engine that has struck the ground
# How far into the ground a blade's tip has to reach (m) to count as a strike. An honest 0
# would change a test of the undamaged aeroplane: braking hard in a turn at 24 kt, its nose
# leg already lets the tip 7 cm into the runway.
const STRIKE_DEPTH := 0.15

# ---- The aeroplane's shape, worked out once from the model's facts.
static var _count := 0
static var _wing_count := 0
static var _from := PackedVector3Array() # each strip's bound vortex, end to end
static var _to := PackedVector3Array()
static var _mid := PackedVector3Array()
static var _span := PackedVector3Array()
static var _along := PackedVector3Array()
static var _chord_way := PackedVector3Array() # along the section's chord, towards the trailing edge
static var _normal := PackedVector3Array() # the side the section lifts towards
static var _chord := PackedFloat32Array()
static var _area := PackedFloat32Array()
static var _sweep := PackedFloat32Array() # a swept strip lifts less for its angle
static var _control := PackedInt32Array()
static var _gain := PackedFloat32Array() # how far a degree of its control moves the strip's angle of no lift
static var _twist := PackedFloat32Array() # and its moment
static var _spoil := PackedFloat32Array() # and its drag
static var _foil := [] # each strip's section
static var _blown := PackedByteArray() # could be in the slipstream
static var _wash := PackedVector3Array() # the air each strip's vortex moves at each other strip, per unit of circulation
static var _solve := PackedFloat32Array()
static var _matrix := PackedFloat64Array() # what _solve undoes: kept for an aeroplane that has lost strips
static var _part_of := {} # a torn-off part's kind -> the aeroplane it came off
static var _hub := Vector3.ZERO
static var _radius := 0.95
static var _blade_at := PackedFloat32Array() # m from the hub
static var _blade_chord := PackedFloat32Array()
static var _blade_width := PackedFloat32Array()
static var _blade_angle := PackedFloat32Array()
static var _body_at := PackedVector3Array() # fuselage, in slices
static var _body_grow := PackedVector2Array() # how much each slice's cross-section grows: [for air crossing sideways, for air crossing upwards]
static var _body_side := PackedVector2Array() # each slice's area seen from the side and from above
static var _foot := PackedVector3Array() # under each wheel: nose, left, right
static var _wheel_radius := 0.179
static var _tail_arm := 4.3


class Flight extends RefCounted:
	var occupied := false
	var parts := {} # the model's moving parts
	var facts := {}
	# The controls, where they are now.
	var stick := 0.0 # the yoke: pulled back (+1) or pushed (-1)
	var trim := 0.0 # where the trim wheel lets the yoke rest
	var roll := 0.0 # the yoke turned to the right (+1) or the left
	var pedal := 0.0 # right pedal forward (+1)
	var lever := 0.0 # throttle
	var flap := 0.0 # degrees
	var brake := Vector2.ZERO # left and right wheel brakes
	var steer := 0.0 # nose wheel, radians to the right
	var drift := 0.0 # how far the nose has swung since the pilot last steered, on the ground
	var held := 0.0 # the bank the wings were left at when the yoke was let go, radians (right wing down is positive)
	var banked := 0.0 # the bank a tick ago
	var careful := true # the pilot holds the bank, steadies the nose and eases a pull off before the wing stalls; off, the controls go where they are asked
	# Engine and propeller.
	var switched_on := true # the ignition; off, the engine stops and the starter leaves it alone
	var running := false
	var spin := 0.0 # rad/s
	var inflow := PackedFloat32Array() # m/s the air is already moving back at each ring of the disc
	var thrust := 0.0
	var shaft := 0.0 # N m the propeller takes to turn
	var slip := 0.0 # m/s the disc adds to the air on average
	var blade := 0.0 # the propeller's angle, for drawing
	# The air.
	var bound := PackedFloat32Array() # circulation round each strip
	var shed := PackedFloat32Array() # the wing's, as the tail feels it a moment later
	var stall := 0.0 # 0 flying, 1 the wing has let go
	var margin := 1.0 # how far the part of the wing nearest its stall still is from it, radians
	var mass := 800.0
	var clear := 99.0 # how far above the ground under it, m (99: further than 14)
	var airspeed := 0.0
	var climb := 0.0
	var height := 0.0
	# Wheels: nose, left, right.
	var squash := PackedFloat32Array([0.0, 0.0, 0.0])
	var load := PackedFloat32Array([0.0, 0.0, 0.0])
	var grounded := false
	var still := 0.0
	var nap := 0.0
	var slept_at := PackedFloat32Array([0.0, 0.0, 0.0])
	var sound: PlaneAudio # not made on a computer with no screen
	# Damage (plane_damage.gd fills these in). Nothing here is read until `hurt` is set.
	var wreck: Damage.Wreck
	var hurt := false
	var reload := false # its weight or its strips have changed
	var redraw := false
	var lost := PackedByteArray() # each strip: 1 once its part is torn off
	var keeps := PackedFloat32Array() # how much of its lift a crumpled strip still makes
	var rough := PackedFloat32Array() # and the drag it adds
	var jam := PackedFloat32Array([NAN, NAN, NAN, NAN, NAN, NAN]) # the angle each control is stuck at
	var fuel := PackedFloat32Array([1.0, 1.0]) # how much of its fuel each tank still has
	var dropped := [] # what has come off: [kg, where it was]
	var folded := PackedByteArray([0, 0, 0]) # legs
	var hardest := PackedFloat32Array([0.0, 0.0, 0.0]) # the heaviest load each leg has had, N
	var engine_left := 1.0
	var prop_bent := 0.0
	var solve := PackedFloat32Array() # _solve without the strips it has lost


static func is_plane(kind: String) -> bool:
	return kind == KIND or kind == Jet.KIND


static func spec_of(kind: String) -> Dictionary:
	return Jet.SPEC if kind == Jet.KIND else SPEC


# The props that the parts torn off either aeroplane become (plane_damage.gd).
static func is_part(kind: String) -> bool:
	if _part_of.is_empty():
		for part: String in Damage.part_kinds(WRECK):
			_part_of[part] = KIND
		for part: String in Damage.part_kinds(Jet.WRECK):
			_part_of[part] = Jet.KIND
	return _part_of.has(kind)


static func build_part(prop: Node3D, kind: String, where: Transform3D, simulate: bool) -> Array:
	if is_part(kind) and _part_of[kind] == Jet.KIND:
		return Damage.build_part(prop, kind, where, simulate, Jet.SCENE, Jet.plan())
	return Damage.build_part(prop, kind, where, simulate, SCENE, _plan())


static func _plan() -> Damage.Plan:
	if _count == 0:
		var model := SCENE.instantiate()
		_lay_out(model.get_meta(&"facts"))
		model.free()
	return Damage.plan_of(WRECK, _from, _to, _chord, _chord_way, _normal, _area)


# A point given the way the maker gives them (inches aft of, right of and above their datum).
static func _station(at: Vector3) -> Vector3:
	return Vector3(at.y * INCH, 0.0, 0.0) + AFT * ((at.x - DATUM.x) * INCH) + ABOVE * ((at.z - DATUM.z) * INCH)


static func _point(of: Array) -> Vector3:
	return Vector3(of[0], of[1], of[2])


static func build(prop: Node3D, where: Transform3D, simulate: bool) -> Array:
	if prop.get_meta("kind", "") == Jet.KIND:
		return Jet.build(prop, where, simulate)
	var plane := SCENE.instantiate() as RigidBody3D
	plane.transform = where * plane.transform
	plane.center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	plane.linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	plane.linear_damp = 0.0 # the air does that
	plane.angular_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	plane.angular_damp = 0.0
	# (Godot's own falling asleep fights the legs: it stops moving a body that the springs
	# are still holding up. fly() puts a parked aeroplane to sleep itself.)
	plane.can_sleep = false
	var skin := PhysicsMaterial.new() # bare metal scraping along
	skin.friction = 0.5
	skin.bounce = 0.0
	plane.physics_material_override = skin
	if not simulate:
		plane.contact_monitor = false
		plane.max_contacts_reported = 0
		plane.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
		plane.freeze = true
	var d := Flight.new()
	d.facts = plane.get_meta(&"facts")
	_lay_out(d.facts)
	for part: String in ["Propeller", "Blur", "AileronL", "AileronR", "Flaps", "ElevatorL", "ElevatorR", "Rudder", "NoseGear", "GearL", "GearR"]:
		d.parts[part] = plane.get_node(part)
	d.bound.resize(_count)
	d.bound.fill(0.0)
	d.shed.resize(_wing_count)
	d.shed.fill(0.0)
	d.inflow.resize(_blade_at.size())
	d.inflow.fill(0.0)
	d.lost.resize(_count)
	d.keeps.resize(_count)
	d.keeps.fill(1.0)
	d.rough.resize(_count)
	d.wreck = Damage.build(plane, d, _plan())
	prop.set_meta("wreck", d.wreck)
	_load(plane, d)
	if DisplayServer.get_name() != "headless":
		d.sound = PlaneAudio.new()
		d.sound.position = _hub * Vector3(1.0, 1.0, 0.5)
		plane.add_child(d.sound)
	prop.set_meta("flight", d)
	prop.add_child(plane)
	return [plane]


# The weight, where it balances and how hard it is to turn: the empty aeroplane, the fuel
# in the wings and whoever is in the left seat.
static func _load(plane: RigidBody3D, d: Flight) -> void:
	var weights := [[EMPTY, _station(EMPTY_AT)], [FUEL * 0.5, _station(TANK_AT)], [FUEL * 0.5, _station(TANK_AT * Vector3(1.0, -1.0, 1.0))]]
	if d.occupied:
		weights.append([PILOT, _station(PILOT_AT)])
	if d.hurt:
		# A burst tank has lost its fuel, and what has broken off has taken its weight with it.
		weights[1][0] = FUEL * 0.5 * d.fuel[0]
		weights[2][0] = FUEL * 0.5 * d.fuel[1]
		for gone: Array in d.dropped:
			weights.append([-float(gone[0]), gone[1]])
	var mass := 0.0
	var balance := Vector3.ZERO
	for weight: Array in weights:
		mass += weight[0]
		balance += weight[1] * weight[0]
	balance /= mass
	var inertia := INERTIA
	for weight: Array in weights:
		var off: Vector3 = weight[1] - balance
		inertia += Vector3(off.y * off.y + off.z * off.z, off.x * off.x + off.z * off.z, off.x * off.x + off.y * off.y) * weight[0]
	if d.hurt:
		inertia = inertia.max(INERTIA * 0.2)
	plane.mass = mass
	d.mass = mass
	plane.center_of_mass = balance
	plane.inertia = inertia


static func _lay_out(facts: Dictionary) -> void:
	if _count > 0:
		return
	var foils := {"wing": WING_FOIL, "stabiliser": TAIL_FOIL, "fin": TAIL_FOIL}
	var propeller: Dictionary = facts.propeller
	_hub = _point(propeller.hub)
	_radius = propeller.radius
	for surface: Dictionary in facts.surfaces:
		var which: int = ["wing", "stabiliser", "fin"].find(surface.name)
		for strip: Dictionary in surface.strips:
			var from := _point(strip.a)
			var to := _point(strip.b)
			var along := (to - from).normalized()
			var setting := 0.0
			if which == WING:
				setting = deg_to_rad(lerpf(WING_SET[0], WING_SET[1], clampf((absf(from.x + to.x) * 0.5 - 0.5) / 5.0, 0.0, 1.0)))
			elif which == STABILISER:
				setting = deg_to_rad(TAIL_SET)
			# Sections are cut the way the air goes, fore and aft, however the strip is swept.
			var face := AFT.cross(along).normalized()
			var chord_way := AFT * cos(setting) - face * sin(setting)
			var chord: float = strip.chord
			var square := (along - AFT * AFT.dot(along)).length() # 1 for a strip square to the air, less for a swept one
			_from.append(from)
			_to.append(to)
			_mid.append((from + to) * 0.5)
			_span.append(to - from)
			_along.append(along)
			_chord_way.append(chord_way)
			_normal.append(chord_way.cross(along).normalized())
			_chord.append(chord)
			_area.append(chord * (to - from).length() * square)
			_sweep.append(square)
			_foil.append(foils[surface.name])
			var control: int = CONTROLS[strip.control]
			var share: float = strip.flap
			var cover: float = strip.cover
			# Thin-aerofoil theory for a flap that is `share` of the chord.
			var hinge := acos(clampf(2.0 * share - 1.0, -1.0, 1.0))
			_control.append(control)
			_gain.append((1.0 - (hinge - sin(hinge)) / PI) * cover)
			_twist.append(-0.5 * sin(hinge) * (1.0 - cos(hinge)) * cover)
			_spoil.append((0.9 if control == FLAP else 1.7) * pow(share, 1.38) * cover if share > 0.0 else 0.0)
			# Near enough to the propeller's wake to be worth checking each tick.
			var closest := Geometry2D.get_closest_point_to_segment(Vector2(_hub.x, _hub.y), Vector2(from.x, from.y), Vector2(to.x, to.y))
			_blown.append(1 if closest.distance_to(Vector2(_hub.x, _hub.y)) < _radius * 1.05 else 0)
		if which == WING:
			_wing_count = _from.size()
	_count = _from.size()
	_tail_arm = _mid[_count - 1].z - _mid[0].z

	# What each strip's vortex does to the air at every other strip.
	_wash.resize(_count * _count)
	var matrix := PackedFloat64Array()
	matrix.resize(_count * _count)
	for i in _count:
		for j in _count:
			var moved := (_leg(_mid[i], _to[j]) - _leg(_mid[i], _from[j])) / (4.0 * PI)
			if i != j:
				moved += _segment(_mid[i], _from[j], _to[j]) / (4.0 * PI)
			_wash[i * _count + j] = moved
			var foil: Dictionary = _foil[i]
			matrix[i * _count + j] = (1.0 if i == j else 0.0) - 0.5 * _chord[i] * float(foil.slope) * _sweep[i] * moved.dot(_normal[i])
	_solve = _inverse(matrix, _count)
	_matrix = matrix

	# Propeller blades: where the model has them, as wide as it draws them, pitched as the real one is.
	var stations: Array = propeller.stations
	for i in stations.size():
		var share: float = stations[i][0]
		var before: float = stations[i - 1][0] if i > 0 else share - (float(stations[1][0]) - share)
		var after: float = stations[i + 1][0] if i < stations.size() - 1 else 2.0 - share
		_blade_at.append(share * _radius)
		_blade_chord.append(float(stations[i][1]) * _radius)
		_blade_width.append((after - before) * 0.5 * _radius)
		_blade_angle.append(atan(PITCH / (TAU * share * _radius)))

	# Fuselage slices between the measured sections: [z, width, height, middle].
	var sections: Array = facts.fuselage
	for i in sections.size() - 1:
		var a: Array = sections[i]
		var b: Array = sections[i + 1]
		var long: float = float(b[0]) - float(a[0])
		_body_at.append(Vector3(0.0, (float(a[3]) + float(b[3])) * 0.5, (float(a[0]) + float(b[0])) * 0.5))
		_body_grow.append(Vector2(PI * 0.25 * (float(b[2]) * float(b[2]) - float(a[2]) * float(a[2])), PI * 0.25 * (float(b[1]) * float(b[1]) - float(a[1]) * float(a[1]))))
		_body_side.append(Vector2((float(a[2]) + float(b[2])) * 0.5 * long, (float(a[1]) + float(b[1])) * 0.5 * long))

	var wheels: Dictionary = facts.wheels
	for wheel: String in ["nose", "left", "right"]:
		_wheel_radius = wheels[wheel].radius
		_foot.append(_point(wheels[wheel].at) - Vector3(0.0, _wheel_radius, 0.0))


# The air a vortex running aft for ever from `from` moves at `at` (to be divided by 4 pi).
static func _leg(at: Vector3, from: Vector3) -> Vector3:
	var reach := at - from
	var turn := AFT.cross(reach)
	return turn * (1.0 + AFT.dot(reach) / maxf(reach.length(), 0.0001)) / (turn.length_squared() + CORE * CORE)


# And a straight piece of vortex from `from` to `to`.
static func _segment(at: Vector3, from: Vector3, to: Vector3) -> Vector3:
	var first := at - from
	var second := at - to
	var piece := to - from
	var turn := first.cross(second)
	return turn * piece.dot(first.normalized() - second.normalized()) / (turn.length_squared() + CORE * CORE * piece.length_squared())


static func _inverse(matrix: PackedFloat64Array, size: int) -> PackedFloat32Array:
	var wide := size * 2
	var work := PackedFloat64Array()
	work.resize(size * wide)
	for i in size:
		for j in size:
			work[i * wide + j] = matrix[i * size + j]
		work[i * wide + size + i] = 1.0
	for column in size:
		var best := column
		for row in range(column + 1, size):
			if absf(work[row * wide + column]) > absf(work[best * wide + column]):
				best = row
		if best != column:
			for j in wide:
				var kept := work[column * wide + j]
				work[column * wide + j] = work[best * wide + j]
				work[best * wide + j] = kept
		var pivot := work[column * wide + column]
		for j in wide:
			work[column * wide + j] /= pivot
		for row in size:
			if row == column:
				continue
			var times := work[row * wide + column]
			if times == 0.0:
				continue
			for j in wide:
				work[row * wide + j] -= times * work[column * wide + j]
	var out := PackedFloat32Array()
	out.resize(size * size)
	for i in size:
		for j in size:
			out[i * size + j] = work[i * wide + size + j]
	return out


# What a section does at `alpha` (rad): [lift, drag, moment, how far it has stalled], as
# shares of the air's pressure. `zero`, `up` and `down` (rad) are its angle of no lift and
# its stalling angles either way; `tilt` is added to the angle its stalled self meets the air at.
static func _section(foil: Dictionary, alpha: float, zero: float, up: float, down: float, drag: float, tilt: float) -> Vector4:
	var lifting := alpha - zero
	var gone := minf(1.0 / (1.0 + exp(-(lifting - up) / STALL_WIDTH)) + 1.0 / (1.0 + exp(-(-lifting - down) / STALL_WIDTH)), 1.0)
	var held: float = float(foil.slope) * lifting
	var over: float = held - float(foil.least)
	var smooth: float = drag + float(foil.rise) * over * over
	var slant := sin(alpha + tilt)
	var plate := PLATE * slant / (0.56 + 0.44 * absf(slant))
	return Vector4(lerpf(held, plate * cos(alpha + tilt), gone), lerpf(smooth, absf(plate * slant) + drag, gone),
			float(foil.moment) * (1.0 - gone) - gone * plate * (0.16 + 0.09 * absf(slant)), gone)


static func _torque_at(speed: float) -> float:
	var rpm := speed / RPM
	for i in range(1, TORQUE.size()):
		if rpm <= float(TORQUE[i][0]):
			return lerpf(TORQUE[i - 1][1], TORQUE[i][1], (rpm - float(TORQUE[i - 1][0])) / (float(TORQUE[i][0]) - float(TORQUE[i - 1][0])))
	return 0.0


# ---------------------------------------------------------------------------
# One physics tick on the host
# ---------------------------------------------------------------------------

# `input` is what the pilot's keys ask for: [pitch (+1 pulls the yoke back), roll (+1 right),
# yaw (+1 right pedal), throttle lever 0..1, flap notch 0..3, wheel brakes]. `parked`: nobody
# is in it, so the engine is off and the brakes are on.
static func fly(prop: Node3D, input: Array, parked: bool, delta: float) -> void:
	if prop.get_meta("flight") is Jet.Flight:
		Jet.fly(prop, input, parked, delta)
		return
	var plane: RigidBody3D = prop.get_meta("bodies")[0]
	if plane.freeze:
		return
	var d: Flight = prop.get_meta("flight")
	# What it ran into on the last tick dents and breaks it (plane_damage.gd).
	Damage.knocked(d.wreck)
	if d.reload:
		_take_damage(plane, d)
	if d.occupied == parked:
		d.occupied = not parked
		_load(plane, d)
		plane.sleeping = false
	if plane.sleeping:
		if not parked or d.spin > 0.0:
			plane.sleeping = false
		else:
			_rest(d, plane, delta)
			Damage.resting(d.wreck)
			return
	_step(d, plane, input, parked, delta)


# Something has broken: what it weighs and where it balances have changed, and the strips
# that are gone no longer lift, or bend the air round the others.
static func _take_damage(plane: RigidBody3D, d: Flight) -> void:
	d.reload = false
	_load(plane, d)
	var matrix := _matrix.duplicate()
	for i in _count:
		if d.lost[i] == 1:
			d.bound[i] = 0.0
			for j in _count:
				matrix[i * _count + j] = 1.0 if i == j else 0.0
				matrix[j * _count + i] = 1.0 if i == j else 0.0
	d.solve = _inverse(matrix, _count)
	plane.sleeping = false


# Asleep on its wheels. Twice a second it feels for the ground, in case that has gone.
static func _rest(d: Flight, plane: RigidBody3D, delta: float) -> void:
	d.nap += delta
	if d.nap < 0.5:
		return
	d.nap = 0.0
	var feet := _feel(plane, plane.global_basis.orthonormalized(), d.folded)
	for i in 3:
		var squash: float = feet[i][0] if not feet[i].is_empty() else -1.0
		if absf(squash - d.slept_at[i]) > 0.02:
			plane.sleeping = false


# What is under each wheel: [how far it is squashed, where, the ground's slope, grip,
# rolling drag, the ground's own speed] or nothing. A leg that has folded stands on nothing.
static func _feel(plane: RigidBody3D, basis: Basis, folded: PackedByteArray) -> Array:
	var space := plane.get_world_3d().direct_space_state
	var query := PhysicsRayQueryParameters3D.create(Vector3.ZERO, Vector3.ZERO, plane.collision_mask, [plane.get_rid()])
	var up := basis.y
	var found := []
	for i in 3:
		if folded[i] == 1:
			found.append([])
			continue
		var foot := plane.global_position + basis * _foot[i]
		query.from = foot + up * REACH
		query.to = foot - up * 0.05
		var hit := space.intersect_ray(query)
		if hit.is_empty():
			found.append([])
			continue
		var surface := Surfaces.of(hit.collider, hit.position)
		var moving := Vector3.ZERO
		if hit.collider is RigidBody3D:
			moving = (hit.collider as RigidBody3D).linear_velocity
		found.append([(hit.position - foot).dot(up), hit.position, hit.normal, float(Surfaces.TYPES[surface].grip), float(Surfaces.TYPES[surface].roll), moving])
	return found


static func _step(d: Flight, plane: RigidBody3D, input: Array, parked: bool, dt: float) -> void:
	var state := PhysicsServer3D.body_get_direct_state(plane.get_rid())
	# (On the tick it is made, or its load changes, the physics has not taken the weight on yet.)
	if state == null or absf(state.inverse_mass * plane.mass - 1.0) > 0.01:
		return
	var basis := plane.global_basis.orthonormalized()
	var balance := plane.center_of_mass
	var center := plane.global_position + basis * balance
	var velocity := plane.linear_velocity
	var turning := plane.angular_velocity
	var inverse_mass := 1.0 / plane.mass
	var inverse_inertia := state.inverse_inertia_tensor
	var falling := state.total_gravity
	# The aeroplane's own view of its motion.
	var moving := velocity * basis
	var swing := turning * basis
	var density := 1.225 * exp(-maxf(center.y, 0.0) / 10300.0)
	var feet := _feel(plane, basis, d.folded)
	var standing := 0
	for i in 3:
		if not feet[i].is_empty() and float(feet[i][0]) > 0.0:
			standing += 1
	d.grounded = standing > 0

	# How fast the nose is rising against the horizon, which is what the pilot sees.
	var flat := Vector3(-basis.z.x, 0.0, -basis.z.z)
	var nod := turning.dot(flat.normalized().cross(Vector3.UP)) if flat.length_squared() > 0.01 else 0.0
	# How close the wing is to the ground: its wake cannot go down through it.
	var space := plane.get_world_3d().direct_space_state
	var below := PhysicsRayQueryParameters3D.create(center, center + Vector3.DOWN * 14.0, plane.collision_mask, [plane.get_rid()])
	var ground := space.intersect_ray(below)
	d.height = center.y
	d.clear = 99.0
	var near := 1.0
	if not ground.is_empty():
		d.clear = center.y - float(ground.position.y)
		var low := 16.0 * maxf(d.clear + 0.7, 0.3) / 11.0
		near = low * low / (1.0 + low * low)
	_handle(d, input, parked, moving, swing, nod, atan2(-basis.x.y, basis.y.y), density, dt)

	# ---- The air.
	var pull := _propeller(d, moving, swing, balance, density, dt)
	var lift := _air(d, moving, swing, balance, density, near, dt)
	var force: Vector3 = basis * (pull[0] + lift[0])
	var torque: Vector3 = basis * (pull[1] + lift[1])

	# ---- The undercarriage, in short steps, with the air's push steady across them.
	var push := force * dt
	var twist := torque * dt
	var h := dt / SUBSTEPS
	var ahead := PackedVector3Array()
	var side := PackedVector3Array()
	var pressed := [0.0, 0.0, 0.0]
	var gave := PackedVector3Array([Vector3.ZERO, Vector3.ZERO, Vector3.ZERO]) # what each leg pushed and twisted the body with
	var wrung := PackedVector3Array([Vector3.ZERO, Vector3.ZERO, Vector3.ZERO])
	for i in 3:
		if feet[i].is_empty():
			ahead.append(Vector3.ZERO)
			side.append(Vector3.ZERO)
			d.squash[i] = -1.0
			d.load[i] = 0.0
			continue
		var slope: Vector3 = feet[i][2]
		var way := (-basis.z - slope * (-basis.z).dot(slope)).normalized()
		if i == 0:
			way = way.rotated(slope, -d.steer)
		ahead.append(way)
		side.append(way.cross(slope))
		d.squash[i] = feet[i][0]
	for step in SUBSTEPS:
		velocity += (force * inverse_mass + falling) * h
		turning += inverse_inertia * torque * h
		for i in 3:
			if feet[i].is_empty():
				continue
			var arm: Vector3 = feet[i][1] - center
			var slope: Vector3 = feet[i][2]
			var passing: Vector3 = velocity + turning.cross(arm) - feet[i][5]
			var closing := -passing.dot(slope)
			d.squash[i] += closing * h
			if d.squash[i] <= 0.0:
				d.load[i] = 0.0
				continue
			var weight := maxf(float(SPRING[i]) * d.squash[i] + float(DAMPER[i]) * closing, 0.0)
			if d.squash[i] > float(TRAVEL[i]):
				weight += STOP * (d.squash[i] - float(TRAVEL[i])) + 8000.0 * maxf(closing, 0.0)
			d.load[i] = weight
			pressed[i] += weight
			var kick := slope * (weight * h)
			velocity += kick * inverse_mass
			turning += inverse_inertia * arm.cross(kick)
			# The tyre: holds sideways up to its grip, rolls freely but for its drag and its brake.
			passing = velocity + turning.cross(arm) - feet[i][5]
			var give_side := inverse_mass + (inverse_inertia * arm.cross(side[i])).cross(arm).dot(side[i])
			var give_ahead := inverse_mass + (inverse_inertia * arm.cross(ahead[i])).cross(arm).dot(ahead[i])
			var most: float = float(feet[i][3]) * weight * h
			var across := clampf(-passing.dot(side[i]) / give_side * HOLD, -most, most)
			var braking := 0.0 if i == 0 else (d.brake.x if i == 1 else d.brake.y) * BRAKE
			var drag: float = (float(feet[i][4]) * TYRE_DRAG * weight + braking) * h
			var along := clampf(-passing.dot(ahead[i]) / give_ahead, -drag, drag)
			var both := sqrt(across * across + along * along)
			if both > most and both > 0.0:
				across *= most / both
				along *= most / both
			var grip := side[i] * across + ahead[i] * along
			velocity += grip * inverse_mass
			turning += inverse_inertia * arm.cross(grip)
			kick += grip
			push += kick
			twist += arm.cross(kick)
			gave[i] += kick
			wrung[i] += arm.cross(kick)
	# A leg pressed harder than it bears folds (plane_damage.gd). In the tick it gives way it
	# pushed back only as hard as it could bear, not as hard as a leg that held would have.
	for i in 3:
		var borne: float = pressed[i] / SUBSTEPS
		d.hardest[i] = maxf(d.hardest[i], borne)
		if borne > float(LEG_BEARS[i]) and d.wreck.armed:
			var over := 1.0 - float(LEG_BEARS[i]) / borne
			push -= gave[i] * over
			twist -= wrung[i] * over
			Damage.fold(d.wreck, i, feet[i][1])
	plane.apply_central_impulse(push)
	plane.apply_torque_impulse(twist)

	# ---- What else breaks (plane_damage.gd). A propeller that reaches the ground is bent
	# and stops the engine, and a wing or a tail that is about to meet more than it can bear
	# is torn off before the collision.
	if d.clear < 2.5 and d.spin > 20.0 and d.wreck.prop < 1.0:
		_strike(d, plane, basis)
	Damage.ahead(d.wreck, falling, dt)

	d.airspeed = moving.length()
	d.climb = plane.linear_velocity.y

	# Lying still with nobody in it and the propeller stopped, on its wheels or not: it can go to sleep.
	if parked and d.spin == 0.0 and plane.linear_velocity.length_squared() < 0.0004 and plane.angular_velocity.length_squared() < 0.0004:
		d.still += dt
		if d.still > 1.5:
			for i in 3:
				d.slept_at[i] = feet[i][0] if not feet[i].is_empty() else -1.0
			d.still = 0.0
			d.nap = 0.0
			plane.sleeping = true
	else:
		d.still = 0.0


# Has a blade reached the ground? (The lowest point of the disc, whichever way it leans.)
static func _strike(d: Flight, plane: RigidBody3D, basis: Basis) -> void:
	var down := Vector3.DOWN - basis.z * Vector3.DOWN.dot(basis.z)
	if down.length_squared() < 0.04:
		return
	var hub := plane.global_position + basis * _hub
	var query := PhysicsRayQueryParameters3D.create(hub, hub + down.normalized() * (_radius - STRIKE_DEPTH), plane.collision_mask, d.wreck.kin)
	var hit := plane.get_world_3d().direct_space_state.intersect_ray(query)
	if not hit.is_empty() and not hit.collider is CharacterBody3D:
		Damage.strike(d.wreck, hit.position)


# The pilot's hands and feet move the controls.
static func _handle(d: Flight, input: Array, parked: bool, moving: Vector3, swing: Vector3, nod: float, bank: float, density: float, dt: float) -> void:
	var pitch: float = clampf(input[0], -1.0, 1.0)
	var roll: float = clampf(input[1], -1.0, 1.0)
	var yaw: float = clampf(input[2], -1.0, 1.0)
	var speed := maxf(-moving.z, 0.0)
	var pressure := 0.5 * density * speed * speed
	if parked:
		# Nobody aboard: engine switched off, parking brake on, the controls where they were left.
		d.running = false
		d.brake = Vector2.ONE
		d.drift = 0.0
		return
	# The yoke, fore and aft. A person can pull it all the way only while the air is slow;
	# held away from where it rests, they wind the trim wheel so that it rests nearer there.
	var reach := minf(1.0, STICK_AIR / maxf(pressure, 1.0))
	var steadying := false
	# With no key held their hand steadies it: a little against the nose rising or falling,
	# so that it settles where the trim puts it instead of nodding for a minute.
	if pitch == 0.0 and not d.grounded and d.careful:
		pitch = clampf(-nod * STEADY[0], -STEADY[1], STEADY[1])
		steadying = true
	# And they do not pull it into a stall. They feel the wing coming up to it and ease off,
	# and they watch the speed: no pull at all below a little over the slowest it flies at
	# (with the flaps where they are), all of it from a fifth faster than that. Just off the
	# ground, where the wing lifts more easily, they let it fly slower.
	var eased := false
	var slow := false
	if speed > 10.0 and d.careful:
		var area := 0.0
		for i in _wing_count:
			area += _area[i]
		var slowest := sqrt(2.0 * d.mass * 9.8 / (density * area * (MOST_LIFT[0] + MOST_LIFT[1] * d.flap / 30.0)))
		var least := lerpf(SLOW[0], SLOW[1], clampf((d.clear - 1.5) / 6.0, 0.0, 1.0))
		# (Too slow with nobody pulling: they wind the trim forward, but not while it is already gathering speed.)
		slow = float(input[0]) <= 0.0 and d.clear > 7.5 and speed < slowest * least and moving.length() <= d.airspeed
		if pitch > 0.0:
			# (They go by where the nose will be in half a second, not where it is.)
			var ease := clampf((d.margin - maxf(nod, 0.0) * EASE[2] - EASE[0]) / (EASE[1] - EASE[0]), 0.0, 1.0)
			ease = minf(ease, clampf((speed / slowest - least) / SLOW[2], 0.0, 1.0))
			eased = ease < 1.0
			pitch *= ease
	d.stick = move_toward(d.stick, clampf(d.trim + pitch * reach, -1.0, 1.0), STICK_SPEED * dt)
	# The trim wheel: in the air, while a key is held, towards where they are holding the yoke;
	# and nose down whenever the wing is that close to its stall, or, with the yoke let go, the
	# aeroplane is flying slower than they let it well clear of the ground (flaps and full
	# throttle lift the nose).
	if d.grounded:
		pass
	elif (d.margin < EASE[0] or slow) and d.careful:
		d.trim = move_toward(d.trim, TRIM[0], TRIM_SPEED * dt)
	elif pitch != 0.0 and not steadying and not eased:
		d.trim = move_toward(d.trim, clampf(d.stick, TRIM[0], TRIM[1]), TRIM_SPEED * dt)
	# Side to side. With no key held their hands keep the wings where they were left, with a
	# little aileron against whatever is rolling it (the engine's twist, a gust of its own
	# slipstream): they do not level it.
	var hands := roll
	var rolling := angle_difference(d.banked, bank) / dt
	d.banked = bank
	if roll != 0.0 or d.grounded or speed < 8.0 or not d.careful:
		d.held = bank
	else:
		hands = clampf(-angle_difference(d.held, bank) * HANDS[0] - rolling * HANDS[1], -HANDS[2], HANDS[2])
	d.roll = move_toward(d.roll, hands * minf(1.0, ROLL_AIR / maxf(pressure, 1.0)), STICK_SPEED * 1.6 * dt)
	# The feet. On the ground they steer: as much as the speed allows, and with no key held
	# they keep the nose where it was pointing. In the air they keep the aeroplane from
	# skidding sideways through it. Z and C push a pedal on top of that.
	var feet := yaw
	var turn := TURN_PUSH * 1.65 / maxf(speed * speed, 0.01) / deg_to_rad(NOSE_STEER[0])
	if d.grounded:
		if roll != 0.0 or yaw != 0.0:
			feet += roll * minf(1.0, turn)
			d.drift = 0.0
		else:
			d.drift += swing.y * dt
			feet += clampf(d.drift * 6.0 + swing.y * 1.5, -1.0, 1.0) * minf(1.0, turn * 3.0)
	else:
		d.drift = 0.0
		if speed > 8.0 and yaw == 0.0:
			feet = clampf(FEET * moving.x / speed + FEET_CALM * swing.y, -0.6, 0.6)
	d.pedal = move_toward(d.pedal, clampf(feet, -1.0, 1.0) * (1.0 if d.grounded else minf(1.0, PEDAL_AIR / maxf(pressure, 1.0))), STICK_SPEED * 1.5 * dt)
	# Toe brakes: both, or with a steering key held more of the one on that side, which swings
	# the nose round (all of it at a walking pace, hardly any at speed).
	var brakes := Vector2.ZERO
	if bool(input[5]):
		brakes = Vector2.ONE
		if d.grounded and roll != 0.0:
			var ease := 1.0 - minf(1.0, turn)
			brakes = Vector2(1.0, ease) if roll < 0.0 else Vector2(ease, 1.0)
	d.brake = d.brake.move_toward(brakes, 5.0 * dt)
	var lock := deg_to_rad(lerpf(NOSE_STEER[0], NOSE_STEER[1], absf(d.brake.x - d.brake.y)))
	d.steer = move_toward(d.steer, d.pedal * lock, 1.2 * dt)
	d.lever = move_toward(d.lever, clampf(input[3], 0.0, 1.0), LEVER_SPEED * dt)
	d.flap = move_toward(d.flap, clampf(input[4], 0.0, 3.0) * FLAP_NOTCH, FLAP_SPEED * dt)
	# The starter turns the engine until it fires.
	if not d.running and d.switched_on and d.spin >= CRANK:
		d.running = true


# The engine and the propeller: [force, moment about the balance point], in the aeroplane's own axes.
static func _propeller(d: Flight, moving: Vector3, swing: Vector3, balance: Vector3, density: float, dt: float) -> Array:
	var hub := _hub - balance
	var arriving := maxf((moving + swing.cross(hub)).dot(NOSE), 0.0)
	var force := Vector3.ZERO
	var moment := Vector3.ZERO
	var rings := _blade_at.size()
	var pulled := PackedFloat32Array()
	pulled.resize(rings)
	pulled.fill(0.0)
	var tips := PackedFloat32Array()
	tips.resize(rings)
	tips.fill(0.0)
	if d.spin > 0.5 or arriving > 1.0:
		for quarter in 4:
			var out := Vector3(cos(quarter * PI * 0.5), sin(quarter * PI * 0.5), 0.0)
			var going := NOSE.cross(out) # the way the blade is going
			for ring in rings:
				var reach := _blade_at[ring]
				var at := hub + out * reach
				var air := -(moving + swing.cross(at) + going * (d.spin * reach)) - NOSE * d.inflow[ring]
				var against := -air.dot(going)
				var through := -air.dot(NOSE)
				var meeting := atan2(through, against)
				var zero := deg_to_rad(BLADE_FOIL.zero)
				var cut := _section(BLADE_FOIL, _blade_angle[ring] - meeting, zero, deg_to_rad(BLADE_FOIL.stall), deg_to_rad(BLADE_FOIL.stall_down), BLADE_FOIL.drag, 0.0)
				var size := 0.5 * density * (against * against + through * through) * _blade_chord[ring] * _blade_width[ring] * 0.5 # two blades, four places
				var bite := (going * -sin(meeting) + NOSE * cos(meeting)) * (cut.x * size) + (going * -cos(meeting) + NOSE * -sin(meeting)) * (cut.y * size)
				force += bite
				moment += (out * reach).cross(bite)
				pulled[ring] += bite.dot(NOSE)
				if quarter == 0:
					var edge := 1.0 * (_radius - reach) / maxf(reach * absf(sin(meeting)), 0.001)
					tips[ring] = maxf(2.0 / PI * acos(exp(-minf(edge, 30.0))), 0.05)
		# Each ring of the disc has pushed its air back as hard as the air pushes it forward.
		for ring in rings:
			var reach := _blade_at[ring]
			var per := pulled[ring] / (PI * density * reach * _blade_width[ring] * tips[ring])
			var wanted := 0.5 * (-arriving + sqrt(maxf(arriving * arriving + per, 0.0)))
			var lag := 0.75 * _radius / maxf(arriving + absf(d.inflow[ring]), 4.0)
			d.inflow[ring] += (wanted - d.inflow[ring]) * (1.0 - exp(-dt / lag))
	if d.hurt and d.prop_bent > 0.0:
		# Blades that are bent back push hardly any air.
		force *= 1.0 - 0.85 * d.prop_bent
		moment *= 1.0 - 0.85 * d.prop_bent
	d.thrust = force.dot(NOSE)
	d.shaft = -moment.dot(NOSE)
	d.slip = 0.5 * (-arriving + sqrt(maxf(arriving * arriving + 2.0 * d.thrust / (density * PI * _radius * _radius), 0.0)))

	# The engine turns the propeller, and the airframe the other way.
	var turns := 0.0
	var friction: float = float(FRICTION[0]) + float(FRICTION[1]) * d.spin
	if d.running:
		var opening := IDLE + (1.0 - IDLE) * d.lever * d.lever
		# How full the cylinders get: a nearly shut throttle still fills a slow engine.
		var wide := THROTTLE_FLOW / maxf(d.spin, 20.0)
		var part := opening * wide
		var filled := part / sqrt(1.0 + part * part) / (wide / sqrt(1.0 + wide * wide))
		turns = (_torque_at(d.spin) + friction) * filled * (density / 1.225 * 1.132 - 0.132) - friction
		if d.spin < 18.0 or not d.switched_on:
			d.running = false
	elif d.occupied and d.switched_on:
		turns = STARTER - friction
	else:
		turns = -friction
	if d.hurt and d.engine_left < 1.0:
		# A crushed engine gives less, and one that has seized stops its propeller in a turn or two.
		if d.engine_left < 0.3:
			d.running = false
			turns = -friction - SEIZED * (1.0 - d.engine_left / 0.3)
		elif d.running:
			turns = (turns + friction) * d.engine_left - friction
	var was := d.spin
	d.spin = maxf(d.spin + (turns - d.shaft) / ROTOR * dt, 0.0)
	if not d.running and not d.occupied and d.spin < 3.0 and d.shaft > -friction:
		d.spin = 0.0 # stopped on a compression stroke
	d.blade = wrapf(d.blade + d.spin * dt, 0.0, TAU)
	# What the shaft and its bearings pass to the airframe: the pull, the uneven pull across
	# the disc, the twist the engine needs something to push against, and the gyroscope.
	var gyro := -swing.cross(NOSE * (ROTOR * d.spin))
	var twist := moment - NOSE * moment.dot(NOSE) - NOSE * (d.shaft + ROTOR * (d.spin - was) / dt) + gyro
	return [force, hub.cross(force) + twist]


# The air on the wing, the tail, the fuselage and everything that sticks out:
# [force, moment about the balance point], in the aeroplane's own axes.
static func _air(d: Flight, moving: Vector3, swing: Vector3, balance: Vector3, density: float, near: float, dt: float) -> Array:
	var n := _count
	var yoke := d.roll + AILERON_RIG
	var turned := [0.0, yoke * deg_to_rad(AILERON_TRAVEL[1] if yoke > 0.0 else AILERON_TRAVEL[0]), -yoke * deg_to_rad(AILERON_TRAVEL[0] if yoke > 0.0 else AILERON_TRAVEL[1]),
			deg_to_rad(d.flap), -d.stick * deg_to_rad(ELEVATOR_TRAVEL[0] if d.stick > 0.0 else ELEVATOR_TRAVEL[1]), d.pedal * deg_to_rad(RUDDER_TRAVEL)]
	if d.hurt:
		# A surface on a part that is crumpled stays where it was when that happened.
		for control in range(1, 6):
			if is_inf(d.jam[control]):
				d.jam[control] = turned[control]
			if not is_nan(d.jam[control]):
				turned[control] = d.jam[control]
	# The propeller's wake: a tube of faster, turning air that narrows as it speeds up.
	var arriving := maxf(-moving.z, 0.0)
	var whirl := 2.0 * d.shaft / (density * maxf(arriving + d.slip, 4.0) * PI * pow(_radius, 4.0)) * SWIRL_LEFT

	# The wing's circulation, as the tail feels it: its wake takes a moment to get there.
	var arrived := 1.0 - exp(-dt * maxf(arriving, 1.0) / _tail_arm)
	for j in _wing_count:
		d.shed[j] += (d.bound[j] - d.shed[j]) * arrived

	var flow := PackedVector3Array()
	flow.resize(n)
	flow.fill(Vector3.ZERO)
	var want := PackedFloat32Array()
	want.resize(n)
	want.fill(0.0)
	var drag := PackedFloat32Array()
	drag.resize(n)
	drag.fill(0.0)
	var moment := PackedFloat32Array()
	moment.resize(n)
	moment.fill(0.0)
	var quick := PackedFloat32Array()
	quick.resize(n)
	quick.fill(0.0)
	var stalled := 0.0
	var spare := 1.0
	for i in n:
		if d.hurt and d.lost[i] == 1:
			continue # torn off
		var air := -(moving + swing.cross(_mid[i] - balance))
		if _blown[i] == 1 and d.slip != 0.0:
			air += _slipstream(d, i, arriving, whirl)
		var row := i * n
		if i < _wing_count:
			# Air crossing the cabin sideways climbs over it: up on the side it comes from and
			# down on the other, which is what rights a high-winged aeroplane that slips.
			var over := Vector2(_mid[i].x, _mid[i].y - float(CABIN[1]))
			var far := maxf(over.length_squared(), float(CABIN[0]) * float(CABIN[0]))
			air.y -= air.x * float(CABIN[0]) * float(CABIN[0]) * 2.0 * over.x * over.y / (far * far)
			for j in _wing_count:
				air += _wash[row + j] * (d.bound[j] * near)
		else:
			for j in _wing_count:
				air += _wash[row + j] * (d.shed[j] * near)
		for j in range(_wing_count, n):
			air += _wash[row + j] * d.bound[j]
		flow[i] = air
		var along := air.dot(_chord_way[i])
		var across := air.dot(_normal[i])
		var speed := sqrt(along * along + across * across)
		quick[i] = speed
		if speed < 1.0:
			continue
		var foil: Dictionary = _foil[i]
		var turn: float = turned[_control[i]]
		var works: float = float(WORKS[_control[i]]) * clampf(1.0 - 0.75 * maxf(absf(turn) - 0.175, 0.0), 0.55, 1.0)
		var shift := -turn * works * _gain[i]
		var slant := sin(turn)
		var up := maxf(deg_to_rad(foil.stall) - 0.65 * shift, 0.07)
		var cut := _section(foil, atan2(across, along), deg_to_rad(foil.zero) + shift, up,
				maxf(deg_to_rad(foil.stall_down) + 0.65 * shift, 0.07), float(foil.drag) + _spoil[i] * slant * slant, -0.4 * shift)
		want[i] = 0.5 * speed * _chord[i] * cut.x * lerpf(_sweep[i], 1.0, cut.w)
		drag[i] = cut.y
		if d.hurt:
			want[i] *= d.keeps[i]
			drag[i] += d.rough[i]
		moment[i] = cut.z + _twist[i] * turn * works
		if i < _wing_count:
			var left := up + shift + deg_to_rad(foil.zero) - atan2(across, along)
			spare = minf(spare, left)
			stalled = maxf(stalled, clampf(1.0 - left / 0.09, 0.0, 1.0))
	d.stall = stalled
	d.margin = spare

	# Every strip's circulation moves towards what its section wants, all of them together
	# (a change in one changes the air at the others), and as fast as lift builds up.
	var force := Vector3.ZERO
	var torque := Vector3.ZERO
	var solve := _solve if d.solve.is_empty() else d.solve
	for i in n:
		var row := i * n
		var step := 0.0
		for j in n:
			step += solve[row + j] * (want[j] - d.bound[j])
		var grown := d.bound[i] + step * (1.0 - exp(-dt * quick[i] / (LAG_CHORDS * _chord[i])))
		d.bound[i] = clampf(grown, -quick[i] * _chord[i] * 1.6, quick[i] * _chord[i] * 1.6)
	for i in n:
		var air := flow[i]
		var bite := air.cross(_span[i]) * (density * d.bound[i])
		var in_section := _chord_way[i] * air.dot(_chord_way[i]) + _normal[i] * air.dot(_normal[i])
		bite += in_section * (0.5 * density * quick[i] * drag[i] * _area[i])
		force += bite
		torque += (_mid[i] - balance).cross(bite) + _along[i] * (0.5 * density * quick[i] * quick[i] * _chord[i] * _area[i] * moment[i])

	# The fuselage: air crossing it pushes where its section grows, and drags on its sides.
	for i in _body_at.size():
		var arm := _body_at[i] - balance
		var air := -(moving + swing.cross(arm))
		var crossing := sqrt(air.x * air.x + air.y * air.y)
		var grow := _body_grow[i]
		var bite := Vector3(
				density * air.z * air.x * grow.x * (1.0 if grow.x > 0.0 else TAPER) + 0.5 * density * crossing * air.x * CROSS_DRAG * _body_side[i].x,
				density * air.z * air.y * grow.y * (1.0 if grow.y > 0.0 else TAPER) + 0.5 * density * crossing * air.y * CROSS_DRAG * _body_side[i].y, 0.0)
		force += bite
		torque += arm.cross(bite)
	for bit: Array in DRAG:
		var arm: Vector3 = bit[0] - balance
		var air := -(moving + swing.cross(arm))
		air.z += d.slip * 1.6 * float(bit[2])
		var bite := air * (0.5 * density * air.length() * float(bit[1]))
		force += bite
		torque += arm.cross(bite)
	return [force, torque]


# The extra air a strip gets from the propeller's wake, averaged along the strip.
static func _slipstream(d: Flight, i: int, arriving: float, whirl: float) -> Vector3:
	var behind := _mid[i].z - _hub.z
	var grown := 1.0 + behind / sqrt(behind * behind + _radius * _radius)
	var faster := arriving + d.slip * grown
	if faster < 0.5:
		return Vector3.ZERO
	var tube := _radius * sqrt(clampf((arriving + d.slip) / faster, 0.25, 1.5))
	# How much of the strip is inside the tube.
	var from := Vector2(_from[i].x - _hub.x, _from[i].y - _hub.y)
	var edge := Vector2(_to[i].x - _hub.x, _to[i].y - _hub.y) - from
	var a := edge.length_squared()
	var b := 2.0 * from.dot(edge)
	var inside := b * b - 4.0 * a * (from.length_squared() - tube * tube)
	if inside <= 0.0 or a == 0.0:
		return Vector3.ZERO
	var first := clampf((-b - sqrt(inside)) / (2.0 * a), 0.0, 1.0)
	var last := clampf((-b + sqrt(inside)) / (2.0 * a), 0.0, 1.0)
	if last <= first:
		return Vector3.ZERO
	var middle := from + edge * ((first + last) * 0.5)
	var turning := whirl * _radius * _radius / (tube * tube)
	return (Vector3(0.0, 0.0, d.slip * grown) + Vector3(middle.y, -middle.x, 0.0) * turning) * (last - first)


# ---------------------------------------------------------------------------
# For everyone: the readout, what guests are sent, and the moving parts
# ---------------------------------------------------------------------------

# For the pilot's readout.
static func dash_of(prop: Node3D) -> Dictionary:
	if prop.get_meta("flight") is Jet.Flight:
		return Jet.dash_of(prop)
	var d: Flight = prop.get_meta("flight")
	return {"airspeed": d.airspeed, "climb": d.climb, "height": (prop.get_meta("bodies")[0] as Node3D).global_position.y, "rpm": d.spin / RPM, "lever": d.lever, "flap": d.flap,
			"stall": d.stall, "grounded": d.grounded, "brake": maxf(d.brake.x, d.brake.y) > 0.5}


# (For the jet: where its undercarriage lever is, 1 down.)
static func flap_notch_of(prop: Node3D) -> int:
	if prop.get_meta("flight") is Jet.Flight:
		return Jet.lever_of(prop)
	return int(round((prop.get_meta("flight") as Flight).flap / FLAP_NOTCH))


# What guests need besides the body's pose.
static func state_of(prop: Node3D) -> PackedFloat32Array:
	if prop.get_meta("flight") is Jet.Flight:
		return Jet.state_of(prop)
	var d: Flight = prop.get_meta("flight")
	var state := PackedFloat32Array()
	state.resize(STATE_SIZE)
	state[0] = snappedf(d.stick, 0.01)
	state[1] = snappedf(d.roll, 0.01)
	state[2] = snappedf(d.pedal, 0.01)
	state[3] = snappedf(d.flap, 0.25)
	state[4] = snappedf(d.spin / RPM, 10.0)
	state[5] = snappedf(d.lever, 0.02)
	for i in 3:
		state[6 + i] = snappedf(d.squash[i], 0.004)
	state[9] = snappedf(d.steer, 0.01)
	state[10] = snappedf(d.airspeed, 0.1)
	state[11] = snappedf(d.climb, 0.1)
	state[12] = snappedf(d.stall, 0.05)
	state[13] = (1.0 if d.grounded else 0.0) + (2.0 if maxf(d.brake.x, d.brake.y) > 0.5 else 0.0)
	return state


# Guest: take the host's numbers for this aeroplane.
static func receive_state(prop: Node3D, state: PackedFloat32Array) -> void:
	if prop.get_meta("flight") is Jet.Flight:
		Jet.receive_state(prop, state)
		return
	if state.size() != STATE_SIZE:
		return
	var d: Flight = prop.get_meta("flight")
	d.stick = clampf(state[0], -1.0, 1.0)
	d.roll = clampf(state[1], -1.0, 1.0)
	d.pedal = clampf(state[2], -1.0, 1.0)
	d.flap = clampf(state[3], 0.0, 30.0)
	d.spin = clampf(state[4], 0.0, 6000.0) * RPM
	d.lever = clampf(state[5], 0.0, 1.0)
	for i in 3:
		d.squash[i] = clampf(state[6 + i], -1.0, 0.5)
	d.steer = clampf(state[9], -1.0, 1.0)
	d.airspeed = clampf(state[10], 0.0, 500.0)
	d.climb = clampf(state[11], -500.0, 500.0)
	d.stall = clampf(state[12], 0.0, 1.0)
	var flags := int(state[13])
	d.grounded = flags & 1 != 0
	d.brake = Vector2.ONE if flags & 2 != 0 else Vector2.ZERO
	d.running = d.spin > 1.0


# `part` turned by `angle` about the line the model hinges it on.
static func _hinged(d: Flight, part: String, hinge: Array, angle: float, slide := Vector3.ZERO) -> void:
	var from := _point(hinge[0])
	var axis := (_point(hinge[1]) - from).normalized()
	var turn := Basis(axis, angle)
	(d.parts[part] as Node3D).transform = Transform3D(turn, from - turn * from + slide)


# Every computer, every physics tick: turn the propeller and move the control surfaces and the legs.
static func animate(prop: Node3D, delta: float) -> void:
	if prop.get_meta("flight") is Jet.Flight:
		Jet.animate(prop, delta)
		return
	var d: Flight = prop.get_meta("flight")
	var plane: RigidBody3D = prop.get_meta("bodies")[0]
	Damage.animate(d.wreck, delta)
	if plane.freeze:
		d.blade = wrapf(d.blade + d.spin * delta, 0.0, TAU)
		d.height = plane.global_position.y
	if d.sound:
		var stalling := d.stall if not d.grounded and d.airspeed > 12.0 else 0.0
		d.sound.fly(d.spin / RPM, d.lever, d.airspeed, stalling, d.airspeed if d.grounded else 0.0, delta)
	var hinges: Dictionary = d.facts.hinges
	var moves: Dictionary = d.facts.moves
	# Past a few hundred rpm the eye sees a disc, not blades.
	var blurred := d.spin > 45.0
	(d.parts.Propeller as Node3D).visible = not blurred
	(d.parts.Blur as Node3D).visible = blurred
	var turned := Basis(NOSE, d.blade)
	(d.parts.Propeller as Node3D).transform = Transform3D(turned, _hub - turned * _hub)
	var left := d.roll * deg_to_rad(AILERON_TRAVEL[1] if d.roll > 0.0 else AILERON_TRAVEL[0])
	var right := -d.roll * deg_to_rad(AILERON_TRAVEL[0] if d.roll > 0.0 else AILERON_TRAVEL[1])
	var elevator := -d.stick * deg_to_rad(ELEVATOR_TRAVEL[0] if d.stick > 0.0 else ELEVATOR_TRAVEL[1])
	# (A surface's angle is measured trailing edge down, or to the right for the rudder.)
	_hinged(d, "AileronL", hinges.AileronL, left * signf(_point(hinges.AileronL[1]).x - _point(hinges.AileronL[0]).x))
	_hinged(d, "AileronR", hinges.AileronR, right * signf(_point(hinges.AileronR[1]).x - _point(hinges.AileronR[0]).x))
	_hinged(d, "ElevatorL", hinges.ElevatorL, elevator * signf(_point(hinges.ElevatorL[1]).x - _point(hinges.ElevatorL[0]).x))
	_hinged(d, "ElevatorR", hinges.ElevatorR, elevator * signf(_point(hinges.ElevatorR[1]).x - _point(hinges.ElevatorR[0]).x))
	_hinged(d, "Rudder", hinges.Rudder, d.pedal * deg_to_rad(RUDDER_TRAVEL))
	var out: float = d.flap / float(moves.flap_angle)
	var pivot := _point(moves.flap_pivot)
	_hinged(d, "Flaps", [moves.flap_pivot, [pivot.x + 1.0, pivot.y, pivot.z]], deg_to_rad(d.flap), _point(moves.flap_slide) * out)
	# The nose leg slides up its strut and turns with the pedals; the main legs are springs that bend.
	var nose := maxf(d.squash[0], 0.0)
	_hinged(d, "NoseGear", [hinges.NoseGear[1], hinges.NoseGear[0]], -d.steer, _point(moves.nose_slide).normalized() * nose)
	var main := _point(moves.main_pivot)
	var arm := absf(_foot[2].x) - main.x
	_hinged(d, "GearL", [[-main.x, main.y, main.z], [-main.x, main.y, main.z + 1.0]], -maxf(d.squash[1], 0.0) / arm)
	_hinged(d, "GearR", [[main.x, main.y, main.z], [main.x, main.y, main.z + 1.0]], maxf(d.squash[2], 0.0) / arm)
	if d.hurt:
		# A folded leg: the nose leg back under the cowl, a main leg splayed out flat.
		if d.folded[0] == 1:
			var top := _point(hinges.NoseGear[0])
			_hinged(d, "NoseGear", [[top.x, top.y, top.z], [top.x + 1.0, top.y, top.z]], -1.25)
		if d.folded[1] == 1:
			_hinged(d, "GearL", [[-main.x, main.y, main.z], [-main.x, main.y, main.z + 1.0]], -0.95)
		if d.folded[2] == 1:
			_hinged(d, "GearR", [[main.x, main.y, main.z], [main.x, main.y, main.z + 1.0]], 0.95)
