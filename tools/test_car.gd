extends SceneTree

## Drives and crashes each car on the Range's test grid with a pretend driver and prints
## what happened. Run headless: --headless --script res://tools/test_car.gd
## After "--" give a car ("car", "drift_car") and/or parts to run: drive, low, handling,
## slides, keys, crash, drops, cars. Nothing given runs everything for both cars.
## The pretend driver's keys go through the "Limit steering at speed" filter, as a player's
## do unless they switch it off; add the word "raw" to drive with it off.
## "handling" and "slides" hold keys down and print what the car makes of it, and "keys"
## drives the way a player has to: flat out in a straight line, then a slide held with
## opposite lock and the throttle.

const Car := preload("res://scripts/vehicles/cars/car.gd")
const Structure := preload("res://scripts/vehicles/cars/car_structure.gd")
const Surfaces := preload("res://scripts/world/surfaces.gd")
const START := Vector3(85, 0.05, -10) # on the grid (x 75..225, z -75..75), with open ground to the east
# The grid is clear between z -24 and 26 all the way across, and to z 52 east of x 110.
const EAST := -PI / 2.0
var broken := "oooo"
var pad: StaticBody3D
const PAD := Vector3(0.0, 400.0, 0.0)
const PARTS := ["drive", "low", "handling", "slides", "keys", "crash", "drops", "cars"]

var game: Node
var props: Node
var kind := ""
var car := ""
var prop: Node3D
var chassis: RigidBody3D
var drive: Car.Drive
var lowest_upright := 1.0
var wall: StaticBody3D
var heard := {} # what the car has told the other players, by kind of event
var tapped := 0
var limit := true # the driver's "Limit steering at speed" setting


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	game = load("res://main.tscn").instantiate()
	root.add_child(game)
	game._start_offline_test_game()
	while not game.pause_menu.in_game:
		await process_frame
	props = game.props
	var asked := OS.get_cmdline_user_args()
	var parts := []
	var kinds := []
	for word in asked:
		if word in PARTS:
			parts.append(word)
		elif Car.SPECS.has(word):
			kinds.append(word)
		elif word == "raw":
			limit = false
			print("CAR with \"Limit steering at speed\" switched off: the keys go to full lock")
	if parts.is_empty():
		parts = PARTS
	if kinds.is_empty():
		kinds = Car.SPECS.keys()
	for each: String in kinds:
		kind = each
		print("CAR ==== ", kind, " (", Car.SPECS[kind].name, ")")
		for part: String in parts:
			await call("test_" + part)
	quit()


# ---- Helpers

func spawn(at: Vector3, heading := EAST) -> void:
	props.request_spawn(kind, Transform3D(Basis(Vector3.UP, heading), at))
	prop = props.get_child(props.get_child_count() - 1)
	car = prop.name
	chassis = props.car_chassis(car)
	drive = prop.get_meta("drive")
	lowest_upright = 1.0
	broken = "oooo"
	heard = {}
	await wait(1.5)
	props._set_seat_as_host(car, 999)


func scrap() -> void:
	if prop:
		props._set_seat_as_host(car, 0)
		props._remove(prop)
		prop = null
	for other in props.get_children():
		if Car.is_wheel(other.get_meta("kind", "")):
			props._remove(other)
	await wait(0.2)


func wait(seconds: float) -> void:
	for i in int(round(seconds * 60.0)):
		await physics_frame


func hold(seconds: float, pedal: float, steer: float, handbrake := false) -> void:
	for i in int(round(seconds * 60.0)):
		props._set_drive_input(999, car, pedal, steer, handbrake, limit)
		await physics_frame
		lowest_upright = minf(lowest_upright, chassis.global_basis.y.y)
		# Anything that breaks is worth knowing about the moment it does.
		var wheels := ""
		for w in 4:
			wheels += "X" if drive.gone[w] else ("f" if drive.flat[w] else "o")
		if wheels != broken:
			broken = wheels
			if wheels != "oooo":
				print("CAR   !! at %s wheels now %s at %.0f km/h, loads %.1f %.1f %.1f %.1f of standing, rise %.3f %.3f %.3f %.3f, bend %s" % [str(chassis.global_position.snappedf(0.1)), wheels, speed() * 3.6,
						drive.load[0] / drive.standing[0], drive.load[1] / drive.standing[1], drive.load[2] / drive.standing[2], drive.load[3] / drive.standing[3],
						drive.rise[0], drive.rise[1], drive.rise[2], drive.rise[3], str(drive.bend)])


