extends RefCounted

## The land of the Mega Map: its heights and what grows on them, worked out from the seed.
## Nothing of it is stored: every computer runs this when the map loads and gets the same
## land. It is a grid of heights 4 m apart, 3072 each way (12.3 km), cut into the 36 regions
## Terrain3D wants. The shape of the land is worked out on a grid four times coarser and
## enlarged; then each region (one per worker thread) adds the small bumps, cuts the roads
## in and chooses the paint.

const Layout := preload("res://scripts/world/mega/mega_layout.gd")

const SPACING := 4.0
const SIDE := 3072 # heights each way
const REGION := 512 # heights each way in a Terrain3D region
const ACROSS := 6 # regions each way
const HALF := Layout.HALF
const COARSE := 4 # heights per coarse sample each way
const CSIDE := SIDE / COARSE
const CELL := 16 # heights each way in a square the roads are looked up by (64 m)
const CELLS := SIDE / CELL
const ZONE_DROP := 0.06 # level ground lies this far under the concrete laid on it
const ROAD_DROP := 0.35 # and the land under a road this far under its surface
const TREE_LINE := 250.0
const SNOW_LINE := 330.0

# Terrain3D paint layers, in the order of the Range's texture list.
const MEADOW := 0
const EARTH := 1
const SLATE := 2
const SNOW := 3
# Colour map values (red, green, blue, then roughness, a byte each, lowest first).
const PLAIN := 0x80ffffff
const SHADE := 0x80608a5c # under trees
const TARMAC := 0x80686462 # under a road, which is only this paint from far away
# What covers a height (`covers`): the forest is planted from it.
enum { OPEN, FOREST, CLEARED, PAVED, TRACK, VERGE }

var heights: Array[PackedFloat32Array] = [] # one per region, REGION x REGION
var controls: Array[PackedByteArray] = [] # Terrain3D control maps, four bytes a height
var covers: Array[PackedByteArray] = []
var tints: Array[PackedByteArray] = [] # Terrain3D colour maps: forest floor is darker, land under a road greyer
var wooded: Array[PackedByteArray] = [] # per region, 8 x 8: whether that 256 m block has any forest
var timings := {}

var _seed: int
var _base: PackedFloat32Array # the land before bumps and roads, SIDE x SIDE
var _wild: PackedFloat32Array # how rough it is there: 0 on level ground, 1 in hill country, more on mountains
var _woods: PackedFloat32Array
var _patch: PackedFloat32Array
var _detail := FastNoiseLite.new()
var _lock := Mutex.new()
# Road pieces to cut in, as plain numbers so the threads can read them quickly.
var _ax := PackedFloat32Array()
var _az := PackedFloat32Array()
var _ex := PackedFloat32Array()
var _ez := PackedFloat32Array()
var _inv := PackedFloat32Array()
var _ya := PackedFloat32Array()
var _yb := PackedFloat32Array()
var _kind := PackedByteArray() # 0 paved, 1 dirt
var _cells: Array[PackedInt32Array] = []
var _concrete: Array[Rect2] = []


func _init(map_seed: int) -> void:
	_seed = map_seed
	_detail.seed = map_seed + 5
	_detail.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_detail.frequency = 1.0 / 52.0
	_detail.fractal_octaves = 2
	for index in ACROSS * ACROSS:
		heights.append(PackedFloat32Array())
		controls.append(PackedByteArray())
		covers.append(PackedByteArray())
		tints.append(PackedByteArray())
		wooded.append(PackedByteArray())
	_concrete = [Layout.RUNWAY, Layout.TAXIWAY, Layout.APRON, Layout.TEST.rect]
	for x: float in Layout.LINKS:
		_concrete.append(Rect2(x - Layout.LINK_WIDTH * 0.5, Layout.TAXIWAY.end.y, Layout.LINK_WIDTH,
			Layout.RUNWAY.position.y - Layout.TAXIWAY.end.y))
	_concrete.append_array(Layout.town_paved())


# Does `work` for every number below `count`, on as many threads as the processor has.
# (Threads of its own: the engine's worker pool ran this three times slower.)
static func _spread(work: Callable, count: int) -> void:
	var threads: Array[Thread] = []
	var width := clampi(OS.get_processor_count(), 1, count)
	for lane in width:
		var thread := Thread.new()
		thread.start(func() -> void:
			for index in range(lane, count, width):
				work.call(index))
		threads.append(thread)
	for thread in threads:
		thread.wait_to_finish()


