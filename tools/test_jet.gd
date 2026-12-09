extends SceneTree

## Flies the jet with a pretend pilot over a flat runway of its own and prints what
## happened, next to what a real F-16C does. Run headless and as fast as it will go:
##   --headless --fixed-fps 60 --script res://tools/test_jet.gd
## After "--" give the parts to run: polar (the air's forces at set angles, as a wind tunnel
## gives them), ground, engine, takeoff, climb, speed, high, turn,
## roll, slow, loop, hands, gear, landing, and the ones that break it: legs, scrape, pole,
## dive, wall, torn. Nothing given runs them all. The word "loads" also prints the heaviest
## load each leg had.
## The pilot only ever does what a player can: the six things jet.gd's fly() is given.
## A line starting "!!" says what broke. In the parts that only fly there must be none.

const Jet := preload("res://scripts/vehicles/aircraft/jet.gd")
const Aircraft := preload("res://scripts/vehicles/aircraft/plane.gd")
const Damage := preload("res://scripts/vehicles/aircraft/plane_damage.gd")
const KT := 0.514444
const PARTS := ["polar", "ground", "engine", "takeoff", "climb", "speed", "high", "turn", "roll", "slow", "hang", "loop", "hands", "gear", "landing", "legs", "scrape", "pole", "dive", "wall", "torn"]

var prop: Node3D
var jet: RigidBody3D
var d: Jet.Flight
var input := [0.0, 0.0, 0.0, 0.0, 1, false]
var aboard := true
var most_g := 1.0
var least_g := 1.0
var most_alpha := 0.0
var most_slip := 0.0
var spent := 0 # microseconds in Jet.fly, and how many ticks
var ticks := 0
var loose := [] # the parts that have come off, each a prop of its own
var things := [] # what a test has stood in the way
var loads := false
var out := false # the pilot has been knocked out
var told := "nothing" # what was broken when that was last printed


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	var ground := StaticBody3D.new()
	ground.name = "Asphalt runway"
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(400000, 2, 400000)
	shape.shape = box
	shape.position.y = -1.0
	ground.add_child(shape)
	root.add_child(ground)
	physics_frame.connect(_tick)
	var parts := []
	for word in OS.get_cmdline_user_args():
		if word in PARTS:
			parts.append(word)
		loads = loads or word == "loads"
	if parts.is_empty():
		parts = PARTS
	for part: String in parts:
		print("JET ==== ", part)
		await call("test_" + part)
		scrap()
		if ticks > 0:
			print("JET   (a tick of its flight took %.2f ms of this computer's time)" % (spent / 1000.0 / ticks))
		spent = 0
		ticks = 0
	quit()


# ---- Helpers

func _tick() -> void:
	if prop == null:
		return
	var before := Time.get_ticks_usec()
	Jet.fly(prop, input, not aboard, 1.0 / 60.0)
	spent += Time.get_ticks_usec() - before
	ticks += 1
	broken()
	Jet.animate(prop, 1.0 / 60.0)
	most_g = maxf(most_g, d.load)
	least_g = minf(least_g, d.load)
	most_alpha = maxf(most_alpha, absf(attack()))
	most_slip = maxf(most_slip, absf(slide()))


func spawn(at := Vector3.ZERO) -> void:
	prop = Node3D.new()
	prop.set_meta("kind", "jet")
	root.add_child(prop)
	var bodies := Jet.build(prop, Transform3D(Basis.IDENTITY, at), true)
	prop.set_meta("bodies", bodies)
	jet = bodies[0]
	d = prop.get_meta("flight")
	Damage.arm(d.wreck) # (in the game nothing breaks in an aeroplane's first three seconds)
	input = [0.0, 0.0, 0.0, 0.0, 1, false]
	aboard = true


func scrap() -> void:
	if prop:
		if loads:
			print("JET   (heaviest leg loads: %.0f %.0f %.0f N)" % [d.hardest[0], d.hardest[1], d.hardest[2]])
		prop.queue_free()
		prop = null
	for thing: Node in loose + things:
		thing.queue_free()
	loose.clear()
	things.clear()