# Puts the car down somewhere, standing or already moving (wheels turning to match).
func place(at: Vector3, heading := EAST, moving := 0.0, settle := 1.0) -> void:
	var pose := Transform3D(Basis(Vector3.UP, heading), at + Vector3.UP * 0.47)
	chassis.global_transform = pose
	PhysicsServer3D.body_set_state(chassis.get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM, pose)
	chassis.linear_velocity = -pose.basis.z * moving
	chassis.angular_velocity = Vector3.ZERO
	chassis.sleeping = false
	var v := drive.values
	var box := drive.gearbox
	for i in 4:
		drive.spin[i] = moving / drive.radius[i]
		drive.wheels.wheel_angular_velocity[i] = drive.spin[i]
	drive.steering = 0.0
	drive.hand = 0.0
	drive.rack.fl = 0.0
	drive.rack.fr = 0.0
	drive.left_known = false
	box.is_shifting = false
	if moving > 0.0:
		# In the gear it would be in at this speed, clutch closed. (Shift's list of gears
		# starts with reverse and neutral.)
		var gear := 1
		while gear < v.gear_ratio.size() - 2 and moving * v.gear_ratio[gear + 1] * v.final_drive / drive.radius[2] > v.max_rpm * Car.RPM * 0.7:
			gear += 1
		box.current_gear = gear + 1
		box.current_gear_ratio = v.gear_ratio[gear + 1]
		drive.gear = gear
		drive.want_gear = gear
		drive.engine = moving * v.gear_ratio[gear + 1] * v.final_drive / drive.radius[2]
		drive.clutch = 1.0
		drive.locked = true
	else:
		box.current_gear = 1
		box.current_gear_ratio = 0.0
		drive.gear = 0
		drive.want_gear = 0
		drive.clutch = 0.0
		drive.locked = false
		drive.engine = v.idle_rpm * Car.RPM
	drive.motor.engine_angular_velocity = drive.engine
	drive.motor.engine_rpm = drive.engine / Car.RPM
	if settle > 0.0:
		await hold(settle, 0.0, 0.0)


func speed() -> float:
	return Car.forward_speed_of(chassis)


# Degrees between where the car points and where it is going (+: the tail is out to the left).
func slide() -> float:
	var going := Vector3(chassis.linear_velocity.x, 0.0, chassis.linear_velocity.z)
	var nose := Vector3(-chassis.global_basis.z.x, 0.0, -chassis.global_basis.z.z)
	return rad_to_deg(nose.signed_angle_to(going, Vector3.UP)) if going.length() > 2.0 else 0.0


func yaw_rate() -> float:
	return rad_to_deg(chassis.angular_velocity.dot(chassis.global_basis.y.normalized()))


func line(label: String) -> void:
	print("CAR %-34s %6.1f km/h %5d rpm gear %2d clutch %.2f slip F %+.2f %+.2f R %+.2f %+.2f slide %+5.1f yaw %+6.1f steer %+5.1f load %4.0f %4.0f %4.0f %4.0f upright %.2f" % [
			label, speed() * 3.6, drive.engine / Car.RPM, drive.gear, drive.clutch, drive.slip[0], drive.slip[1], drive.slip[2], drive.slip[3],
			slide(), yaw_rate(), rad_to_deg(drive.steering), drive.load[0] / 9.8, drive.load[1] / 9.8, drive.load[2] / 9.8, drive.load[3] / 9.8, chassis.global_basis.y.y])


func damage() -> String:
	var frame := drive.frame
	var deepest := 0.0
	for depth in frame.depth:
		deepest = maxf(deepest, depth)
	var front := INF
	var rear := -INF
	var low := INF
	var high := -INF
	for at in frame.now:
		front = minf(front, at.z)
		rear = maxf(rear, at.z)
		low = minf(low, at.y)
		high = maxf(high, at.y)
	var wheels := ""
	for i in 4:
		wheels += "X" if drive.gone[i] else ("f" if drive.flat[i] else "o")
	return "deepest %.2f m, body now %.2f m long and %.2f m tall, wheels %s, hubs moved %.2f %.2f %.2f %.2f, toe %+.1f %+.1f %+.1f %+.1f deg, engine %.2f%s, glass %.1f %.1f %.1f %.1f" % [
			deepest, rear - front, high - low, wheels, drive.shift[0].length(), drive.shift[1].length(), drive.shift[2].length(), drive.shift[3].length(),
			rad_to_deg(drive.toe[0]), rad_to_deg(drive.toe[1]), rad_to_deg(drive.toe[2]), rad_to_deg(drive.toe[3]),
			drive.health, " leaking" if drive.leaking else "", drive.glass_state[0], drive.glass_state[1], drive.glass_state[2], drive.glass_state[3]]


