extends SceneTree

## Flies the aeroplane with a pretend pilot over a flat runway of its own and prints what
## happened, next to what a real Cessna 172 does. Run headless and as fast as it will go:
##   --headless --fixed-fps 60 --script res://tools/test_plane.gd
## After "--" give the parts to run: ground, takeoff, climb, cruise, stall, glide, roll,
## turn, spin, landing, hands, and the ones that break it: legs, pole, dive, belly, torn.
## Nothing given runs them all. The word "loads" also prints the heaviest load each leg had.
## The pilot only ever does what a player can: the six things plane.gd's fly() is given.
## A line starting "!!" says what broke. In the parts that only fly there must be none.

const Aircraft := preload("res://scripts/vehicles/aircraft/plane.gd")
const Damage := preload("res://scripts/vehicles/aircraft/plane_damage.gd")
const KT := 0.514444
const PARTS := ["ground", "takeoff", "short", "climb", "cruise", "stall", "glide", "roll", "turn", "keys", "spin", "landing", "hands", "legs", "pole", "dive", "belly", "torn"]

var prop: Node3D
var plane: RigidBody3D
var d: Aircraft.Flight
var input := [0.0, 0.0, 0.0, 0.0, 0, false]
var aboard := true
var worst_g := 1.0
var was := Vector3.ZERO
var aim := NAN # where the pilot is holding the nose to keep a speed
var loose := [] # the parts that have come off, each a prop of its own
var things := [] # what a test has stood in the way
var loads := false
var out := false # the pilot has been knocked out
var told := "nothing" # what was broken when that was last printed
var tip := 9.0 # the least the propeller's tip has had under it, m


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	var ground := StaticBody3D.new()
	ground.name = "Asphalt runway"
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(60000, 2, 60000)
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
		print("PLANE ==== ", part)
		await call("test_" + part)
		scrap()
	quit()


# ---- Helpers

func _tick() -> void:
	if prop == null:
		return
	Aircraft.fly(prop, input, not aboard, 1.0 / 60.0)
	broken()
	var along := plane.global_basis.orthonormalized().z
	tip = minf(tip, plane.to_global(Aircraft._hub).y - Aircraft._radius * sqrt(1.0 - along.y * along.y))
	Aircraft.animate(prop, 1.0 / 60.0)
	var now := plane.linear_velocity
	worst_g = maxf(worst_g, absf(((now - was) * 60.0 + Vector3(0, 9.8, 0)).dot(plane.global_basis.y)) / 9.8)
	was = now


func spawn(at := Vector3.ZERO) -> void:
	prop = Node3D.new()
	prop.set_meta("kind", "plane")
	root.add_child(prop)
	var bodies := Aircraft.build(prop, Transform3D(Basis.IDENTITY, at), true)
	prop.set_meta("bodies", bodies)
	plane = bodies[0]
	d = prop.get_meta("flight")
	Damage.arm(d.wreck) # (in the game nothing breaks in an aeroplane's first three seconds)
	input = [0.0, 0.0, 0.0, 0.0, 0, false]
	aboard = true


func scrap() -> void:
	if prop:
		if loads:
			print("PLANE   (heaviest leg loads: %.0f %.0f %.0f N; the propeller's tip came within %.3f m of the ground)" % [d.hardest[0], d.hardest[1], d.hardest[2], tip])
		tip = 9.0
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
				body.add_collision_exception_with(plane)
				Damage.add_kin(d.wreck, body)
				if float(event[5]) > 0.0:
					Damage.light(part.get_meta("wreck"), event[5])
				loose.append(part)
				print("PLANE   !! %s comes off%s" % [event[1], " with %.0f kg of fuel burning on it" % event[5] if float(event[5]) > 0.0 else ""])
			"fireball":
				var kg: float = event[2]
				print("PLANE   !! fireball: %.0f kg of fuel, %.0f m wide for %.1f s" % [kg, 5.8 * pow(kg, 1.0 / 3.0), 0.45 * pow(kg, 1.0 / 3.0)])
			"out":
				print("PLANE   !! the pilot is knocked out")
				out = true
				aboard = false # (the game drops them beside the wreck as a ragdoll)
			"glass":
				print("PLANE   !! the windows break")
	if Damage.describe(d.wreck) != told:
		told = Damage.describe(d.wreck)
		print("PLANE   !! now: ", told)