# What the game's props.gd does with an aeroplane's damage: a part that comes off becomes a
# body of its own. Says what broke.
func broken() -> void:
	for part: Node3D in loose:
		Damage.drift(part.get_meta("bodies")[0])
		Damage.animate(part.get_meta("wreck"), 1.0 / 60.0)
	var events := Damage.take_events(d.wreck)
	if events.is_empty():
		return
	for event: Array in events:
		match event[0]:
			"part":
				var part := Node3D.new()
				part.set_meta("kind", event[1])
				root.add_child(part)
				var bodies := Aircraft.build_part(part, event[1], event[2], true)
				part.set_meta("bodies", bodies)
				var body: RigidBody3D = bodies[0]
				body.linear_velocity = event[3]
				body.angular_velocity = event[4]
				body.add_collision_exception_with(jet)
				Damage.add_kin(d.wreck, body)
				if float(event[5]) > 0.0:
					Damage.light(part.get_meta("wreck"), event[5])
				loose.append(part)
				print("JET   !! %s comes off%s" % [event[1], " with %.0f kg of fuel burning on it" % event[5] if float(event[5]) > 0.0 else ""])
			"fireball":
				var kg: float = event[2]
				print("JET   !! fireball: %.0f kg of fuel, %.0f m wide for %.1f s" % [kg, 5.8 * pow(kg, 1.0 / 3.0), 0.45 * pow(kg, 1.0 / 3.0)])
			"out":
				print("JET   !! the pilot is knocked out")
				out = true
				aboard = false # (the game drops them beside the wreck as a ragdoll)
			"glass":
				print("JET   !! the canopy breaks")
	if Damage.describe(d.wreck) != told:
		told = Damage.describe(d.wreck)
		print("JET   !! now: ", told)


func wait(seconds: float) -> void:
	for i in int(round(seconds * 60.0)):
		await physics_frame


func fresh() -> void:
	most_g = d.load
	least_g = d.load
	most_alpha = 0.0
	most_slip = 0.0


# Puts the jet in the air, flying north (-z) at `speed` m/s, engine running, wheels up.
func airborne(height: float, speed: float, lever := 0.6, pitch := 2.0) -> void:
	spawn(Vector3(0, 1.8, 0))
	await wait(0.1)
	var pose := Transform3D(Basis(Vector3.RIGHT, deg_to_rad(pitch)), Vector3(0, height, 0))
	jet.global_transform = pose
	PhysicsServer3D.body_set_state(jet.get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM, pose)
	jet.linear_velocity = Vector3(0, 0, -speed)
	jet.angular_velocity = Vector3.ZERO
	d.turning = 1.0
	d.power = clampf(lever / Jet.DETENT, 0.0, 1.0)
	d.burn = clampf((lever - Jet.DETENT) / (1.0 - Jet.DETENT), 0.0, 1.0)
	d.lever = lever
	d.gear = 0.0
	d.handle = 0.0
	d.fresh = true
	input[3] = lever
	input[4] = 0
	await wait(0.05)
	fresh()


func knots() -> float:
	return d.airspeed / KT


func nose_up() -> float: # degrees the jet's own axis points above the horizon
	return rad_to_deg(asin(clampf(-jet.global_basis.z.y, -1.0, 1.0)))


func bank() -> float: # degrees, right wing down
	return rad_to_deg(atan2(-jet.global_basis.x.y, jet.global_basis.y.y))


func heading() -> float: # degrees, clockwise from north (-z)
	var ahead := -jet.global_basis.z
	return rad_to_deg(atan2(ahead.x, -ahead.z))


func attack() -> float: # degrees the air comes from below the jet's own axis
	var air := -(jet.linear_velocity * jet.global_basis.orthonormalized())
	return rad_to_deg(atan2(air.y, air.z)) if air.length() > 5.0 else 0.0


func slide() -> float: # degrees the air comes from the right
	var air := -(jet.linear_velocity * jet.global_basis.orthonormalized())
	return rad_to_deg(asin(clampf(-air.x / maxf(air.length(), 0.1), -1.0, 1.0))) if air.length() > 5.0 else 0.0


func path() -> float: # degrees its path climbs
	return rad_to_deg(asin(clampf(jet.linear_velocity.y / maxf(jet.linear_velocity.length(), 1.0), -1.0, 1.0)))


# The pilot holds a climb angle (degrees) with the stick, and the wings at `lean`.
func hold_path(degrees: float, lean := 0.0) -> void:
	var turning := jet.angular_velocity * jet.global_basis.orthonormalized()
	input[0] = clampf((degrees - path()) * 0.06 - turning.x * 0.15, -1.0, 1.0)
	input[1] = lean_to(lean)


# The stick, side to side, that brings the wings to `lean` degrees (a full push asks for 240 degrees a second).
func lean_to(lean: float) -> float:
	var rolling := rad_to_deg(-(jet.angular_velocity * jet.global_basis.orthonormalized()).z)
	return clampf((lean - bank()) * 0.012 - rolling * 0.002, -1.0, 1.0)


func detail(time: float) -> void:
	if not OS.get_cmdline_user_args().has("detail") or int(round(time * 60.0)) % 30 != 0:
		return
	var turning := jet.angular_velocity * jet.global_basis.orthonormalized()
	print("JET     %.1f s: stick %.2f %.2f, %.1f g, attack %.1f, slip %.1f, bank %.0f, nose %.0f, rates nose %.1f roll %.1f yaw %.1f deg/s, tail %.1f/%.1f, flaps %.1f/%.1f, rudder %.1f, %.0f kt, climbing %.0f" % [
			time, d.stick, d.roll, d.load, attack(), slide(), bank(), nose_up(), rad_to_deg(turning.x), rad_to_deg(-turning.z), rad_to_deg(-turning.y), rad_to_deg(d.stab.x), rad_to_deg(d.stab.y),
			rad_to_deg(d.flap.x), rad_to_deg(d.flap.y), rad_to_deg(d.rudder), knots(), jet.linear_velocity.y])