# A flat concrete square 700 m across, high above the map: room to slide about on.
func build_pad() -> void:
	if pad:
		return
	pad = StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(700.0, 2.0, 700.0)
	shape.shape = box
	pad.add_child(shape)
	game.add_child(pad)
	pad.global_position = PAD + Vector3(0.0, -1.0, 0.0)


func build_wall(at: Vector3, size: Vector3) -> void:
	if wall:
		wall.free()
	wall = StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	wall.add_child(shape)
	game.add_child(wall)
	wall.global_position = at


# ---- The parts

# Standing, pulling away, the gearbox, braking, reverse, snow, the roof.
func test_drive() -> void:
	props.request_spawn(kind, Transform3D(Basis(Vector3.UP, EAST), START))
	prop = props.get_child(props.get_child_count() - 1)
	car = prop.name
	chassis = props.car_chassis(car)
	drive = prop.get_meta("drive")
	lowest_upright = 1.0
	broken = "oooo"
	var settling := ""
	for i in 300:
		await physics_frame
		if i % 20 == 19:
			settling += " %.3f/%+.1f/%+.1f" % [chassis.global_position.y, rad_to_deg(asin(clampf(chassis.global_basis.x.y, -1.0, 1.0))), rad_to_deg(asin(clampf(-chassis.global_basis.z.y, -1.0, 1.0)))]
	print("CAR settling, every 1/3 s (height/roll/pitch):", settling)
	var heights := []
	for i in 30:
		await physics_frame
		heights.append(chassis.global_position.y)
	print("CAR parked: height %.3f..%.3f, asleep %s, engine %d rpm, moved %.3f m, wheels up %+.3f %+.3f %+.3f %+.3f, tyres squashed %.3f %.3f %.3f %.3f" % [
			heights.min(), heights.max(), chassis.sleeping, drive.engine / Car.RPM,
			Vector2(chassis.global_position.x - START.x, chassis.global_position.z - START.z).length(),
			drive.rise[0], drive.rise[1], drive.rise[2], drive.rise[3], drive.squash[0], drive.squash[1], drive.squash[2], drive.squash[3]])
	props._set_seat_as_host(car, 999)
	await hold(0.2, 0.0, 0.0)
	line("0.2 s after getting in")
	await hold(1.3, 0.0, 0.0)
	line("idling")
	print("CAR weight on the tyres: %.0f kg of %.0f" % [(drive.load[0] + drive.load[1] + drive.load[2] + drive.load[3]) / 9.8, float(drive.spec.mass)])

	# Standing start, the nose kept where it points with taps of A and D: with its rear
	# wheels spinning a car goes where it likes, and nothing but the driver stops it.
	var from := chassis.global_position
	var heading := chassis.global_basis.get_euler().y
	var time := 0.0
	var to_100 := -1.0
	var gears := "1"
	var last_gear := 1
	var best := 0.0
	var before := 0.0
	while time < 9.0 and chassis.global_position.x < 140.0:
		await hold(1.0 / 60.0, 1.0, straight(heading))
		time += 1.0 / 60.0
		best = maxf(best, (speed() - before) * 60.0)
		before = speed()
		if to_100 < 0.0 and speed() >= 27.78:
			to_100 = time
		if drive.gear != last_gear and drive.gear > 0:
			last_gear = drive.gear
			gears += " >%d at %.1fs" % [drive.gear, time]
		if absf(fmod(time + 0.004, 0.5)) < 0.009:
			line("full throttle %.1f s" % time)
	print("CAR standing start: 0-100 km/h in %.2f s, %.1f km/h after %.1f s and %.0f m, best %.1f m/s2, gears %s, off line by %.2f m" % [
			to_100, speed() * 3.6, time, chassis.global_position.distance_to(from), best, gears, chassis.global_position.z - from.z])

	# Braking from speed with S.
	var stop_from := chassis.global_position
	var stop_speed := speed()
	time = 0.0
	while speed() > 0.3 and time < 8.0:
		await hold(1.0 / 60.0, -1.0, 0.0)
		time += 1.0 / 60.0
		if absf(fmod(time + 0.004, 0.5)) < 0.009:
			line("braking %.1f s, skid %.2f" % [time, drive.skid])
	print("CAR braking from %.0f km/h: %.1f m in %.2f s (%.1f m/s2), now gear %d" % [stop_speed * 3.6,
			chassis.global_position.distance_to(stop_from), time, stop_speed / maxf(time, 0.01), drive.gear])
	await hold(2.0, -1.0, 0.0)
	line("2 s of reverse")
	await hold(1.5, 0.0, 0.0)
	line("1.5 s after letting go")

	# Top speed and coasting: set going at 150 km/h, let go.
	await place(Vector3(80, 0.05, -10), EAST, 41.7, 0.0)
	await hold(2.0, 0.0, 0.0)
	line("coasting 2 s from 150 km/h")

	# The same start on the snow (or grass) beside the grid.
	await place(Vector3(40, game.world.height_at(40, -30) + 0.1, -30), PI)
	var under: int = drive.surface
	from = chassis.global_position
	await hold(3.0, 1.0, 0.0)
	line("3 s full throttle on " + Surfaces.TYPES[drive.surface].name)
	print("CAR on %s (stood on %s): %.1f km/h and %.0f m after 3 s" % [Surfaces.TYPES[drive.surface].name, Surfaces.TYPES[under].name,
			speed() * 3.6, chassis.global_position.distance_to(from)])

	# On its roof: it should right itself.
	await place(START)
	chassis.global_transform = Transform3D(Basis(Vector3.FORWARD, PI), chassis.global_position + Vector3.UP * 1.5)
	await hold(5.0, 0.0, 0.0)
	print("CAR 5 s after being flipped: upright %.2f. Lowest while driving %.2f. %s" % [chassis.global_basis.y.y, lowest_upright, damage()])
	props._set_seat_as_host(car, 0)
	await wait(2.0)
	print("CAR left alone for 2 s: engine %d rpm, speed %.2f m/s" % [drive.engine / Car.RPM, chassis.linear_velocity.length()])
	await scrap()


