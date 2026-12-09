extends RefCounted

## The jet: an F-16C. Like the Cessna (plane.gd) it flies because of the air on it and
## nothing is scripted. Each physics tick the host works out:
##
## - Wing, tailplanes, fin and ventral fins: 29 strips of the same lifting line the Cessna
##   uses (a horseshoe vortex each; the air at a strip includes what every other strip's
##   vortices do to it). On top of that the air is compressible. Below the speed of sound a
##   section lifts more for its angle the faster it goes (Prandtl and Glauert, with the wing's
##   sweep); above it, less (Ackeret: 4 / sqrt(M2 - 1)); in between neither holds and the
##   lift is limited. Past Mach 1 the lift moves back from the quarter chord to the middle
##   of the chord, the suction at the leading edge that tilts lift forward is lost, hinged
##   surfaces only lift over themselves, a section's thickness makes wave drag and the
##   vortices' wash weakens. So the nose-down trim change, the drag rise at the "sound
##   barrier", the fall in turning ability beyond it and the top speed come out of the sum.
## - Fuselage: slender-body theory for the forebody and the strakes ahead of the wing, the
##   drag of air crossing it, friction and wave drag.
## - Engine (a General Electric F110): the air that reaches its face (ram pressure, less
##   what the intake's shock loses above Mach 1), how much of it the engine swallows, the
##   pressure and heat it adds, the afterburner's heat, and a nozzle that turns those into
##   exhaust speed. Thrust is what the exhaust carries away less what the air came in with.
##   The spool takes seconds to gather speed, and the afterburner lights above full dry power.
## - Undercarriage: three sprung, damped legs found by rays while it is down and locked. It
##   folds away in four seconds through the poses the model's maker gave it.
## - The flight computer. The real aeroplane cannot be flown without one: it balances behind
##   where it lifts. The stick asks for load (g), roll rate and sideslip, and the computer
##   moves the tailplanes, flaperons and rudder to get them, by looking at how fast the
##   aeroplane's turning is changing and how much a degree of each surface is worth at this
##   speed. It keeps the wing below 25 degrees to the air and the load between -3 and 9 g,
##   droops the leading-edge flaps with the angle of attack and lowers the trailing edges
##   with the undercarriage. It only ever moves the surfaces, at the speed their jacks can.
##
## What comes from where: the plan of the wing, tail and fins, the hinge lines, the fuselage's
## sections, the wheels, the undercarriage's motion and the collision shapes are measured from
## the model (FlightGear's F-16, see tools/build_jet.py). The weights, the balance point, the
## inertia, the springs, the travel of the surfaces, the flap schedules and the engine's size
## are the real aeroplane's (the numbers FlightGear's flight model and NASA TP-1538 give).
##
## Guests get the body's pose and a few numbers (state_of) and draw and play sounds from them.

const Surfaces := preload("res://scripts/world/surfaces.gd")
const JetAudio := preload("res://scripts/vehicles/aircraft/jet_audio.gd")
const JetEffects := preload("res://scripts/vehicles/aircraft/jet_effects.gd")
const Damage := preload("res://scripts/vehicles/aircraft/plane_damage.gd")
const SCENE := preload("res://scenes/props/jet.scn")

const KIND := "jet"
# Where the pilot sits (hips), the cockpit floor, how far the seat leans back, where they
# step out to (beside the nose, ahead of the wing), how high their eyes are above the floor,
# where the camera rides behind and how far off it is spawned, so its tail clears you.
const SPEC := {
	"name": "F-16",
	"seat": Vector3(0.0, 0.02, -4.1), "floor": -0.31, "recline": 30.0, "exit": Vector3(-2.1, -1.62, -3.9), "eye": 1.06,
	"follow": Vector3(0.0, 2.2, 19.0), "clear": 11.0,
}

# ---- The real aeroplane (F-16C Block 50)
const AFT := Vector3(0.0, 0.0, 1.0) # the model lies along the aeroplane's own axes
const ABOVE := Vector3(0.0, 1.0, 0.0)
const NOSE := Vector3(0.0, 0.0, -1.0)
const GRAVITY := 9.80665
const EMPTY := 8709.0 # kg
const EMPTY_AT := Vector3(0.0, -0.203, 0.216)
const INERTIA := Vector3(67731.0, 76970.0, 12213.0) # kg m2, empty: pitching, yawing, rolling
const FUEL := 1950.0 # kg: six tenths of what it holds inside, in the two fuselage tanks
const TANKS_AT := [Vector3(0.0, 0.1, -1.31), Vector3(0.0, 0.1, 1.74)]
const PILOT := 80.0
const PILOT_AT := Vector3(0.0, 0.2, -3.97)
# How far the surfaces go (degrees) and how fast their jacks move them (degrees a second).
const STAB_TRAVEL := 25.0
const STAB_RATE := 60.0
const FLAP_TRAVEL := [23.0, 20.0] # up and down
const FLAP_RATE := 80.0
const TAIL_SHARE := 0.25 # of a roll command the tailplanes take, one up and one down
const RUDDER_TRAVEL := 30.0
const RUDDER_RATE := 120.0
const LEF_TRAVEL := [-2.0, 25.0]
const LEF_RATE := 25.0
const DROOP := 20.0 # the flaperons hang this far down with the undercarriage lever down
const DROOP_RATE := 12.0
const DROOP_AIR := [9300.0, 22000.0] # N/m2 of air pressure: all of it below, none above (240 and 370 knots)
const PANEL_TRAVEL := 60.0 # the four speed-brake panels
const PANEL_TIME := 1.6 # s to open
const PANEL_AREA := 0.3 # m2 each
const GEAR_TIME := 4.0 # s to fold away or come down
# Aerofoil sections (the wing's is NACA 64A204). slope: lift per radian in slow air. zero:
# the angle of no lift. moment: twist about the quarter chord. stall, stall_down: degrees
# from `zero` where the flow lets go. width: radians over which it does. drag, rise, least:
# drag while the flow holds = drag + rise x (lift - least) squared. thick: its thickness,
# as a share of the chord, which is what makes wave drag.
const WING_FOIL := {"slope": 6.1, "zero": -1.2, "moment": -0.035, "stall": 12.5, "stall_down": 10.0, "width": 0.06, "drag": 0.0052, "rise": 0.035, "least": 0.1, "thick": 0.04}
const TAIL_FOIL := {"slope": 5.9, "zero": 0.0, "moment": 0.0, "stall": 13.0, "stall_down": 13.0, "width": 0.05, "drag": 0.0055, "rise": 0.02, "least": 0.0, "thick": 0.04}
const LEF_STALL := 0.5 # degrees later a section lets go for each degree its leading-edge flap droops
const PLATE := 1.8 # the push on a plate square to the air, as a share of the air's pressure
const CORE := 0.08 # m: a vortex is not a line
const LAG_CHORDS := 2.0 # chords of travel before a strip's lift has built up
# Compressible air.
const PEAK := 1.5 # the most a section's lift for its angle grows near Mach 1, against slow air
const SHORT_SPAN := 0.92 # a lifting line promises a wing this short and wide a little too much lift
const MACH_GRID := [0.0, 0.5, 0.7, 0.8, 0.9, 1.05, 1.2, 1.35, 1.5, 1.8, 2.2, 2.8]
const WASH_FAST := [1.0, 1.6, 0.4] # the vortices' wash on each other weakens between these Mach numbers, to this share
const SONIC := [0.95, 1.25] # between these a strip's air goes from subsonic to supersonic
const DRAG_RISE := [0.88, 1.05] # where wave drag comes in
const WAVE := 4.0 # a thin section's wave drag: this x thickness squared / sqrt(M2 - 1)
const BODY_WAVE := 0.16 # the fuselage's wave drag, as a share of the air's pressure on its biggest cross-section
const TAPER := 0.3 # of the ideal push is felt where the fuselage narrows: the flow there has let go
const BODY_WORKS := 0.7 # of slender-body theory's lift the forebody and strakes really make (the wing behind them is already lifting)
const CROSS_DRAG := 1.2
# How much of what thin-aerofoil theory promises a hinged surface really does at small
# angles: none, flaperons, flaperons, tailplanes (which turn whole), rudder.
const WORKS := [0.0, 0.85, 0.85, 1.0, 1.0, 0.8]
# Things that only drag: [where, flat-plate area m2]
const DRAG := [
	[Vector3(0.0, 0.0, -0.5), 0.2], # the fuselage's skin
	[Vector3(0.0, 0.5, -2.5), 0.07], # canopy, intake lip, gaps, aerials, missile rails
]
const GEAR_DRAG := [0.2, 0.3, 0.3] # nose, left, right, when down
# The engine: General Electric F110-GE-129 (75.6 kN dry, 131 kN with the afterburner, on the ground).
const AIRFLOW := 122.5 # kg/s it swallows at full power, standing still at sea level
const EPR := 3.0 # the pressure in the jet pipe against the pressure at the engine's face, at full power
const IDLE_EPR := 1.05
const IDLE_FLOW := 0.25 # of the full airflow
const PIPE_HEAT := [450.0, 710.0, 1900.0] # K in the jet pipe: idling, full dry power, full afterburner
const HEAT_LIMIT := 1.03 # once the air arriving is this much hotter than a standard day's, the turbine's heat limit holds the engine back
const NOZZLE := 0.97 # of the ideal exhaust speed the nozzle gets
const CASE_LIMIT := 2.2 # atmospheres at the engine's face: past it the engine takes less air, to spare its casing
const FUEL_ADDS := [0.02, 0.05] # the fuel burnt, as a share of the air: dry, and more with the afterburner
const SPOOL := [0.16, 0.6] # of its range a second the spool gains: from idle, and near the top
const START := 5.0 # s from switched on to idling
const RUN_DOWN := 9.0
const DETENT := 0.7 # the lever's stop between full dry power and the afterburner
const REHEAT_LEAST := 0.15 # the afterburner's smallest flame
const REHEAT_RATE := 0.9
const ROTOR := 9000.0 # kg m2/s: the engine's spinning parts at full speed (an estimate)
# Undercarriage: nose, left, right (FlightGear's springs and dampers).
const SPRING := [251700.0, 547300.0, 547300.0] # N/m
const DAMPER := [62000.0, 109500.0, 109500.0]
const STOP := 3000000.0 # the leg is fully squashed
const REACH := 0.6
const BRAKE := 28000.0 # N a wheel brake can hold
const TYRE_GRIP := 0.8 # of what surfaces.gd gives a car's tyre
const HOLD := 0.8
const NOSE_STEER := 32.0 # degrees
const SUBSTEPS := 4
# The pilot's hands and feet.
const STICK_SPEED := 3.0 # of its travel a second
const LEVER_SPEED := 1.2
const TURN_PUSH := 2.6 # m/s2 sideways a pilot steers for on the ground
const WHEELBASE := 3.58
# The flight computer.
const G_MOST := 9.0
const G_LEAST := -3.0
const G_GAIN := 1.0 # how hard it chases a load it has not reached yet
const ALPHA_MOST := 25.0 # degrees
const ALPHA_LEAST := -8.0
const ALPHA_GAIN := 2.0 # 1/s: how fast it lets the wing come up to its limit
const ALPHA_LEAD := 0.35 # s: it goes by the angle the wing will be at this much later
const PITCH_MOST := 0.7 # rad/s
const PITCH_QUICK := 6.0 # 1/s: how fast it closes on the pitch rate it wants
const ROLL_MOST := 4.2 # rad/s (240 degrees a second: what the real one reaches; its computer asks for up to 324, too quick for keys)
const ROLL_AIR := 12000.0 # N/m2 of air pressure below which it asks for less roll
const ROLL_QUICK := 4.5
const YAW_QUICK := 4.0
const SLIP_GAIN := 3.0 # rad/s of yaw asked for per radian of sideslip
const SLIP_MOST := 0.14 # rad a pedal asks for
const FEEL := 0.3 # of what it reckons a surface needs, moved each tick
const POWER := 0.6 # of the turning thin-wing theory promises a surface, a whole surface really gives
const AIR_FLOOR := 1500.0 # N/m2: below this it reckons the surfaces as strong as at this
const ROTATE := [0.2, 12.0] # on the ground the stick lifts the nose at this rate (rad/s), to this many degrees
# Mist. Air that speeds up over the wing loses pressure and cools; cooled to its dew point
# it makes cloud.
const DEW_GAP := [12.0, 3.0] # K the air is above its dew point at sea level, and more per km up
const MIST_FULL := 3.0 # the cloud is at its thickest once the air has lost this many times more pressure than it takes to start one
const SUCTION := 1.6 # the strongest suction on a wing's upper skin, as a share of the lift it carries per m2
const TIP_CORE := 0.1 # m: the radius of a wing-tip vortex's core
const STRAKE_SUCTION := 7.0 # the suction in the vortex off a strake, as a share of the air's pressure x sin2 of the angle of attack
const CONE_SUCTION := 0.12 # the suction where the air speeds up round the canopy and the wing roots, in slow air
const CONE_FADES := [1.15, 1.4] # past these Mach numbers the cold air is gone before drops can grow in it
const STATE_SIZE := 26

