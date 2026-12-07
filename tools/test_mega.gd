extends SceneTree

## Checks the Mega Map and prints what happened. Run headless and as fast as it will go:
##   --headless --fixed-fps 60 --script res://tools/test_mega.gd
## After "--" give the parts to run: land (the same seed gives the same land twice, another
## seed another), roads (every road and place has its own surface under it and no ground
## showing through), cars (each car driven along two paved back roads and a dirt track with
## real key presses, the player in the seat, so the trees near it are solid), jet (the F-16
## takes off from the runway, flies a circuit out through the gap in the mountains and lands
## back on it). "car" or "drift_car" keeps the cars part to one car, and a road's name
## (Pass, West, HillTrack ...) to that road. Nothing given runs those four, about ten minutes;
## several copies can run side by side.
##
## "fps" is run on its own and with a window, at the size to measure:
##   --resolution 2560x1440 --position 6000,200 --script res://tools/test_mega.gd -- fps High
## It stands at each place and turns right round, then rides the F-16 round the map at Mach 0.9
## and low along the runway at Mach 1, and prints the frame rates. The graphics preset named
## (High unless another is) is used for the run only, not saved.

const Layout := preload("res://mega_layout.gd")
const Land := preload("res://mega_terrain.gd")
const Car := preload("res://car.gd")
const Jet := preload("res://jet.gd")
const KT := 0.514444
const PARTS := ["land", "roads", "cars", "jet"]
const EXTRA := ["fps"]
const DRIVEN := ["Pass", "West", "HillTrack"]

var game: Node
var props: Node
var world: Node
var me: Node
var asked := PackedStringArray()

# The car being driven
var prop: Node3D
var chassis: RigidBody3D
var drive: Car.Drive
var keys := {}

# The jet being flown
var jet: RigidBody3D
var d: Jet.Flight
var input := [0.0, 0.0, 0.0, 0.0, 1, false]


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	asked = OS.get_cmdline_user_args()
	var parts := []
	for word in asked:
		if word in PARTS or word in EXTRA:
			parts.append(word)
	if parts.is_empty():
		parts = PARTS
	if parts.has("land"):
		print("MEGA ==== land")
		test_land()
	if parts != ["land"]:
		game = load("res://main.tscn").instantiate()
		root.add_child(game)
		game.session_rules.map = "mega"
		game._start_offline_test_game()
		while not game.pause_menu.in_game:
			await process_frame
		game.settings.steering_limit = true # as a player has it unless they switch it off (not saved)
		props = game.props
		world = game.world
		me = game.players_root.get_node("1")
		await wait(1.0)
		for part: String in parts:
			if part != "land":
				print("MEGA ==== ", part)
				await call("test_" + part)
	quit()


func wait(seconds: float) -> void:
	for i in int(round(seconds * 60.0)):
		await physics_frame


# ---- The land

func build(map_seed: int) -> String:
	var roads := Layout.roads(map_seed)
	var land := Land.new(map_seed)
	land.shape()
	Layout.profile(roads, land.base_height)
	land.finish(roads)
	return land.fingerprint()


func test_land() -> void:
	var first := build(20261207)
	var again := build(20261207)
	var other := build(7)
	print("MEGA   seed 20261207 twice: %s and %s (%s); seed 7: %s (%s)" % [first, again,
			"the same" if first == again else "!! DIFFERENT", other, "another land" if other != first else "!! THE SAME"])


# ---- Roads and places