# The key that keeps the nose on a heading: A or D while it is off by a degree, counting
# where it will be in a quarter of a second.
func straight(heading: float) -> float:
	var error := rad_to_deg(angle_difference(heading, chassis.global_basis.get_euler().y)) + 0.25 * yaw_rate()
	return 0.0 if absf(error) < 1.0 else signf(error)


# Keeps a speed and a steering angle the way a player has to, in taps: W six times a second,
# down for longer the slower the car is, and D while the front wheels are short of so many
# degrees to the right. (Quicker fingers than anybody has: it is for measuring the car.)
func tap(seconds: float, target: float, wheels: float) -> void:
	for i in int(round(seconds * 60.0)):
		tapped += 1
		var down := clampf((target - speed()) * 0.5 + 0.3, 0.0, 1.0) # the share of the time W is down
		if absf(slide()) > 8.0:
			down = 0.0 # the tail is coming round: any driver lifts
		await hold(1.0 / 60.0, 1.0 if float(tapped % 10) < down * 10.0 else 0.0, 1.0 if -rad_to_deg(drive.steering) < wheels else 0.0)


# How steadily the wheels roll when the car is slow: coasting with no keys at a few speeds.
# A tyre that only rolls should have next to no slip.
func test_low() -> void:
	await spawn(START)
	for target: float in [1.5, 3.0, 6.0, 10.0, 15.0, 22.0, 30.0]:
		await place(Vector3(80, 0.05, -22), EAST, target, 0.5)
		var worst := 0.0
		var mean := 0.0
		var before := speed()
		var shake := 0.0
		for i in 60:
			var was := chassis.linear_velocity
			await hold(1.0 / 60.0, 0.0, 0.0)
			shake = maxf(shake, (chassis.linear_velocity - was).length() * 60.0)
			for w in 4:
				worst = maxf(worst, drive.slip[w])
				mean += drive.slip[w] / 240.0
		print("CAR coasting at %.0f km/h: slip (1 is all of a tyre's grip) %.2f on average and %.2f at most, lost %.1f km/h in 1 s, body shaken by at most %.1f m/s2, skid %.2f" % [
				target * 3.6, mean, worst, (before - speed()) * 3.6, shake, drive.skid])
	await scrap()