enum { NONE, FLAP_L, FLAP_R, STAB_L, STAB_R, RUDDER }
const CONTROLS := {"": NONE, "flaperon_l": FLAP_L, "flaperon_r": FLAP_R, "stab_l": STAB_L, "stab_r": STAB_R, "rudder": RUDDER}

# ---- What breaks (plane_damage.gd; plane.gd says what each entry is). The seven parts
# that can come off, then the fuselage's three sections, with the energy (J) each bears.
# Weights: a fighter's wing weighs about 9 lb for each square foot of it that sticks out of
# the fuselage, its tailplane 4 and its fin 5.3 (Raymer's first-estimate figures), applied
# to the areas of the model's strips; the tip's includes its missile rail.
# Strength: it is built for 9 g at 12 t and must not break below 1.5 times that, which is
# 0.6 MN of lift on each wing. The outer third carries about 0.18 MN of it and gives some
# 2 m before it parts (350 kJ); the root carries all of it over 2 m (1.2 MJ). The radome and
# the nose are thin (0.4 MJ); the cockpit and the middle of the fuselage are the strongest
# part of the aeroplane (4 MJ), the rear holds the engine (3 MJ). With the nose that is the
# whole aeroplane stopped dead from about 120 km/h, and nothing less than a real crash.
const WRECK := {
	"kind": "jet", "loose": 7, "reach": 8.2, "thick": 0.05, "seat": Vector3(0.0, 0.02, -4.1),
	"fire": Vector3(0.0, 0.0, 0.3), "density": 800.0, "burns": 0.039, # kerosene: kg/m3, and kg/m2 a second on a pool
	"pieces": [
		{"part": "wingtip", "side": "l", "on": 1, "strips": [0, 2], "kg": 150.0, "bears": 350000.0, "controls": [],
			"box": [Vector3(-9.0, -0.5, -2.6), Vector3(-2.9, 0.6, 2.8)], "hinge": Vector3(-2.9, 0.04, 0.9)},
		{"part": "wingroot", "whole": "wing", "side": "l", "on": -1, "strips": [3, 4], "kg": 200.0, "bears": 1200000.0, "controls": [FLAP_L],
			"box": [Vector3(-2.9, -0.5, -2.6), Vector3(-1.45, 0.6, 2.8)], "hinge": Vector3(-1.45, 0.09, 0.6)},
		{"part": "wingtip", "side": "r", "on": 3, "strips": [11, 13], "kg": 150.0, "bears": 350000.0, "controls": [],
			"box": [Vector3(2.9, -0.5, -2.6), Vector3(9.0, 0.6, 2.8)], "hinge": Vector3(2.9, 0.04, 0.9)},
		{"part": "wingroot", "whole": "wing", "side": "r", "on": -1, "strips": [9, 10], "kg": 200.0, "bears": 1200000.0, "controls": [FLAP_R],
			"box": [Vector3(1.45, -0.5, -2.6), Vector3(2.9, 0.6, 2.8)], "hinge": Vector3(1.45, 0.09, 0.6)},
		{"part": "tailplane", "side": "l", "on": -1, "strips": [14, 16], "kg": 60.0, "bears": 150000.0, "controls": [STAB_L],
			"box": [Vector3(-9.0, -0.6, 3.0), Vector3(-1.08, 0.5, 6.2)], "hinge": Vector3(-1.08, 0.05, 4.4)},
		{"part": "tailplane", "side": "r", "on": -1, "strips": [19, 21], "kg": 60.0, "bears": 150000.0, "controls": [STAB_R],
			"box": [Vector3(1.08, -0.6, 3.0), Vector3(9.0, 0.5, 6.2)], "hinge": Vector3(1.08, 0.05, 4.4)},
		{"part": "fin", "side": "", "on": -1, "strips": [23, 26], "kg": 90.0, "bears": 250000.0, "controls": [RUDDER],
			"box": [Vector3(-0.35, 1.15, 2.6), Vector3(0.35, 3.6, 6.3)], "hinge": Vector3(0.0, 1.15, 4.3)},
		{"part": "nose", "bears": 400000.0, "next": 8,
			"box": [Vector3(-9.0, -9.0, -19.0), Vector3(9.0, 9.0, -5.4)], "squash": Vector4(0.0, 0.0, -1.0, -5.4)},
		{"part": "cabin", "bears": 4000000.0, "holds": ["glass"], "box": [Vector3(-9.0, -9.0, -5.4), Vector3(9.0, 9.0, -2.4)]},
		{"part": "rear", "bears": 3000000.0, "next": 8, "holds": ["engine"], "box": [Vector3(-9.0, -9.0, -2.4), Vector3(9.0, 9.0, 19.0)]},
	],
	"shapes": [["WingL", [0, 1], [5, 5]], ["WingR", [2, 3], [8, 8]], ["Tailplane", [4, 5], [17, 18]], ["Fin", [6], [22, 22]]],
	"tanks": [{"kg": 975.0, "inside": 9, "at": Vector3(0.0, 0.1, -1.31)}, {"kg": 975.0, "inside": 9, "at": Vector3(0.0, 0.1, 1.74)}],
}
# The load (N, averaged over a tick) at which a leg folds: nose, left, right. What
# tools/test_jet.gd measures on each leg in a drop a little harder than the 3 m/s (10 ft/s)
# a land-based fighter's undercarriage is built for.
const LEG_BEARS := [150000.0, 350000.0, 350000.0]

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
static var _gain := PackedFloat32Array() # how far a degree of its control moves the strip's angle of no lift, in slow air
static var _thin := PackedFloat32Array() # ... and in supersonic air: only the part that is hinged lifts
static var _twist := PackedFloat32Array() # and its moment
static var _spoil := PackedFloat32Array() # and its drag
static var _lef := PackedFloat32Array() # how much of the strip has a leading-edge flap
static var _foil := [] # each strip's section
static var _wash := PackedVector3Array() # the air each strip's vortex moves at each other strip, per unit of circulation
static var _solves := {} # the strips' pull on each other, undone, for each Mach number in MACH_GRID it has flown at
static var _body_at := PackedVector3Array() # fuselage, in slices
static var _body_grow := PackedVector2Array() # how much each slice's cross-section grows: [for air crossing sideways, for air crossing upwards]
static var _body_side := PackedVector2Array() # each slice's area seen from the side and from above
static var _body_front := 2.0 # m2: its biggest cross-section
static var _foot := PackedVector3Array() # under each wheel: nose, left, right
static var _wheel_radius := PackedFloat32Array()
static var _travel := PackedFloat32Array()
static var _tail_arm := 4.3
static var _intake := Vector3.ZERO
static var _nozzle := Vector3.ZERO
static var _tail_power := Vector2.ZERO # the tailplanes' area, and area x distance aft
static var _roll_power := Vector2.ZERO # the flaperons' area x distance out: in slow air and supersonic
static var _tail_roll := 0.0 # and the tailplanes' share
static var _fin_power := Vector4.ZERO # the rudder's area and area x distance aft: in slow air, and supersonic
static var _strake := 1.3 # m: half the width across the strakes