func wait(seconds: float) -> void:
	for i in int(round(seconds * 60.0)):
		await physics_frame


# Puts the aeroplane in the air, flying north (-z) at `knots`, engine running.
func airborne(height: float, knots: float, lever := 0.6, pitch := 2.0) -> void:
	spawn(Vector3(0, 1.4, 0))
	await wait(0.1)
	var pose := Transform3D(Basis(Vector3.RIGHT, deg_to_rad(pitch)), Vector3(0, height, 0))
	plane.global_transform = pose
	PhysicsServer3D.body_set_state(plane.get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM, pose)
	plane.linear_velocity = Vector3(0, 0, -knots * KT)
	plane.angular_velocity = Vector3.ZERO
	d.running = true
	d.spin = 230.0
	d.lever = lever
	input[3] = lever
	was = plane.linear_velocity
	worst_g = 1.0
	aim = NAN


func knots() -> float:
	return d.airspeed / KT


func nose_up() -> float: # degrees the aeroplane's own axis points above the horizon
	return rad_to_deg(asin(clampf((plane.global_basis * -Aircraft.AFT).y, -1.0, 1.0)))


func bank() -> float: # degrees, right wing down
	return rad_to_deg(atan2(-plane.global_basis.x.y, plane.global_basis.y.y))


func heading() -> float: # degrees, clockwise from north (-z)
	var ahead := -plane.global_basis.z
	return rad_to_deg(atan2(ahead.x, -ahead.z))


func attack() -> float: # degrees the air comes from below the aeroplane's own axis
	var air := -(plane.linear_velocity * plane.global_basis.orthonormalized())
	return rad_to_deg(atan2(air.dot(Aircraft.ABOVE), air.dot(Aircraft.AFT)))


func slide() -> float: # degrees the air comes from the right
	var air := -(plane.linear_velocity * plane.global_basis.orthonormalized())
	return rad_to_deg(asin(clampf(-air.x / maxf(air.length(), 0.1), -1.0, 1.0)))


# The pilot holds the nose `degrees` above the horizon and the wings at `lean`.
func hold_attitude(degrees: float, lean := 0.0) -> void:
	var turning := plane.angular_velocity * plane.global_basis.orthonormalized()
	input[0] = clampf((degrees - nose_up()) * 0.12 - turning.x * 0.5, -1.0, 1.0)
	input[1] = clampf((lean - bank()) * 0.05 - (-turning.z) * 0.25, -1.0, 1.0)


# The pilot flies at `speed` knots by raising and lowering the nose, a little at a time.
func hold_speed(speed: float, lean := 0.0) -> void:
	if is_nan(aim):
		aim = nose_up()
	aim = clampf(aim + (knots() - speed) * 0.25 / 60.0, -15.0, 20.0)
	hold_attitude(clampf(aim + (knots() - speed) * 0.4, -15.0, 20.0), lean)


# The pilot holds `height` metres with the nose.
func hold_height(height: float, lean := 0.0) -> void:
	var climb := plane.linear_velocity.y
	var path := clampf((height - plane.global_position.y) * 0.15, -4.0, 4.0) # the climb to ask for, m/s
	hold_attitude(clampf(nose_up() + (path - climb) * 1.2, -12.0, 18.0), lean)


func report(what: String) -> void:
	print("PLANE   %s: %.0f kt, height %.0f m, climb %+.1f m/s, nose %+.1f, bank %+.1f, heading %.0f, angle of attack %.1f, slip %+.1f, %d rpm, yoke %+.2f trim %+.2f roll %+.2f pedal %+.2f, flap %.0f, stall %.2f" % [what, knots(),
			plane.global_position.y, plane.linear_velocity.y, nose_up(), bank(), heading(), attack(), slide(), d.spin / Aircraft.RPM, d.stick, d.trim, d.roll, d.pedal, d.flap, d.stall])


# ---- Parts