# Steady cornering at a few speeds with D tapped and with D held down (as far as the
# steering limit lets the wheels go; with it off, full lock), lane changes, and braking in
# a corner with no anti-lock.
func test_handling() -> void:
	await spawn(START)
	for corner: Array in [[11.0, 14.0], [11.0, 90.0], [19.0, 7.0], [19.0, 90.0], [28.0, 3.5]]:
		var target: float = corner[0]
		await place(Vector3(80, 0.05, -22), EAST, target, 0.3)
		await tap(3.5 if target < 25.0 else 2.3, target, corner[1])
		var turn := 0.0
		var angle := 0.0
		var wheel := 0.0
		for i in 60:
			await tap(1.0 / 60.0, target, corner[1])
			turn += yaw_rate() / 60.0
			angle += slide() / 60.0
			wheel += rad_to_deg(drive.steering) / 60.0
		var pace := chassis.linear_velocity.length()
		print("CAR steady corner at %.0f km/h, %s: %.2f g, circle of %.0f m, nose %+.1f deg from its path, wheels turned %+.1f deg, roll %.1f deg, skid %.2f" % [
				pace * 3.6, "D held down" if corner[1] > 60.0 else "D tapped", pace * deg_to_rad(absf(turn)) / 9.8, pace / maxf(deg_to_rad(absf(turn)), 0.001), angle, wheel,
				rad_to_deg(asin(clampf(chassis.global_basis.x.y, -1.0, 1.0))), drive.skid])

	# Lane changes at 100 km/h: right, left, let go. First in taps, then with the keys held
	# far too long for that speed.
	for taps: Array in [["taps of 0.15 s", 0.15, 0.3, 0.15], ["keys held 0.45 s and 0.75 s", 0.45, 0.75, 0.4]]:
		await place(Vector3(80, 0.05, 0), EAST, 27.8, 0.3)
		var widest := 0.0
		var from_z := chassis.global_position.z
		for step: Array in [[taps[1], 1.0], [taps[2], -1.0], [taps[3], 1.0], [2.0, 0.0]]:
			for i in int(float(step[0]) * 60.0):
				await hold(1.0 / 60.0, 0.3, step[1])
				widest = maxf(widest, absf(slide()))
		print("CAR lane change at 100 km/h, %s: moved %.1f m sideways, slid at most %.0f deg, 2 s after letting go: slide %+.1f deg, turning %+.1f deg/s, %.0f km/h" % [
				taps[0], chassis.global_position.z - from_z, widest, slide(), yaw_rate(), speed() * 3.6])

	# Letting go of the key in a corner: the wheel runs back to the middle at its own speed.
	await place(Vector3(80, 0.05, -22), EAST, 19.0, 0.3)
	await tap(2.0, 19.0, 7.0)
	var turned := rad_to_deg(drive.steering)
	await tap(0.5, 19.0, 0.0)
	print("CAR letting go of D at 70 km/h: wheels from %+.1f deg to %+.1f deg in 0.5 s, turning %+.1f deg/s" % [turned, rad_to_deg(drive.steering), yaw_rate()])

	# Braking in a corner with the pedal on the floor: nothing stops the wheels locking.
	var widest := 0.0
	await place(Vector3(80, 0.05, -22), EAST, 25.0, 0.3)
	await tap(1.5, 25.0, 3.5)
	var time := 0.0
	while speed() > 1.0 and time < 6.0:
		await hold(1.0 / 60.0, -1.0, 1.0)
		time += 1.0 / 60.0
		widest = maxf(widest, absf(slide()))
	print("CAR braking in a corner from 90 km/h: stopped in %.2f s, slid at most %.0f deg, upright %.2f" % [time, widest, chassis.global_basis.y.y])
	await scrap()


# Getting the tail out with the handbrake, by lifting off, and with power, keys held down.
# Nothing catches a slide but the driver, so most of these end in a spin: that is the point.
func test_slides() -> void:
	await spawn(START)
	build_pad()

	# Power: a second-gear corner, then flat out with D held.
	await place(PAD, EAST, 14.0, 0.3)
	await tap(1.5, 14.0, 12.0)
	line("corner before the power")
	print("CAR flat out with D held, slide/steer every 1/3 s:%s deg" % await slide_trace(5.0, 1.0, 1.0))
	line("  after 5 s")
	print("CAR then D let go, throttle kept:%s deg" % await slide_trace(3.0, 1.0, 0.0))
	print("CAR then everything let go:%s deg; turning %+.1f deg/s at %.0f km/h" % [await slide_trace(2.0, 0.0, 0.0), yaw_rate(), speed() * 3.6])

	# Changing sides: D with power, then A with power.
	await place(PAD, EAST, 14.0, 0.3)
	await tap(1.5, 14.0, 12.0)
	await hold(2.5, 1.0, 1.0)
	print("CAR 2.5 s flat out with D, then A:%s deg" % await slide_trace(4.0, 1.0, -1.0))
	line("  after 4 s of A")
	print("CAR then everything let go:%s deg; turning %+.1f deg/s at %.0f km/h" % [await slide_trace(2.0, 0.0, 0.0), yaw_rate(), speed() * 3.6])

	# Power with the steering key let go after a second.
	await place(PAD, EAST, 14.0, 0.3)
	await tap(1.5, 14.0, 12.0)
	await hold(1.0, 1.0, 1.0)
	print("CAR 1 s flat out with D, then the wheel let go and the throttle kept:%s deg" % await slide_trace(3.0, 1.0, 0.0))

	# Lifting off in a fast corner.
	await place(PAD, EAST, 26.0, 0.3)
	await tap(2.5, 26.0, 3.5)
	var before := slide()
	var most := 0.0
	for i in 90:
		await hold(1.0 / 60.0, 0.0, 1.0 if -rad_to_deg(drive.steering) < 3.5 else 0.0)
		most = maxf(most, absf(slide()))
	print("CAR lifting off in a 95 km/h corner: slide from %+.1f to at most %.1f deg, now %+.1f deg at %.0f km/h" % [before, most, slide(), speed() * 3.6])

	# Handbrake turn: at speed, steer and hold Space, then power out with D still held.
	await place(PAD, EAST, 22.0, 0.3)
	most = 0.0
	for i in 45:
		await hold(1.0 / 60.0, 0.0, 1.0, true)
		most = maxf(most, absf(slide()))
	line("0.75 s of Space + D")
	print("CAR handbrake turn from 80 km/h: tail out %.0f deg" % most)
	print("CAR then flat out with D held:%s deg, doing %.0f km/h" % [await slide_trace(4.0, 1.0, 1.0), chassis.linear_velocity.length() * 3.6])
	print("CAR then everything let go:%s deg" % await slide_trace(2.5, 0.0, 0.0))
	line("in the end")
	print("CAR wheels %s, least upright %.2f" % [broken, lowest_upright])
	await scrap()