func test_roads() -> void:
	var space := root.get_world_3d().direct_space_state
	var total := 0
	for road: Dictionary in world.roads:
		var points: PackedVector2Array = road.points
		var heights: PackedFloat32Array = road.heights
		var half: float = road.spec.half
		var checked := 0
		var wrong := 0
		var worst := 0.0
		var first_wrong := ""
		var worst_at := Vector2.ZERO
		for index in range(3, points.size() - 3, 3):
			var along := (points[index + 1] - points[index - 1]).normalized()
			var across := Vector2(-along.y, along.x)
			# A little off the stations: a ray straight down an edge between two triangles can miss both.
			var middle := points[index].lerp(points[index + 1], 0.37)
			var planned := lerpf(heights[index], heights[index + 1], 0.37)
			for side: float in [-(half - 0.4), 0.13, half - 0.4]:
				var spot := middle + across * side
				var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(
						Vector3(spot.x, planned + 30.0, spot.y), Vector3(spot.x, planned - 30.0, spot.y), 1))
				checked += 1
				var found := str(hit.collider.name) if hit else "nothing"
				# A road's end lies on the road it joins or on a slab, which is as good.
				if not (found.begins_with("Road") or found in ["AirportConcrete", "TestArea"]):
					wrong += 1
					if first_wrong == "":
						first_wrong = "%s at (%.0f, %.0f), %.2f m %s the road" % [found, spot.x, spot.y,
								absf(hit.position.y - planned) if hit else 0.0, ("above" if hit.position.y > planned else "below") if hit else ""]
				elif found.begins_with("Road") and absf(hit.position.y - planned) > worst:
					worst = absf(hit.position.y - planned)
					worst_at = spot
		total += checked
		print("MEGA   %-13s %5.0f m: %4d spots, %d not on a road surface%s; surface off its planned height by at most %.3f m (at %.0f, %.0f, %.0f m along)" % [
				road.name, (points.size() - 1) * Layout.STATION, checked, wrong, "" if first_wrong == "" else " (!! first: " + first_wrong + ")", worst,
				worst_at.x, worst_at.y, Layout._nearest(points, worst_at) * Layout.STATION])
	for place_name: String in world.place_names():
		var found: Array = world.place(place_name)
		var spot: Vector3 = found[0]
		var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(spot + Vector3.UP * 3.0, spot + Vector3.DOWN * 5.0, 1))
		print("MEGA   place %-8s (%.0f, %.1f, %.0f): %s" % [place_name, spot.x, spot.y, spot.z,
				("%.2f m above %s" % [spot.y - hit.position.y, hit.collider.name]) if hit else "!! nothing under it"])
	print("MEGA   %d spots on %d roads" % [total, world.roads.size()])


# ---- Cars on the back roads

func press(key: Key, down: bool) -> void:
	if keys.get(key, false) == down:
		return
	keys[key] = down
	var event := InputEventKey.new()
	event.keycode = key
	event.physical_keycode = key
	event.pressed = down
	Input.parse_input_event(event)


func let_go() -> void:
	for key: Key in keys.keys():
		press(key, false)


func test_cars() -> void:
	var kinds := []
	var names := []
	for word in asked:
		if Car.SPECS.has(word):
			kinds.append(word)
		elif word in ["Perimeter", "Airport", "City", "Test", "Pass", "East", "West", "HillTrack", "LookoutTrack", "FarmTrack"]:
			names.append(word)
	if kinds.is_empty():
		kinds = Car.SPECS.keys()
	if names.is_empty():
		names = DRIVEN
	for kind: String in kinds:
		for road: Dictionary in world.roads:
			if road.name in names:
				await drive_road(kind, road)


