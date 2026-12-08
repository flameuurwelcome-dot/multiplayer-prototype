extends RefCounted

## Where things are on the Mega Map, and its roads. Metres, seen from above: +x is east,
## +z is south. Everything here comes out of the seed and these numbers alone, so every
## computer lays out the same map.
##
##   - Airport in the south: a 3 km runway running east-west, a taxiway beside it and an
##     apron on its north side. The mountains at the edge leave a gap in line with the runway.
##   - City ground in the north-east and the test area in the north-west, each on level land.
##   - Two-lane back roads between them, meeting at a junction in the middle (HUB), with a
##     pass over the northern hills, and dirt roads branching off into the hills.

const HALF := 6144.0 # the land is a square this far each way from the middle

# Level ground: `rect` is flat at `level`, and the land blends into it over `margin`.
const AIRPORT := {"rect": Rect2(-2150.0, 2900.0, 3900.0, 800.0), "level": 12.0, "margin": 520.0}
const CITY := {"rect": Rect2(1600.0, -2800.0, 1800.0, 1800.0), "level": 26.0, "margin": 380.0}
const TEST := {"rect": Rect2(-3600.0, -2900.0, 1700.0, 1700.0), "level": 40.0, "margin": 380.0}
const ZONES := [AIRPORT, CITY, TEST]

# The airport's concrete (x, z, width, depth). The runway's centre line is z = 3400.
const RUNWAY := Rect2(-1700.0, 3377.5, 3000.0, 45.0)
const TAXIWAY := Rect2(-1700.0, 3198.5, 3000.0, 23.0)
const APRON := Rect2(-500.0, 2955.0, 600.0, 243.5)
const LINKS := [-1688.5, -950.0, -200.0, 550.0, 1288.5] # x of the taxiway's links to the runway
const LINK_WIDTH := 23.0

const HUB := Vector2(0.0, 600.0) # where the three middle roads meet

