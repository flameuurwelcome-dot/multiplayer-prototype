extends Node3D

## The Mega Map's city: a grid of streets with sidewalks, about 110 blocks of buildings that
## get taller towards the middle, parking lots, and four landmarks (a tower with a spire, a
## domed hall on a square, an observation tower and an arena). None of it is stored: `plan()`
## works every building out from the seed, so each computer builds the same city, collision
## included.
##
## What keeps it cheap to draw:
##   - Two shared materials draw the buildings and paving. Facades tile three scanned surfaces.
##   - The blocks are grouped in districts 400 m square. A district's buildings are one mesh:
##     in full (parapets, things on the roofs, shadows) only within NEAR of the camera, a
##     plainer one beyond that, and from SKYLINE away the whole city is a single mesh.
##   - All the streets are one mesh and all the sidewalks another.
##   - What stands behind a building is not drawn: every large building is an occluder, used
##     while the camera is near the city.
##   - What is solid is a box for each part of a building, not its mesh.

const Layout := preload("res://scripts/world/mega/mega_layout.gd")
const Surfaces := preload("res://scripts/world/surfaces.gd")
const FACADE := preload("res://scripts/world/mega/mega_building.gdshader")
const CONCRETE := preload("res://assets/textures/garage/concrete_wall_009_color.jpg")
const BRICK := preload("res://assets/textures/red_bricks_04_diff_1k.jpg")
const STEEL := preload("res://assets/textures/corrugated_iron_02_diff_1k.jpg")
const PAVING := preload("res://scripts/world/mega/mega_paving.gdshader")

const SOLID := 1 # the collision layer and mask of the map's ground
const KERB := 0.14 # m: the sidewalks stand this far above the street
const GROUND := 4.6 # the height of a ground floor and of the floors above it, as the shader has them
const STOREY := 3.6
const PARAPET := 0.9 # the wall round a roof
const NEAR := 520.0 # from a district's middle: nearer than this its buildings are drawn in full
const SKYLINE := 2600.0 # from the city's middle: beyond this all of it is one mesh
const DISTRICT := Vector2i(2, 4) # blocks each way in a district
const OCCLUDE_WITHIN := 1500.0 # of the city's middle: the occluders are used when the camera is this near
const GROUND_LAYER := 2 # the streets and sidewalks are on a layer of their own, which the street lamps' real lights leave alone

enum { GLASS, MASONRY, RIBBON, SHED, FLATS, ROOF, PLAIN, CIVIC } # how a wall is painted (the shader's styles)
enum { BUILT, PARKING, SPIRE, HALL, NEEDLE, ARENA } # what stands on a block
enum { BOX, ROUND, WEDGE } # the shapes buildings are made of
# What a piece of the city's floor is, as the paving shader tells them apart (COLOR.r).
const WALK := Color(1.0, 1.0, 1.0)
const SQUARE := Color(0.75, 1.0, 1.0)
const LAWN := Color(0.5, 1.0, 1.0)
const BAYS := Color(0.0, 1.0, 1.0)
# The blocks (column from the west, row from the north) the landmarks stand on.
const LANDMARKS := {Vector2i(3, 7): SPIRE, Vector2i(3, 8): HALL, Vector2i(1, 4): NEEDLE, Vector2i(5, 12): ARENA}
const TINTS := {
	GLASS: [Color(0.07, 0.12, 0.17), Color(0.08, 0.15, 0.15), Color(0.15, 0.12, 0.08), Color(0.05, 0.055, 0.065),
		Color(0.12, 0.17, 0.22), Color(0.1, 0.14, 0.12)],
	MASONRY: [Color(0.3, 0.13, 0.09), Color(0.42, 0.35, 0.26), Color(0.5, 0.47, 0.41), Color(0.27, 0.27, 0.28),
		Color(0.38, 0.21, 0.14), Color(0.2, 0.14, 0.11), Color(0.46, 0.4, 0.33)],
	RIBBON: [Color(0.55, 0.54, 0.51), Color(0.44, 0.44, 0.46), Color(0.62, 0.58, 0.5), Color(0.36, 0.38, 0.4)],
	SHED: [Color(0.36, 0.39, 0.42), Color(0.24, 0.31, 0.37), Color(0.44, 0.41, 0.35), Color(0.33, 0.24, 0.2),
		Color(0.5, 0.5, 0.48)],
	FLATS: [Color(0.54, 0.49, 0.42), Color(0.48, 0.35, 0.29), Color(0.6, 0.57, 0.5), Color(0.38, 0.41, 0.45),
		Color(0.5, 0.44, 0.3)],
}

var map_seed := 0
var occlude := true # the tests switch this off to see what the occluders are worth
var counts := {} # how much was built, for the tests and the log
var made := {} # the plan it was built from
var facade: ShaderMaterial # what paints every wall
var night := 0.0 # 0 by day, 1 at night: the lit windows and the street lamps go by it

var _paved: Array[ShaderMaterial] = []
var _middle := Vector2.ZERO
var _occluding := false
var _wait := 0.0


# ---------------------------------------------------------------------------
# The plan: every block, building and piece of sidewalk, from the seed alone
# ---------------------------------------------------------------------------