func hold_height(height: float, lean := 0.0) -> void:
	hold_path(clampf((height - jet.global_position.y) * 0.02, -8.0, 8.0), lean)


func status() -> String:
	return "%.0f kt (Mach %.2f) at %.0f m, climbing %.1f m/s, nose %.1f, attack %.1f, %.2f g, thrust %.1f kN, tail %.1f/%.1f flaps %.1f/%.1f lef %.1f" % [
			knots(), d.mach, jet.global_position.y, jet.linear_velocity.y, nose_up(), attack(), d.load, d.thrust / 1000.0,
			rad_to_deg(d.stab.x), rad_to_deg(d.stab.y), rad_to_deg(d.flap.x), rad_to_deg(d.flap.y), rad_to_deg(d.lef)]


# ---- The parts

# The air's forces with the jet held at an angle to it, the way a wind tunnel measures them:
# lift, drag and nose-up moment about the balance point, as shares of the air's pressure on
# the real wing's area (27.87 m2; the moment also over its mean chord, 3.45 m).
func tunnel(mach: float, alpha: float, tail := 0.0, slip := 0.0, flaps := 0.0) -> Array:
	var air := Jet.sky(0.0)
	var speed := mach * float(air[3])
	var flight := Jet.Flight.new()
	flight.bound.resize(Jet._count)
	flight.bound.fill(0.0)
	flight.shed.resize(Jet._wing_count)
	flight.shed.fill(0.0)
	flight.gear = 0.0
	flight.alpha = deg_to_rad(alpha)
	flight.lef = deg_to_rad(clampf(1.38 * alpha - 9.05 * 0.7 * mach * mach + 1.45, -2.0, 25.0))
	flight.stab = Vector2(deg_to_rad(tail), deg_to_rad(tail))
	flight.flap = Vector2(deg_to_rad(flaps), deg_to_rad(flaps))
	var way := Vector3(sin(deg_to_rad(slip)), -sin(deg_to_rad(alpha)) * cos(deg_to_rad(slip)), -cos(deg_to_rad(alpha)) * cos(deg_to_rad(slip)))
	var balance := jet.center_of_mass
	var found := []
	for i in 90:
		found = Jet._air(flight, way * speed, Vector3.ZERO, balance, air, 1.0, 1.0 / 60.0)
	var force: Vector3 = found[0]
	var size := 0.5 * float(air[0]) * speed * speed * 27.87
	var up := Vector3(0.0, cos(deg_to_rad(alpha)), -sin(deg_to_rad(alpha)))
	return [force.dot(up) / size, -force.dot(way) / size, float(found[1].x) / (size * 3.45), float(found[1].y) / (size * 9.144), flight.mist.y, flight.trail.y, flight.cone, force.x / size, float(found[1].z) / (size * 9.144)]


func test_polar() -> void:
	spawn(Vector3(0, 0.0, 0))
	await wait(0.2)
	for mach: float in [0.3, 0.6, 0.9, 1.2, 1.6, 2.0]:
		print("JET   Mach %.1f: attack -> lift, drag, moment (nose up +), [mist, tip trail, cone]" % mach)
		var line := ""
		for alpha: float in [-4.0, 0.0, 2.0, 4.0, 6.0, 8.0, 10.0, 15.0, 20.0, 25.0, 30.0, 35.0, 45.0, 60.0]:
			var found := tunnel(mach, alpha)
			print("JET     %5.1f: %6.3f %7.4f %7.4f  [%.2f %.2f %.2f] roll %.4f yaw %.4f" % [alpha, found[0], found[1], found[2], found[4], found[5], found[6], found[8], found[3]])
		var low := tunnel(mach, 1.0)
		var high := tunnel(mach, 5.0)
		var slope := (float(high[0]) - float(low[0])) / deg_to_rad(4.0)
		var k := (float(high[1]) - float(low[1])) / (float(high[0]) * float(high[0]) - float(low[0]) * float(low[0]))
		var margin := -(float(high[2]) - float(low[2])) / (float(high[0]) - float(low[0]))
		var tail := (float(tunnel(mach, 3.0, -5.0)[2]) - float(tunnel(mach, 3.0, 5.0)[2])) / deg_to_rad(10.0)
		var weather := (float(tunnel(mach, 3.0, 0.0, 4.0)[3]) - float(tunnel(mach, 3.0, 0.0, -4.0)[3])) / deg_to_rad(8.0)
		var dihedral := (float(tunnel(mach, 3.0, 0.0, 4.0)[8]) - float(tunnel(mach, 3.0, 0.0, -4.0)[8])) / deg_to_rad(8.0)
		print("JET     lift per radian %.2f, drag at no lift about %.4f, drag due to lift %.3f x lift squared, balances %.1f%% of the chord %s of where it lifts, tail power %.2f per radian, weathercock %.3f, roll from slip %.3f" % [
				slope, float(tunnel(mach, 0.5)[1]), k, absf(margin) * 100.0, "ahead" if margin > 0.0 else "BEHIND", tail, weather, dihedral])
	print("JET   (real, slow: lift per radian about 3.6 to 4.0, 1.45 at 25 degrees, most about 1.7 near 35; drag at no lift 0.018 to 0.020, about 0.045 just past Mach 1, 0.038 at Mach 2; balances about 4%% behind where it lifts, 20%% or more ahead past Mach 1)")
	print("JET   landing flaps at Mach 0.25, attack 10: lift %.3f (flaps up %.3f)" % [tunnel(0.25, 10.0, 0.0, 0.0, 20.0)[0], tunnel(0.25, 10.0)[0]])