class Flight extends RefCounted:
	var occupied := false
	var parts := {} # the model's moving parts
	var facts := {}
	# The pilot's controls, where they are now.
	var stick := 0.0 # pulled back (+1) or pushed (-1)
	var roll := 0.0 # to the right (+1) or the left
	var pedal := 0.0 # right pedal forward (+1)
	var lever := 0.0 # throttle: up to DETENT is dry power, past it the afterburner
	var handle := 1.0 # the undercarriage lever: 1 down
	var brake := Vector2.ZERO # left and right wheel brakes
	var steer := 0.0 # nose wheel, radians to the right
	var drift := 0.0 # how far the nose has swung since the pilot last steered, on the ground
	# The surfaces, where the flight computer has them (radians; trailing edge down, or to the right).
	var stab := Vector2.ZERO # left and right tailplane
	var flap := Vector2.ZERO # left and right flaperon
	var droop := 0.0 # how far both flaperons hang
	var lef := 0.0 # leading-edge flaps, nose down
	var rudder := 0.0
	var panels := 0.0 # speed brakes, 0 shut to 1 open
	var gear := 1.0 # 0 folded away to 1 down and locked
	# What its instruments tell the flight computer.
	var fresh := true
	var swung := Vector3.ZERO # how it was turning a tick ago
	var quicken := Vector3.ZERO # how fast its turning is changing
	var went := Vector3.ZERO # its velocity a tick ago
	var load := 1.0 # g along its own up
	var alpha := 0.0 # angle of attack, radians
	var mach := 0.0
	# Engine.
	var turning := 0.0 # 0 stopped to 1 idling: the start
	var power := 0.0 # 0 idle to 1 full dry power
	var burn := 0.0 # the afterburner, 0 to 1
	var thrust := 0.0 # N
	# The air.
	var bound := PackedFloat32Array() # circulation round each strip
	var shed := PackedFloat32Array() # the wing's, as the tail feels it a moment later
	var stall := 0.0 # 0 flying, 1 the wing has let go
	var mass := 10000.0
	var clear := 99.0 # how far above the ground under it, m (99: further than 14)
	var airspeed := 0.0
	var climb := 0.0
	var height := 0.0
	var mist := Vector2.ZERO # cloud over the left and right wing, 0 to 1
	var trail := Vector2.ZERO # and in the vortex off each wing tip
	var cone := 0.0 # and round the fuselage near the speed of sound
	# Wheels: nose, left, right.
	var squash := PackedFloat32Array([0.0, 0.0, 0.0])
	var weight := PackedFloat32Array([0.0, 0.0, 0.0])
	var grounded := false
	var still := 0.0
	var nap := 0.0
	var slept_at := PackedFloat32Array([0.0, 0.0, 0.0])
	var rolled := 0.0 # the wheels' angle, for drawing
	var rolling := 0.0 # and their speed, m/s
	var posed := Vector4(-1.0, -1.0, -1.0, -1.0) # the undercarriage as it was last drawn
	var sound: JetAudio # not made on a computer with no screen
	var effects: JetEffects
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
	var prop_bent := 0.0 # (the Cessna's)
	var solves := {} # _solves without the strips it has lost


static func _point(of: Array) -> Vector3:
	return Vector3(of[0], of[1], of[2])


static func plan() -> Damage.Plan:
	if _count == 0:
		var model := SCENE.instantiate()
		_lay_out(model.get_meta(&"facts"))
		model.free()
	return Damage.plan_of(WRECK, _from, _to, _chord, _chord_way, _normal, _area)


static func _ease(value: float, from: float, to: float) -> float:
	var share := clampf((value - from) / (to - from), 0.0, 1.0)
	return share * share * (3.0 - 2.0 * share)


static func build(prop: Node3D, where: Transform3D, simulate: bool) -> Array:
	var jet := SCENE.instantiate() as RigidBody3D
	jet.transform = where * jet.transform
	jet.center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	jet.linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	jet.linear_damp = 0.0 # the air does that
	jet.angular_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	jet.angular_damp = 0.0
	jet.can_sleep = false # (as the Cessna: fly() puts a parked one to sleep itself)
	var skin := PhysicsMaterial.new() # bare metal scraping along
	skin.friction = 0.5
	skin.bounce = 0.0
	jet.physics_material_override = skin
	if not simulate:
		jet.contact_monitor = false
		jet.max_contacts_reported = 0
		jet.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
		jet.freeze = true
	var d := Flight.new()
	d.facts = jet.get_meta(&"facts")
	_lay_out(d.facts)
	for part: String in d.facts.parts:
		d.parts[part] = jet.get_node(part)
	d.bound.resize(_count)
	d.bound.fill(0.0)
	d.shed.resize(_wing_count)
	d.shed.fill(0.0)
	d.lost.resize(_count)
	d.keeps.resize(_count)
	d.keeps.fill(1.0)
	d.rough.resize(_count)
	d.wreck = Damage.build(jet, d, plan())
	prop.set_meta("wreck", d.wreck)
	_load(jet, d)
	if DisplayServer.get_name() != "headless":
		d.sound = JetAudio.new()
		jet.add_child(d.sound)
		d.sound.position = _nozzle
		d.effects = JetEffects.new()
		jet.add_child(d.effects)
		d.effects.build(d.facts)
	prop.set_meta("flight", d)
	prop.add_child(jet)
	return [jet]


# The weight, where it balances and how hard it is to turn: the empty aeroplane, the fuel
# in the fuselage tanks and whoever is in the seat.
static func _load(jet: RigidBody3D, d: Flight) -> void:
	var weights := [[EMPTY, EMPTY_AT], [FUEL * 0.5, TANKS_AT[0]], [FUEL * 0.5, TANKS_AT[1]]]
	if d.occupied:
		weights.append([PILOT, PILOT_AT])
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
	jet.mass = mass
	d.mass = mass
	jet.center_of_mass = balance
	jet.inertia = inertia