func drive_road(kind: String, road: Dictionary) -> void:
	var points: PackedVector2Array = road.points
	var heights: PackedFloat32Array = road.heights
	var paved: bool = road.kind == "paved"
	var half: float = road.spec.half
	var edge: float = half + float(road.spec.shoulder)
	# What the driver allows himself: sideways and braking push (m/s2) and a top speed (m/s).
	var corner := 5.0 if paved else 2.4
	var braking := 5.0 if paved else 2.4
	var top := 38.0 if paved else 17.0
	# How tight the road is at each station.
	var radius := PackedFloat32Array()
	radius.resize(points.size())
	radius.fill(100000.0)
	for i in range(4, points.size() - 4):
		var a := points[i - 4]
		var b := points[i]
		var c := points[i + 4]
		var area := absf((b - a).cross(c - a)) * 0.5
		if area > 0.0001:
			radius[i] = a.distance_to(b) * b.distance_to(c) * c.distance_to(a) / (4.0 * area)

	var index := 15
	var along := (points[index + 1] - points[index - 1]).normalized()
	var start := Vector3(points[index].x, heights[index] + 0.1, points[index].y)
	me.teleport(start + Vector3(-along.y, 0.0, along.x) * 3.0 + Vector3.UP)
	await wait(0.3)
	props.request_spawn(kind, Transform3D(Basis(Vector3.UP, atan2(-along.x, -along.y)), start))
	prop = props.get_child(props.get_child_count() - 1)
	chassis = props.car_chassis(prop.name)
	drive = prop.get_meta("drive")
	await wait(1.5)
	props._set_seat_as_host(prop.name, 1)
	await wait(0.5)
	if me.seated_prop != prop.name:
		print("MEGA   !! the player is not in the %s" % kind)

	var last := points.size() - 25
	var time := 0.0
	var fastest := 0.0
	var widest := 0.0 # furthest from the middle of the road
	var off_paving := 0.0 # seconds with the car's middle beyond the lane's edge, and beyond the shoulder
	var off_road := 0.0
	var slid := 0.0
	var airborne := 0.0
	var upright := 1.0
	var slowest_climb := 1000.0
	var stuck := 0.0
	var wheels := "oooo"
	var trouble := ""
	var wheelbase: float = drive.values.wheel_base
	var ticks := 0
	while index < last and time < 1500.0:
		var here := Vector2(chassis.global_position.x, chassis.global_position.z)
		while index < last and here.distance_squared_to(points[index + 1]) <= here.distance_squared_to(points[index]):
			index += 1
		along = (points[index + 1] - points[index - 1]).normalized()
		var offset := (here - points[index]).dot(Vector2(-along.y, along.x))
		var speed := Car.forward_speed_of(chassis)

		# As fast as the bends ahead allow, braking in time for each.
		var allowed := top
		var reach := speed * speed / (2.0 * braking) + 40.0
		var ahead := 0.0
		var look := index
		while ahead < reach and look < points.size() - 5:
			var bend := sqrt(corner * radius[look])
			allowed = minf(allowed, sqrt(bend * bend + 2.0 * braking * maxf(ahead - 8.0, 0.0)))
			look += 2
			ahead += 2.0 * Layout.STATION
		# W in taps, six a second, down for longer the further under that speed the car is, for
		# less of the time in a bend, and not at all while the tail is out: the Drift Car spins
		# under a foot held down in a bend, as it is meant to.
		var going := Vector3(chassis.linear_velocity.x, 0.0, chassis.linear_velocity.z)
		var nose := Vector2(-chassis.global_basis.z.x, -chassis.global_basis.z.z).normalized()
		var sliding := rad_to_deg(Vector3(nose.x, 0.0, nose.y).signed_angle_to(going, Vector3.UP)) if going.length() > 3.0 else 0.0 # + is the car going off to the left of its nose
		var cornering := clampf(speed * speed / radius[index] / corner, 0.0, 1.0)
		var down := clampf((allowed - speed) * 0.3 + 0.2, 0.0, 1.0 - 0.6 * cornering)
		if absf(sliding) > 6.0:
			down = 0.0
		ticks += 1
		press(KEY_W, float(ticks % 10) < down * 10.0)
		press(KEY_S, speed > allowed + 2.0 and speed > 3.0)

		# Steer for a point on the middle of the lane ahead, with the keys: A while the front
		# wheels are short of the angle that takes the car there, D while they are past it.
		var far := clampf(speed * 0.7, 7.0, 28.0)
		var aim := points[mini(index + int(far / Layout.STATION), points.size() - 1)]
		var to := aim - here
		var wanted := atan(2.0 * wheelbase * sin(-nose.angle_to(to)) / maxf(to.length(), 1.0)) # + is left
		if absf(sliding) > 4.0:
			wanted += deg_to_rad(sliding) * 0.9 # the tail is out: point the front wheels the way the car is going
		var short := wanted - drive.steering
		press(KEY_A, short > deg_to_rad(0.4))
		press(KEY_D, short < deg_to_rad(-0.4))

		await physics_frame
		time += 1.0 / 60.0
		fastest = maxf(fastest, speed)
		widest = maxf(widest, absf(offset))
		if absf(offset) > half:
			off_paving += 1.0 / 60.0
		if absf(offset) > edge:
			off_road += 1.0 / 60.0
		slid = maxf(slid, absf(sliding))
		if drive.load[0] + drive.load[1] + drive.load[2] + drive.load[3] <= 0.0:
			airborne += 1.0 / 60.0
		upright = minf(upright, chassis.global_basis.y.y)
		var slope := absf(heights[mini(index + 5, heights.size() - 1)] - heights[index]) / (5.0 * Layout.STATION)
		if slope > 0.09 and time > 8.0:
			slowest_climb = minf(slowest_climb, speed)
		stuck = stuck + 1.0 / 60.0 if speed < 1.0 and time > 5.0 else 0.0
		var now := ""
		for w in 4:
			now += "X" if drive.gone[w] else ("f" if drive.flat[w] else "o")
		if now != wheels:
			wheels = now
			print("MEGA   !! %s on %s: wheels now %s at station %d (%.0f, %.0f), %.0f km/h, %.1f m from the middle" % [kind, road.name, wheels, index, here.x, here.y, speed * 3.6, offset])
		if stuck > 6.0 or absf(offset) > 40.0:
			trouble = "!! gave up at station %d (%.0f, %.0f): %s, %.1f m from the middle, %.0f km/h, upright %.2f" % [index, here.x, here.y,
					"stuck" if stuck > 6.0 else "left the road", offset, speed * 3.6, chassis.global_basis.y.y]
			break
	let_go()
	var driven := (index - 15) * Layout.STATION
	print("MEGA   %-9s %-10s %5.0f m of %5.0f in %4.0f s: %3.0f km/h on average, %3.0f at most; at most %.1f m from the middle (lane %.1f), %.1f s over the lane's edge, %.1f s off the shoulder; slid at most %.0f deg; %.1f s with no wheel on the ground; least upright %.2f; slowest on a steep climb %s; wheels %s, engine %.0f%% %s" % [
			kind, road.name, driven, (last - 15) * Layout.STATION, time, driven / maxf(time, 0.1) * 3.6, fastest * 3.6, widest, half, off_paving, off_road, slid, airborne, upright,
			("%.0f km/h" % (slowest_climb * 3.6)) if slowest_climb < 999.0 else "-", wheels, drive.health * 100.0, trouble])
	await wait(1.0)
	props._set_seat_as_host(prop.name, 0)
	await wait(0.3)
	props._remove(prop)
	for other in props.get_children():
		if Car.is_wheel(other.get_meta("kind", "")):
			props._remove(other)
	await wait(0.3)