func test_ground() -> void:
	spawn(Vector3(0, 0, 0))
	aboard = false
	await wait(4.0)
	print("PLANE   parked: origin %.3f m up, nose %+.2f deg, legs squashed %.3f %.3f %.3f m, loads %.0f %.0f %.0f N, asleep %s, weighs %.0f kg" % [plane.global_position.y, nose_up(), d.squash[0], d.squash[1], d.squash[2],
			d.load[0], d.load[1], d.load[2], str(plane.sleeping), plane.mass])
	aboard = true
	var started := -1.0
	for i in 600:
		await physics_frame
		if d.running and started < 0.0:
			started = i / 60.0
	print("PLANE   pilot in: engine fired after %.1f s, idles at %d rpm, pull %.0f N; after 10 s it has crept %.1f m and rolls at %.1f kt (weighs %.0f kg)" % [started, d.spin / Aircraft.RPM, d.thrust, -plane.global_position.z, knots(), plane.mass])
	input[5] = true
	await wait(3.0)
	print("PLANE   brakes on at idle: %.2f kt" % knots())
	input[5] = false
	input[3] = 0.35
	await wait(12.0)
	print("PLANE   taxi at 35%% throttle for 12 s: %.1f kt, %d rpm, heading %.1f" % [knots(), d.spin / Aircraft.RPM, heading()])
	input[3] = 0.12
	await wait(4.0)
	var from := plane.global_position
	var first := heading()
	input[1] = 1.0
	await wait(6.0)
	var turned := wrapf(heading() - first, -180.0, 180.0)
	print("PLANE   steering right for 6 s at %.1f kt: turned %.0f deg, moved %.1f m, nose wheel %.1f deg, bank %+.1f" % [knots(), turned, plane.global_position.distance_to(from), rad_to_deg(d.steer), bank()])
	input[5] = true
	await wait(5.0)
	print("PLANE   right brake and right steering for 5 s: turned %.0f deg more, %.1f kt" % [wrapf(heading() - first - turned, -180.0, 180.0), knots()])
	input[1] = 0.0
	input[5] = false
	input[3] = 1.0
	while knots() < 40.0:
		await physics_frame
	input[3] = 0.0
	input[5] = true
	from = plane.global_position
	var took := 0.0
	while knots() > 0.5 and took < 30.0:
		await physics_frame
		took += 1.0 / 60.0
	print("PLANE   braking from 40 kt: stopped in %.0f m, %.1f s, nose %+.1f" % [plane.global_position.distance_to(from), took, nose_up()])
	aboard = false
	await wait(14.0)
	print("PLANE   pilot out: propeller at %d rpm, asleep %s (moving %.4f m/s, turning %.4f rad/s, legs %.3f %.3f %.3f)" % [d.spin / Aircraft.RPM, str(plane.sleeping), plane.linear_velocity.length(), plane.angular_velocity.length(), d.squash[0], d.squash[1], d.squash[2]])


func take_off(flap := 0) -> void:
	spawn(Vector3(0, 0, 0))
	await wait(3.0)
	input[4] = flap
	input[5] = true
	await wait(4.0 + flap * 3.0)
	input[5] = false
	input[3] = 1.0
	var from := plane.global_position
	var time := 0.0
	var off := -1.0
	var swing := 0.0
	var lifted_at := 0.0
	while time < 60.0:
		await physics_frame
		time += 1.0 / 60.0
		swing = maxf(swing, absf(heading()))
		# Rotate at 50 knots: a gentle pull, then hold the climbing attitude.
		if knots() > 50.0 or off >= 0.0:
			hold_attitude(8.0)
		if off < 0.0 and not d.grounded and plane.global_position.y > 1.6:
			off = time
			lifted_at = knots()
			print("PLANE   flap %d: off the ground after %.0f m and %.1f s at %.0f kt, %d rpm; the nose swung %.1f deg at most and it is %.1f m off the centre line" % [flap * 10, plane.global_position.distance_to(from), time, knots(),
					d.spin / Aircraft.RPM, swing, plane.global_position.x])
		if off >= 0.0 and plane.global_position.y > 16.5:
			print("PLANE   over 15 m (50 ft) after %.0f m and %.1f s at %.0f kt" % [Vector2(plane.global_position.x, plane.global_position.z).length(), time, knots()])
			break
	if off < 0.0:
		report("never left the ground")


func test_takeoff() -> void:
	await take_off(0)
	report("climbing out")
	scrap()
	await take_off(1)
	report("climbing out")
	print("PLANE   (book, 1089 kg: ground roll 270 m, 500 m to clear 15 m; this one weighs %.0f kg)" % plane.mass)