static func _lay_out(facts: Dictionary) -> void:
	if _count > 0:
		return
	for surface: Dictionary in facts.surfaces:
		var foil: Dictionary = WING_FOIL if surface.name == "wing" else TAIL_FOIL
		for strip: Dictionary in surface.strips:
			var from := _point(strip.a)
			var to := _point(strip.b)
			var along := (to - from).normalized()
			# Sections are cut the way the air goes, fore and aft, however the strip is swept.
			var chord_way := AFT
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
			_foil.append(foil)
			var control: int = CONTROLS[strip.control]
			var share: float = strip.flap
			var cover: float = strip.cover
			# Thin-aerofoil theory for a flap that is `share` of the chord.
			var hinge := acos(clampf(2.0 * share - 1.0, -1.0, 1.0))
			_control.append(control)
			_gain.append((1.0 - (hinge - sin(hinge)) / PI) * cover)
			_thin.append(share * cover)
			_twist.append(-0.5 * sin(hinge) * (1.0 - cos(hinge)) * cover)
			_spoil.append(1.7 * pow(share, 1.38) * cover if share > 0.0 and share < 0.99 else 0.0)
			_lef.append(float(strip.lef_cover) if float(strip.lef) > 0.0 else 0.0)
		if surface.name == "wing":
			_wing_count = _from.size()
	_count = _from.size()
	_tail_arm = 4.3
	for i in _count:
		var out := absf(_mid[i].x)
		match _control[i]:
			STAB_L, STAB_R:
				_tail_power += Vector2(_area[i], _area[i] * _mid[i].z)
				_tail_roll += TAIL_SHARE * _area[i] * out
				_tail_arm = _mid[i].z - _mid[0].z
			FLAP_L, FLAP_R:
				_roll_power += Vector2(_gain[i], _thin[i]) * (_area[i] * out * float(WORKS[FLAP_L]))
			RUDDER:
				_fin_power += Vector4(_gain[i] * _area[i], _gain[i] * _area[i] * _mid[i].z, _thin[i] * _area[i], _thin[i] * _area[i] * _mid[i].z) * float(WORKS[RUDDER])

	# What each strip's vortex does to the air at every other strip.
	_wash.resize(_count * _count)
	for i in _count:
		for j in _count:
			var moved := (_leg(_mid[i], _to[j]) - _leg(_mid[i], _from[j])) / (4.0 * PI)
			if i != j:
				moved += _segment(_mid[i], _from[j], _to[j]) / (4.0 * PI)
			_wash[i * _count + j] = moved

	# Fuselage slices between the measured sections: [z, the width it lifts as, height, middle, its own width].
	var sections: Array = facts.fuselage
	_body_front = 0.0
	for i in sections.size() - 1:
		var a: Array = sections[i]
		var b: Array = sections[i + 1]
		var long: float = float(b[0]) - float(a[0])
		_body_at.append(Vector3(0.0, (float(a[3]) + float(b[3])) * 0.5, (float(a[0]) + float(b[0])) * 0.5))
		_body_grow.append(Vector2(PI * 0.25 * (float(b[2]) * float(b[2]) - float(a[2]) * float(a[2])), PI * 0.25 * (float(b[1]) * float(b[1]) - float(a[1]) * float(a[1]))))
		_body_side.append(Vector2((float(a[2]) + float(b[2])) * 0.5 * long, (float(a[4]) + float(b[4])) * 0.5 * long))
		_body_front = maxf(_body_front, PI * 0.25 * float(b[2]) * minf(float(b[4]), float(b[2])))
		_strake = maxf(_strake, float(b[1]) * 0.5)

	var wheels: Dictionary = facts.wheels
	for wheel: String in ["nose", "left", "right"]:
		var radius: float = wheels[wheel].radius
		_wheel_radius.append(radius)
		_travel.append(float(wheels[wheel].travel))
		_foot.append(_point(wheels[wheel].at) - Vector3(0.0, radius, 0.0))
	_intake = _point(facts.intake)
	_nozzle = _point(facts.nozzle.at)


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


# How much a section in air at this Mach number lifts per radian, for one that lifts `slow`
# in slow air and whose strip is swept so that `cosine` of the air crosses it squarely.
static func _slope(slow: float, cosine: float, mach: float) -> float:
	var low := slow * cosine * SHORT_SPAN
	if mach < 1.0:
		var across := mach * cosine
		return minf(low / sqrt(maxf(1.0 - across * across, 0.01)), low * PEAK)
	return minf(4.0 / sqrt(maxf(mach * mach - 1.0, 0.0001)), low * PEAK)


# How much of the vortices' wash on each other is left at this Mach number.
static func _wash_left(mach: float) -> float:
	return lerpf(1.0, WASH_FAST[2], clampf((mach - float(WASH_FAST[0])) / (float(WASH_FAST[1]) - float(WASH_FAST[0])), 0.0, 1.0))


# The strips' pull on each other, undone, near this Mach number. (Each strip's circulation
# is stepped towards what its section wants with it: it only has to be near enough.)
# `hurt` is an aeroplane that has lost strips: those pull on nothing, and it keeps its own.
static func _solve_near(mach: float, hurt: Flight = null) -> PackedFloat32Array:
	var nearest := 0
	for i in MACH_GRID.size():
		if absf(float(MACH_GRID[i]) - mach) < absf(float(MACH_GRID[nearest]) - mach):
			nearest = i
	var solves: Dictionary = _solves if hurt == null else hurt.solves
	if solves.has(nearest):
		return solves[nearest]
	var at: float = MACH_GRID[nearest]
	var left := _wash_left(at)
	var matrix := PackedFloat64Array()
	matrix.resize(_count * _count)
	for i in _count:
		var slope := _slope(float(_foil[i].slope), _sweep[i], at)
		for j in _count:
			if hurt != null and (hurt.lost[i] == 1 or hurt.lost[j] == 1):
				matrix[i * _count + j] = 1.0 if i == j else 0.0
				continue
			matrix[i * _count + j] = (1.0 if i == j else 0.0) - 0.5 * _chord[i] * slope * left * _wash[i * _count + j].dot(_normal[i])
	solves[nearest] = _inverse(matrix, _count)
	return solves[nearest]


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
# shares of the air's pressure. `slope` is its lift per radian here; `zero`, `up` and `down`
# (rad) are its angle of no lift and its stalling angles either way; `tilt` is added to the
# angle its stalled self meets the air at.
static func _section(foil: Dictionary, slope: float, alpha: float, zero: float, up: float, down: float, drag: float, tilt: float) -> Vector4:
	var lifting := alpha - zero
	var width: float = foil.width
	var gone := minf(1.0 / (1.0 + exp(-(lifting - up) / width)) + 1.0 / (1.0 + exp(-(-lifting - down) / width)), 1.0)
	var held := slope * lifting
	var over: float = held - float(foil.least)
	var smooth: float = drag + float(foil.rise) * over * over
	var slant := sin(alpha + tilt)
	var plate := PLATE * slant / (0.56 + 0.44 * absf(slant))
	return Vector4(lerpf(held, plate * cos(alpha + tilt), gone), lerpf(smooth, absf(plate * slant) + drag, gone),
			float(foil.moment) * (1.0 - gone) - gone * plate * (0.16 + 0.09 * absf(slant)), gone)


# The standard atmosphere at a height: [density, pressure, temperature, the speed of sound].
static func sky(height: float) -> Array:
	var up := clampf(height, -500.0, 30000.0)
	var temperature := maxf(288.15 - 0.0065 * up, 216.65)
	var pressure := 101325.0 * pow(temperature / 288.15, 5.2559)
	if up > 11000.0:
		pressure = 22632.0 * exp(-(up - 11000.0) / 6341.6)
	return [pressure / (287.05 * temperature), pressure, temperature, sqrt(401.87 * temperature)]


# ---------------------------------------------------------------------------
# One physics tick on the host
# ---------------------------------------------------------------------------

# `input` is what the pilot's keys ask for: [pitch (+1 pulls the stick back), roll (+1 right),
# yaw (+1 right pedal), throttle lever 0..1, undercarriage lever (1 down), brakes (the wheels'
# on the ground, the speed brakes in the air)]. `parked`: nobody is in it, so the engine is
# off and the wheel brakes are on.
static func fly(prop: Node3D, input: Array, parked: bool, delta: float) -> void:
	var jet: RigidBody3D = prop.get_meta("bodies")[0]
	if jet.freeze:
		return
	var d: Flight = prop.get_meta("flight")
	# What it ran into on the last tick dents and breaks it (plane_damage.gd). What has
	# broken off changes what it weighs, where it balances and which strips still lift.
	Damage.knocked(d.wreck)
	if d.reload:
		d.reload = false
		_load(jet, d)
		d.solves.clear()
		for i in _count:
			if d.lost[i] == 1:
				d.bound[i] = 0.0
		jet.sleeping = false
	if d.occupied == parked:
		d.occupied = not parked
		_load(jet, d)
		jet.sleeping = false
	if jet.sleeping:
		if not parked or d.turning > 0.0:
			jet.sleeping = false
		else:
			_rest(d, jet, delta)
			Damage.resting(d.wreck)
			return
	_step(d, jet, input, parked, delta)


# Asleep on its wheels. Twice a second it feels for the ground, in case that has gone.
static func _rest(d: Flight, jet: RigidBody3D, delta: float) -> void:
	d.nap += delta
	if d.nap < 0.5:
		return
	d.nap = 0.0
	var feet := _feel(d, jet, jet.global_basis.orthonormalized())
	for i in 3:
		var squash: float = feet[i][0] if not feet[i].is_empty() else -1.0
		if absf(squash - d.slept_at[i]) > 0.02:
			jet.sleeping = false


# What is under each wheel: [how far it is squashed, where, the ground's slope, grip,
# rolling drag, the ground's own speed] or nothing. Only legs that are down and locked stand.
static func _feel(d: Flight, jet: RigidBody3D, basis: Basis) -> Array:
	if d.gear < 0.995:
		return [[], [], []]
	var space := jet.get_world_3d().direct_space_state
	var query := PhysicsRayQueryParameters3D.create(Vector3.ZERO, Vector3.ZERO, jet.collision_mask, [jet.get_rid()])
	var up := basis.y
	var found := []
	for i in 3:
		if d.folded[i] == 1:
			found.append([]) # a leg that has folded stands on nothing
			continue
		var foot := jet.global_position + basis * _foot[i]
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
		found.append([(hit.position - foot).dot(up), hit.position, hit.normal, float(Surfaces.TYPES[surface].grip) * TYRE_GRIP, float(Surfaces.TYPES[surface].roll), moving])
	return found