# Step one: the shape of the land, without roads.
func shape() -> void:
	var started := Time.get_ticks_usec()
	var rows: Array = []
	rows.resize(CSIDE)
	_spread(_shape_row.bind(rows), CSIDE)
	var fields: Array[PackedFloat32Array] = []
	for field in 4:
		var values := PackedFloat32Array()
		for row in CSIDE:
			values.append_array(rows[row][field])
		fields.append(values)
	var enlarged: Array[PackedFloat32Array] = []
	for field in 4:
		var image := Image.create_from_data(CSIDE, CSIDE, false, Image.FORMAT_RF, fields[field].to_byte_array())
		image.resize(SIDE, SIDE, Image.INTERPOLATE_CUBIC if field == 0 else Image.INTERPOLATE_BILINEAR)
		enlarged.append(image.get_data().to_float32_array())
	_base = enlarged[0]
	_wild = enlarged[1]
	_woods = enlarged[2]
	_patch = enlarged[3]
	timings.shape = (Time.get_ticks_usec() - started) / 1000.0


func _shape_row(row: int, rows: Array) -> void:
	var hills := FastNoiseLite.new()
	hills.seed = _seed
	hills.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	hills.frequency = 1.0 / 1700.0
	hills.fractal_octaves = 4
	var lumps := FastNoiseLite.new()
	lumps.seed = _seed + 1
	lumps.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	lumps.frequency = 1.0 / 430.0
	lumps.fractal_octaves = 3
	var lands := FastNoiseLite.new()
	lands.seed = _seed + 2
	lands.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	lands.frequency = 1.0 / 5200.0
	lands.fractal_octaves = 2
	var peaks := FastNoiseLite.new()
	peaks.seed = _seed + 3
	peaks.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	peaks.frequency = 1.0 / 2100.0
	peaks.fractal_type = FastNoiseLite.FRACTAL_RIDGED
	peaks.fractal_octaves = 4
	var woods := FastNoiseLite.new()
	woods.seed = _seed + 4
	woods.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	woods.frequency = 1.0 / 950.0
	woods.fractal_octaves = 3
	var line_height := PackedFloat32Array()
	line_height.resize(CSIDE)
	var line_wild := PackedFloat32Array()
	line_wild.resize(CSIDE)
	var line_woods := PackedFloat32Array()
	line_woods.resize(CSIDE)
	var line_patch := PackedFloat32Array()
	line_patch.resize(CSIDE)
	# Level ground as plain numbers (west, east, north, south, level, margin): threads that
	# share anything counted, like a dictionary, slow each other down.
	var zones := PackedFloat32Array()
	for zone: Dictionary in Layout.ZONES:
		var rect: Rect2 = zone.rect.grow(48.0)
		zones.append_array(PackedFloat32Array([rect.position.x, rect.end.x, rect.position.y, rect.end.y, zone.level, zone.margin]))
	@warning_ignore("integer_division")
	var zone_count := zones.size() / 6
	var step := SPACING * COARSE
	var z := -HALF + step * 0.5 + row * step
	for col in CSIDE:
		var x := -HALF + step * 0.5 + col * step
		# Plains around the airport, hill country in the middle and the north.
		var wild := smoothstep(-0.3, 0.4, lands.get_noise_2d(x, z) + clampf((1500.0 - z) / 5000.0, -0.45, 0.5))
		wild = lerpf(0.2, 1.0, wild)
		var height := 34.0 + (hills.get_noise_2d(x, z) * 66.0 + lumps.get_noise_2d(x, z) * 13.0) * wild
		if height < 12.0:
			height = 12.0 - 8.0 * (1.0 - exp((height - 12.0) / 8.0)) # never under 4 m: the ground beyond the map is at 0
		# A ridge across the north, which the Pass road climbs over.
		var ridge := (z + 3900.0) / 620.0
		height += 90.0 * exp(-ridge * ridge) * smoothstep(-3100.0, -2100.0, x) * (1.0 - smoothstep(2300.0, 3300.0, x)) 				* (0.75 + 0.25 * lumps.get_noise_2d(x * 0.4, z * 0.4 + 700.0))
		# Mountains fill the edge, except in line with the runway.
		var edge := pow(pow(absf(x), 4.0) + pow(absf(z), 4.0), 0.25)
		var mountain := smoothstep(4350.0, 5750.0, edge)
		var gap := smoothstep(420.0, 1500.0, absf(z - 3400.0))
		height += smoothstep(3500.0, 5000.0, edge) * (9.0 + 26.0 * (0.5 + 0.5 * lumps.get_noise_2d(x * 0.5 + 300.0, z * 0.5))) * gap
		if mountain > 0.0:
			height += mountain * mountain * (170.0 + (0.5 + 0.5 * peaks.get_noise_2d(x, z)) * 390.0) * gap
			wild += mountain * 2.5 * gap
		for zone in zone_count:
			var o := zone * 6
			var out_x := maxf(maxf(zones[o] - x, x - zones[o + 1]), 0.0)
			var out_z := maxf(maxf(zones[o + 2] - z, z - zones[o + 3]), 0.0)
			var away := sqrt(out_x * out_x + out_z * out_z)
			if away < zones[o + 5]:
				var flat := 1.0 - smoothstep(0.0, zones[o + 5], away)
				height = lerpf(height, zones[o + 4] - ZONE_DROP, flat)
				wild *= 1.0 - flat
		# The land comes down to the level of the ground beyond the map at its very edge.
		height *= 1.0 - smoothstep(5880.0, 6130.0, maxf(absf(x), absf(z)))
		line_height[col] = height
		line_wild[col] = wild
		line_woods[col] = woods.get_noise_2d(x, z)
		line_patch[col] = lumps.get_noise_2d(x * 1.7 - 900.0, z * 1.7)
	_lock.lock()
	rows[row] = [line_height, line_wild, line_woods, line_patch]
	_lock.unlock()