# The way somebody at a keyboard takes off from a short strip (the Range's grid is 150 m
# long): flaps down, full throttle, and S held from the start until it is `until` m up.
func short(flap: int, until: float, brakes: bool) -> void:
	spawn(Vector3(0, 0, 0))
	await wait(3.0)
	input[4] = flap
	input[5] = true
	await wait(2.0 + flap * 3.0)
	input[3] = 1.0
	if brakes:
		await wait(2.5)
	input[5] = false
	input[0] = 1.0
	var from := plane.global_position
	var time := 0.0
	var off := -1.0
	var five := -1.0
	var let_go := -1.0
	var steepest := 0.0
	var lowest := 999.0
	var slowest := 999.0
	var line := ""
	while time < 40.0:
		await physics_frame
		time += 1.0 / 60.0
		steepest = maxf(steepest, nose_up())
		var run := Vector2(plane.global_position.x - from.x, plane.global_position.z - from.z).length()
		if off < 0.0 and not d.grounded and plane.global_position.y > 1.6:
			off = time
			line = "off the ground after %.0f m and %.1f s at %.0f kt" % [run, time, knots()]
		if off >= 0.0 and five < 0.0 and plane.global_position.y > 1.3 + 5.0:
			five = time
			line += ", 5 m up after %.0f m" % run
		if off >= 0.0 and let_go < 0.0 and plane.global_position.y > 1.3 + until:
			let_go = time
			input[0] = 0.0
			line += ", let go of S %.0f m up after %.0f m at %.0f kt with the nose at %+.0f" % [until, run, knots(), nose_up()]
		if let_go >= 0.0:
			lowest = minf(lowest, plane.global_position.y - 1.3)
			slowest = minf(slowest, knots())
			if time > let_go + 12.0:
				break
	print("PLANE   flap %d%s: %s; nose %+.0f at the steepest; in the 12 s after: never lower than %.0f m, never slower than %.0f kt, ends %.0f m up at %.0f kt climbing %.1f m/s" % [flap * 10,
			", run up on the brakes" if brakes else "", line if line != "" else "never left the ground", steepest, lowest, slowest, plane.global_position.y - 1.3, knots(), plane.linear_velocity.y])
	scrap()
	await wait(0.2)


func test_short() -> void:
	await short(0, 3.0, false)
	await short(1, 3.0, false)
	await short(2, 3.0, false)
	await short(2, 3.0, true)
	await short(1, 10.0, false)
	await short(2, 25.0, true)


func test_climb() -> void:
	await airborne(300.0, 76.0, 1.0, 6.0)
	for speed in [65.0, 76.0, 90.0]:
		var sum := 0.0
		for i in 60 * 50:
			hold_speed(speed)
			await physics_frame
			if i >= 60 * 30:
				sum += plane.linear_velocity.y
		report("full throttle at %.0f kt: climbs %.2f m/s (%.0f ft/min)" % [speed, sum / 1200.0, sum / 1200.0 * 196.85])
	print("PLANE   (book, 1089 kg: 3.7 m/s (720 ft/min) at 76 kt)")


func test_cruise() -> void:
	await airborne(300.0, 105.0, 1.0, 0.0)
	for lever in [1.0, 0.75, 0.6]:
		input[3] = lever
		for i in 60 * 90:
			hold_height(300.0)
			await physics_frame
		report("level, throttle %.0f%%" % (lever * 100.0))
		print("PLANE     thrust %.0f N, shaft %.0f N m, %.0f hp" % [d.thrust, d.shaft, d.shaft * d.spin / 745.7])
	print("PLANE   (book: 123 kt flat out at sea level, about 2700 rpm)")