static func _step(d: Flight, jet: RigidBody3D, input: Array, parked: bool, dt: float) -> void:
	var state := PhysicsServer3D.body_get_direct_state(jet.get_rid())
	# (On the tick it is made, or its load changes, the physics has not taken the weight on yet.)
	if state == null or absf(state.inverse_mass * jet.mass - 1.0) > 0.01:
		return
	var basis := jet.global_basis.orthonormalized()
	var balance := jet.center_of_mass
	var center := jet.global_position + basis * balance
	var velocity := jet.linear_velocity
	var turning := jet.angular_velocity
	var inverse_mass := 1.0 / jet.mass
	var inverse_inertia := state.inverse_inertia_tensor
	var falling := state.total_gravity
	# The aeroplane's own view of its motion.
	var moving := velocity * basis
	var swing := turning * basis
	var air := sky(center.y)
	var feet := _feel(d, jet, basis)
	var standing := 0
	for i in 3:
		if not feet[i].is_empty() and float(feet[i][0]) > 0.0:
			standing += 1
	d.grounded = standing > 0
	# What its instruments read: the load it feels and how fast its turning is changing.
	if d.fresh:
		d.fresh = false
		d.load = basis.y.y
		d.quicken = Vector3.ZERO
	else:
		d.load = ((velocity - d.went) / dt - falling).dot(basis.y) / GRAVITY
		d.quicken = d.quicken.lerp((swing - d.swung) / dt, 0.6)
	d.went = velocity
	d.swung = swing
	d.height = center.y
	# How close the wing is to the ground: its wake cannot go down through it.
	var space := jet.get_world_3d().direct_space_state
	var below := PhysicsRayQueryParameters3D.create(center, center + Vector3.DOWN * 14.0, jet.collision_mask, [jet.get_rid()])
	var ground := space.intersect_ray(below)
	d.clear = 99.0
	var near := 1.0
	if not ground.is_empty():
		d.clear = center.y - float(ground.position.y)
		var low := 16.0 * maxf(d.clear + 0.25, 0.3) / 9.2
		near = low * low / (1.0 + low * low)
	_handle(d, input, parked, moving, swing, basis, jet.inertia, balance, air, dt)

	# ---- The engine and the air.
	var pull := _engine(d, moving, swing, balance, air, parked, dt)
	var lift := _air(d, moving, swing, balance, air, near, dt)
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
			d.weight[i] = 0.0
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
				d.weight[i] = 0.0
				continue
			var weight := maxf(float(SPRING[i]) * d.squash[i] + float(DAMPER[i]) * closing, 0.0)
			if d.squash[i] > _travel[i]:
				weight += STOP * (d.squash[i] - _travel[i]) + 60000.0 * maxf(closing, 0.0)
			d.weight[i] = weight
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
			var drag: float = (float(feet[i][4]) * weight + braking) * h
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
	jet.apply_central_impulse(push)
	jet.apply_torque_impulse(twist)

	# ---- What else breaks (plane_damage.gd): a wing or a tail that is about to meet more
	# than it can bear is torn off before the collision.
	Damage.ahead(d.wreck, falling, dt)

	d.airspeed = moving.length()
	d.climb = jet.linear_velocity.y

	# Lying still with nobody in it and the engine stopped, on its wheels or not: it can go to sleep.
	if parked and d.turning == 0.0 and jet.linear_velocity.length_squared() < 0.0004 and jet.angular_velocity.length_squared() < 0.0004:
		d.still += dt
		if d.still > 1.5:
			for i in 3:
				d.slept_at[i] = feet[i][0] if not feet[i].is_empty() else -1.0
			d.still = 0.0
			d.nap = 0.0
			jet.sleeping = true
	else:
		d.still = 0.0


# The pilot's hands and feet move the stick, pedals and levers; the flight computer moves the surfaces.
static func _handle(d: Flight, input: Array, parked: bool, moving: Vector3, swing: Vector3, basis: Basis, inertia: Vector3,
		balance: Vector3, air: Array, dt: float) -> void:
	var speed := moving.length()
	var ahead := maxf(-moving.z, 0.0)
	var density: float = air[0]
	var pressure := 0.5 * density * speed * speed
	d.mach = speed / float(air[3])
	d.alpha = atan2(-moving.y, -moving.z) if speed > 5.0 else 0.0
	var slip := asin(clampf(moving.x / speed, -1.0, 1.0)) if speed > 5.0 else 0.0
	if parked:
		# Nobody aboard: parking brake on, everything else where it was left.
		d.brake = Vector2.ONE
		d.drift = 0.0
		return
	var pitch: float = clampf(input[0], -1.0, 1.0)
	var roll: float = clampf(input[1], -1.0, 1.0)
	var yaw: float = clampf(input[2], -1.0, 1.0)
	d.stick = move_toward(d.stick, pitch, STICK_SPEED * dt)
	d.roll = move_toward(d.roll, roll, STICK_SPEED * dt)
	d.lever = move_toward(d.lever, clampf(input[3], 0.0, 1.0), LEVER_SPEED * dt)
	# The undercarriage lever is locked down while there is weight on the wheels.
	if not d.grounded:
		d.handle = 1.0 if int(input[4]) > 0 else 0.0
	d.gear = move_toward(d.gear, d.handle, dt / GEAR_TIME)
	var braking := bool(input[5])
	d.panels = move_toward(d.panels, 1.0 if braking else 0.0, dt / PANEL_TIME)
	d.brake = d.brake.move_toward(Vector2.ONE if braking else Vector2.ZERO, 5.0 * dt)

	# ---- The flight computer. What a radian of each surface is worth, in rad/s2: from its
	# area, where it is and the air's pressure.
	var supersonic := _ease(d.mach, SONIC[0], SONIC[1])
	var firm := maxf(pressure, AIR_FLOOR) * POWER
	var tail_slope := _slope(TAIL_FOIL.slope, 0.86, d.mach)
	var pitch_worth := -firm * tail_slope * (_tail_power.y - _tail_power.x * balance.z) / inertia.x
	var roll_worth := firm * (_slope(WING_FOIL.slope, 0.87, d.mach) * lerpf(_roll_power.x, _roll_power.y, supersonic) + tail_slope * _tail_roll) / inertia.z
	var yaw_worth := firm * _slope(TAIL_FOIL.slope, 0.76, d.mach) * (lerpf(_fin_power.y, _fin_power.w, supersonic) - lerpf(_fin_power.x, _fin_power.z, supersonic) * balance.z) / inertia.y
	# How it is turning, the way a pilot says it: nose up, nose right, right wing down.
	var rates := Vector3(swing.x, -swing.y, -swing.z)
	var changing := Vector3(d.quicken.x, -d.quicken.y, -d.quicken.z)
	var per := GRAVITY / maxf(speed, 50.0)

	# Pitch. The stick asks for load: let go, for the load that keeps it flying straight
	# however it is banked; right back, for nine g. The computer turns that into how fast the
	# nose should come up, and keeps the wing below the angle it lets go at.
	var upright := basis.y.y
	var wanted := lerpf(upright, G_MOST, d.stick) if d.stick >= 0.0 else lerpf(upright, G_LEAST, -d.stick)
	var path := (d.load - upright) * per # how fast its path is curving upwards
	var nose := ((wanted - upright) + G_GAIN * (wanted - d.load)) * per
	var soon := d.alpha + ALPHA_LEAD * (rates.x - path) # the nose turns faster than the path: the angle of attack is growing
	nose = clampf(nose, path + ALPHA_GAIN * (deg_to_rad(ALPHA_LEAST) - soon), path + ALPHA_GAIN * (deg_to_rad(ALPHA_MOST) - soon))
	nose = clampf(nose, -PITCH_MOST, PITCH_MOST)
	var together := (d.stab.x + d.stab.y) * 0.5
	if d.grounded:
		# On its wheels the stick lifts the nose, far enough to fly off but not to drag the tail.
		var raised := asin(clampf(-basis.z.y, -1.0, 1.0))
		nose = minf(d.stick * float(ROTATE[0]), 3.0 * (deg_to_rad(ROTATE[1]) - raised)) if d.stick > 0.0 else 0.0
		if d.stick <= 0.0:
			together = move_toward(together, -d.stick * deg_to_rad(STAB_TRAVEL) * 0.3, deg_to_rad(STAB_RATE) * 0.5 * dt)
		else:
			together += FEEL * (PITCH_QUICK * (nose - rates.x) - changing.x) / pitch_worth
	else:
		together += FEEL * (PITCH_QUICK * (nose - rates.x) - changing.x) / pitch_worth
	together = clampf(together, -deg_to_rad(STAB_TRAVEL), deg_to_rad(STAB_TRAVEL))

	# Roll. The stick asks for a rate of roll: less in thin air and at a high angle of attack.
	var most_roll := ROLL_MOST * clampf(pressure / ROLL_AIR, 0.2, 1.0) * lerpf(1.0, 0.45, clampf((d.alpha - 0.26) / 0.17, 0.0, 1.0))
	var apart := (d.flap.x - d.flap.y) * 0.5
	if d.grounded:
		apart = move_toward(apart, 0.0, deg_to_rad(FLAP_RATE) * 0.5 * dt)
	else:
		apart += FEEL * (ROLL_QUICK * (d.roll * most_roll - rates.z) - changing.z) / roll_worth
	apart = clampf(apart, -deg_to_rad(FLAP_TRAVEL[0]), deg_to_rad(FLAP_TRAVEL[0]))

	# The flaps. Leading edge: down with the angle of attack, up with speed. Trailing edge:
	# down with the undercarriage lever, while the air is slow enough.
	var schedule := deg_to_rad(clampf(1.38 * rad_to_deg(d.alpha) - 9.05 * 0.7 * d.mach * d.mach + 1.45, LEF_TRAVEL[0], LEF_TRAVEL[1]))
	if d.grounded:
		schedule = deg_to_rad(LEF_TRAVEL[0])
	d.lef = move_toward(d.lef, schedule, deg_to_rad(LEF_RATE) * dt)
	var hang := deg_to_rad(DROOP) * clampf((float(DROOP_AIR[1]) - pressure) / (float(DROOP_AIR[1]) - float(DROOP_AIR[0])), 0.0, 1.0) if d.handle > 0.5 else 0.0
	d.droop = move_toward(d.droop, hang, deg_to_rad(DROOP_RATE) * dt)

	# Yaw. In the air the computer keeps the nose into the wind (a pedal asks for some
	# sideslip), turning it with the path and round the way it is going when it rolls. On the
	# ground the feet steer: as much as the speed allows, and with no key held they keep the
	# nose where it was pointing.
	var across := d.rudder
	if d.grounded:
		var feet := yaw
		var turn := TURN_PUSH * WHEELBASE / maxf(ahead * ahead, 0.01) / deg_to_rad(NOSE_STEER)
		if roll != 0.0 or yaw != 0.0:
			feet += roll * minf(1.0, turn)
			d.drift = 0.0
		else:
			d.drift += swing.y * dt
			feet += clampf(d.drift * 6.0 + swing.y * 1.5, -1.0, 1.0) * minf(1.0, turn * 3.0)
		d.pedal = move_toward(d.pedal, clampf(feet, -1.0, 1.0), STICK_SPEED * dt)
		across = d.pedal * deg_to_rad(RUDDER_TRAVEL)
		var most := minf(1.0, turn * 2.0)
		d.steer = move_toward(d.steer, clampf(d.pedal, -most, most) * deg_to_rad(NOSE_STEER), 1.5 * dt)
	else:
		d.drift = 0.0
		d.pedal = move_toward(d.pedal, yaw, STICK_SPEED * dt)
		d.steer = move_toward(d.steer, 0.0, 1.5 * dt)
		var swing_right := SLIP_GAIN * (slip + d.pedal * SLIP_MOST) - basis.x.y * per + rates.z * tan(clampf(d.alpha, -0.2, 0.6))
		across += FEEL * (YAW_QUICK * (swing_right - rates.y) - changing.y) / yaw_worth
	across = clampf(across, -deg_to_rad(RUDDER_TRAVEL), deg_to_rad(RUDDER_TRAVEL))

	# The jacks move the surfaces there, as fast as they can.
	var tail_most := deg_to_rad(STAB_TRAVEL)
	var tail_step := deg_to_rad(STAB_RATE) * dt
	d.stab.x = move_toward(d.stab.x, clampf(together + TAIL_SHARE * apart, -tail_most, tail_most), tail_step)
	d.stab.y = move_toward(d.stab.y, clampf(together - TAIL_SHARE * apart, -tail_most, tail_most), tail_step)
	var flap_step := deg_to_rad(FLAP_RATE) * dt
	d.flap.x = move_toward(d.flap.x, clampf(d.droop + apart, -deg_to_rad(FLAP_TRAVEL[0]), deg_to_rad(FLAP_TRAVEL[1])), flap_step)
	d.flap.y = move_toward(d.flap.y, clampf(d.droop - apart, -deg_to_rad(FLAP_TRAVEL[0]), deg_to_rad(FLAP_TRAVEL[1])), flap_step)
	d.rudder = move_toward(d.rudder, across, deg_to_rad(RUDDER_RATE) * dt)