func test_ground() -> void:
	spawn(Vector3(0, 0.0, 0))
	aboard = false
	await wait(4.0)
	print("JET   parked: origin %.3f m up, nose %.2f deg, squash %.3f %.3f %.3f m, loads %.0f %.0f %.0f N (weight %.0f N), asleep %s" % [
			jet.global_position.y, nose_up(), d.squash[0], d.squash[1], d.squash[2], d.weight[0], d.weight[1], d.weight[2], d.mass * 9.8, jet.sleeping])
	aboard = true
	await wait(8.0)
	print("JET   pilot in, engine idling: power %.2f turning %.2f thrust %.2f kN, moved %.1f m (it creeps at idle without brakes)" % [d.power, d.turning, d.thrust / 1000.0, -jet.global_position.z])
	input[5] = true
	await wait(3.0)
	var stopped := jet.global_position
	await wait(3.0)
	print("JET   brakes held: moved %.2f m in 3 s" % stopped.distance_to(jet.global_position))
	input[5] = false
	# Taxi: a little power, then steer.
	input[3] = 0.25
	await wait(6.0)
	print("JET   taxi at lever 0.25: %.1f kt" % knots())
	input[1] = 1.0
	var from := heading()
	await wait(4.0)
	print("JET   steering right for 4 s: heading %.0f -> %.0f, %.1f kt, bank %.1f" % [from, heading(), knots(), bank()])


func test_engine() -> void:
	spawn(Vector3(0, 0.0, 0))
	input[5] = true
	await wait(7.0)
	input[3] = Jet.DETENT
	var began := 0.0
	var reached := 0.0
	for i in 600:
		await physics_frame
		began += 1.0 / 60.0
		if d.power >= 0.99 and reached == 0.0:
			reached = began
	print("JET   full dry power standing still: %.1f kN (real 75.6), spool took %.1f s from idle" % [d.thrust / 1000.0, reached])
	input[3] = 1.0
	await wait(4.0)
	print("JET   full afterburner standing still: %.1f kN (real 131), brakes holding: %.1f kt" % [d.thrust / 1000.0, knots()])
	scrap()
	# In the air, at speeds and heights the makers publish figures for.
	for case: Array in [[0.0, 0.9, 1.0], [0.0, 1.2, 1.0], [12192.0, 0.9, 1.0], [12192.0, 2.0, 1.0], [0.0, 0.9, 0.7], [12192.0, 0.9, 0.7], [9144.0, 1.6, 1.0]]:
		var air := Jet.sky(case[0])
		var flight := Jet.Flight.new()
		flight.turning = 1.0
		flight.power = 1.0
		flight.lever = case[2]
		flight.burn = 1.0 if float(case[2]) > 0.9 else 0.0
		Jet._engine(flight, Vector3(0, 0, -float(case[1]) * float(air[3])), Vector3.ZERO, Vector3.ZERO, air, false, 0.0001)
		print("JET   at %.0f m, Mach %.1f, %s: %.1f kN" % [case[0], case[1], "afterburner" if float(case[2]) > 0.9 else "dry", flight.thrust / 1000.0])


func test_takeoff() -> void:
	spawn(Vector3(0, 0.0, 0))
	await wait(6.0)
	input[5] = true
	input[3] = 1.0
	await wait(5.0)
	input[5] = false
	var start := jet.global_position
	var time := 0.0
	var rotated := false
	var off := 0.0
	while time < 40.0:
		await physics_frame
		time += 1.0 / 60.0
		if knots() > 125.0:
			if not rotated:
				rotated = true
				print("JET   %.1f s, %.0f m: 125 kt, stick back" % [time, start.distance_to(jet.global_position)])
			input[0] = 1.0
		if not d.grounded and off == 0.0 and rotated:
			off = time
			print("JET   %.1f s: off the ground after %.0f m at %.0f kt, nose %.1f (real: about 450 m, 150 kt)" % [time, start.distance_to(jet.global_position), knots(), nose_up()])
		if off > 0.0:
			hold_path(12.0)
			if time > off + 2.0:
				input[4] = 0
			if time > off + 14.0:
				break
	print("JET   %.1f s: %s; gear %.2f; worst g %.1f, attack %.1f, slip %.1f" % [time, status(), d.gear, most_g, most_alpha, most_slip])