# The land's height before roads, anywhere (between the grid's heights by straight lines).
func base_height(x: float, z: float) -> float:
	var fx := clampf((x + HALF) / SPACING, 0.0, SIDE - 1.001)
	var fz := clampf((z + HALF) / SPACING, 0.0, SIDE - 1.001)
	var col := int(fx)
	var row := int(fz)
	var tx := fx - col
	var tz := fz - row
	var i := row * SIDE + col
	return lerpf(lerpf(_base[i], _base[i + 1], tx), lerpf(_base[i + SIDE], _base[i + SIDE + 1], tx), tz)


# Step two: cut the roads in, add the small bumps and choose the paint, region by region.
func finish(roads: Array[Dictionary]) -> void:
	var started := Time.get_ticks_usec()
	_index_roads(roads)
	timings.index = (Time.get_ticks_usec() - started) / 1000.0
	started = Time.get_ticks_usec()
	_spread(_finish_region, ACROSS * ACROSS)
	timings.regions = (Time.get_ticks_usec() - started) / 1000.0
	_base = PackedFloat32Array()
	_wild = PackedFloat32Array()
	_woods = PackedFloat32Array()
	_patch = PackedFloat32Array()


# Roads as pieces 8 m long, each listed in every 64 m square it can reach.
func _index_roads(roads: Array[Dictionary]) -> void:
	_cells.resize(CELLS * CELLS)
	var lists := {}
	var stride := int(8.0 / Layout.STATION)
	for road in roads:
		var points: PackedVector2Array = road.points
		var levels: PackedFloat32Array = road.heights
		var reach: float = road.spec.flat + road.spec.blend + 1.0
		var at := 0
		while at < points.size() - 1:
			var to := mini(at + stride, points.size() - 1)
			var a := points[at]
			var b := points[to]
			var piece := _ax.size()
			_ax.append(a.x)
			_az.append(a.y)
			_ex.append(b.x - a.x)
			_ez.append(b.y - a.y)
			_inv.append(1.0 / maxf((b - a).length_squared(), 0.0001))
			_ya.append(levels[at])
			_yb.append(levels[to])
			_kind.append(0 if road.kind == "paved" else 1)
			var low := Vector2(minf(a.x, b.x) - reach, minf(a.y, b.y) - reach)
			var high := Vector2(maxf(a.x, b.x) + reach, maxf(a.y, b.y) + reach)
			var size := CELL * SPACING
			for cell_z in range(maxi(int((low.y + HALF) / size), 0), mini(int((high.y + HALF) / size), CELLS - 1) + 1):
				for cell_x in range(maxi(int((low.x + HALF) / size), 0), mini(int((high.x + HALF) / size), CELLS - 1) + 1):
					var cell := cell_z * CELLS + cell_x
					if not lists.has(cell):
						lists[cell] = PackedInt32Array()
					lists[cell].append(piece)
			at = to
	for cell: int in lists:
		_cells[cell] = lists[cell]