func stall(flap: int, lever: float, careful := false) -> void:
	await airborne(600.0, 70.0, lever, 3.0)
	d.careful = careful
	input[4] = flap
	for i in 60 * 12:
		hold_speed(64.0)
		await physics_frame
	# Slow down a knot a second with the nose, the way a stall is flown, and watch how much
	# the wing lifts for the air it has (its lift coefficient). The stall is where that stops
	# growing. Then hold the yoke right back for five seconds to see what it does about it.
	var top := plane.global_position.y
	var area := 0.0
	for i in Aircraft._wing_count:
		area += Aircraft._area[i]
	var asked := knots()
	var lift := 0.0
	var most := 0.0
	var at := 0.0
	var slowest := 999.0
	var steepest := 0.0
	var highest := -99.0
	var broke := false
	var time := 0.0
	var held := 0.0
	var before := plane.linear_velocity
	while time < 90.0 and held < 5.0:
		await physics_frame
		time += 1.0 / 60.0
		var now := plane.linear_velocity
		var felt := (now - before) * 60.0 + Vector3(0, 9.8, 0)
		before = now
		felt -= now.normalized() * felt.dot(now.normalized())
		var pressure := 0.5 * 1.225 * d.airspeed * d.airspeed
		lift = lerpf(lift, plane.mass * felt.dot(plane.global_basis.y) / (pressure * area), 0.05)
		slowest = minf(slowest, knots())
		highest = maxf(highest, attack())
		if not broke:
			asked -= 1.0 / 60.0
			hold_speed(asked)
			if lift > most and time > 2.0:
				most = lift
				at = knots()
			if (attack() > 11.0 and lift < most * 0.9) or attack() > 24.0 or asked < 15.0 or (careful and asked < knots() - 6.0):
				broke = true
				report("flap %d, throttle %.0f%%: %s" % [flap * 10, lever * 100.0, "as slow as the pilot will fly it" if careful else "the stall"])
		else:
			held += 1.0 / 60.0
			var turning := plane.angular_velocity * plane.global_basis.orthonormalized()
			input[0] = 1.0
			input[1] = clampf(-bank() * 0.05 + turning.z * 0.25, -1.0, 1.0)
			steepest = maxf(steepest, absf(bank()))
	print("PLANE   flap %d, throttle %.0f%%: lifts the most (%.2f of the air's pressure on the wing) at %.1f kt, which holds it level down to %.1f kt; slowest %.1f kt; with the yoke then held right back for 5 s: angle of attack up to %.1f, bank up to %.0f deg" % [
			flap * 10, lever * 100.0, most, at, sqrt(2.0 * plane.mass * 9.8 / (1.225 * area * most)) / KT, slowest, highest, steepest])
	# Recover: let go, full throttle.
	input[0] = 0.0
	input[3] = 1.0
	var low := plane.global_position.y
	for i in 60 * 8:
		hold_attitude(2.0)
		await physics_frame
		low = minf(low, plane.global_position.y)
	report("8 s after letting go and opening the throttle, %.0f m lower than before the stall" % (top - low))


func test_stall() -> void:
	await stall(0, 0.0)
	scrap()
	await stall(3, 0.0)
	scrap()
	await stall(0, 1.0)
	scrap()
	print("PLANE   and with the pilot minding the wing, as in the game:")
	await stall(0, 0.0, true)
	scrap()
	await stall(3, 0.0, true)
	print("PLANE   (book, 1089 kg: stalls at 51 kt clean and 46 kt with full flap; at this weight about 44 and 40)")


func test_glide() -> void:
	for dead in [false, true]:
		await airborne(900.0, 68.0, 0.0, 0.0)
		for speed in [55.0, 65.0, 75.0, 90.0]:
			var from := plane.global_position
			var start := Vector3.ZERO
			for i in 60 * 40:
				d.switched_on = not dead
				hold_speed(speed)
				await physics_frame
				if i == 60 * 20:
					start = plane.global_position
			var far := Vector2(plane.global_position.x - start.x, plane.global_position.z - start.z).length()
			report("%s glide at %.0f kt: %.1f to 1, sinking %.2f m/s, propeller pulls %.0f N" % ["engine idling," if not dead else "dead engine,", speed, far / maxf(start.y - plane.global_position.y, 0.01), (start.y - plane.global_position.y) / 20.0, d.thrust])
		scrap()
	print("PLANE   (book: 9 to 1 at 65 kt with the engine dead)")