func test_climb() -> void:
	# The best climb at sea level: full afterburner, held at about 0.9 Mach.
	await airborne(300.0, 290.0, 1.0)
	var aim := 30.0
	var time := 0.0
	var best := 0.0
	while time < 40.0:
		await physics_frame
		time += 1.0 / 60.0
		aim = clampf(aim + (d.mach - 0.9) * 40.0 / 60.0, 0.0, 85.0)
		hold_path(aim)
		if time > 8.0:
			best = maxf(best, jet.linear_velocity.y)
		if jet.global_position.y > 6000.0:
			break
	print("JET   afterburner climb held near Mach 0.9: best %.0f m/s (real: about 250 at this weight), now %s" % [best, status()])


func test_speed() -> void:
	# Flat out at low level.
	await airborne(300.0, 250.0, Jet.DETENT)
	for i in 60 * 90:
		await physics_frame
		hold_height(300.0)
	print("JET   dry power at 300 m: %s (real: about Mach 0.95 to 1.0)" % status())
	input[3] = 1.0
	var through := 0.0
	for i in 60 * 120:
		await physics_frame
		hold_height(300.0)
		if d.mach >= 1.0 and through == 0.0:
			through = i / 60.0
			print("JET   through Mach 1 after %.1f s of afterburner: %s; cone %.2f" % [through, status(), d.cone])
	print("JET   afterburner at 300 m: %s (real: Mach 1.2, held there by its limits)" % status())


func test_high() -> void:
	await airborne(11000.0, 270.0, 1.0)
	var last := 0.0
	for i in 60 * 420:
		await physics_frame
		hold_height(11000.0)
		if i % (60 * 60) == 0:
			print("JET   %d s: %s" % [i / 60, status()])
	print("JET   afterburner at 11000 m: %s (real: Mach 2.0)" % status())
	input[3] = Jet.DETENT
	for i in 60 * 240:
		await physics_frame
		hold_height(11000.0)
	print("JET   dry power at 11000 m: %s (real: about Mach 0.95)" % status())


func test_turn() -> void:
	# The hardest turn: full back stick in a steep bank, afterburner, from the speed it turns best at.
	for speed: float in [180.0, 230.0, 300.0]:
		await airborne(1500.0, speed, 1.0)
		input[1] = 1.0
		while bank() < 70.0:
			await physics_frame
			input[1] = lean_to(80.0)
		fresh()
		input[0] = 1.0
		var from := heading()
		var turned := 0.0
		var time := 0.0
		var last := from
		var report := ""
		while time < 12.0:
			await physics_frame
			time += 1.0 / 60.0
			turned += absf(angle_difference(deg_to_rad(last), deg_to_rad(heading())))
			last = heading()
			# (Keeps the bank that holds its height.)
			input[1] = lean_to(clampf(rad_to_deg(acos(clampf(1.0 / maxf(d.load, 1.0), -1.0, 1.0))) + jet.linear_velocity.y * 0.4, 0.0, 88.0))
			if absf(time - 3.0) < 0.009:
				report = "after 3 s %.1f g, attack %.1f, %.0f kt" % [d.load, attack(), knots()]
			detail(time)
		print("JET   from %.0f kt: most %.1f g, most attack %.1f; %s; turned %.0f deg in 12 s (%.1f deg/s), now %.0f kt %.1f g, slip at most %.1f" % [
				speed / KT, most_g, most_alpha, report, rad_to_deg(turned), rad_to_deg(turned) / 12.0, knots(), d.load, most_slip])
		scrap()
	print("JET   (real: 9 g from about 330 to 440 kt, 25 degrees of attack below that; about 26 deg/s at best for a moment, 18 to 21 held)")


func test_roll() -> void:
	for speed: float in [130.0, 230.0, 330.0]:
		await airborne(2000.0, speed, 0.7)
		await wait(1.0)
		fresh()
		input[1] = 1.0
		var rolled := 0.0
		var best := 0.0
		var time := 0.0
		var first := 0.0
		while time < 4.0:
			await physics_frame
			time += 1.0 / 60.0
			var rate := -(jet.angular_velocity * jet.global_basis.orthonormalized()).z
			rolled += rate / 60.0
			best = maxf(best, rate)
			if rolled > TAU and first == 0.0:
				first = time
		input[1] = 0.0
		await wait(1.5)
		print("JET   roll at %.0f kt: best %.0f deg/s, first full roll in %.2f s, slip at most %.1f, g %.1f to %.1f; stopped at bank %.0f turning %.1f deg/s" % [
				speed / KT, rad_to_deg(best), first, most_slip, least_g, most_g, bank(), rad_to_deg(-(jet.angular_velocity * jet.global_basis.orthonormalized()).z)])
		scrap()
	print("JET   (real: up to 324 deg/s asked for, about 240 reached; this one asks for 240)")