# ---- The F-16: off the runway, round and back onto it

func knots() -> float:
	return d.airspeed / KT


func bank() -> float: # degrees, right wing down
	return rad_to_deg(atan2(-jet.global_basis.x.y, jet.global_basis.y.y))


func heading() -> float: # degrees, clockwise from north (-z); east is 90
	var ahead := -jet.global_basis.z
	return rad_to_deg(atan2(ahead.x, -ahead.z))


func path() -> float: # degrees its path climbs
	return rad_to_deg(asin(clampf(jet.linear_velocity.y / maxf(jet.linear_velocity.length(), 1.0), -1.0, 1.0)))


func lean_to(lean: float) -> float:
	var rolling := rad_to_deg(-(jet.angular_velocity * jet.global_basis.orthonormalized()).z)
	return clampf((lean - bank()) * 0.012 - rolling * 0.002, -1.0, 1.0)


func hold_path(degrees: float, lean := 0.0) -> void:
	var turning := jet.angular_velocity * jet.global_basis.orthonormalized()
	input[0] = clampf((degrees - path()) * 0.06 - turning.x * 0.15, -1.0, 1.0)
	input[1] = lean_to(lean)


func hold_height(height: float, lean := 0.0) -> void:
	hold_path(clampf((height - jet.global_position.y) * 0.02, -8.0, 8.0), lean)


func lean_for(course: float, most := 55.0) -> float: # the bank that turns it onto a heading
	return clampf(wrapf(course - heading(), -180.0, 180.0) * 1.5, -most, most)


func hold_speed(speed: float) -> void: # m/s, without the afterburner
	input[3] = clampf(0.45 + (speed - d.airspeed) * 0.03, 0.0, Jet.DETENT)


func above_ground() -> float:
	var at := jet.global_position
	var ground: float = world.height_at(at.x, at.z)
	return at.y - (0.0 if is_nan(ground) else ground)