func test_roll() -> void:
	for speed in [60.0, 100.0, 130.0]:
		await airborne(500.0, speed, 0.7, 2.0)
		for i in 60 * 10:
			hold_height(500.0)
			await physics_frame
		input[0] = 0.0
		input[1] = 1.0
		var fastest := 0.0
		var time := 0.0
		var to_sixty := -1.0
		var skid := 0.0
		while time < 4.0:
			await physics_frame
			time += 1.0 / 60.0
			var turning := plane.angular_velocity * plane.global_basis.orthonormalized()
			fastest = maxf(fastest, rad_to_deg(-turning.z))
			skid = maxf(skid, absf(slide()))
			if to_sixty < 0.0 and bank() > 60.0:
				to_sixty = time
				break
		print("PLANE   full right yoke at %.0f kt: rolls %.0f deg/s at most, 60 deg of bank in %.1f s, ailerons at %.0f%%, slipped %.1f deg at most (pedal %+.2f)" % [speed, fastest, to_sixty, d.roll * 100.0, skid, d.pedal])
		scrap()
	print("PLANE   (a real one: about 50 to 60 deg/s)")


func test_turn() -> void:
	await airborne(500.0, 95.0, 0.7, 2.0)
	for lean in [30.0, 45.0, -30.0]:
		var first := 0.0
		var turned := 0.0
		var skid := 0.0
		for i in 60 * 40:
			hold_height(500.0, lean)
			await physics_frame
			if i > 60 * 20:
				skid = maxf(skid, absf(slide()))
				turned += wrapf(heading() - first, -180.0, 180.0)
			first = heading()
		var rate := turned / 20.0
		report("banked %.0f: turns %.1f deg/s (a balanced turn at this speed and bank: %.1f), slip %.1f deg at most" % [lean, rate, rad_to_deg(9.8 * tan(deg_to_rad(lean)) / d.airspeed), skid])


# A turn flown from the keyboard: D for a moment, let go, then S held all the way round.
func test_keys() -> void:
	await airborne(300.0, 70.0, 1.0, 6.0)
	for i in 60 * 10:
		hold_speed(65.0)
		await physics_frame
	input[0] = 0.0
	for tap in [0.6, 0.6]:
		input[1] = 1.0
		await wait(tap)
		input[1] = 0.0
		await wait(1.0)
		var line := "PLANE   after D for %.1f s the bank, each 4 s with S held:" % tap
		input[0] = 1.0
		var low := 999.0
		for i in 8:
			for j in 240:
				await physics_frame
				low = minf(low, knots())
			line += " %+.0f" % bank()
		input[0] = 0.0
		report(line + "; never slower than %.0f kt" % low)
	input[1] = -1.0
	while bank() > 2.0:
		await physics_frame
	input[1] = 0.0
	await wait(10.0)
	report("A until level, then 10 s hands off")


func test_spin() -> void:
	await airborne(1500.0, 60.0, 0.0, 5.0)
	# Stall it, then full left pedal with the yoke right back. The pilot would ease the yoke off
	# before the wing let go and hold the wings level, so this one is told not to.
	d.careful = false
	var time := 0.0
	var turns := 0.0
	var last := heading()
	var top := plane.global_position.y
	while time < 16.0:
		await physics_frame
		time += 1.0 / 60.0
		input[0] = 1.0
		if knots() < 46.0 or time > 6.0:
			input[2] = -1.0
		turns += wrapf(heading() - last, -180.0, 180.0)
		last = heading()
	report("yoke back and full left pedal for %.0f s: turned %.0f deg, lost %.0f m" % [time, turns, top - plane.global_position.y])
	input[0] = -0.3
	input[2] = 1.0
	await wait(1.5)
	input[2] = 0.0
	d.careful = true
	var after := turns
	for i in 60 * 6:
		await physics_frame
		turns += wrapf(heading() - last, -180.0, 180.0)
		last = heading()
		hold_attitude(0.0)
	report("opposite pedal, yoke forward, then level out: %.0f deg more, %.0f m lost in all, pulled %.1f g at most" % [turns - after, top - plane.global_position.y, worst_g])