# The test area: a skid pad, a drag strip (x, z of its start, length, width; it runs east),
# and wedges to drive up or jump from: [low edge, the way it climbs (degrees, 0 = north),
# length, width, height].
const SKID_PAD := Vector2(-3250.0, -1700.0)
const DRAG_STRIP := Vector4(-3450.0, -1330.0, 1000.0, 16.0)
const RAMPS := [
	[Vector2(-2500.0, -2300.0), 0.0, 22.4, 12.0, 6.0], # 15 degrees
	[Vector2(-2470.0, -2300.0), 0.0, 10.4, 12.0, 6.0], # 30
	[Vector2(-2440.0, -2300.0), 0.0, 6.0, 12.0, 6.0], # 45
	[Vector2(-2720.0, -1900.0), 0.0, 8.0, 8.0, 1.2], [Vector2(-2720.0, -1928.0), 180.0, 8.0, 8.0, 1.2],
	[Vector2(-2700.0, -1900.0), 0.0, 14.0, 8.0, 3.0], [Vector2(-2700.0, -1953.0), 180.0, 14.0, 8.0, 3.0],
	[Vector2(-2680.0, -1900.0), 0.0, 24.0, 10.0, 7.0], [Vector2(-2680.0, -1993.0), 180.0, 24.0, 10.0, 7.0],
]
const SIGNS := [
	[Vector2(-3450.0, -1345.0), "DRAG STRIP
402 m and 1 km"], [Vector2(-3250.0, -1700.0), "SKID PAD"],
	[Vector2(-2470.0, -2290.0), "15   30   45 degrees"], [Vector2(-2700.0, -1890.0), "JUMPS"],
]

# The city: a grid of streets on the city's level ground, 100 m or more inside its edge.
# TOWN is the rectangle the middles of its outermost streets make. Avenues run north-south,
# one every TOWN_BLOCK.x, and streets east-west, one every TOWN_BLOCK.y. `half` is from the
# middle to the kerb and `walk` the width of the sidewalk beyond it.
const TOWN := Rect2(1800.0, -2700.0, 1400.0, 1600.0)
const TOWN_BLOCK := Vector2(200.0, 100.0)
const AVENUE := {"half": 8.0, "walk": 4.0}
const STREET := {"half": 5.5, "walk": 3.0}
# The three roads that reach the city's ground carry on, as wide as they come, to the kerb
# of the street they run into: the City road from the west, the Pass road from the north
# and the East road from the south.
const TOWN_LINKS := [Rect2(1600.0, -1405.25, 192.0, 10.5), Rect2(2194.75, -2800.0, 10.5, 94.5), Rect2(2794.75, -1094.5, 10.5, 94.5)]
# The gas station's forecourt, along the south side of the road in from the west.
const FUEL := Rect2(1704.0, -1394.75, 76.0, 46.0)
# The hangars' ground, at the west end of the apron. Their doors face east.
const HANGARS := [Rect2(-498.0, 2972.0, 34.0, 36.0), Rect2(-498.0, 3016.0, 34.0, 36.0)]

# `tightest` is the smallest radius a bend may have, measured along the middle of the road.
const PAVED := {"half": 3.75, "shoulder": 1.5, "flat": 6.5, "blend": 30.0, "grade": 0.105, "smooth": 70.0, "tightest": 24.0}
const DIRT := {"half": 2.3, "shoulder": 0.7, "flat": 4.0, "blend": 14.0, "grade": 0.17, "smooth": 26.0, "tightest": 13.0}

# Roads, by the places they pass through. `bends` scales how far they swing from the straight
# line between those places. A road whose `from` or `to` names another road ends on it.
const ROADS := [
	{"name": "Perimeter", "kind": "paved", "bends": 0.0,
		"via": [Vector2(-2100.0, 2950.0), Vector2(1700.0, 2950.0)]},
	{"name": "Airport", "kind": "paved", "bends": 0.8,
		"via": [Vector2(-200.0, 2950.0), Vector2(-200.0, 2650.0), Vector2(-380.0, 1900.0), Vector2(160.0, 1250.0), HUB]},
	{"name": "City", "kind": "paved", "bends": 1.0,
		"via": [HUB, Vector2(650.0, 150.0), Vector2(1000.0, -600.0), Vector2(1340.0, -1400.0), Vector2(1600.0, -1400.0)]},
	{"name": "Test", "kind": "paved", "bends": 1.1,
		"via": [HUB, Vector2(-600.0, 250.0), Vector2(-1150.0, -350.0), Vector2(-1560.0, -1150.0), Vector2(-1900.0, -1700.0)]},
	{"name": "Pass", "kind": "paved", "bends": 1.35,
		"via": [Vector2(-1900.0, -2500.0), Vector2(-1250.0, -3050.0), Vector2(-450.0, -3850.0), Vector2(500.0, -4050.0),
			Vector2(1250.0, -3500.0), Vector2(2200.0, -3080.0), Vector2(2200.0, -2800.0)]},
	{"name": "East", "kind": "paved", "bends": 1.0,
		"via": [Vector2(2800.0, -1000.0), Vector2(2800.0, -760.0), Vector2(3300.0, -200.0), Vector2(3800.0, 900.0),
			Vector2(3400.0, 1900.0), Vector2(2700.0, 2500.0), Vector2(2150.0, 2950.0), Vector2(1700.0, 2950.0)]},
	{"name": "West", "kind": "paved", "bends": 1.0,
		"via": [Vector2(-2750.0, -1200.0), Vector2(-2750.0, -960.0), Vector2(-3300.0, -400.0), Vector2(-3900.0, 700.0),
			Vector2(-3500.0, 1700.0), Vector2(-3100.0, 2400.0), Vector2(-2600.0, 2950.0), Vector2(-2100.0, 2950.0)]},
	{"name": "HillTrack", "kind": "dirt", "bends": 0.9, "from": "Test", "to": "Pass",
		"via": [Vector2(-1150.0, -350.0), Vector2(-850.0, -1300.0), Vector2(-250.0, -2200.0), Vector2(150.0, -3050.0), Vector2(500.0, -4050.0)]},
	{"name": "LookoutTrack", "kind": "dirt", "bends": 0.9, "from": "East",
		"via": [Vector2(3800.0, 900.0), Vector2(4250.0, 500.0), Vector2(4450.0, -250.0), Vector2(4300.0, -800.0)]},
	{"name": "FarmTrack", "kind": "dirt", "bends": 0.8, "from": "Airport", "to": "West",
		"via": [Vector2(-380.0, 1900.0), Vector2(-1300.0, 1750.0), Vector2(-2300.0, 1300.0), Vector2(-3500.0, 1700.0)]},
]

# Where "tp <place>" puts a player: the spot and the way they face (degrees, 0 = north).
const PLACES := {
	"airport": [Vector2(-200.0, 3080.0), 180.0],
	"runway": [Vector2(-1660.0, 3400.0), 90.0],
	"city": [Vector2(2500.0, -1900.0), 0.0],
	"test": [Vector2(-2750.0, -2050.0), 0.0],
	"roads": [Vector2(3.0, 604.0), 315.0],
}

const STATION := 2.0 # metres between the points a road is kept as


# Every road as a line of points STATION apart: {name, kind, spec, points, lengths}.
# Heights come later (`profile`), once the land the roads cross is known.
static func roads(map_seed: int) -> Array[Dictionary]:
	var built: Array[Dictionary] = []
	var by_name := {}
	for index in ROADS.size():
		var plan: Dictionary = ROADS[index]
		var via: Array = plan.via.duplicate()
		# An end that sits on another road is moved onto the nearest point of that road.
		for end: String in ["from", "to"]:
			if plan.has(end):
				var other: PackedVector2Array = by_name[plan[end]].points
				var at := 0 if end == "from" else via.size() - 1
				via[at] = other[_nearest(other, via[at])]
		var random := RandomNumberGenerator.new()
		random.seed = map_seed * 131 + index * 7919
		var spec: Dictionary = PAVED if plan.kind == "paved" else DIRT
		var points := _ease(_resample(_swing(via, plan.bends, random)), spec.tightest)
		var road := {"name": plan.name, "kind": plan.kind, "spec": spec,
			"points": points, "from": plan.get("from", ""), "to": plan.get("to", "")}
		by_name[plan.name] = road
		built.append(road)
	return built


# Control points between the places a road passes: steps of changing length, pushed to
# alternate sides, so stretches of tight bends follow long sweeping ones.
static func _swing(via: Array, bends: float, random: RandomNumberGenerator) -> PackedVector2Array:
	var control := PackedVector2Array([via[0]])
	if bends <= 0.0:
		control.append(via[via.size() - 1])
		return control
	var side := 1.0 if random.randf() < 0.5 else -1.0
	var tight := random.randf()
	for leg in via.size() - 1:
		var a: Vector2 = via[leg]
		var b: Vector2 = via[leg + 1]
		var length := a.distance_to(b)
		var along := (b - a) / length
		var across := Vector2(-along.y, along.x)
		var done := 0.0
		while true:
			# Drift between sweeping (0) and tight (1) a little at every step.
			tight = clampf(tight + random.randf_range(-0.38, 0.38), 0.0, 1.0)
			var step := lerpf(400.0, 95.0, tight * tight)
			if done + step * 1.6 > length:
				break
			done += step
			# Nothing swings close to a place the road has to pass through.
			var room := minf(done, length - done)
			var reach := lerpf(70.0, 82.0, tight) * bends * smoothstep(0.0, 260.0, room) * random.randf_range(0.6, 1.0)
			control.append(a + along * done + across * side * reach)
			if random.randf() < 0.86:
				side = -side
		control.append(b)
	return control


# A smooth line through the control points (Catmull-Rom), as points STATION apart.
static func _resample(control: PackedVector2Array) -> PackedVector2Array:
	var curve := Curve2D.new()
	curve.bake_interval = STATION
	var last := control.size() - 1
	for i in control.size():
		var before := control[maxi(i - 1, 0)]
		var after := control[mini(i + 1, last)]
		var handle := (after - before) / 6.0
		if i == 0 or i == last:
			handle = (after - before) / 3.0
		curve.add_point(control[i], -handle, handle)
	var length := curve.get_baked_length()
	var count := maxi(int(ceil(length / STATION)), 1)
	var points := PackedVector2Array()
	points.resize(count + 1)
	for i in count + 1:
		points[i] = curve.sample_baked(length * i / count, true)
	return points


# Opens out every bend tighter than `tightest`: the points in such a bend are drawn towards
# the middle of their neighbours until it is wide enough. The ends stay where they are.
static func _ease(points: PackedVector2Array, tightest: float) -> PackedVector2Array:
	var count := points.size()
	var reach := 5 # the bend is measured over three points this many apart (10 m)
	for round_index in 400:
		var sharp := PackedByteArray()
		sharp.resize(count)
		var any := false
		for i in range(reach, count - reach):
			var a := points[i - reach]
			var b := points[i]
			var c := points[i + reach]
			var area := absf((b - a).cross(c - a)) * 0.5
			if area > 0.0001 and a.distance_to(b) * b.distance_to(c) * c.distance_to(a) / (4.0 * area) < tightest:
				any = true
				for near in range(maxi(i - 10, 12), mini(i + 11, count - 12)):
					sharp[near] = 1
		if not any:
			break
		var eased := points.duplicate()
		for i in range(1, count - 1):
			if sharp[i] == 1:
				eased[i] = points[i].lerp((points[i - 1] + points[i + 1]) * 0.5, 0.5)
		points = eased
	# Evenly spaced again.
	var curve := Curve2D.new()
	curve.bake_interval = STATION
	for point in points:
		curve.add_point(point)
	var length := curve.get_baked_length()
	var steps := maxi(int(ceil(length / STATION)), 1)
	var even := PackedVector2Array()
	even.resize(steps + 1)
	for i in steps + 1:
		even[i] = curve.sample_baked(length * i / steps, false)
	even[0] = points[0]
	even[steps] = points[count - 1]
	return even


static func _nearest(points: PackedVector2Array, to: Vector2) -> int:
	var best := 0
	var least := INF
	for i in points.size():
		var distance := points[i].distance_squared_to(to)
		if distance < least:
			least = distance
			best = i
	return best


# Gives every road its heights: it follows the land (`ground`: a function from x, z to the
# height there before any road is cut), smoothed, no steeper than its kind allows, and
# level with whatever it starts and ends on.
static func profile(built: Array[Dictionary], ground: Callable) -> void:
	var by_name := {}
	var hub_level: float = ground.call(HUB.x, HUB.y)
	# Where a side road runs into a road, that road is level across the junction: the side road
	# lies on it there, and on a slope one of the two would stand half a metre proud of the other.
	var landings := {}
	for road in built:
		for end: String in ["from", "to"]:
			if road[end] != "":
				var ends_at: PackedVector2Array = road.points
				if not landings.has(road[end]):
					landings[road[end]] = []
				landings[road[end]].append(ends_at[0] if end == "from" else ends_at[ends_at.size() - 1])
	for road in built:
		var points: PackedVector2Array = road.points
		var spec: Dictionary = road.spec
		var count := points.size()
		var heights := PackedFloat32Array()
		heights.resize(count)
		for i in count:
			heights[i] = ground.call(points[i].x, points[i].y)
		var window := int(spec.smooth / STATION)
		for pass_index in 3:
			heights = _smooth(heights, window)
		# What each end is held to: the road it joins, the junction, or the level ground it is on.
		var ends := [heights[0], heights[count - 1]]
		for end in 2:
			var at := points[0] if end == 0 else points[count - 1]
			var joined: String = road.from if end == 0 else road.to
			if joined != "":
				var other: Dictionary = by_name[joined]
				ends[end] = other.heights[_nearest(other.points, at)] - 0.03
			elif at.distance_to(HUB) < 1.0:
				ends[end] = hub_level
			else:
				for zone: Dictionary in ZONES:
					if zone.rect.grow(1.0).has_point(at):
						ends[end] = zone.level
		var hold := int(24.0 / STATION) # level for this far from each end
		var ease := int(140.0 / STATION)
		for i in count:
			var from_start := smoothstep(float(hold), float(hold + ease), float(i))
			var from_end := smoothstep(float(hold), float(hold + ease), float(count - 1 - i))
			heights[i] = lerpf(ends[0], heights[i], from_start)
			heights[i] = lerpf(ends[1], heights[i], from_end)
		var rise: float = spec.grade * STATION
		for pass_index in 2:
			for i in range(1, count):
				heights[i] = clampf(heights[i], heights[i - 1] - rise, heights[i - 1] + rise)
			for i in range(count - 2, -1, -1):
				heights[i] = clampf(heights[i], heights[i + 1] - rise, heights[i + 1] + rise)
			heights = _smooth(heights, int(18.0 / STATION))
			heights[0] = ends[0]
			heights[count - 1] = ends[1]
		for junction: Vector2 in landings.get(road.name, []):
			var middle := _nearest(points, junction)
			var level := heights[middle]
			# Level for 10 m each way, then back to the road's own heights no steeper than it may be,
			# the slope coming on over 50 m: a sudden one is a ramp that throws a fast car into the air.
			for way: int in [-1, 1]:
				var before := level
				for step in range(1, count):
					var i := middle + way * step
					if i < 0 or i >= count:
						break
					var allowed := 0.0 if step <= 5 else rise * minf((step - 5) / 25.0, 1.0)
					var held := clampf(heights[i], before - allowed, before + allowed)
					if held == heights[i] and step > 30:
						break
					heights[i] = held
					before = held
		if landings.has(road.name):
			for pass_index in 2:
				heights = _smooth(heights, 6) # rounds off where it meets its own heights again
		road.heights = heights
		by_name[road.name] = road


static func _smooth(values: PackedFloat32Array, window: int) -> PackedFloat32Array:
	var count := values.size()
	var sums := PackedFloat64Array()
	sums.resize(count + 1)
	for i in count:
		sums[i + 1] = sums[i] + values[i]
	var out := PackedFloat32Array()
	out.resize(count)
	for i in count:
		var low := maxi(i - window, 0)
		var high := mini(i + window, count - 1)
		out[i] = (sums[high + 1] - sums[low]) / float(high - low + 1)
	return out


# The city's streets with the sidewalk round the outside of them.
static func town_ground() -> Rect2:
	return TOWN.grow_individual(AVENUE.half + AVENUE.walk, STREET.half + STREET.walk, AVENUE.half + AVENUE.walk, STREET.half + STREET.walk)


# All the ground the city paves.
static func town_paved() -> Array[Rect2]:
	var all: Array[Rect2] = [town_ground()]
	for link: Rect2 in TOWN_LINKS:
		all.append(link)
	all.append(FUEL)
	return all


# How far a point is outside a rectangle (0 inside).
static func outside(rect: Rect2, x: float, z: float) -> float:
	var dx := maxf(maxf(rect.position.x - x, x - rect.end.x), 0.0)
	var dz := maxf(maxf(rect.position.y - z, z - rect.end.y), 0.0)
	return sqrt(dx * dx + dz * dz)