func _finish_region(index: int) -> void:
	@warning_ignore("integer_division")
	var region_z := index / ACROSS
	var region_x := index % ACROSS
	var count := REGION * REGION
	var land := PackedFloat32Array()
	land.resize(count)
	var cover := PackedByteArray()
	cover.resize(count)
	# Everything read below is held here first: a thread that reaches into the object for
	# each number shares its counters with the other threads, and they all slow down.
	var base_map := _base
	var wild_map := _wild
	var woods_map := _woods
	var patch_map := _patch
	var detail := _detail
	var ax := _ax
	var az := _az
	var ex := _ex
	var ez := _ez
	var inv := _inv
	var ya := _ya
	var yb := _yb
	var kinds := _kind
	var cells := _cells
	var concrete := _concrete.duplicate()
	var flats := PackedFloat32Array([Layout.PAVED.flat, Layout.DIRT.flat])
	var blends := PackedFloat32Array([Layout.PAVED.blend, Layout.DIRT.blend])
	var paints := PackedFloat32Array([Layout.PAVED.half + Layout.PAVED.shoulder + 2.5, Layout.DIRT.half + Layout.DIRT.shoulder + 2.5])
	var origin_col := region_x * REGION
	var origin_row := region_z * REGION
	# Small bumps, less of them the leveller the land.
	for row in REGION:
		var z := -HALF + (origin_row + row) * SPACING
		var from := (origin_row + row) * SIDE + origin_col
		var to := row * REGION
		for col in REGION:
			var wild := wild_map[from + col]
			var height := base_map[from + col]
			if wild > 0.004:
				height += detail.get_noise_2d(-HALF + (origin_col + col) * SPACING, z) * (0.1 + wild * 1.1) 						* minf(minf(wild * 12.0, height * 0.2), 1.0)
			land[to + col] = height
	# Roads: the land near one is brought to the road's own height, in a cutting or on a bank.
	@warning_ignore("integer_division")
	var cells_across := REGION / CELL
	for cell_row in cells_across:
		for cell_col in cells_across:
			@warning_ignore("integer_division")
			var pieces := cells[(origin_row / CELL + cell_row) * CELLS + origin_col / CELL + cell_col]
			if pieces.is_empty():
				continue
			for row in range(cell_row * CELL, cell_row * CELL + CELL):
				var z := -HALF + (origin_row + row) * SPACING
				for col in range(cell_col * CELL, cell_col * CELL + CELL):
					var x := -HALF + (origin_col + col) * SPACING
					var least := 1.0e12
					var best := -1
					var best_t := 0.0
					for piece in pieces:
						var dx := x - ax[piece]
						var dz := z - az[piece]
						var t := clampf((dx * ex[piece] + dz * ez[piece]) * inv[piece], 0.0, 1.0)
						dx -= ex[piece] * t
						dz -= ez[piece] * t
						var d := dx * dx + dz * dz
						if d < least:
							least = d
							best = piece
							best_t = t
					var kind := kinds[best]
					var distance := sqrt(least)
					var flat := flats[kind]
					var blend := blends[kind]
					if distance >= flat + blend:
						continue
					var level := lerpf(ya[best], yb[best], best_t) - ROAD_DROP
					var i := row * REGION + col
					land[i] = lerpf(level, land[i], smoothstep(flat, flat + blend, distance))
					if distance < paints[kind]:
						# Grey only where the road itself hides it: the land's paint is 4 m coarse, and
						# grey teeth stuck out along every road. Beside it, bare earth.
						cover[i] = TRACK if kind == 1 else (PAVED if distance < 3.0 else VERGE)
					elif distance < flat + 9.0:
						cover[i] = CLEARED
	# Paint, from the height, the slope and what the land is used for.
	var control := PackedInt32Array()
	control.resize(count)
	var tint := PackedInt32Array()
	tint.resize(count)
	tint.fill(PLAIN)
	var blocks := PackedByteArray()
	blocks.resize(64)
	var grey := (SLATE << 27) | (SLATE << 22)
	var brown := (EARTH << 27) | (EARTH << 22)
	for row in REGION:
		var z := -HALF + (origin_row + row) * SPACING
		var from := (origin_row + row) * SIDE + origin_col
		var above := maxi(row - 1, 0) * REGION
		var below := mini(row + 1, REGION - 1) * REGION
		var here := row * REGION
		for col in REGION:
			var i := here + col
			var used := cover[i]
			if used == PAVED:
				control[i] = grey
				tint[i] = TARMAC
				continue
			if used == TRACK or used == VERGE:
				control[i] = brown
				continue
			var wild := wild_map[from + col]
			if wild < 0.02:
				# Level ground: grey under its concrete and bare earth round it, so no grass comes
				# up through it.
				var at := Vector2(-HALF + (origin_col + col) * SPACING, z)
				for slab: Rect2 in concrete:
					if slab.grow(5.0).has_point(at):
						used = PAVED if slab.grow(-4.0).has_point(at) else maxi(used, VERGE)
						if used == PAVED:
							break
				if used == PAVED or used == VERGE:
					cover[i] = used
					control[i] = grey if used == PAVED else brown
					if used == PAVED:
						tint[i] = TARMAC
					continue
			var height := land[i]
			var dx := land[here + mini(col + 1, REGION - 1)] - land[here + maxi(col - 1, 0)]
			var dz := land[below + col] - land[above + col]
			var slope := sqrt(dx * dx + dz * dz) * (0.5 / SPACING)
			var patch := patch_map[from + col]
			var base := MEADOW
			var over := EARTH
			var mix := 0.0
			if used == OPEN and wild > 0.12 and slope < 0.7 and height < TREE_LINE + patch * 30.0 					and woods_map[from + col] + (minf(wild, 1.0) - 0.62) * 0.75 > 0.2:
				cover[i] = FOREST
				base = EARTH
				over = MEADOW
				mix = 0.3 + patch * 0.15
				tint[i] = SHADE
				blocks[(row >> 6) * 8 + (col >> 6)] = 1
			elif patch > 0.12:
				mix = smoothstep(0.12, 0.5, patch) * 0.42
			if slope > 0.38 or height > TREE_LINE - 75.0:
				var rock := smoothstep(0.52, 1.0, slope + patch * 0.12) 						+ smoothstep(TREE_LINE - 40.0, TREE_LINE + 60.0, height + patch * 30.0) * 0.7
				if rock > 0.2:
					over = SLATE
					mix = smoothstep(0.2, 1.0, rock)
				var snow_line := SNOW_LINE + patch * 30.0
				if height > snow_line:
					base = SLATE
					over = SNOW
					mix = smoothstep(snow_line, snow_line + 45.0, height) * (1.0 - smoothstep(0.75, 1.25, slope))
			control[i] = (base << 27) | (over << 22) | (int(clampf(mix, 0.0, 1.0) * 255.0) << 14)
	_lock.lock()
	heights[index] = land
	controls[index] = control.to_byte_array()
	tints[index] = tint.to_byte_array()
	wooded[index] = blocks
	covers[index] = cover
	_lock.unlock()