# A driver with nothing but keys, the way a player has them: W down or up, A or D in taps.
# Flat out in a straight line from a standstill, keeping the nose where it started; then a
# slide held at an angle with opposite lock and the throttle.
func test_keys() -> void:
	await spawn(START)
	build_pad()
	await place(PAD, EAST)
	var inverse := PhysicsServer3D.body_get_direct_state(chassis.get_rid()).inverse_inertia
	print("CAR turning inertia: %.0f kg m2 in yaw, %.0f in roll, %.0f in pitch" % [1.0 / inverse.y, 1.0 / inverse.z, 1.0 / inverse.x])
	var heading := chassis.global_basis.get_euler().y
	var time := 0.0
	var to_100 := -1.0
	var widest := 0.0
	var off := 0.0
	var presses := 0
	var last := 0.0
	while time < 8.0:
		var steer := straight(heading)
		if steer != last and steer != 0.0:
			presses += 1
		last = steer
		await hold(1.0 / 60.0, 1.0, steer)
		time += 1.0 / 60.0
		widest = maxf(widest, absf(slide()))
		off = maxf(off, absf(rad_to_deg(angle_difference(heading, chassis.global_basis.get_euler().y))))
		if to_100 < 0.0 and speed() >= 27.78:
			to_100 = time
	print("CAR on the keys, W held for 8 s and the nose kept straight in taps: 0-100 km/h in %.2f s, %.0f km/h in gear %d, nose off by at most %.1f deg, slid at most %.1f deg, %d key presses" % [
			to_100, speed() * 3.6, drive.gear, off, widest, presses])

	# A slide to the right: D and W start it, and then the driver does what drifting is: keeps
	# the front wheels pointing a little inside of where the car is going (so more opposite
	# lock the further the tail is out) and lifts off when the tail comes round too far.
	var aim := minf(30.0, rad_to_deg(float(drive.spec.lock)) * 0.6)
	for entry: float in [14.0, 22.0]:
		await place(PAD, EAST, entry, 0.3)
		var least := INF
		var most := -INF
		var before := 0.0
		var trace := ""
		var spun := -1.0
		time = 0.0
		while time < 10.0:
			var angle := slide()
			var soon := angle + 0.25 * (angle - before) * 60.0
			before = angle
			var wheels := soon - 8.0 - (aim - soon) # degrees of left lock the driver wants now
			var have := rad_to_deg(drive.steering)
			var steer := 0.0
			if have < wheels - 3.0:
				steer = -1.0
			elif have > wheels + 3.0:
				steer = 1.0
			elif absf(wheels) > 6.0:
				steer = -signf(wheels) # (a key has to stay down to keep lock on at all)
			var pedal := 1.0 if soon < aim + 4.0 else 0.0
			await hold(1.0 / 60.0, pedal, steer)
			time += 1.0 / 60.0
			if time > 3.0:
				least = minf(least, slide())
				most = maxf(most, slide())
			if spun < 0.0 and absf(slide()) > 100.0:
				spun = time
			if absf(fmod(time + 0.004, 0.5)) < 0.009:
				trace += " %+.0f/%+.0f/%.0f" % [slide(), rad_to_deg(drive.steering), chassis.linear_velocity.length() * 3.6]
		print("CAR on the keys, a slide of %.0f deg held from %.0f km/h, every 1/2 s (slide/steer/km/h):%s" % [aim, entry * 3.6, trace])
		print("CAR   from 3 s on the tail was out between %+.0f and %+.0f deg%s" % [least, most, "" if spun < 0.0 else ", SPUN at %.1f s" % spun])
	await scrap()