# {blocks, solids, walks}. A solid is one box, round body or wedge of a building, in metres
# with heights measured from the street; a walk is a rectangle of sidewalk, square, lawn or
# parking lot.
static func plan(seed_number: int) -> Dictionary:
	var columns := int(round(Layout.TOWN.size.x / Layout.TOWN_BLOCK.x))
	var rows := int(round(Layout.TOWN.size.y / Layout.TOWN_BLOCK.y))
	var middle := Layout.TOWN.get_center()
	var halves := Vector2(Layout.AVENUE.half, Layout.STREET.half)
	var blocks: Array[Dictionary] = []
	var solids: Array[Dictionary] = []
	var walks: Array[Dictionary] = []
	for row in rows:
		for col in columns:
			var random := RandomNumberGenerator.new()
			random.seed = seed_number * 977 + (row * 31 + col) * 7919 + 13
			var rect := Rect2(Layout.TOWN.position + Vector2(col, row) * Layout.TOWN_BLOCK + halves, Layout.TOWN_BLOCK - 2.0 * halves)
			var away := Vector2(rect.get_center().x - middle.x, (rect.get_center().y - middle.y) / 1.15).length()
			var kind: int = LANDMARKS.get(Vector2i(col, row), BUILT)
			if kind == BUILT and away > 430.0 and random.randf() < 0.13:
				kind = PARKING
			@warning_ignore("integer_division")
			var block := {"col": col, "row": row, "rect": rect, "kind": kind, "district": (row / DISTRICT.y) * 100 + col / DISTRICT.x,
				# Buildings here are up to about this tall: 180 m in the middle, 15 m at the edge.
				"tall": 14.0 + 165.0 * exp(-pow(away / 400.0, 2.0))}
			blocks.append(block)
			var first := solids.size()
			match kind:
				BUILT:
					_build(block, random, solids, col == columns - 1)
					walks.append({"rect": rect, "what": WALK, "raised": true})
				PARKING:
					_parking(rect, walks)
				SPIRE:
					_spire(rect.get_center(), solids)
					walks.append({"rect": rect, "what": SQUARE, "raised": true})
				HALL:
					_hall(rect.get_center(), solids)
					walks.append({"rect": rect, "what": SQUARE, "raised": true})
				NEEDLE:
					_needle(rect.get_center(), solids)
					walks.append({"rect": rect, "what": SQUARE, "raised": true})
				ARENA:
					_arena(rect, solids, walks)
			for index in range(first, solids.size()):
				solids[index].district = block.district
				solids[index].block = blocks.size() - 1
	# A sidewalk round the outside of the outermost streets, open where the roads come in.
	var kerb := Layout.TOWN.grow_individual(halves.x, halves.y, halves.x, halves.y)
	var edge := Layout.town_ground()
	var links: Array = Layout.TOWN_LINKS
	_strip(Rect2(edge.position.x, edge.position.y, kerb.position.x - edge.position.x, edge.size.y), false, [links[0]], walks)
	_strip(Rect2(kerb.end.x, edge.position.y, edge.end.x - kerb.end.x, edge.size.y), false, [], walks)
	_strip(Rect2(kerb.position.x, edge.position.y, kerb.size.x, kerb.position.y - edge.position.y), true, [links[1]], walks)
	_strip(Rect2(kerb.position.x, kerb.end.y, kerb.size.x, edge.end.y - kerb.end.y), true, [links[2]], walks)
	return {"blocks": blocks, "solids": solids, "walks": walks}


# The same plan gives the same number on every computer.
static func fingerprint(made: Dictionary) -> String:
	var context := HashingContext.new()
	context.start(HashingContext.HASH_SHA256)
	context.update(var_to_bytes(made.solids))
	context.update(var_to_bytes(made.walks))
	return context.finish().hex_encode().left(16)


static func _box(rect: Rect2, low: float, high: float, style: int, colour: Color, own: float, more := {}) -> Dictionary:
	var solid := {"shape": BOX, "rect": rect, "low": low, "high": high, "style": style, "colour": colour, "own": own,
		"roof": true, "parapet": true, "detail": false, "solid": true, "district": 0}
	solid.merge(more, true)
	return solid


# A round or many-sided body: `wide` across at the bottom (radius), `narrow` at the top.
static func _round(at: Vector2, low: float, high: float, wide: float, narrow: float, sides: int, style: int, colour: Color, more := {}) -> Dictionary:
	var solid := {"shape": ROUND, "at": at, "low": low, "high": high, "wide": wide, "narrow": narrow, "sides": sides, "turn": 0.0,
		"stretch": Vector2.ONE, "style": style, "colour": colour, "own": 0.37, "roof": true, "smooth": false, "detail": false,
		"solid": true, "district": 0}
	solid.merge(more, true)
	return solid


static func _tint(style: int, random: RandomNumberGenerator) -> Color:
	var choice: Array = TINTS[style]
	var colour: Color = choice[random.randi() % choice.size()]
	var shade := random.randf_range(0.85, 1.15) * (1.0 if style == GLASS else 0.72)
	return Color(colour.r * shade, colour.g * shade, colour.b * shade)


# One block of ordinary buildings: lots side by side along it, most of them cut in two, one
# facing the street to the north and one the street to the south.
static func _build(block: Dictionary, random: RandomNumberGenerator, solids: Array[Dictionary], industrial: bool) -> void:
	var rect: Rect2 = block.rect
	var inner := rect.grow_individual(-Layout.AVENUE.walk, -Layout.STREET.walk, -Layout.AVENUE.walk, -Layout.STREET.walk)
	var tall: float = block.tall
	var depth := inner.size.y * 0.5
	var x := inner.position.x
	while x < inner.end.x - 1.0:
		var wide := random.randf_range(22.0, 44.0)
		if industrial:
			wide = random.randf_range(44.0, 88.0)
		elif tall > 90.0:
			wide = random.randf_range(34.0, 58.0)
		wide = snappedf(wide, 0.5)
		if inner.end.x - (x + wide) < 20.0:
			wide = inner.end.x - x
		var whole := random.randf() < (0.5 if industrial else 0.4)
		if whole and wide > 30.0 and (industrial or tall > 90.0):
			_raise(Rect2(x, inner.position.y, wide, inner.size.y), 0, tall, industrial, random, solids)
		else:
			for side in 2:
				var lot := Rect2(x, inner.position.y + side * depth, wide, depth)
				if wide > 36.0 and tall < 60.0 and random.randf() < 0.45:
					var cut := snappedf(wide * random.randf_range(0.4, 0.6), 0.5)
					_raise(Rect2(lot.position, Vector2(cut, depth)), side + 1, tall, industrial, random, solids)
					_raise(Rect2(lot.position + Vector2(cut, 0.0), Vector2(wide - cut, depth)), side + 1, tall, industrial, random, solids)
				else:
					_raise(lot, side + 1, tall, industrial, random, solids)
		x += wide