# The finished land's height anywhere on the map (NAN beyond it).
func height_at(x: float, z: float) -> float:
	var fx := (x + HALF) / SPACING
	var fz := (z + HALF) / SPACING
	if fx < 0.0 or fz < 0.0 or fx > SIDE - 1.0 or fz > SIDE - 1.0:
		return NAN
	var col := mini(int(fx), SIDE - 2)
	var row := mini(int(fz), SIDE - 2)
	var tx := fx - col
	var tz := fz - row
	var a := _height(col, row)
	var b := _height(col + 1, row)
	var c := _height(col, row + 1)
	var d := _height(col + 1, row + 1)
	# The two triangles the solid ground has in each square (the physics engine cuts it from
	# b to c), so that this is the height a wheel finds and not up to 0.35 m off on a mountainside.
	if tx + tz <= 1.0:
		return a + (b - a) * tx + (c - a) * tz
	return d + (c - d) * (1.0 - tx) + (b - d) * (1.0 - tz)


func _height(col: int, row: int) -> float:
	@warning_ignore("integer_division")
	return heights[(row / REGION) * ACROSS + col / REGION][(row % REGION) * REGION + col % REGION]


func cover_at(x: float, z: float) -> int:
	var col := clampi(roundi((x + HALF) / SPACING), 0, SIDE - 1)
	var row := clampi(roundi((z + HALF) / SPACING), 0, SIDE - 1)
	@warning_ignore("integer_division")
	return covers[(row / REGION) * ACROSS + col / REGION][(row % REGION) * REGION + col % REGION]


# A number that is the same on every computer that made the same land.
func fingerprint() -> String:
	var context := HashingContext.new()
	context.start(HashingContext.HASH_SHA256)
	for index in heights.size():
		context.update(heights[index].to_byte_array())
		context.update(controls[index])
	return context.finish().hex_encode().left(16)