# The engine: [force, moment about the balance point], in the aeroplane's own axes.
static func _engine(d: Flight, moving: Vector3, swing: Vector3, balance: Vector3, air: Array, parked: bool, dt: float) -> Array:
	if d.hurt and d.engine_left < 0.3:
		parked = true # flamed out: it runs down as if it had been switched off
	# The start, the spool and the afterburner.
	d.turning = move_toward(d.turning, 0.0 if parked else 1.0, dt / (RUN_DOWN if parked else START))
	var dry := clampf(d.lever / DETENT, 0.0, 1.0) if d.turning >= 1.0 and not parked else 0.0
	d.power = move_toward(d.power, dry, lerpf(SPOOL[0], SPOOL[1], d.power) * dt)
	var reheat := 0.0
	if d.lever > DETENT + 0.02 and d.power > 0.97 and not parked:
		reheat = lerpf(REHEAT_LEAST, 1.0, (d.lever - DETENT) / (1.0 - DETENT))
	d.burn = move_toward(d.burn, reheat, REHEAT_RATE * dt)
	if d.turning <= 0.0:
		d.thrust = 0.0
		return [Vector3.ZERO, Vector3.ZERO]

	# The air that reaches the engine's face.
	var mouth := _intake - balance
	var wind := -(moving + swing.cross(mouth))
	var arriving := maxf(wind.z, 0.0)
	var pressure: float = air[1]
	var mach := arriving / float(air[3])
	var rammed := 1.0 + 0.2 * mach * mach
	var hot := float(air[2]) / 288.15 * rammed # against a standard day at sea level
	var kept := 1.0
	if mach > 1.0:
		# The intake is a plain hole: the air goes through one square shock in front of it.
		var square := mach * mach
		kept = pow(2.4 * square / (0.4 * square + 2.0), 3.5) * pow(2.4 / (2.8 * square - 0.4), 2.5)
	var face := pressure * pow(rammed, 3.5) * kept
	# What the engine does with it.
	var limit := minf(1.0, HEAT_LIMIT / hot)
	var flow := AIRFLOW * minf(face / 101325.0, CASE_LIMIT) / sqrt(hot) * pow(limit, 1.5) * (IDLE_FLOW + (1.0 - IDLE_FLOW) * d.power) * d.turning
	var squeeze := 1.0 + (IDLE_EPR - 1.0 + (EPR - IDLE_EPR) * pow(d.power, 1.6)) * limit * d.turning * (1.0 - 0.03 * d.burn)
	var heat := lerpf(lerpf(PIPE_HEAT[0], PIPE_HEAT[1], d.power) * sqrt(hot), PIPE_HEAT[2], d.burn)
	var ratio := lerpf(1.33, 1.3, d.burn) # of the hot gas's specific heats
	var holds := lerpf(1150.0, 1244.0, d.burn) # J/kg K
	var across := face * squeeze / pressure # the pressure the nozzle has to work with
	var leaving := sqrt(2.0 * holds * heat * maxf(1.0 - pow(across, -(ratio - 1.0) / ratio), 0.0)) * NOZZLE if across > 1.0 else 0.0
	var gross := flow * (1.0 + float(FUEL_ADDS[0]) * d.power + float(FUEL_ADDS[1]) * d.burn) * leaving
	d.thrust = gross - flow * arriving
	# The exhaust pushes at the nozzle; the air swallowed is stopped at the intake, whichever
	# way it was coming from; and the spinning engine is a gyroscope.
	var push := NOSE * gross
	var swallowed := wind * flow
	var gyro := -swing.cross(NOSE * (ROTOR * (0.6 + 0.4 * d.power) * d.turning))
	if d.hurt and d.engine_left < 1.0:
		# A damaged engine swallows less air and pushes less.
		d.thrust *= d.engine_left
		return [(push + swallowed) * d.engine_left, ((_nozzle - balance).cross(push) + mouth.cross(swallowed)) * d.engine_left + gyro]
	return [push + swallowed, (_nozzle - balance).cross(push) + mouth.cross(swallowed) + gyro]