# A building on its lot. `front` says which street it faces: 1 the one to the north, 2 the
# one to the south, 0 both (it takes the block's whole depth).
static func _raise(lot: Rect2, front: int, tall: float, industrial: bool, random: RandomNumberGenerator, solids: Array[Dictionary]) -> void:
	var own := random.randf()
	var share := lerpf(0.35, 1.0, pow(random.randf(), 1.4))
	var floors := maxi(int(round((tall * share - GROUND) / STOREY)), 0)
	if industrial:
		floors = random.randi_range(1, 2)
	var high := GROUND + floors * STOREY
	var footprint := lot
	# A yard behind a low building, and an alley beside one now and then.
	var yard := snappedf(random.randf_range(4.0, 14.0), 0.5)
	if front != 0 and floors <= 4 and random.randf() < 0.55:
		footprint.size.y -= yard
		if front == 2:
			footprint.position.y += yard
	if random.randf() < 0.14 and footprint.size.x > 26.0:
		footprint.size.x -= 3.5
	var pick := random.randf()
	var style := MASONRY
	if industrial:
		style = SHED
	elif floors >= 13:
		style = GLASS if pick < 0.72 else RIBBON
	elif floors >= 5:
		style = MASONRY if pick < 0.35 else (RIBBON if pick < 0.55 else (GLASS if pick < 0.75 else FLATS))
	else:
		style = MASONRY if pick < 0.5 else (FLATS if pick < 0.86 else SHED)
	var colour := _tint(style, random)
	var step := random.randf()
	var inset := random.randf_range(3.0, 7.0)
	var slide := random.randf()
	var top := footprint
	if floors < 13:
		solids.append(_box(footprint, 0.0, high, style, colour, own))
		# The top two floors set back from the walls on some.
		if floors >= 6 and step < 0.3 and minf(footprint.size.x, footprint.size.y) > 20.0:
			solids[solids.size() - 1].high = high - 2.0 * STOREY
			top = footprint.grow(-3.0)
			solids.append(_box(top, high - 2.0 * STOREY, high, style, colour, own))
	else:
		# A tower on a podium that fills the lot.
		var podium := GROUND + (1 + int(slide * 2.99)) * STOREY
		solids.append(_box(footprint, 0.0, podium, RIBBON if style == GLASS and pick < 0.3 else style, colour, own))
		top = footprint.grow(-inset)
		# Not a thin slab: no more than 1.8 times as long as it is wide.
		if top.size.x > top.size.y * 1.8:
			var keep := top.size.y * 1.8
			top.position.x += (top.size.x - keep) * slide
			top.size.x = keep
		elif top.size.y > top.size.x * 1.8:
			var keep := top.size.x * 1.8
			top.position.y += (top.size.y - keep) * slide
			top.size.y = keep
		if floors >= 28 and step < 0.6:
			var crown := GROUND + int(floors * lerpf(0.62, 0.85, slide)) * STOREY
			solids.append(_box(top, podium, crown, style, colour, own))
			top = top.grow(-lerpf(2.5, 5.0, step))
			solids.append(_box(top, crown, high, style, colour, own))
		else:
			solids.append(_box(top, podium, high, style, colour, own))
	# Plant on the roof.
	var things := random.randi_range(1, 2)
	var room := top.size - Vector2(5.0, 5.0)
	for thing in things:
		var size := Vector2(random.randf_range(3.0, 7.0), random.randf_range(3.0, 6.0))
		var place := Vector2(random.randf(), random.randf())
		var rise := random.randf_range(2.0, 4.5)
		if floors >= 3 and room.x > size.x + 2.0 and room.y > size.y + 2.0:
			solids.append(_box(Rect2(top.position + Vector2(2.5, 2.5) + (room - size) * place, size), high, high + rise, PLAIN,
					Color(0.13, 0.135, 0.14), own, {"parapet": false, "detail": true, "solid": false}))


# A parking lot: asphalt with painted bays, a sidewalk round it, a way in from each street.
static func _parking(rect: Rect2, walks: Array[Dictionary]) -> void:
	walks.append({"rect": rect, "what": BAYS, "raised": false})
	var deep: float = Layout.STREET.walk
	var wide: float = Layout.AVENUE.walk
	var gate := Rect2(rect.position.x + rect.size.x * 0.25 - 3.5, rect.position.y - 1.0, 7.0, deep + 2.0)
	_strip(Rect2(rect.position, Vector2(rect.size.x, deep)), true, [gate], walks)
	gate.position = Vector2(rect.position.x + rect.size.x * 0.75 - 3.5, rect.end.y - deep - 1.0)
	_strip(Rect2(rect.position.x, rect.end.y - deep, rect.size.x, deep), true, [gate], walks)
	_strip(Rect2(rect.position.x, rect.position.y + deep, wide, rect.size.y - 2.0 * deep), false, [], walks)
	_strip(Rect2(rect.end.x - wide, rect.position.y + deep, wide, rect.size.y - 2.0 * deep), false, [], walks)


# A strip of raised sidewalk, left open where a `gap` crosses it. `along_x` says which way it runs.
static func _strip(rect: Rect2, along_x: bool, gaps: Array, walks: Array[Dictionary]) -> void:
	var from := rect.position.x if along_x else rect.position.y
	var to := rect.end.x if along_x else rect.end.y
	var cuts := [from]
	for gap: Rect2 in gaps:
		cuts.append(gap.position.x if along_x else gap.position.y)
		cuts.append(gap.end.x if along_x else gap.end.y)
	cuts.append(to)
	for piece in range(0, cuts.size(), 2):
		var a: float = cuts[piece]
		var b: float = cuts[piece + 1]
		if b - a > 0.05:
			walks.append({"rect": Rect2(a, rect.position.y, b - a, rect.size.y) if along_x else Rect2(rect.position.x, a, rect.size.x, b - a),
				"what": WALK, "raised": true})