# Holds the keys and notes the slide and the steering three times a second.
func slide_trace(seconds: float, pedal: float, steer: float) -> String:
	var trace := ""
	for i in int(round(seconds * 60.0)):
		await hold(1.0 / 60.0, pedal, steer)
		if i % 20 == 19:
			trace += " %+.0f/%+.0f" % [slide(), rad_to_deg(drive.steering)]
	return trace


# Into a wall at several speeds, at an angle, backwards and sideways, and a narrow pole.
func test_crash() -> void:
	build_wall(Vector3(200.5, 1.5, 0), Vector3(1.0, 3.0, 14.0))
	for run: Array in [[30.0, EAST, "head on"], [56.0, EAST, "head on"], [100.0, EAST, "head on"], [160.0, EAST, "head on"],
			[56.0, EAST + deg_to_rad(30.0), "at 30 degrees"], [40.0, EAST + PI, "backwards"]]:
		await spawn(Vector3(170, 0.05, 0), run[1])
		var pace: float = float(run[0]) / 3.6
		var heading: float = run[1]
		var forwards := -Basis(Vector3.UP, heading).z
		var going := forwards if run[2] != "backwards" else -forwards
		await place(Vector3(200, 0.05, 0) - going * (3.2 + pace * 0.25), heading, pace if run[2] != "backwards" else -pace, 0.0)
		chassis.linear_velocity = going * pace
		var hardest := 0.0
		var first := -1.0
		var stroke := 0.0
		var last := chassis.linear_velocity
		var slowest := pace
		var took := 0.0
		for i in 90:
			await hold(1.0 / 60.0, 0.0, 0.0)
			var now := chassis.linear_velocity
			var slowing := (last - now).length() * 60.0 / 9.8
			if slowing > 3.0 and first < 0.0:
				first = chassis.global_position.dot(going)
			if first >= 0.0 and now.dot(going) > 0.0:
				stroke = maxf(stroke, chassis.global_position.dot(going) - first + last.dot(going) / 60.0)
				took += 1.0 / 60.0
			hardest = maxf(hardest, slowing)
			slowest = minf(slowest, now.dot(going))
			last = now
		print("CAR wall at %.0f km/h %s: stopped in %.2f m and %.0f ms, hardest %.0f g, bounced back at %.1f km/h. %s" % [
				run[0], run[2], stroke, took * 1000.0, hardest, -slowest * 3.6, damage()])
		# Does it still drive? Away from the wall for 3 s.
		await hold(3.0, -1.0 if run[2] != "backwards" else 1.0, 0.0)
		line("  3 s of driving away from it")
		await scrap()

	# Sideways into the wall (a slide that ends against it).
	await spawn(Vector3(170, 0.05, 0), EAST + PI * 0.5)
	await place(Vector3(197.0, 0.05, 0), EAST + PI * 0.5, 0.0, 0.0)
	chassis.linear_velocity = Vector3(13.0, 0.0, 0.0)
	await hold(1.5, 0.0, 0.0)
	print("CAR sideways into the wall at 47 km/h: %s" % damage())
	await scrap()

	# A pole (0.24 m wide) in the middle of the nose, and one off to a side.
	for offset: float in [0.0, 0.6]:
		build_wall(Vector3(200, 1.5, offset), Vector3(0.24, 3.0, 0.24))
		await spawn(Vector3(170, 0.05, 0))
		await place(Vector3(192, 0.05, 0), EAST, 50.0 / 3.6, 0.0)
		var hardest := 0.0
		var last := chassis.linear_velocity
		for i in 90:
			await hold(1.0 / 60.0, 0.0, 0.0)
			hardest = maxf(hardest, (last - chassis.linear_velocity).length() * 60.0 / 9.8)
			last = chassis.linear_velocity
		print("CAR pole at 50 km/h, %.1f m off the middle: hardest %.0f g, ended at x %.1f, turned %.0f deg. %s" % [offset, hardest,
				chassis.global_position.x, rad_to_deg(angle_difference(chassis.global_basis.get_euler().y, EAST)), damage()])
		await scrap()
	wall.free()
	wall = null