func test_landing() -> void:
	await airborne(60.0, 70.0, 0.25, 0.0)
	input[4] = 3
	var touched := -1.0
	var sink := 0.0
	var speed := 0.0
	var time := 0.0
	var bounces := 0
	var down := false
	var at := Vector3.ZERO
	while time < 150.0:
		await physics_frame
		time += 1.0 / 60.0
		var height := plane.global_position.y - 1.3
		if touched < 0.0:
			# Come down at 60 knots, then round out and hold it off just above the runway.
			if height > 5.0:
				input[3] = 0.18
				hold_speed(60.0, clampf(-heading() * 2.0 - plane.global_position.x * 0.3, -10.0, 10.0))
			else:
				input[3] = 0.0
				hold_attitude(clampf(7.0 - height * 1.6, -3.0, 7.0))
			sink = -plane.linear_velocity.y
			speed = knots()
		if d.grounded and not down:
			down = true
			bounces += 1
			if touched < 0.0:
				touched = time
				at = plane.global_position
				worst_g = 1.0
				print("PLANE   touched down at %.0f kt, sinking %.2f m/s, nose %+.1f, %.0f s after starting down" % [speed, sink, nose_up(), time])
		elif not d.grounded:
			down = false
		if touched >= 0.0:
			input[0] = 0.0
			input[1] = 0.0
			input[3] = 0.0
			input[5] = time > touched + 1.5
			if knots() < 1.0:
				break
	print("PLANE   stopped %.0f m after touching down, %.1f g at the worst, off the ground again %d times, %.1f m off the centre line, heading %.1f" % [plane.global_position.distance_to(at), worst_g, bounces - 1, plane.global_position.x, heading()])
	print("PLANE   (book, 1089 kg: lands in 165 m after touching down)")


# Trimmed and let go of: does it stay the right way up by itself?
func test_hands() -> void:
	for lever in [1.0, 0.3, 0.75]:
		await airborne(600.0, 95.0, lever, 2.0)
		for i in 60 * 40:
			if lever > 0.5:
				hold_height(600.0)
			else:
				hold_speed(80.0)
			await physics_frame
		input[0] = 0.0
		input[1] = 0.0
		report("throttle %.0f%%, let go" % (lever * 100.0))
		var low := 999.0
		var high := 0.0
		var line := ""
		for i in 60 * 120:
			await physics_frame
			low = minf(low, knots())
			high = maxf(high, knots())
			if i % (60 * 20) == 60 * 20 - 1:
				line += " %+.0f" % bank()
		print("PLANE   hands off for two minutes: between %.0f and %.0f kt, bank each 20 s:%s" % [low, high, line])
		if lever != 0.75:
			scrap()
	for i in 60 * 30:
		hold_height(plane.global_position.y)
		await physics_frame
	input[1] = 0.0
	# A pull on the yoke, then let go: the nose should nod up and down slowly and settle.
	input[0] = 1.0
	await wait(1.0)
	input[0] = 0.0
	var nods := "PLANE   after a one second pull, the nose each 3 s:"
	for i in 14:
		await wait(3.0)
		nods += " %+.1f" % nose_up()
	print(nods)
	for i in 60 * 20:
		hold_height(plane.global_position.y)
		await physics_frame
	input[0] = 0.0
	input[1] = 0.0
	input[2] = 1.0
	await wait(1.0)
	input[2] = 0.0
	nods = "PLANE   after a one second kick of right pedal, the slip each 0.5 s:"
	for i in 12:
		await wait(0.5)
		nods += " %+.1f" % slide()
	print(nods)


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
func send(height: float, speed: float, dive := 0.0, pitch := 0.0, sink := 0.0, lever := 0.0) -> void:
	await airborne(height, speed, lever, pitch - dive)
	plane.linear_velocity = Vector3(0, -sin(deg_to_rad(dive)) * speed * KT - sink, -cos(deg_to_rad(dive)) * speed * KT)
	was = plane.linear_velocity
	Damage.forget(d.wreck) # (put there, not flown there: this change of speed is not a crash)
	worst_g = 1.0
	out = false
	told = "nothing"
	d.hardest.fill(0.0)


# Waits until it lies still, `longest` seconds at most.
func settle(longest := 25.0) -> float:
	var time := 0.0
	var calm := 0
	while time < longest and calm < 30:
		await physics_frame
		time += 1.0 / 60.0
		calm = calm + 1 if plane.linear_velocity.length() < 0.3 and plane.angular_velocity.length() < 0.3 else 0
	return time


func left() -> String:
	return "%s; the pilot is %s" % [Damage.describe(d.wreck), "knocked out" if out else "all right"]