# The tallest building: four tiers of glass, a pointed roof and a mast, between two lower wings.
static func _spire(at: Vector2, solids: Array[Dictionary]) -> void:
	var glass := Color(0.1, 0.16, 0.2)
	for tier: Array in [[56.0, 0, 12], [44.0, 12, 32], [32.0, 32, 48], [22.0, 48, 58]]: # width, from which floor, to which
		var low: float = 0.0 if tier[1] == 0 else GROUND + tier[1] * STOREY
		solids.append(_box(Rect2(at - Vector2(tier[0], tier[0]) * 0.5, Vector2(tier[0], tier[0])), low, GROUND + tier[2] * STOREY, GLASS, glass, 0.61))
	var top := GROUND + 58.0 * STOREY
	solids[solids.size() - 1].parapet = false
	solids.append(_round(at, top, top + 26.0, 11.0 * sqrt(2.0), 0.0, 4, PLAIN, Color(0.13, 0.24, 0.22), {"turn": PI / 4.0}))
	solids.append(_round(at, top + 26.0, top + 60.0, 0.7, 0.15, 6, PLAIN, Color(0.3, 0.3, 0.31), {"solid": false}))
	for side: float in [-1.0, 1.0]:
		solids.append(_box(Rect2(at.x + side * 62.0 - 21.0, at.y - 30.0, 42.0, 60.0), 0.0, GROUND + 16.0 * STOREY, RIBBON,
				Color(0.34, 0.34, 0.33), 0.3 + side * 0.1))


# The hall: stone, with a copper dome on a drum, and steps up to a row of columns under a
# gable. It stands at the south side of its square and faces north, to the middle of the city.
static func _hall(at: Vector2, solids: Array[Dictionary]) -> void:
	var stone := Color(0.36, 0.33, 0.27)
	var pale := Color(0.45, 0.425, 0.365)
	var copper := Color(0.1, 0.27, 0.22)
	var body := Rect2(at.x - 46.0, at.y - 4.0, 92.0, 40.0)
	var roof := GROUND + 3.0 * STOREY
	var mid := body.get_center()
	var front := body.position.y
	solids.append(_box(body, 0.0, roof, CIVIC, stone, 0.33))
	solids.append(_round(mid, roof, roof + 9.0, 15.0, 15.0, 20, CIVIC, stone, {"roof": false, "smooth": true, "own": 0.33}))
	for ring in 4:
		var a := ring * PI / 8.0
		var b := (ring + 1) * PI / 8.0
		solids.append(_round(mid, roof + 9.0 + 15.0 * sin(a), roof + 9.0 + 15.0 * sin(b), 15.0 * cos(a), 15.0 * cos(b), 20, PLAIN, copper,
				{"roof": false, "smooth": true}))
	solids.append(_round(mid, roof + 24.0, roof + 28.0, 1.6, 1.6, 8, PLAIN, pale, {"roof": false, "solid": false}))
	solids.append(_round(mid, roof + 28.0, roof + 31.5, 2.0, 0.0, 8, PLAIN, copper, {"solid": false}))
	# Three steps, each low enough to walk up.
	for step in 3:
		solids.append(_box(Rect2(mid.x - 23.0 + step * 0.5, front - 8.6 + step * 0.5, 46.0 - step, 8.6 - step * 0.5), 0.0, 0.25 * (step + 1),
				PLAIN, pale, 0.0, {"parapet": false}))
	for column in 8:
		solids.append(_round(Vector2(mid.x - 17.5 + column * 5.0, front - 4.2), 0.75, 11.0, 0.8, 0.68, 10, PLAIN, pale,
				{"roof": false, "smooth": true, "detail": true}))
	var beam := Rect2(mid.x - 20.5, front - 5.6, 41.0, 5.6)
	solids.append(_box(beam, 11.0, 13.4, PLAIN, pale, 0.0, {"parapet": false}))
	var gable := PackedVector3Array()
	for height: float in [13.4, 19.0]:
		for corner: Vector2 in [beam.position, Vector2(beam.end.x, beam.position.y), beam.end, Vector2(beam.position.x, beam.end.y)]:
			gable.append(Vector3(corner.x if height < 14.0 else mid.x, height, corner.y))
	solids.append({"shape": WEDGE, "points": gable, "style": PLAIN, "colour": pale, "top": pale, "own": 0.0, "detail": false, "solid": true,
		"district": 0})
	for door in 3:
		solids.append(_box(Rect2(mid.x - 9.5 + door * 8.0, front - 0.15, 3.0, 0.15), 0.75, 5.4, PLAIN, Color(0.03, 0.026, 0.022), 0.0,
				{"parapet": false, "detail": true, "solid": false}))


# The observation tower: a concrete shaft, a round deck with windows near the top, a mast.
static func _needle(at: Vector2, solids: Array[Dictionary]) -> void:
	var concrete := Color(0.3, 0.295, 0.28)
	var deck := GROUND + 60.0 * STOREY # the deck's two floors line up with the windows the shader draws
	solids.append(_round(at, 0.0, GROUND + STOREY, 22.0, 22.0, 24, GLASS, Color(0.08, 0.14, 0.16), {"smooth": true}))
	solids.append(_round(at, 0.0, deck - 8.6, 8.5, 4.5, 14, PLAIN, concrete, {"roof": false, "smooth": true}))
	solids.append(_round(at, deck - 8.6, deck, 4.5, 20.0, 24, PLAIN, concrete, {"roof": false, "smooth": true}))
	solids.append(_round(at, deck, deck + 2.0 * STOREY, 20.0, 20.0, 24, GLASS, Color(0.1, 0.16, 0.2), {"roof": false, "smooth": true}))
	solids.append(_round(at, deck + 2.0 * STOREY, deck + 12.0, 20.0, 11.0, 24, PLAIN, Color(0.16, 0.165, 0.18), {"smooth": true}))
	solids.append(_round(at, deck + 12.0, deck + 42.0, 3.6, 2.4, 10, PLAIN, concrete, {"smooth": true}))
	solids.append(_round(at, deck + 42.0, deck + 92.0, 0.9, 0.15, 6, PLAIN, Color(0.55, 0.12, 0.08), {"solid": false}))