func test_jet() -> void:
	var runway: Rect2 = Layout.RUNWAY
	var level: float = Layout.AIRPORT.level
	var line := runway.position.y + runway.size.y * 0.5 # the centre line's z
	var far_end := runway.end.x
	var found: Array = world.place("runway")
	var start: Vector3 = found[0]
	props.request_spawn("jet", Transform3D(Basis(Vector3.UP, found[1]), start))
	var plane: Node3D = props.get_child(props.get_child_count() - 1)
	jet = props.car_chassis(plane.name)
	d = plane.get_meta("flight")
	await wait(1.0)
	props._set_seat_as_host(plane.name, 999)
	input = [0.0, 0.0, 0.0, 0.0, 1, true]
	var step := func() -> void:
		props._set_flight_input(999, plane.name, input[0], input[1], input[2], input[3], input[4], input[5])
		await physics_frame
	for i in 360:
		await step.call()
	input[3] = 1.0
	for i in 300:
		await step.call()
	input[5] = false

	# Off the runway, eastward.
	var time := 0.0
	var off := 0.0
	var least := 100000.0 # least height over the ground once away from the runway
	var most_g := 1.0
	while time < 60.0:
		await step.call()
		time += 1.0 / 60.0
		most_g = maxf(most_g, d.load)
		if knots() > 125.0 and off == 0.0:
			input[0] = 1.0
		input[1] = clampf((90.0 - heading()) * 0.05 - (jet.global_position.z - line) * 0.01, -1.0, 1.0) if d.grounded else lean_to(0.0)
		if not d.grounded and off == 0.0 and knots() > 125.0:
			off = time
			print("MEGA   off the ground %.1f s after letting the brakes go, %.0f m down the runway at %.0f kt, %.1f m off its centre line; %.0f m of runway left" % [
					time, jet.global_position.x - start.x, knots(), jet.global_position.z - line, far_end - jet.global_position.x])
		if off > 0.0:
			hold_path(12.0, lean_for(90.0, 30.0))
			if time > off + 2.0:
				input[4] = 0
			if time > off + 4.0:
				hold_speed(154.0) # out of afterburner: at 300 kt it turns inside the map
			if jet.global_position.x > far_end + 300.0:
				least = minf(least, above_ground())
			if jet.global_position.y > 950.0:
				break
	if off == 0.0:
		print("MEGA   !! never left the ground: %.0f kt at x %.0f" % [knots(), jet.global_position.x])
		return
	print("MEGA   at %.0f m, %.0f kt, %.0f s after lifting off, x %.0f (the map ends at %.0f); never less than %.0f m over the ground on the way" % [
			jet.global_position.y, knots(), time - off, jet.global_position.x, Layout.HALF, least])

	# Round to the left over the map, back west past the airport and out beyond the mountains.
	var legs := [[0.0, "north"], [270.0, "west"]]
	for leg: Array in legs:
		while absf(wrapf(leg[0] - heading(), -180.0, 180.0)) > 25.0 and time < 400.0:
			hold_speed(154.0)
			hold_height(1000.0, lean_for(leg[0]))
			await step.call()
			time += 1.0 / 60.0
			most_g = maxf(most_g, d.load)
	least = 100000.0
	while jet.global_position.x > -12000.0 and time < 500.0:
		hold_speed(154.0 if jet.global_position.x > -6500.0 else 110.0)
		hold_height(1000.0 if jet.global_position.x > -6500.0 else 330.0, lean_for(270.0))
		least = minf(least, above_ground())
		await step.call()
		time += 1.0 / 60.0
	print("MEGA   downwind: passed the west mountains at 1000 m, never less than %.0f m over them; now at x %.0f z %.0f, %.0f m, %.0f kt" % [
			least, jet.global_position.x, jet.global_position.z, jet.global_position.y, knots()])

	# Back in along the runway's line, through the gap in the mountains, down a 2.6 degree slope
	# to a point 250 m past the runway's near end.
	var aim := runway.position.x + 250.0
	var touched := 0.0
	var at := Vector3.ZERO
	var sink := 0.0
	var speed := 0.0
	var gap := 100000.0 # least height over the ground between the mountains
	var side := 0.0 # furthest from the runway's line while between the mountains
	input[4] = 1
	most_g = 1.0
	while time < 900.0:
		var here := jet.global_position
		if touched == 0.0:
			var course := 90.0 + clampf((line - here.z) * 0.06, -60.0, 60.0) # north of the line: south of east
			var lean := lean_for(course, 45.0 if here.x < -7000.0 else 25.0)
			var slope_height := level + maxf(aim - here.x, 0.0) * tan(deg_to_rad(2.6))
			var high := here.y - level - 1.7
			if here.y < slope_height - 4.0:
				hold_height(330.0, lean) # level until the slope comes down to it
			elif high > 6.0:
				hold_path(-2.6 + clampf((slope_height - here.y) * 0.04, -1.5, 1.5), lean)
			else:
				hold_path(-0.6, lean)
			input[3] = clampf(0.42 + (74.0 - d.airspeed) * 0.03, 0.0, 0.7) if high > 3.0 else 0.0
			if absf(here.x) < Layout.HALF and absf(here.x) > 4300.0:
				gap = minf(gap, above_ground())
				side = maxf(side, absf(here.z - line))
			if d.grounded and absf(here.x) < 3000.0:
				touched = time
				at = here
				speed = knots()
				print("MEGA   touched down %.0f m past the runway's near end at %.0f kt, sinking %.1f m/s, %.1f m off the centre line; hardest %.1f g on the way in" % [
						here.x - runway.position.x, speed, sink, here.z - line, most_g])
				most_g = 1.0
			sink = -jet.linear_velocity.y
		else:
			input[0] = 0.0
			input[1] = clampf((90.0 - heading()) * 0.05 - (here.z - line) * 0.01, -1.0, 1.0)
			input[3] = 0.0
			input[5] = true
			if knots() < 2.0:
				break
		await step.call()
		time += 1.0 / 60.0
		most_g = maxf(most_g, d.load)
	if touched == 0.0:
		print("MEGA   !! never touched down: at %s, %.0f kt" % [jet.global_position, knots()])
		return
	print("MEGA   through the gap in the west mountains never less than %.0f m over the ground and at most %.0f m off the runway's line" % [gap, side])
	print("MEGA   stopped %.0f m after touching down, %.1f s; %.0f m of runway left, %.1f m off the centre line, bank %.1f, hardest %.1f g; the whole flight %.0f s" % [
			at.distance_to(jet.global_position), time - touched, far_end - jet.global_position.x, jet.global_position.z - line, bank(), most_g, time])
	props._set_seat_as_host(plane.name, 0)
	await wait(0.5)
	props._remove(plane)


