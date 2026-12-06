extends SceneTree

## Drives each car on the Range's test grid with a pretend driver and prints how it behaved.
## Run headless: --headless --script res://tools/test_car.gd  (add "-- drift_car" for one car)

const Car := preload("res://car.gd")
const Surfaces := preload("res://surfaces.gd")
const START := Vector3(85, 0.05, -10) # on the grid, with open ground to the east

var game: Node
var props: Node
var car := ""
var chassis: RigidBody3D
var drive: Car.Drive
var lowest_upright := 1.0


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	game = load("res://main.tscn").instantiate()
	root.add_child(game)
	game._start_offline_test_game()
	while not game.pause_menu.in_game:
		await process_frame
	props = game.props
	var only := OS.get_cmdline_user_args()
	for kind: String in Car.SPECS:
		if only.is_empty() or kind in only:
			await test(kind)
	quit()


func hold(seconds: float, pedal: float, steer: float, handbrake := false) -> void:
	for i in int(round(seconds * 60.0)):
		props._set_drive_input(999, car, pedal, steer, handbrake)
		await physics_frame
		lowest_upright = minf(lowest_upright, chassis.global_basis.y.y)


func place(at: Vector3, heading := -PI / 2.0) -> void:
	var pose := Transform3D(Basis(Vector3.UP, heading), at + Vector3.UP * 0.5)
	chassis.global_transform = pose
	PhysicsServer3D.body_set_state(chassis.get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM, pose)
	chassis.linear_velocity = Vector3.ZERO
	chassis.angular_velocity = Vector3.ZERO
	for i in 4:
		drive.spin[i] = 0.0
	await hold(1.0, 0.0, 0.0)


func speed() -> float:
	return Car.forward_speed_of(chassis)


# Degrees between where the car points and where it is going.
func slide() -> float:
	var going := Vector3(chassis.linear_velocity.x, 0.0, chassis.linear_velocity.z)
	var nose := Vector3(-chassis.global_basis.z.x, 0.0, -chassis.global_basis.z.z)
	return rad_to_deg(going.angle_to(nose)) if going.length() > 2.0 else 0.0


func line(label: String) -> void:
	print("CAR %-34s %6.1f km/h  %5d rpm  gear %2d  clutch %.2f  slip F %+.2f %+.2f R %+.2f %+.2f  slide %4.1f deg  steer %+5.1f  upright %.2f" % [
			label, speed() * 3.6, drive.engine / Car.RPM, drive.gear, drive.clutch, drive.slip[0], drive.slip[1], drive.slip[2], drive.slip[3],
			slide(), rad_to_deg(drive.steering), chassis.global_basis.y.y])


func test(kind: String) -> void:
	print("CAR ==== ", kind, " (", Car.SPECS[kind].name, ")")
	props.request_spawn(kind, Transform3D(Basis(Vector3.UP, -PI / 2.0), START))
	var prop: Node3D = props.get_child(props.get_child_count() - 1)
	car = prop.name
	chassis = props.car_chassis(car)
	drive = prop.get_meta("drive")
	lowest_upright = 1.0

	# Parked: it should settle on its springs with the engine off.
	await create_timer(1.5).timeout
	var heights := []
	for i in 30:
		await physics_frame
		heights.append(chassis.global_position.y)
	print("CAR parked: height %.3f..%.3f, asleep %s, engine %d rpm, moved %.3f m" % [heights.min(), heights.max(), chassis.sleeping,
			drive.engine / Car.RPM, Vector2(chassis.global_position.x - START.x, chassis.global_position.z - START.z).length()])
	props._set_seat_as_host(car, 999)
	await hold(1.0, 0.0, 0.0)
	line("idling 1 s")

	# Standing start.
	var from := chassis.global_position
	var time := 0.0
	var to_100 := -1.0
	var gears := "1"
	var last_gear := 1
	var best := 0.0
	var before := 0.0
	while time < 9.0 and chassis.global_position.x < 150.0:
		await hold(1.0 / 60.0, 1.0, 0.0)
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
	print("CAR standing start: 0-100 km/h in %.2f s, %.1f km/h after %.1f s and %.0f m, best %.1f m/s2, gears %s" % [
			to_100, speed() * 3.6, time, chassis.global_position.distance_to(from), best, gears])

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

	# Cornering: full throttle, then hold the wheel over.
	await place(START + Vector3(0, 0, -10))
	await hold(2.6, 1.0, 0.0)
	line("before the corner")
	var widest := 0.0
	var turn_start := chassis.global_basis.get_euler().y
	var side_g := 0.0
	for i in 150:
		var was := chassis.linear_velocity
		await hold(1.0 / 60.0, 1.0, 1.0)
		widest = maxf(widest, slide())
		var change := (chassis.linear_velocity - was) * 60.0
		side_g = maxf(side_g, absf(change.dot(chassis.global_basis.x)) / 9.8)
		if i % 30 == 29:
			line("throttle + right, %.1f s" % ((i + 1) / 60.0))
	print("CAR corner: turned %.0f deg in 2.5 s, slid at most %.0f deg, up to %.2f g sideways, now at (%.0f, %.0f)" % [
			rad_to_deg(angle_difference(chassis.global_basis.get_euler().y, turn_start)), widest, side_g, chassis.global_position.x, chassis.global_position.z])
	await hold(1.0, 0.0, 0.0)
	line("1 s after letting go")

	# Handbrake turn: at speed, steer and hold Space, then power out.
	await place(START + Vector3(0, 0, -10))
	await hold(3.6, 1.0, 0.0)
	var entry := speed()
	widest = 0.0
	for i in 40:
		await hold(1.0 / 60.0, 0.0, 1.0, true)
		widest = maxf(widest, slide())
	line("0.7 s of Space + right")
	print("CAR handbrake turn from %.0f km/h: tail out %.0f deg" % [entry * 3.6, widest])
	var held := Vector2(0.0, 180.0)
	for i in 240:
		await hold(1.0 / 60.0, 1.0, 1.0)
		if i >= 60:
			held = Vector2(maxf(held.x, slide()), minf(held.y, slide()))
		if i % 30 == 29:
			line("throttle + right, %.2f s" % ((i + 1) / 60.0))
	print("CAR power slide: held between %.0f and %.0f deg, doing %.0f km/h, now at (%.0f, %.0f)" % [held.y, held.x,
			chassis.linear_velocity.length() * 3.6, chassis.global_position.x, chassis.global_position.z])
	await hold(1.0, 0.0, 0.0)
	line("1 s after letting go")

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
	print("CAR 5 s after being flipped: upright %.2f. Lowest while driving %.2f" % [chassis.global_basis.y.y, lowest_upright])
	props._set_seat_as_host(car, 0)
	await create_timer(2.0).timeout
	print("CAR left alone for 2 s: engine %d rpm, speed %.2f m/s" % [drive.engine / Car.RPM, chassis.linear_velocity.length()])
	props._remove(prop)