# The arena: an oval of stands round a pitch, open to the sky, with four ways in.
static func _arena(rect: Rect2, solids: Array[Dictionary], walks: Array[Dictionary]) -> void:
	var at := rect.get_center()
	var outer := Vector2(84.0, 39.0)
	var pitch := Vector2(54.0, 21.0)
	var sides := 32
	for index in sides:
		if index % 8 == 0:
			continue # a way in
		var points := PackedVector3Array()
		for top: float in [0.0, 1.0]:
			for corner: Array in [[outer, -0.5], [outer, 0.5], [pitch, 0.5], [pitch, -0.5]]:
				var angle: float = TAU * (index + corner[1]) / sides
				var reach: Vector2 = corner[0]
				points.append(Vector3(at.x + cos(angle) * reach.x, top * (22.0 if reach == outer else 2.6), at.y + sin(angle) * reach.y))
		solids.append({"shape": WEDGE, "points": points, "style": RIBBON, "colour": Color(0.32, 0.32, 0.31), "top": Color(0.06, 0.11, 0.24),
			"own": 0.52, "detail": false, "solid": true, "district": 0})
	var lawn := Rect2(at - Vector2(36.0, 14.0), Vector2(72.0, 28.0))
	walks.append({"rect": lawn, "what": LAWN, "raised": true})
	for piece: Rect2 in [Rect2(rect.position, Vector2(rect.size.x, lawn.position.y - rect.position.y)),
			Rect2(rect.position.x, lawn.end.y, rect.size.x, rect.end.y - lawn.end.y),
			Rect2(rect.position.x, lawn.position.y, lawn.position.x - rect.position.x, lawn.size.y),
			Rect2(lawn.end.x, lawn.position.y, rect.end.x - lawn.end.x, lawn.size.y)]:
		walks.append({"rect": piece, "what": SQUARE, "raised": true})


# ---------------------------------------------------------------------------
# Meshes
# ---------------------------------------------------------------------------

# Collects faces for one mesh. Corners are given in the city's own space: x and z as on the
# map, y the height above the street.
class Batch:
	var origin := Vector3.ZERO
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var uv2s := PackedVector2Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()

	# A flat four-sided face that looks away from `inside`. a and b are its lower corners, c
	# is over b and d over a. `plan_uv` gives it its place on the map as UV instead of its
	# place on the wall (roofs and floors).
	func face(a: Vector3, b: Vector3, c: Vector3, d: Vector3, inside: Vector3, style: int, colour: Color, plan_uv := false) -> void:
		var normal := (b - a).cross(d - a).normalized()
		var turned := normal.dot((a + c) * 0.5 - inside) < 0.0
		if turned:
			normal = -normal
		var span := a.distance_to(b)
		var base := vertices.size()
		for corner: Vector3 in [a, b, c, d]:
			vertices.append(corner - origin)
			normals.append(normal)
			colors.append(colour)
			uv2s.append(Vector2(style, span))
			if plan_uv:
				uvs.append(Vector2(corner.x, corner.z))
		if not plan_uv:
			uvs.append_array(PackedVector2Array([Vector2(0.0, a.y), Vector2(span, b.y), Vector2(span, c.y), Vector2(0.0, d.y)]))
		# Front faces go clockwise.
		if turned:
			indices.append_array(PackedInt32Array([base, base + 1, base + 2, base, base + 2, base + 3]))
		else:
			indices.append_array(PackedInt32Array([base, base + 2, base + 1, base, base + 3, base + 2]))

	# The four walls of a box, facing out (or in, for the inside of a parapet).
	func walls(rect: Rect2, low: float, high: float, style: int, colour: Color, inward := false) -> void:
		var x0 := rect.position.x
		var x1 := rect.end.x
		var z0 := rect.position.y
		var z1 := rect.end.y
		var mid := Vector3((x0 + x1) * 0.5, (low + high) * 0.5, (z0 + z1) * 0.5)
		for wall: Array in [[x0, z1, x1, z1], [x1, z0, x0, z0], [x1, z1, x1, z0], [x0, z0, x0, z1]]:
			var a := Vector3(wall[0], low, wall[1])
			var b := Vector3(wall[2], low, wall[3])
			var inside := mid
			if inward:
				inside = (a + b) * 0.5 + ((a + b) * 0.5 - mid) * 2.0
				inside.y = mid.y
			face(a, b, Vector3(b.x, high, b.z), Vector3(a.x, high, a.z), inside, style, colour)

	# A level rectangle seen from above.
	func top(rect: Rect2, high: float, style: int, colour: Color) -> void:
		var x0 := rect.position.x
		var x1 := rect.end.x
		var z0 := rect.position.y
		var z1 := rect.end.y
		face(Vector3(x0, high, z1), Vector3(x1, high, z1), Vector3(x1, high, z0), Vector3(x0, high, z0),
				Vector3(x0, high - 1.0, z0), style, colour, true)

	# The side of a round or many-sided body, and its lid if it has one.
	func around(solid: Dictionary, colour: Color, sides: int) -> void:
		var at: Vector2 = solid.at
		var stretch: Vector2 = solid.stretch
		var low: float = solid.low
		var high: float = solid.high
		var wide: float = solid.wide
		var narrow: float = solid.narrow
		var girth := TAU * maxf(wide, narrow)
		var lean := atan2(wide - narrow, high - low)
		for index in sides:
			var base := vertices.size()
			for corner: Array in [[index, wide, low], [index + 1, wide, low], [index + 1, narrow, high], [index, narrow, high]]:
				var angle: float = solid.turn + TAU * corner[0] / sides
				var out := Vector3(cos(angle), 0.0, sin(angle))
				vertices.append(Vector3(at.x + out.x * corner[1] * stretch.x, corner[2], at.y + out.z * corner[1] * stretch.y) - origin)
				if not solid.smooth:
					angle = solid.turn + TAU * (index + 0.5) / sides
					out = Vector3(cos(angle), 0.0, sin(angle))
				normals.append((out * cos(lean) + Vector3.UP * sin(lean)).normalized())
				uvs.append(Vector2(girth * corner[0] / sides, corner[2]))
				uv2s.append(Vector2(solid.style, girth))
				colors.append(colour)
			indices.append_array(PackedInt32Array([base, base + 1, base + 2, base, base + 2, base + 3]))
		if solid.roof and narrow > 0.05:
			var base := vertices.size()
			for index in sides + 1:
				var angle: float = solid.turn + TAU * index / sides
				var spot := Vector3(at.x + cos(angle) * narrow * stretch.x, high, at.y + sin(angle) * narrow * stretch.y)
				if index == sides:
					spot = Vector3(at.x, high, at.y)
				vertices.append(spot - origin)
				normals.append(Vector3.UP)
				uvs.append(Vector2(spot.x, spot.z))
				uv2s.append(Vector2(ROOF, 1.0))
				colors.append(Color(0.09, 0.09, 0.095, colour.a))
			for index in sides:
				indices.append_array(PackedInt32Array([base + sides, base + index, base + (index + 1) % sides]))

	func mesh(material: Material) -> ArrayMesh:
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = vertices
		arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_TEX_UV] = uvs
		arrays[Mesh.ARRAY_TEX_UV2] = uv2s
		arrays[Mesh.ARRAY_COLOR] = colors
		arrays[Mesh.ARRAY_INDEX] = indices
		var made := ArrayMesh.new()
		made.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		made.surface_set_material(0, material)
		return made