# The air on the wing, the tail, the fuselage and everything that sticks out:
# [force, moment about the balance point], in the aeroplane's own axes.
static func _air(d: Flight, moving: Vector3, swing: Vector3, balance: Vector3, sky_now: Array, near: float, dt: float) -> Array:
	var n := _count
	var density: float = sky_now[0]
	var sound: float = sky_now[3]
	var turned := [0.0, d.flap.x, d.flap.y, d.stab.x, d.stab.y, d.rudder]
	if d.hurt:
		# A surface on a part that is crumpled stays where it was when that happened.
		for control in range(1, 6):
			if is_inf(d.jam[control]):
				d.jam[control] = turned[control]
			if not is_nan(d.jam[control]):
				turned[control] = d.jam[control]
	var arriving := maxf(-moving.z, 0.0)
	var mach_all := moving.length() / sound
	var left := _wash_left(mach_all)
	var solve := _solve_near(mach_all, d if d.hurt else null)

	# The wing's circulation, as the tail feels it: its wake takes a moment to get there.
	var arrived := 1.0 - exp(-dt * maxf(arriving, 1.0) / _tail_arm)
	for j in _wing_count:
		d.shed[j] += (d.bound[j] - d.shed[j]) * arrived

	var flow := PackedVector3Array()
	flow.resize(n)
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
	var fast := PackedFloat32Array() # how far each strip's air has gone supersonic
	fast.resize(n)
	fast.fill(0.0)
	var stalled := 0.0
	for i in n:
		if d.hurt and d.lost[i] == 1:
			continue # torn off
		var air := -(moving + swing.cross(_mid[i] - balance))
		var row := i * n
		if i < _wing_count:
			for j in _wing_count:
				air += _wash[row + j] * (d.bound[j] * near * left)
		else:
			for j in _wing_count:
				air += _wash[row + j] * (d.shed[j] * near * left)
		for j in range(_wing_count, n):
			air += _wash[row + j] * (d.bound[j] * left)
		flow[i] = air
		var along := air.dot(_chord_way[i])
		var across := air.dot(_normal[i])
		var speed := sqrt(along * along + across * across)
		quick[i] = speed
		if speed < 1.0:
			continue
		var foil: Dictionary = _foil[i]
		var mach := speed / sound
		var supersonic := _ease(mach, SONIC[0], SONIC[1])
		fast[i] = supersonic
		var control := _control[i]
		var turn: float = turned[control]
		var alpha := atan2(across, along)
		var shift := 0.0
		var works := 1.0
		if control == STAB_L or control == STAB_R:
			alpha += turn # the whole surface turns
		elif control != NONE:
			works = float(WORKS[control]) * clampf(1.0 - 0.75 * maxf(absf(turn) - 0.175, 0.0), 0.55, 1.0)
			shift = -turn * works * lerpf(_gain[i], _thin[i], supersonic)
		var slant := sin(turn)
		var up := maxf(deg_to_rad(foil.stall) + LEF_STALL * maxf(d.lef, 0.0) * _lef[i] - 0.65 * shift, 0.07)
		var thick: float = foil.thick
		var wave := WAVE * thick * thick / maxf(sqrt(absf(mach * mach - 1.0)), 0.55) * _ease(mach, DRAG_RISE[0], DRAG_RISE[1])
		var cut := _section(foil, _slope(foil.slope, _sweep[i], mach), alpha, deg_to_rad(foil.zero) + shift, up,
				maxf(deg_to_rad(foil.stall_down) + 0.65 * shift, 0.07), float(foil.drag) + wave + _spoil[i] * slant * slant, -0.4 * shift)
		want[i] = 0.5 * speed * _chord[i] * cut.x
		drag[i] = cut.y
		if d.hurt:
			want[i] *= d.keeps[i]
			drag[i] += d.rough[i]
		moment[i] = cut.z + _twist[i] * turn * works * (1.0 - supersonic)
		if i < _wing_count:
			stalled = maxf(stalled, cut.w)
	d.stall = stalled

	# Every strip's circulation moves towards what its section wants, all of them together
	# (a change in one changes the air at the others), and as fast as lift builds up.
	var force := Vector3.ZERO
	var torque := Vector3.ZERO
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
		# In supersonic air nothing pulls the leading edge forward: the lift leans back with the wing.
		var forward := minf(bite.dot(_chord_way[i]), 0.0)
		bite -= _chord_way[i] * (forward * fast[i])
		var in_section := _chord_way[i] * air.dot(_chord_way[i]) + _normal[i] * air.dot(_normal[i])
		bite += in_section * (0.5 * density * quick[i] * drag[i] * _area[i])
		force += bite
		# ... and it acts half way back along the chord, not a quarter.
		var at := _mid[i] + _chord_way[i] * (_chord[i] * 0.25 * fast[i]) - balance
		torque += at.cross(bite) + _along[i] * (0.5 * density * quick[i] * quick[i] * _chord[i] * _area[i] * moment[i])

	# The fuselage: air crossing it pushes where its section grows (the forebody and the
	# strakes), and drags on its sides.
	for i in _body_at.size():
		var arm := _body_at[i] - balance
		var air := -(moving + swing.cross(arm))
		var crossing := sqrt(air.x * air.x + air.y * air.y)
		var grow := _body_grow[i]
		var bite := Vector3(
				density * air.z * air.x * grow.x * (BODY_WORKS if grow.x > 0.0 else TAPER) + 0.5 * density * crossing * air.x * CROSS_DRAG * _body_side[i].x,
				density * air.z * air.y * grow.y * (BODY_WORKS if grow.y > 0.0 else TAPER) + 0.5 * density * crossing * air.y * CROSS_DRAG * _body_side[i].y, 0.0)
		force += bite
		torque += arm.cross(bite)
	# Everything that only drags: the skin, the open speed brakes, the undercarriage and,
	# past the speed of sound, the wave the fuselage makes.
	var rise := _ease(mach_all, DRAG_RISE[0], DRAG_RISE[1])
	var lumps := DRAG.duplicate()
	lumps.append([Vector3.ZERO, BODY_WAVE * _body_front * rise])
	if d.panels > 0.0:
		lumps.append([Vector3(0.0, 0.1, 4.9), 4.0 * PANEL_AREA * 1.2 * sin(deg_to_rad(PANEL_TRAVEL) * d.panels)])
	if d.gear > 0.0:
		for i in 3:
			lumps.append([_foot[i] + Vector3(0.0, 0.5, 0.0), float(GEAR_DRAG[i]) * d.gear])
	for bit: Array in lumps:
		var arm: Vector3 = bit[0] - balance
		var air := -(moving + swing.cross(arm))
		var bite := air * (0.5 * density * air.length() * float(bit[1]))
		force += bite
		torque += arm.cross(bite)

	# ---- Mist. Where the air has lost enough pressure to cool to its dew point.
	var pressure: float = sky_now[1]
	var temperature: float = sky_now[2]
	var gap := float(DEW_GAP[0]) + float(DEW_GAP[1]) * maxf(d.height, 0.0) / 1000.0
	var needed := pressure * (1.0 - pow(maxf(1.0 - gap / temperature, 0.0), 3.5)) # the pressure drop that cools it that far
	var over := Vector2.ZERO
	for i in _wing_count:
		if absf(_mid[i].x) < 0.95:
			continue
		var suction := SUCTION * density * maxf(d.bound[i], 0.0) * quick[i] / _chord[i]
		var cloud := clampf((suction - needed) / (needed * MIST_FULL), 0.0, 1.0)
		if _mid[i].x < 0.0:
			over.x = maxf(over.x, cloud)
		else:
			over.y = maxf(over.y, cloud)
	# The vortex off each strake, which lies over the wing root at a high angle of attack.
	var dynamic := 0.5 * density * moving.length_squared()
	var lean := sin(clampf(d.alpha, 0.0, 0.7))
	var strake := clampf((STRAKE_SUCTION * dynamic * lean * lean - needed) / (needed * MIST_FULL), 0.0, 1.0)
	d.mist = Vector2(maxf(over.x, strake), maxf(over.y, strake))
	# The vortex off each wing tip: the air in its core turns at circulation / (2 pi x its radius).
	var tips := Vector2(maxf(d.bound[0], 0.0), maxf(d.bound[_wing_count - 1], 0.0)) / (TAU * TIP_CORE)
	d.trail = Vector2(clampf((density * tips.x * tips.x - needed) / (needed * MIST_FULL), 0.0, 1.0), clampf((density * tips.y * tips.y - needed) / (needed * MIST_FULL), 0.0, 1.0))
	# Near the speed of sound the air speeding up round the canopy and the wing roots goes
	# supersonic and cold in a wide pocket that ends in a shock: the cloud cone.
	var pocket := CONE_SUCTION * dynamic / maxf(sqrt(absf(1.0 - mach_all * mach_all)), 0.3)
	d.cone = clampf((pocket - needed) / needed, 0.0, 1.0) * (1.0 - _ease(mach_all, CONE_FADES[0], CONE_FADES[1]))
	return [force, torque]


# ---------------------------------------------------------------------------
# For everyone: the readout, what guests are sent, and the moving parts
# ---------------------------------------------------------------------------

# For the pilot's readout.
static func dash_of(prop: Node3D) -> Dictionary:
	var d: Flight = prop.get_meta("flight")
	return {"jet": true, "airspeed": d.airspeed, "climb": d.climb, "height": (prop.get_meta("bodies")[0] as Node3D).global_position.y, "mach": d.mach,
			"load": d.load, "alpha": rad_to_deg(d.alpha), "power": d.power * d.turning, "burn": d.burn, "lever": d.lever, "gear": d.gear,
			"handle": d.handle, "panels": d.panels, "stall": d.stall, "grounded": d.grounded, "brake": maxf(d.brake.x, d.brake.y) > 0.5}