# Landings that are too hard. (It is certified to land sinking 2.6 m/s at its full weight,
# and its legs must hold at 1.2 times that: 14 CFR 23.473 and 23.723.)
func test_legs() -> void:
	for sink: float in [1.0, 2.0, 2.6, 3.1, 3.6, 4.5, 6.0, 9.0]:
		await send(1.42, 55.0, 0.0, 3.0, sink)
		d.flap = 30.0
		input[4] = 3
		await wait(1.0)
		input[5] = true
		await settle()
		print("PLANE   landing at 55 kt sinking %.1f m/s: heaviest leg loads %.0f %.0f %.0f N, %.1f g; broken: %s" % [sink, d.hardest[0], d.hardest[1], d.hardest[2], worst_g, left()])
		scrap()


# A wing into a concrete pole.
func test_pole() -> void:
	spawn(Vector3(0, 0, 0))
	await wait(3.0)
	pole(5.2, plane.global_position.z - 6.0)
	plane.linear_velocity = Vector3(0, 0, -10.0 * KT)
	var first := heading()
	await wait(2.0)
	input[5] = true
	await settle()
	print("PLANE   rolling at 10 kt, the right wing tip into a pole: swung round %.0f degrees; broken: %s" % [wrapf(heading() - first, -180.0, 180.0), left()])
	scrap()
	# [knots, how far right of the aeroplane's middle the pole stands (m), what that is]
	for run: Array in [[60.0, 4.9, "outer right wing"], [60.0, 1.8, "right wing inside the strut"], [100.0, 4.9, "outer right wing"]]:
		await send(6.0, run[0], 0.0, 3.0, 0.0, 0.6)
		pole(run[1], -24.0)
		for i in 150:
			await physics_frame
			if aboard:
				hold_attitude(3.0)
		print("PLANE   flying at %.0f kt, the %s into a pole. 2.5 s later, with the pilot holding against it: bank %+.0f, %.0f kt, %.1f m up" % [run[0], run[2], bank(), knots(), plane.global_position.y])
		input = [0.0, 0.0, 0.0, 0.0, 0, true]
		await settle()
		print("PLANE     at rest %.0f m further on; broken: %s" % [-plane.global_position.z - 24.0, left()])
		scrap()


# Nose-first into the ground.
func test_dive() -> void:
	# [knots, degrees below level]
	for run: Array in [[45.0, 10.0], [45.0, 40.0], [70.0, 40.0], [100.0, 40.0], [140.0, 60.0]]:
		var into: float = run[0] * KT * sin(deg_to_rad(run[1]))
		await send(5.0 + into * 0.3, run[0], run[1])
		await settle()
		print("PLANE   into the ground at %.0f kt, %.0f degrees nose down (%.0f m/s straight down); broken: %s" % [run[0], run[1], into, left()])
		scrap()


# With no legs to land on.
func test_belly() -> void:
	await send(1.6, 55.0, 0.0, 3.0, 1.0)
	d.flap = 30.0
	input[4] = 3
	for leg in 3:
		Damage.fold(d.wreck, leg, plane.global_position)
	var took := await settle(40.0)
	print("PLANE   landing at 55 kt on its belly (all three legs folded): slid %.0f m in %.1f s, %.1f g; broken: %s" % [-plane.global_position.z, took, worst_g, left()])


# What it flies like with a part gone.
func test_torn() -> void:
	for run: Array in [[2, "the right wing outside the strut"], [3, "the whole right wing"], [4, "the left half of the tailplane"], [6, "the fin"]]:
		await airborne(600.0, 95.0, 0.7)
		for i in 180:
			await physics_frame
			hold_height(600.0)
		var speed := knots()
		Damage.tear(d.wreck, run[0], plane.linear_velocity, plane.angular_velocity)
		var said := "PLANE   %s comes off at %.0f kt and the pilot tries to hold it level. Bank and height after each second:" % [run[1], speed]
		for second in 8:
			for i in 60:
				await physics_frame
				hold_height(600.0)
			said += " %+.0f/%.0f" % [bank(), plane.global_position.y]
		print(said)
		print("PLANE     then: %.0f kt, falling %.1f m/s, yoke %+.2f to the side and %+.2f back, weighs %.0f kg" % [knots(), -plane.linear_velocity.y, d.roll, d.stick, plane.mass])
		scrap()