# One solid's faces. `full` adds what is only seen from near: the wall round a roof.
static func _shape(batch: Batch, solid: Dictionary, full: bool) -> void:
	var colour: Color = solid.colour
	colour.a = solid.own
	match solid.shape:
		BOX:
			var rect: Rect2 = solid.rect
			var high: float = solid.high
			var brim: float = high + (PARAPET if solid.parapet else 0.0)
			var felt := Color(0.05, 0.05, 0.055).lerp(Color(0.16, 0.155, 0.145), fposmod(solid.own * 7.0, 1.0))
			felt.a = solid.own
			batch.walls(rect, solid.low, brim, solid.style, colour)
			if not solid.roof:
				return
			if full and solid.parapet:
				var within := rect.grow(-0.35)
				var dark := Color(colour.r * 0.75, colour.g * 0.75, colour.b * 0.75, colour.a)
				batch.top(within, high, ROOF, felt)
				batch.walls(within, high, brim, PLAIN, dark, true)
				for edge: Array in [[rect.position, Vector2(rect.end.x, rect.position.y)], [Vector2(rect.end.x, rect.position.y), rect.end],
						[rect.end, Vector2(rect.position.x, rect.end.y)], [Vector2(rect.position.x, rect.end.y), rect.position]]:
					var a: Vector2 = edge[0]
					var b: Vector2 = edge[1]
					var middle := rect.get_center()
					var c := b + (middle - b).sign() * 0.35
					var d := a + (middle - a).sign() * 0.35
					batch.face(Vector3(a.x, brim, a.y), Vector3(b.x, brim, b.y), Vector3(c.x, brim, c.y), Vector3(d.x, brim, d.y),
							Vector3(middle.x, brim - 1.0, middle.y), PLAIN, dark, true)
			else:
				batch.top(rect, brim, ROOF if solid.style != PLAIN else PLAIN, felt if solid.style != PLAIN else colour)
		ROUND:
			@warning_ignore("integer_division")
			batch.around(solid, colour, solid.sides if full or solid.sides <= 8 else solid.sides / 2)
		WEDGE:
			var p: PackedVector3Array = solid.points
			var inside := (p[0] + p[2] + p[4] + p[6]) * 0.25
			var seats: Color = solid.top
			seats.a = solid.own
			batch.face(p[0], p[1], p[5], p[4], inside, solid.style, colour)
			batch.face(p[1], p[2], p[6], p[5], inside, PLAIN, colour)
			batch.face(p[2], p[3], p[7], p[6], inside, PLAIN, colour)
			batch.face(p[3], p[0], p[4], p[7], inside, PLAIN, colour)
			batch.face(p[4], p[5], p[6], p[7], inside, PLAIN, seats, true)


func _ready() -> void:
	var started := Time.get_ticks_usec()
	var level: float = Layout.CITY.level
	_middle = Layout.TOWN.get_center()
	if made.is_empty():
		made = plan(map_seed)
	_lay_streets(level)
	_lay_walks(made.walks, level)
	_raise_buildings(made, level)
	counts.blocks = made.blocks.size()
	counts.solids = made.solids.size()
	counts.ms = (Time.get_ticks_usec() - started) / 1000.0


func _body(body_name: String, surface: int) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = body_name
	body.collision_layer = SOLID
	body.collision_mask = SOLID
	body.set_meta(&"surface", surface)
	add_child(body)
	return body