# Dropped onto its wheels from higher and higher, onto its roof, and onto its nose.
func test_drops() -> void:
	for height: float in [0.5, 1.5, 3.0, 6.0, 12.0]:
		await spawn(START)
		chassis.global_position += Vector3.UP * height
		chassis.linear_velocity = Vector3.ZERO
		var hardest := 0.0
		var most := 0.0
		var last := chassis.linear_velocity
		for i in int(60 * (1.5 + sqrt(height))):
			await hold(1.0 / 60.0, 0.0, 0.0)
			hardest = maxf(hardest, (chassis.linear_velocity - last).length() * 60.0 / 9.8)
			for load in drive.load:
				most = maxf(most, load)
			last = chassis.linear_velocity
		print("CAR dropped %.1f m onto its wheels: hardest %.0f g, a tyre took up to %.0f kg, upright %.2f, height now %.3f. %s" % [height, hardest, most / 9.8,
				chassis.global_basis.y.y, chassis.global_position.y, damage()])
		await scrap()
	# Over a kerb (0.14 m high, square-edged) at town speed and at motorway speed.
	for pace: float in [50.0, 130.0]:
		build_wall(Vector3(150.0, 0.07, 0.0), Vector3(0.5, 0.14, 12.0))
		await spawn(START)
		await place(Vector3(150.0 - pace / 3.6 * 0.5 - 3.0, 0.05, 0.0), EAST, pace / 3.6, 0.0)
		var most := 0.0
		for i in 90:
			await hold(1.0 / 60.0, 0.0, 0.0)
			for w in 4:
				most = maxf(most, drive.load[w] / drive.standing[w])
		print("CAR over a 14 cm kerb at %.0f km/h: a tyre took up to %.0f times its standing load, now doing %.0f km/h, upright %.2f. %s" % [pace, most, speed() * 3.6, chassis.global_basis.y.y, damage()])
		await scrap()
	wall.free()
	wall = null
	for turn: Array in [[Basis(Vector3.FORWARD, PI), "roof", 3.0], [Basis(Vector3.RIGHT, -PI * 0.5), "nose", 4.0], [Basis(Vector3.FORWARD, PI * 0.5), "side", 3.0]]:
		await spawn(START)
		var pose := Transform3D(Basis(Vector3.UP, EAST) * (turn[0] as Basis), START + Vector3.UP * (float(turn[2]) + 2.6))
		chassis.global_transform = pose
		PhysicsServer3D.body_set_state(chassis.get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM, pose)
		chassis.linear_velocity = Vector3.ZERO
		chassis.angular_velocity = Vector3.ZERO
		await hold(2.0, 0.0, 0.0)
		print("CAR dropped %.0f m onto its %s: %s" % [turn[2], turn[1], damage()])
		await scrap()


# One car into another: into its side, nose to nose, and into its tail.
func test_cars() -> void:
	for run: Array in [[60.0, PI * 0.5, "side"], [50.0, PI, "nose"], [50.0, 0.0, "tail"]]:
		props.request_spawn(kind, Transform3D(Basis(Vector3.UP, EAST + float(run[1])), Vector3(190, 0.05, 0)))
		var parked: Node3D = props.get_child(props.get_child_count() - 1)
		var target: RigidBody3D = props.car_chassis(parked.name)
		var theirs: Car.Drive = parked.get_meta("drive")
		await spawn(Vector3(150, 0.05, 0))
		var pace: float = float(run[0]) / 3.6
		await place(Vector3(190 - 5.5 - pace * 0.3, 0.05, 0), EAST, pace, 0.0)
		var hardest := 0.0
		var last := chassis.linear_velocity
		for i in 120:
			await hold(1.0 / 60.0, 0.0, 0.0)
			hardest = maxf(hardest, (last - chassis.linear_velocity).length() * 60.0 / 9.8)
			last = chassis.linear_velocity
		var deepest := 0.0
		for depth in theirs.frame.depth:
			deepest = maxf(deepest, depth)
		print("CAR into a parked car's %s at %.0f km/h: hardest %.0f g; it now does %.0f km/h and the other %.0f km/h. Mine: %s" % [run[2], run[0], hardest,
				chassis.linear_velocity.length() * 3.6, target.linear_velocity.length() * 3.6, damage()])
		print("CAR   the other: deepest %.2f m, hubs moved %.2f %.2f %.2f %.2f, engine %.2f, glass %.1f %.1f %.1f %.1f, bytes to send %d" % [deepest,
				theirs.shift[0].length(), theirs.shift[1].length(), theirs.shift[2].length(), theirs.shift[3].length(), theirs.health,
				theirs.glass_state[0], theirs.glass_state[1], theirs.glass_state[2], theirs.glass_state[3], Car.damage_state(parked).size()])
		props._remove(parked)
		await scrap()