func test_slow() -> void:
	# Stick right back at idle: the computer holds the wing at its limit and the jet sinks, nose high, under control.
	await airborne(4000.0, 150.0, 0.0)
	input[0] = 1.0
	for i in 60 * 30:
		await physics_frame
		detail(i / 60.0)
		if i % 300 == 0:
			print("JET   %d s: %s, bank %.0f" % [i / 60, status(), bank()])
	print("JET   stick held back for 30 s, idle: most attack %.1f (limit 25), slip %.1f, bank now %.0f" % [most_alpha, most_slip, bank()])
	input[0] = 0.0
	input[3] = 1.0
	await wait(8.0)
	print("JET   let go, afterburner, 8 s later: %s" % status())


func test_hang() -> void:
	# What a player does off a short strip: full afterburner and the stick held back, slow.
	await airborne(300.0, 65.0, 1.0, 12.0)
	input[4] = 1
	input[0] = 1.0
	for i in 60 * 20:
		await physics_frame
		detail(i / 60.0)
		if i == 120:
			input[4] = 0
	print("JET   afterburner and the stick held back from 126 kt for 20 s: %s, bank %.0f, slip at most %.1f, most attack %.1f" % [status(), bank(), most_slip, most_alpha])


func test_loop() -> void:
	await airborne(1000.0, 230.0, 1.0)
	await wait(1.0)
	fresh()
	input[0] = 1.0
	var time := 0.0
	var top := 0.0
	var around := 0.0
	var last := nose_up()
	var slowest := 999.0
	while time < 40.0 and around < 350.0:
		await physics_frame
		time += 1.0 / 60.0
		around += rad_to_deg((jet.angular_velocity * jet.global_basis.orthonormalized()).x) / 60.0
		top = maxf(top, jet.global_position.y)
		slowest = minf(slowest, knots())
	input[0] = 0.0
	print("JET   loop: round in %.1f s, %.0f m tall, slowest %.0f kt, %.1f to %.1f g, most attack %.1f, out at %s, bank %.0f" % [time, top - 1000.0, slowest, least_g, most_g, most_alpha, status(), bank()])
	# Straight up.
	scrap()
	await airborne(500.0, 230.0, 1.0)
	var steep := 0.0
	for i in 60 * 40:
		await physics_frame
		hold_path(88.0)
		if path() > 80.0:
			steep += 1.0 / 60.0
	print("JET   straight up in afterburner from 450 kt: after 40 s at %.0f m, %.0f kt, path %.0f (it weighs %.0f kN; the engine gives %.0f)" % [jet.global_position.y, knots(), path(), d.mass * 9.8 / 1000.0, d.thrust / 1000.0])


func test_hands() -> void:
	# Hands off at different speeds: it should fly on the way it was left.
	for case: Array in [[110.0, 0.35], [200.0, 0.5], [300.0, 0.7]]:
		await airborne(3000.0, case[0], case[1])
		await wait(20.0)
		print("JET   hands off from %.0f kt for 20 s: %s, bank %.1f, heading %.1f; g %.2f to %.2f" % [float(case[0]) / KT, status(), bank(), heading(), least_g, most_g])
		# A bank left alone stays.
		input[1] = 1.0
		while bank() < 45.0:
			await physics_frame
		input[1] = 0.0
		await wait(1.0)
		var left := bank()
		await wait(9.0)
		print("JET     rolled past 45 and let go: bank %.1f a second later, %.1f after 10 s, nose %.1f, slip %.1f" % [left, bank(), nose_up(), slide()])
		scrap()


func test_gear() -> void:
	await airborne(1000.0, 120.0, 0.45)
	input[4] = 1
	await wait(1.0)
	var before := knots()
	var times := []
	var time := 0.0
	while d.gear < 1.0 and time < 10.0:
		await physics_frame
		time += 1.0 / 60.0
	print("JET   gear down in %.1f s; flaperons hang %.1f deg; %s" % [time, rad_to_deg(d.droop), status()])
	for i in 600:
		await physics_frame
		hold_height(1000.0)
	print("JET   gear down, 10 s later: %s" % status())
	input[4] = 0
	time = 0.0
	while d.gear > 0.0 and time < 10.0:
		await physics_frame
		time += 1.0 / 60.0
	await wait(0.1)
	print("JET   gear up in %.1f s; parts hidden: %s" % [time, not (d.parts.TyreL as Node3D).visible])