func _paving(kind: int) -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = PAVING
	material.set_shader_parameter("kind", kind)
	material.set_shader_parameter("half_width", Layout.PAVED.half)
	material.set_shader_parameter("town", Vector4(Layout.TOWN.position.x, Layout.TOWN.position.y, Layout.TOWN_BLOCK.x, Layout.TOWN_BLOCK.y))
	material.set_shader_parameter("town_last", (Layout.TOWN.size / Layout.TOWN_BLOCK).round())
	material.set_shader_parameter("town_half", Vector2(Layout.AVENUE.half, Layout.STREET.half))
	_paved.append(material)
	return material


func _show(batch: Batch, material: Material, level: float, shadows: bool) -> MeshInstance3D:
	var look := MeshInstance3D.new()
	look.mesh = batch.mesh(material)
	look.position = Vector3(batch.origin.x, level, batch.origin.z)
	look.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	look.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	add_child(look)
	return look


# The streets: one mesh and one box to drive on, and the three roads' ways in.
func _lay_streets(level: float) -> void:
	var body := _body("CityStreets", Surfaces.ASPHALT)
	var ground := Layout.town_ground()
	var floors: Array[Rect2] = [ground]
	for link: Rect2 in Layout.TOWN_LINKS:
		# A metre under the end of the road that arrives, so that no wheel finds a gap between them.
		floors.append(link.grow_individual(1.0, 0.0, 1.0, 0.0) if link.size.x > link.size.y else link.grow_individual(0.0, 1.0, 0.0, 1.0))
	for floor_rect in floors:
		var box := BoxShape3D.new()
		box.size = Vector3(floor_rect.size.x, 1.0, floor_rect.size.y)
		var shape := CollisionShape3D.new()
		shape.shape = box
		shape.position = Vector3(floor_rect.get_center().x, level - 0.5, floor_rect.get_center().y)
		body.add_child(shape)
	var halves := Vector2(Layout.AVENUE.half, Layout.STREET.half)
	var batch := Batch.new()
	batch.origin = Vector3(_middle.x, 0.0, _middle.y)
	var avenues := int(round(Layout.TOWN.size.x / Layout.TOWN_BLOCK.x)) + 1
	var streets := int(round(Layout.TOWN.size.y / Layout.TOWN_BLOCK.y)) + 1
	for avenue in avenues:
		var x: float = Layout.TOWN.position.x + avenue * Layout.TOWN_BLOCK.x
		# Crossing, avenue and street as pieces that share their corners: a long edge with another
		# piece's corner part-way along it leaves a line of pixels open.
		for street in streets:
			var z: float = Layout.TOWN.position.y + street * Layout.TOWN_BLOCK.y
			batch.top(Rect2(x - halves.x, z - halves.y, 2.0 * halves.x, 2.0 * halves.y), 0.0, 0, Color.WHITE)
			if street < streets - 1:
				batch.top(Rect2(x - halves.x, z + halves.y, 2.0 * halves.x, Layout.TOWN_BLOCK.y - 2.0 * halves.y), 0.0, 0, Color.WHITE)
			if avenue < avenues - 1:
				batch.top(Rect2(x + halves.x, z - halves.y, Layout.TOWN_BLOCK.x - 2.0 * halves.x, 2.0 * halves.y), 0.0, 0, Color.WHITE)
	_show(batch, _paving(6), level, false).layers = GROUND_LAYER
	# The roads that arrive carry on to the first kerb, looking as they did.
	var road := _paving(0)
	for index in Layout.TOWN_LINKS.size():
		var link: Rect2 = Layout.TOWN_LINKS[index]
		var lengthwise_x := link.size.x > link.size.y
		var strip := Batch.new()
		strip.origin = Vector3(link.get_center().x, 0.0, link.get_center().y)
		strip.top(link, 0.0, 0, Color.WHITE)
		for corner in 4:
			var at := strip.vertices[corner]
			strip.uvs[corner] = Vector2(at.z, at.x) if lengthwise_x else Vector2(at.x, at.z)
		var look := _show(strip, road, level, false)
		look.visibility_range_end = 900.0


# Sidewalks, squares, lawns and parking lots: one mesh, and a box under each raised piece (a
# parking lot is not raised: its asphalt is the streets').
func _lay_walks(walks: Array[Dictionary], level: float) -> void:
	var body := _body("CitySidewalks", Surfaces.CONCRETE)
	var lawns := _body("CityLawns", Surfaces.GRASS) # the arena's pitch grips like grass
	var batch := Batch.new()
	batch.origin = Vector3(_middle.x, 0.0, _middle.y)
	for walk in walks:
		var rect: Rect2 = walk.rect
		var high := KERB if walk.raised else 0.0
		var first := batch.vertices.size()
		batch.top(rect, high, 0, walk.what)
		for corner in 4: # the parking bays and the lawn's stripes are laid out from the piece's own corner
			var at := batch.vertices[first + corner] + batch.origin
			batch.uvs[first + corner] = Vector2(at.x - rect.position.x, at.z - rect.position.y)
		if walk.raised:
			batch.walls(rect, 0.0, high, 0, walk.what)
			var box := BoxShape3D.new()
			box.size = Vector3(rect.size.x, 1.0, rect.size.y)
			var shape := CollisionShape3D.new()
			shape.shape = box
			shape.position = Vector3(rect.get_center().x, level + high - 0.5, rect.get_center().y)
			(lawns if walk.what == LAWN else body).add_child(shape)
	_show(batch, _paving(7), level, false).layers = GROUND_LAYER
	counts.walks = walks.size()