# ---- Frame rates (with a window)

class Pilot extends Node: # sits under the player, so that its hands are on the stick after the keys'
	var act: Callable

	func _physics_process(_delta: float) -> void:
		act.call()


# Frame times while `seconds` pass (and `each_frame` is run): what a player would see.
func measure(label: String, seconds: float, each_frame := Callable()) -> void:
	var rid := root.get_viewport_rid()
	var times := PackedFloat32Array()
	var draws := 0.0
	var triangles := 0.0
	var gpu := 0.0
	var cpu := 0.0
	var started := Time.get_ticks_usec()
	var last := started
	while last - started < int(seconds * 1000000.0):
		await process_frame
		var now := Time.get_ticks_usec()
		if each_frame.is_valid():
			each_frame.call((now - last) / 1000000.0)
		times.append((now - last) / 1000.0)
		last = now
		draws += Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)
		triangles += Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)
		gpu += RenderingServer.viewport_get_measured_render_time_gpu(rid)
		cpu += RenderingServer.viewport_get_measured_render_time_cpu(rid)
	var frames := times.size()
	times.sort()
	print("MEGA   %-34s %4.0f fps on average, %4.0f for the slowest 1%% of frames, worst frame %.1f ms; GPU %.2f ms, drawing on the CPU %.2f ms; %.0f draw calls, %.0f thousand triangles" % [
			label, frames / ((last - started) / 1000000.0), 1000.0 / times[int(frames * 0.99)], times[frames - 1],
			gpu / frames, cpu / frames, draws / frames, triangles / frames / 1000.0])