# Which way the undercarriage lever is (the player's keys start from it).
static func lever_of(prop: Node3D) -> int:
	return int(round((prop.get_meta("flight") as Flight).handle))


# What guests need besides the body's pose.
static func state_of(prop: Node3D) -> PackedFloat32Array:
	var d: Flight = prop.get_meta("flight")
	var state := PackedFloat32Array()
	state.resize(STATE_SIZE)
	state[0] = snappedf(d.stab.x, 0.005)
	state[1] = snappedf(d.stab.y, 0.005)
	state[2] = snappedf(d.flap.x, 0.005)
	state[3] = snappedf(d.flap.y, 0.005)
	state[4] = snappedf(d.lef, 0.01)
	state[5] = snappedf(d.rudder, 0.005)
	state[6] = snappedf(d.panels, 0.02)
	state[7] = snappedf(d.gear, 0.01)
	for i in 3:
		state[8 + i] = snappedf(d.squash[i], 0.004)
	state[11] = snappedf(d.steer, 0.01)
	state[12] = snappedf(d.airspeed, 0.1)
	state[13] = snappedf(d.climb, 0.1)
	state[14] = snappedf(d.power, 0.01)
	state[15] = snappedf(d.burn, 0.02)
	state[16] = snappedf(d.mach, 0.005)
	state[17] = snappedf(d.load, 0.05)
	state[18] = snappedf(d.mist.x, 0.05)
	state[19] = snappedf(d.mist.y, 0.05)
	state[20] = snappedf(d.trail.x, 0.05)
	state[21] = snappedf(d.trail.y, 0.05)
	state[22] = snappedf(d.cone, 0.05)
	state[23] = (1.0 if d.grounded else 0.0) + (2.0 if maxf(d.brake.x, d.brake.y) > 0.5 else 0.0) + (4.0 if d.handle > 0.5 else 0.0)
	state[24] = snappedf(d.alpha, 0.005)
	state[25] = snappedf(d.turning, 0.02)
	return state


# Guest: take the host's numbers for this aeroplane.
static func receive_state(prop: Node3D, state: PackedFloat32Array) -> void:
	if state.size() != STATE_SIZE:
		return
	var d: Flight = prop.get_meta("flight")
	d.stab = Vector2(clampf(state[0], -0.5, 0.5), clampf(state[1], -0.5, 0.5))
	d.flap = Vector2(clampf(state[2], -0.5, 0.5), clampf(state[3], -0.5, 0.5))
	d.lef = clampf(state[4], -0.1, 0.5)
	d.rudder = clampf(state[5], -0.6, 0.6)
	d.panels = clampf(state[6], 0.0, 1.0)
	d.gear = clampf(state[7], 0.0, 1.0)
	for i in 3:
		d.squash[i] = clampf(state[8 + i], -1.0, 0.5)
	d.steer = clampf(state[11], -1.0, 1.0)
	d.airspeed = clampf(state[12], 0.0, 1500.0)
	d.climb = clampf(state[13], -1500.0, 1500.0)
	d.power = clampf(state[14], 0.0, 1.0)
	d.burn = clampf(state[15], 0.0, 1.0)
	d.mach = clampf(state[16], 0.0, 5.0)
	d.load = clampf(state[17], -20.0, 20.0)
	d.mist = Vector2(clampf(state[18], 0.0, 1.0), clampf(state[19], 0.0, 1.0))
	d.trail = Vector2(clampf(state[20], 0.0, 1.0), clampf(state[21], 0.0, 1.0))
	d.cone = clampf(state[22], 0.0, 1.0)
	var flags := int(state[23])
	d.grounded = flags & 1 != 0
	d.brake = Vector2.ONE if flags & 2 != 0 else Vector2.ZERO
	d.handle = 1.0 if flags & 4 != 0 else 0.0
	d.alpha = clampf(state[24], -PI, PI)
	d.turning = clampf(state[25], 0.0, 1.0)


# `part` turned by `angle` about the line the model hinges it on.
static func _hinged(d: Flight, part: String, hinge: Array, angle: float) -> void:
	var from := _point(hinge[0])
	var axis := (_point(hinge[1]) - from).normalized()
	var turn := Basis(axis, angle)
	(d.parts[part] as Node3D).transform = Transform3D(turn, from - turn * from)


# The pose `at` of the way (0 to 1) through a part's list of poses.
static func _keyed(keys: Array, at: float) -> Transform3D:
	var place := clampf(at, 0.0, 1.0) * (keys.size() - 1)
	var first := mini(int(place), keys.size() - 2)
	var a: Array = keys[first]
	var b: Array = keys[first + 1]
	var share := place - first
	var turn := Quaternion(a[3], a[4], a[5], a[6]).slerp(Quaternion(b[3], b[4], b[5], b[6]), share)
	return Transform3D(Basis(turn), Vector3(a[0], a[1], a[2]).lerp(Vector3(b[0], b[1], b[2]), share))


static func _about(line: Array, angle: float) -> Transform3D:
	var from := _point(line[0])
	var turn := Basis(_point(line[1]).normalized(), angle)
	return Transform3D(turn, from - turn * from)


# Every computer, every physics tick: move the surfaces, the undercarriage and the nozzle,
# and hand the effects and the sounds what they go by.
static func animate(prop: Node3D, delta: float) -> void:
	var d: Flight = prop.get_meta("flight")
	var jet: RigidBody3D = prop.get_meta("bodies")[0]
	Damage.animate(d.wreck, delta)
	if jet.freeze:
		d.height = jet.global_position.y
	var hinges: Dictionary = d.facts.hinges
	# (A surface's angle is measured trailing edge down, or to the right for the rudder.)
	_hinged(d, "StabL", hinges.StabL, d.stab.x)
	_hinged(d, "StabR", hinges.StabR, d.stab.y)
	_hinged(d, "FlapL", hinges.FlapL, d.flap.x)
	_hinged(d, "FlapR", hinges.FlapR, d.flap.y)
	_hinged(d, "LefL", hinges.LefL, -d.lef)
	_hinged(d, "LefR", hinges.LefR, -d.lef)
	_hinged(d, "Rudder", hinges.Rudder, d.rudder)
	var open := deg_to_rad(PANEL_TRAVEL) * d.panels
	_hinged(d, "BrakeLU", hinges.BrakeLU, -open)
	_hinged(d, "BrakeRU", hinges.BrakeRU, -open)
	_hinged(d, "BrakeLL", hinges.BrakeLL, open)
	_hinged(d, "BrakeRL", hinges.BrakeRL, open)
	# The nozzle is wide open at idle and with the afterburner lit, and closes down for dry power.
	var wide := lerpf(lerpf(1.0, 0.78, _ease(d.power * d.turning, 0.15, 0.9)), 1.0, d.burn)
	(d.parts.Nozzle as Node3D).transform = Transform3D(Basis.from_scale(Vector3(wide, wide, 1.0)), Vector3(_nozzle.x * (1.0 - wide), _nozzle.y * (1.0 - wide), 0.0))

	# The undercarriage: folded through the poses the model's maker gave it; down, each leg
	# squashed by its own load; the wheels turning and the nose wheel steered.
	d.rolling = d.airspeed if d.grounded else d.rolling * maxf(1.0 - 0.6 * delta, 0.0)
	d.rolled = wrapf(d.rolled + d.rolling * delta, 0.0, 1000.0)
	var pose := Vector4(d.gear, maxf(d.squash[0], 0.0), maxf(d.squash[1], 0.0), maxf(d.squash[2], 0.0))
	var gear: Dictionary = d.facts.gear
	var wheels: Dictionary = d.facts.wheels
	var moved := pose != d.posed or d.rolling > 0.05 or absf(d.steer) > 0.001
	if d.redraw:
		d.redraw = false
		moved = true
	if moved:
		d.posed = pose
		for part: String in gear:
			var node: Node3D = d.parts[part]
			var keys: Dictionary = gear[part]
			var doors := part.begins_with("Door")
			node.visible = doors or d.gear > 0.0
			if not node.visible:
				continue
			var leg: int = keys.leg
			var at: Transform3D = _keyed(keys.fold, d.gear) if d.gear < 1.0 or doors else _keyed(keys.squash, pose[1 + leg] / _travel[leg])
			if d.hurt and d.folded[leg] == 1 and not doors:
				at = _keyed(keys.fold, minf(d.gear, 0.25)) # collapsed: most of the way back into its bay
			if part == "NoseLeg" or part == "TyreN":
				at = at * _about(d.facts.steer, -d.steer)
			if part.begins_with("Tyre"):
				var wheel: Dictionary = wheels[["nose", "left", "right"][leg]]
				at = at * _about(wheel.axle, -d.rolled / _wheel_radius[leg])
			node.transform = at
	if d.effects:
		d.effects.fly(d.power * d.turning, d.burn, d.mist, d.trail, d.cone, d.airspeed, d.mach, d.alpha, delta)
	if d.sound:
		d.sound.fly(d.power, d.turning, d.burn, d.airspeed, d.mach, d.grounded, d.gear, delta)