# The buildings: a mesh, a body and an occluder for each district, and the far-away meshes.
func _raise_buildings(made: Dictionary, level: float) -> void:
	facade = ShaderMaterial.new()
	facade.shader = FACADE
	facade.set_shader_parameter("concrete", CONCRETE)
	facade.set_shader_parameter("brick", BRICK)
	facade.set_shader_parameter("steel", STEEL)
	var areas := {}
	for block: Dictionary in made.blocks:
		areas[block.district] = areas[block.district].merge(block.rect) if areas.has(block.district) else block.rect
	var skyline := Batch.new()
	skyline.origin = Vector3(_middle.x, 0.0, _middle.y)
	var districts := {}
	for id: int in areas:
		var origin := Vector3(areas[id].get_center().x, 0.0, areas[id].get_center().y)
		var near := Batch.new()
		near.origin = origin
		var far := Batch.new()
		far.origin = origin
		districts[id] = {"near": near, "far": far, "body": _body("CityBuildings%d" % id, Surfaces.CONCRETE), "origin": origin,
			"hidden": PackedVector3Array(), "faces": PackedInt32Array()}
	var boxes := 0
	for solid: Dictionary in made.solids:
		var district: Dictionary = districts[solid.district]
		_shape(district.near, solid, true)
		if not solid.detail:
			_shape(district.far, solid, false)
			_shape(skyline, solid, false)
		if solid.solid:
			_make_solid(district.body, solid, level)
			boxes += 1
		# Whatever is behind a big box need not be drawn.
		if solid.shape == BOX and not solid.detail and solid.high - solid.low >= 9.0 and minf(solid.rect.size.x, solid.rect.size.y) >= 10.0:
			var within: Rect2 = solid.rect.grow(-0.4)
			var base: int = district.hidden.size()
			for corner in 8:
				district.hidden.append(Vector3(within.end.x if corner & 1 else within.position.x, level + (solid.high - 0.3 if corner & 4 else solid.low),
						within.end.y if corner & 2 else within.position.y) - Vector3(district.origin.x, 0.0, district.origin.z))
			for index: int in [0, 1, 5, 0, 5, 4, 1, 3, 7, 1, 7, 5, 3, 2, 6, 3, 6, 7, 2, 0, 4, 2, 4, 6, 4, 5, 7, 4, 7, 6]:
				district.faces.append(base + index)
	# From far away the whole city is one mesh; nearer, each district has its own; nearer still,
	# its full one. Each shows only while the one before it is hidden for being too near.
	var all := _show(skyline, facade, level, false)
	all.name = "Skyline"
	all.visibility_range_begin = SKYLINE
	all.visibility_range_begin_margin = 60.0
	var triangles := 0
	for id: int in districts:
		var district: Dictionary = districts[id]
		if district.near.vertices.is_empty():
			continue
		var far := _show(district.far, facade, level, false)
		far.name = "Far%d" % id
		far.visibility_range_begin = NEAR
		far.visibility_range_begin_margin = 20.0
		far.visibility_parent = far.get_path_to(all)
		var near := _show(district.near, facade, level, true)
		near.name = "Near%d" % id
		near.visibility_parent = near.get_path_to(far)
		@warning_ignore("integer_division")
		triangles += district.near.indices.size() / 3
		if not district.hidden.is_empty():
			var occluder := ArrayOccluder3D.new()
			occluder.set_arrays(district.hidden, district.faces)
			var hides := OccluderInstance3D.new()
			hides.occluder = occluder
			hides.position = Vector3(district.origin.x, 0.0, district.origin.z)
			add_child(hides)
	counts.districts = districts.size()
	counts.boxes = boxes
	counts.triangles = triangles
	@warning_ignore("integer_division")
	counts.far_triangles = skyline.indices.size() / 3


# What is solid about one solid: a box, or the body's own corners.
func _make_solid(body: StaticBody3D, solid: Dictionary, level: float) -> void:
	var shape := CollisionShape3D.new()
	match solid.shape:
		BOX:
			var rect: Rect2 = solid.rect
			var box := BoxShape3D.new()
			box.size = Vector3(rect.size.x, solid.high - solid.low, rect.size.y)
			shape.shape = box
			shape.position = Vector3(rect.get_center().x, level + (solid.low + solid.high) * 0.5, rect.get_center().y)
		ROUND:
			var corners := PackedVector3Array()
			var sides: int = mini(solid.sides, 12)
			for ring: Array in [[solid.wide, solid.low], [solid.narrow, solid.high]]:
				for index in sides if ring[0] > 0.05 else 1:
					var angle: float = solid.turn + TAU * index / sides
					corners.append(Vector3(cos(angle) * ring[0] * solid.stretch.x, ring[1], sin(angle) * ring[0] * solid.stretch.y))
			var hull := ConvexPolygonShape3D.new()
			hull.points = corners
			shape.shape = hull
			shape.position = Vector3(solid.at.x, level, solid.at.y)
		WEDGE:
			var hull := ConvexPolygonShape3D.new()
			hull.points = solid.points
			shape.shape = hull
			shape.position = Vector3(0.0, level, 0.0)
	body.add_child(shape)


# Twice a second: the occluders on or off by how near the camera is, and the windows lit by
# how dark it is.
func _process(delta: float) -> void:
	_wait -= delta
	if _wait > 0.0:
		return
	_wait = 0.5
	var camera := get_viewport().get_camera_3d()
	if camera:
		var near := occlude and Vector2(camera.global_position.x, camera.global_position.z).distance_to(_middle) < OCCLUDE_WITHIN
		if near != _occluding:
			_occluding = near
			RenderingServer.viewport_set_use_occlusion_culling(get_viewport().get_viewport_rid(), near)
	var sky := get_parent().get_node_or_null("Atmosphere")
	if sky and sky.get("sun"):
		var dark := 1.0 - smoothstep(0.05, 0.45, sky.sun.light_energy)
		if absf(dark - night) > 0.01:
			night = dark
			facade.set_shader_parameter("night", night)
			for material in _paved: # the pools of light under the street lamps
				material.set_shader_parameter("night", night)


func _exit_tree() -> void:
	if _occluding:
		RenderingServer.viewport_set_use_occlusion_culling(get_viewport().get_viewport_rid(), false)