func test_landing() -> void:
	# A straight-in approach: gear down, about 11 degrees of attack, 2.5 degrees down.
	await airborne(150.0, 90.0, 0.45)
	input[4] = 1
	var time := 0.0
	var touched := 0.0
	var at := Vector3.ZERO
	var sink := 0.0
	var speed := 0.0
	while time < 120.0:
		await physics_frame
		time += 1.0 / 60.0
		if touched == 0.0:
			var high := jet.global_position.y - 1.7
			hold_path(-2.6 if high > 6.0 else -0.6)
			input[3] = clampf(0.42 + (74.0 - d.airspeed) * 0.03, 0.0, 0.7) if high > 3.0 else 0.0
			if d.grounded:
				touched = time
				at = jet.global_position
				speed = knots()
				print("JET   touched down after %.0f s at %.0f kt, sinking %.1f m/s, nose %.1f, attack %.1f; hardest %.1f g" % [time, knots(), sink, nose_up(), most_alpha, most_g])
				fresh()
			sink = -jet.linear_velocity.y
		else:
			input[0] = 0.0
			input[1] = 0.0
			input[3] = 0.0
			input[5] = true
			if knots() < 2.0:
				break
	print("JET   stopped %.0f m after touching down at %.0f kt, %.1f s (real: about 800 m); on its wheels: %s, bank %.1f, hardest %.1f g" % [at.distance_to(jet.global_position), speed, time - touched, d.grounded, bank(), most_g])


# ---- The parts that break it

# Something solid to fly into.
func stand(shape: Shape3D, at: Vector3, called: String) -> void:
	var body := StaticBody3D.new()
	body.name = called
	var holder := CollisionShape3D.new()
	holder.shape = shape
	body.add_child(holder)
	body.position = at
	root.add_child(body)
	things.append(body)


func pole(x: float, z: float) -> void:
	var shape := CylinderShape3D.new()
	shape.radius = 0.15
	shape.height = 14.0
	stand(shape, Vector3(x, 7.0, z), "Concrete pole")


# In the air with its origin `height` m up, going at `speed` knots down a path `dive` degrees
# below level and sinking `sink` m/s on top of that, its nose `pitch` degrees above the path.
func send(height: float, speed: float, dive := 0.0, pitch := 0.0, sink := 0.0, lever := 0.0, wheels := false) -> void:
	spawn(Vector3(0, 1.8, 0))
	await wait(0.1)
	var pose := Transform3D(Basis(Vector3.RIGHT, deg_to_rad(pitch - dive)), Vector3(0, height, 0))
	jet.global_transform = pose
	PhysicsServer3D.body_set_state(jet.get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM, pose)
	jet.linear_velocity = Vector3(0, -sin(deg_to_rad(dive)) * speed * KT - sink, -cos(deg_to_rad(dive)) * speed * KT)
	jet.angular_velocity = Vector3.ZERO
	Damage.forget(d.wreck) # (put there, not flown there: this change of speed is not a crash)
	d.turning = 1.0
	d.power = clampf(lever / Jet.DETENT, 0.0, 1.0)
	d.burn = clampf((lever - Jet.DETENT) / (1.0 - Jet.DETENT), 0.0, 1.0)
	d.lever = lever
	d.gear = 1.0 if wheels else 0.0
	d.handle = d.gear
	d.fresh = true
	input[3] = lever
	input[4] = 1 if wheels else 0
	out = false
	told = "nothing"
	d.hardest.fill(0.0)
	most_g = 1.0
	least_g = 1.0


# Waits until it lies still, `longest` seconds at most.
func settle(longest := 60.0) -> float:
	var time := 0.0
	var calm := 0
	while time < longest and calm < 30:
		await physics_frame
		time += 1.0 / 60.0
		calm = calm + 1 if jet.linear_velocity.length() < 0.3 and jet.angular_velocity.length() < 0.3 else 0
	return time


func left() -> String:
	return "%s; the pilot is %s" % [Damage.describe(d.wreck), "knocked out" if out else "all right"]


# Landings that are too hard. (A land-based fighter's legs are built to take 10 feet a
# second, 3 m/s, at landing weight.)
func test_legs() -> void:
	for sink: float in [1.0, 2.0, 3.0, 3.7, 4.5, 6.0, 9.0, 14.0]:
		await send(1.95, 140.0, 0.0, 8.0, sink, 0.0, true)
		await wait(1.5)
		input[5] = true
		await settle()
		print("JET   landing at 140 kt sinking %.1f m/s: heaviest leg loads %.0f %.0f %.0f N, %.1f g; broken: %s" % [sink, d.hardest[0], d.hardest[1], d.hardest[2], most_g, left()])
		scrap()