func test_fps() -> void:
	if DisplayServer.get_name() == "headless":
		print("MEGA   fps needs a window: run it without --headless")
		return
	var preset := "High"
	for word in asked:
		if game.settings.Graphics.PRESETS.has(word):
			preset = word
	game.settings.apply_preset(preset) # for this run only: nothing is saved
	game.settings.apply_graphics(root)
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	RenderingServer.viewport_set_measure_render_time(root.get_viewport_rid(), true)
	await wait(1.0)
	print("MEGA   %s preset, %d x %d, %s, view distance %.0f m, shadows to %.0f m" % [preset, root.size.x, root.size.y,
			RenderingServer.get_video_adapter_name(), game.settings.view_distance, game.settings.shadow_distance])

	# Standing at each place, turning right round in eight seconds.
	var spots := {}
	for place_name: String in world.place_names():
		spots[place_name] = world.place(place_name)[0]
	for road: Dictionary in world.roads:
		var points: PackedVector2Array = road.points
		var heights: PackedFloat32Array = road.heights
		if road.name == "Pass":
			var top := 0
			for i in heights.size():
				if heights[i] > heights[top]:
					top = i
			spots["top of the Pass road"] = Vector3(points[top].x, heights[top] + 0.1, points[top].y)
		if road.name == "HillTrack":
			for i in range(20, points.size() - 20):
				var across := (points[i + 1] - points[i - 1]).normalized().orthogonal() * 30.0
				if world.land.cover_at(points[i].x + across.x, points[i].y + across.y) == Land.FOREST \
						and world.land.cover_at(points[i].x - across.x, points[i].y - across.y) == Land.FOREST:
					spots["forest (on the Hill track)"] = Vector3(points[i].x, heights[i] + 0.1, points[i].y)
					break
	for label: String in spots:
		me.teleport(spots[label], 0.0)
		await wait(4.0)
		await measure(label, 8.0, func(delta: float) -> void: me.cam_yaw.rotation.y += TAU / 8.0 * delta)

	# In the F-16 (the player in the seat, seen from behind as in the game): round the map on a
	# circle 3.2 km out at Mach 0.9, then low along the runway's line at Mach 1.
	var found: Array = world.place("runway")
	props.request_spawn("jet", Transform3D(Basis(Vector3.UP, found[1]), found[0]))
	var plane: Node3D = props.get_child(props.get_child_count() - 1)
	jet = props.car_chassis(plane.name)
	d = plane.get_meta("flight")
	await wait(1.0)
	props._set_seat_as_host(plane.name, 1)
	await wait(0.5)
	var leg := [0] # 0: the circle, 1: the low pass
	var pilot := Pilot.new()
	pilot.act = func() -> void:
		var here := jet.global_position
		var lean := 0.0
		var height := 450.0
		var speed := 300.0
		if leg[0] == 0:
			var out := Vector2(here.x, here.z).length()
			var course := rad_to_deg(atan2(here.x, -here.z)) + 90.0 + clampf((out - 3200.0) * 0.03, -30.0, 30.0)
			lean = clampf(70.0 + clampf(wrapf(course - heading(), -180.0, 180.0) * 2.0, -25.0, 15.0), 0.0, 82.0)
		else:
			height = 110.0
			speed = 345.0
			lean = lean_for(90.0 + clampf((Layout.RUNWAY.get_center().y - here.z) * 0.05, -20.0, 20.0), 40.0)
		var turning := jet.angular_velocity * jet.global_basis.orthonormalized()
		var level := (1.0 / maxf(cos(deg_to_rad(bank())), 0.17) - 1.0) / 8.0 # the stick that holds the turn's g
		var climb := clampf((height - here.y) * 0.03, -6.0, 8.0)
		input[0] = clampf(level + (climb - path()) * 0.06 - turning.x * 0.15, -1.0, 1.0)
		input[1] = lean_to(lean)
		input[3] = clampf(0.6 + (speed - d.airspeed) * 0.03, 0.0, 1.0)
		props._set_flight_input(1, plane.name, input[0], input[1], 0.0, input[3], 0, false)
	me.add_child(pilot)
	var put := func(at: Vector3, speed: float) -> void:
		var pose := Transform3D(Basis(Vector3.UP, -PI / 2.0), at) # facing east
		jet.global_transform = pose
		PhysicsServer3D.body_set_state(jet.get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM, pose)
		jet.linear_velocity = Vector3(speed, 0.0, 0.0)
		jet.angular_velocity = Vector3.ZERO
		d.turning = 1.0
		d.power = 1.0
		d.burn = 0.0
		d.lever = Jet.DETENT
		d.gear = 0.0
		d.handle = 0.0
		d.fresh = true
	put.call(Vector3(0.0, 450.0, -3200.0), 300.0)
	await wait(8.0)
	await measure("F-16 round the map, Mach %.2f" % d.mach, 30.0)
	print("MEGA     (ended at %.0f m, %.0f kt, %.1f g, %.0f m from the middle of the map)" % [jet.global_position.y, knots(), d.load, Vector2(jet.global_position.x, jet.global_position.z).length()])
	leg[0] = 1
	put.call(Vector3(-5600.0, 140.0, Layout.RUNWAY.get_center().y), 345.0)
	await wait(1.5)
	var lowest := [100000.0]
	await measure("F-16 low along the runway, Mach %.2f" % d.mach, 28.0, func(_delta: float) -> void: lowest[0] = minf(lowest[0], above_ground()))
	print("MEGA     (ended at x %.0f, %.0f kt, never less than %.0f m over the ground)" % [jet.global_position.x, knots(), lowest[0]])
	pilot.queue_free()
	props._set_seat_as_host(plane.name, 0)
	await wait(0.5)