# What it should shrug off.
func test_scrape() -> void:
	await send(1.95, 150.0, 0.0, 6.0, 1.5)
	var took := await settle(120.0)
	print("JET   landing at 150 kt with its wheels up, sinking 1.5 m/s: slid %.0f m in %.0f s, %.1f g; broken: %s" % [-jet.global_position.z, took, most_g, left()])
	scrap()
	spawn(Vector3(0, 0, 0))
	await wait(3.0)
	pole(4.3, jet.global_position.z - 8.0)
	jet.linear_velocity = Vector3(0, 0, -15.0 * KT)
	var first := heading()
	await wait(2.5)
	input[5] = true
	await settle()
	print("JET   rolling at 15 kt, the right wing tip into a pole: swung round %.0f degrees; broken: %s" % [wrapf(heading() - first, -180.0, 180.0), left()])
	scrap()
	# A wing tip dragged along the runway in a low pass.
	await send(1.62, 250.0, 0.0, 3.0, 0.0, 0.6)
	var pose := Transform3D(Basis(Vector3.FORWARD, deg_to_rad(20.0)) * Basis(Vector3.RIGHT, deg_to_rad(3.0)), Vector3(0, 1.62, 0))
	jet.global_transform = pose
	PhysicsServer3D.body_set_state(jet.get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM, pose)
	Damage.forget(d.wreck)
	var scraped := 0
	for i in 240:
		await physics_frame
		if PhysicsServer3D.body_get_direct_state(jet.get_rid()).get_contact_count() > 0:
			scraped += 1
		hold_path(2.0, 0.0)
	print("JET   a low pass at 250 kt with the right wing tip on the runway (for %.2f s, %.0f m of it); 4 s later: bank %+.0f, %.0f kt, %.0f m up; broken: %s" % [scraped / 60.0, scraped / 60.0 * 250.0 * KT, bank(), knots(), jet.global_position.y, left()])


# A wing into a concrete pole.
func test_pole() -> void:
	# [knots, how far right of the jet's middle the pole stands (m), what that is]
	for run: Array in [[150.0, 4.0, "outer right wing"], [150.0, 2.2, "inner right wing"], [400.0, 4.0, "outer right wing"]]:
		await send(8.0, run[0], 0.0, 6.0 if run[0] < 200.0 else 1.5, 0.0, 0.6)
		pole(run[1], -60.0)
		for i in 180:
			await physics_frame
			if aboard:
				hold_path(0.0, 0.0)
		print("JET   flying at %.0f kt, the %s into a pole. 3 s later, with the pilot holding against it: bank %+.0f, %.0f kt, %.1f m up" % [run[0], run[2], bank(), knots(), jet.global_position.y])
		input = [0.0, 0.0, 0.0, 0.0, 0, true]
		await settle(90.0)
		print("JET     at rest %.0f m further on; broken: %s" % [-jet.global_position.z - 60.0, left()])
		scrap()


# Nose-first into the ground.
func test_dive() -> void:
	# [knots, degrees below level]
	for run: Array in [[140.0, 6.0], [150.0, 30.0], [300.0, 30.0], [600.0, 45.0]]:
		var into: float = run[0] * KT * sin(deg_to_rad(run[1]))
		await send(7.0 + into * 0.3, run[0], run[1])
		await settle(90.0)
		print("JET   into the ground at %.0f kt, %.0f degrees nose down (%.0f m/s straight down); broken: %s" % [run[0], run[1], into, left()])
		scrap()


# Into the side of a building.
func test_wall() -> void:
	var wall := BoxShape3D.new()
	wall.size = Vector3(120.0, 60.0, 30.0)
	spawn(Vector3(0, 0, 0))
	await wait(3.0)
	stand(wall, Vector3(0.0, 30.0, jet.global_position.z - 40.0), "Concrete building")
	jet.linear_velocity = Vector3(0, 0, -40.0 * KT)
	await wait(1.0)
	input[5] = true
	await settle()
	print("JET   rolling at 40 kt into a building: broken: %s" % left())
	scrap()
	for speed: float in [200.0, 450.0]:
		await send(25.0, speed, 0.0, 4.0 if speed < 300.0 else 1.5, 0.0, 0.6)
		stand(wall, Vector3(0.0, 30.0, -120.0), "Concrete building")
		await settle(40.0)
		print("JET   flying at %.0f kt into a building: broken: %s" % [speed, left()])
		scrap()


# What it flies like with a part gone.
func test_torn() -> void:
	# [the part, in words, knots]
	for run: Array in [[2, "the outer half of the right wing", 400.0], [3, "the whole right wing", 400.0], [3, "the whole right wing", 220.0], [4, "the left tailplane", 400.0], [6, "the fin", 400.0]]:
		await airborne(3000.0, float(run[2]) * KT, 0.7 if run[2] > 300.0 else 0.45)
		for i in 180:
			await physics_frame
			hold_height(3000.0)
		var speed := knots()
		Damage.tear(d.wreck, run[0], jet.linear_velocity, jet.angular_velocity)
		var said := "JET   %s comes off at %.0f kt and the pilot tries to hold it level. Bank and height after each second:" % [run[1], speed]
		for second in 8:
			for i in 60:
				await physics_frame
				hold_height(3000.0)
			said += " %+.0f/%.0f" % [bank(), jet.global_position.y]
		print(said)
		print("JET     then: %.0f kt, falling %.1f m/s, stick %+.2f to the side and %+.2f back, weighs %.0f kg" % [knots(), -jet.linear_velocity.y, d.roll, d.stick, jet.mass])
		scrap()
