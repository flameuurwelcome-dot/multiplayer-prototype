extends Node3D

const Photometry := preload("res://scripts/world/photometry.gd")

## The Mega Map's details: what makes it look lived in. In the city street lights, traffic
## lights, benches, bins and parked cars; along the back roads guardrails, bend and stop signs,
## direction boards, a power line and fences; a gas station where the City road comes in; two
## hangars and the runway's lights at the airport. None of it is stored: `plan()` works out
## where everything stands from the seed, so every computer builds the same, collision included.
##
## What keeps it cheap to draw:
##   - No textures and no models: every thing is a few flat faces made here, painted by
##     mega_detail.gdshader. A parked car is 80 triangles, a lamp post 30.
##   - Nothing is a node of its own. A district's street furniture is one mesh, shown only
##     while that district's buildings are drawn in full; a block's parked cars are one mesh
##     up to CARS_NEAR and one of plain boxes beyond it, gone from CARS_SEEN; what stands
##     along the roads is one mesh for each square of CELL metres, gone from ROADSIDE_SEEN.
##   - What is solid is a box for each thing, given straight to the physics engine.
##   - At night the lamps do not light anything by themselves: the paving shader paints the
##     pool of light under each one, every lamp is a point of light from far away, and only
##     the few nearest the camera are real lights (LIGHTS of them, moved as the camera moves).

const Layout := preload("res://scripts/world/mega/mega_layout.gd")
const Land := preload("res://scripts/world/mega/mega_terrain.gd")
const Surfaces := preload("res://scripts/world/surfaces.gd")
const Town := preload("res://scripts/world/mega/mega_city.gd")
const DETAIL := preload("res://scripts/world/mega/mega_detail.gdshader")
const WIRE := preload("res://scripts/world/mega/mega_wire.gdshader")
const PAVING := preload("res://scripts/world/mega/mega_paving.gdshader")

const SOLID := 1 # the collision layer and mask of the map's ground
const CARS_NEAR := 240.0 # from a block's middle: nearer than this its parked cars are drawn in full
const CARS_SEEN := 1300.0
const CELL := 300.0
const ROADSIDE_SEEN := 800.0
const LIGHTS := 14 # real lights, for the street lamps nearest the camera
const LIGHT_REACH := 70.0 # a street lamp is a real light when the camera is this near

enum { PAINT, GLOSS, GLASS, LAMP, SIGNAL, SIGN, WHEEL } # the detail shader's styles
enum { AVENUE_LAMP, STREET_LAMP, MAST } # kinds of lamp post
enum { STOP, BEND, PARKING, BOARD } # the signs' faces
enum { MESH_FENCE, WOOD_FENCE }

const IRON := Color(0.045, 0.05, 0.055)
const ZINC := Color(0.17, 0.175, 0.18)
const WOOD := Color(0.14, 0.085, 0.045)
const GLOW := Color(1.0, 0.8, 0.52)
# Parked cars. Each kind: length, width, clearance, wheel radius, the top of its nose, where the
# windscreen starts (z, y), where the rear window ends (z, y), the top of its tail, and its
# roof (from z, to z, y). The front of a car is at -z.
const CARS := [
	[4.5, 1.8, 0.3, 0.32, 0.62, -0.95, 0.86, 1.45, 0.9, 0.84, -0.3, 0.9, 1.42], # saloon
	[4.0, 1.75, 0.3, 0.31, 0.64, -0.8, 0.88, 1.9, 0.98, 0.9, -0.15, 1.6, 1.48], # hatchback
	[4.7, 1.92, 0.4, 0.37, 0.8, -0.95, 1.05, 2.25, 1.15, 1.05, -0.3, 2.0, 1.74], # 4x4
	[5.2, 1.95, 0.35, 0.34, 0.85, -1.95, 1.1, 2.55, 1.2, 1.1, -1.5, 2.5, 2.0], # van
	[5.3, 1.9, 0.4, 0.37, 0.82, -1.0, 1.05, 0.75, 1.08, 1.0, -0.45, 0.5, 1.72], # pick-up
]
const CAR_SHARES := [0.34, 0.3, 0.18, 0.08, 0.1]
const PAINTS := [Color(0.24, 0.24, 0.23), Color(0.13, 0.135, 0.14), Color(0.055, 0.058, 0.062), Color(0.012, 0.012, 0.015),
	Color(0.015, 0.04, 0.13), Color(0.15, 0.008, 0.008), Color(0.015, 0.055, 0.03), Color(0.15, 0.12, 0.08), Color(0.22, 0.14, 0.01)]
const PAINT_SHARES := [0.2, 0.18, 0.16, 0.16, 0.1, 0.08, 0.04, 0.05, 0.03]
# Where a lamp's light is, measured from the foot of its post: out along its arm and up.
const LAMP_HEADS := [Vector2(2.05, 8.3), Vector2(1.45, 6.7), Vector2(1.25, 10.7)]

var map_seed := 0
var roads: Array[Dictionary] = []
var land: Land
var city: Town
var made := {} # the plan this was built from
var counts := {} # how much was built, for the tests and the log

var _kit := {}
var _detail: ShaderMaterial
var _wire: ShaderMaterial
var _boxes := {} # size -> BoxShape3D: one shape for all the boxes of a size
var _slanted: Array[Shape3D] = []
var _heads := PackedVector3Array() # every street lamp's light, for the real lights
var _lights: Array[OmniLight3D] = []
var _street_slots: Dictionary[int, OmniLight3D] = {}
var _street_handoff := false
var _by_night: Array[Node3D] = [] # shown only when it is dark
var _night := -1.0
var _wait := 0.0
var _lit_from := Vector3(INF, 0.0, 0.0)


# ---------------------------------------------------------------------------
# Meshes: four-cornered faces, collected
# ---------------------------------------------------------------------------

# Collects faces for one mesh. Corners are given as they lie on the map and kept from `origin`.
class Part:
	var origin := Vector3.ZERO
	var v := PackedVector3Array()
	var n := PackedVector3Array()
	var c := PackedColorArray()
	var u := PackedVector2Array()
	var s := PackedVector2Array()

	static var _order := PackedInt32Array()

	func raw(corners: PackedVector3Array, normals: PackedVector3Array, colours: PackedColorArray, uvs: PackedVector2Array, style: float, extra: float) -> void:
		for corner in 4:
			v.append(corners[corner] - origin)
		n.append_array(normals)
		c.append_array(colours)
		u.append_array(uvs)
		var tag := Vector2(style, extra)
		s.append_array(PackedVector2Array([tag, tag, tag, tag]))

	# A face with its corners given anticlockwise, as seen from the side it faces.
	func quad(a: Vector3, b: Vector3, cc: Vector3, d: Vector3, colour: Color, style := 0, extra := 0.0, uvs := PackedVector2Array()) -> void:
		var normal := (b - a).cross(d - a).normalized()
		raw(PackedVector3Array([a, b, cc, d]), PackedVector3Array([normal, normal, normal, normal]), PackedColorArray([colour, colour, colour, colour]),
				uvs if uvs.size() == 4 else PackedVector2Array([Vector2(0.0, 0.0), Vector2(1.0, 0.0), Vector2(1.0, 1.0), Vector2(0.0, 1.0)]), style, extra)

	# A face that looks away from `inside`, whichever way round its corners are given.
	func face(a: Vector3, b: Vector3, cc: Vector3, d: Vector3, inside: Vector3, colour: Color, style := 0, extra := 0.0, uvs := PackedVector2Array()) -> void:
		if (b - a).cross(d - a).dot((a + cc) * 0.5 - inside) < 0.0:
			quad(b, a, d, cc, colour, style, extra, PackedVector2Array([uvs[1], uvs[0], uvs[3], uvs[2]]) if uvs.size() == 4 else uvs)
		else:
			quad(a, b, cc, d, colour, style, extra, uvs)

	# A box. `leave` names the faces not to make: 1 +x, 2 -x, 4 the top, 8 the bottom, 16 +z, 32 -z.
	func box(lo: Vector3, hi: Vector3, colour: Color, style := 0, leave := 8, extra := 0.0) -> void:
		if not leave & 1:
			quad(Vector3(hi.x, lo.y, hi.z), Vector3(hi.x, lo.y, lo.z), Vector3(hi.x, hi.y, lo.z), Vector3(hi.x, hi.y, hi.z), colour, style, extra)
		if not leave & 2:
			quad(Vector3(lo.x, lo.y, lo.z), Vector3(lo.x, lo.y, hi.z), Vector3(lo.x, hi.y, hi.z), Vector3(lo.x, hi.y, lo.z), colour, style, extra)
		if not leave & 4:
			quad(Vector3(lo.x, hi.y, hi.z), Vector3(hi.x, hi.y, hi.z), Vector3(hi.x, hi.y, lo.z), Vector3(lo.x, hi.y, lo.z), colour, style, extra)
		if not leave & 8:
			quad(Vector3(lo.x, lo.y, lo.z), Vector3(hi.x, lo.y, lo.z), Vector3(hi.x, lo.y, hi.z), Vector3(lo.x, lo.y, hi.z), colour, style, extra)
		if not leave & 16:
			quad(Vector3(lo.x, lo.y, hi.z), Vector3(hi.x, lo.y, hi.z), Vector3(hi.x, hi.y, hi.z), Vector3(lo.x, hi.y, hi.z), colour, style, extra)
		if not leave & 32:
			quad(Vector3(hi.x, lo.y, lo.z), Vector3(lo.x, lo.y, lo.z), Vector3(lo.x, hi.y, lo.z), Vector3(hi.x, hi.y, lo.z), colour, style, extra)

	# A square post standing at `at`, `low_half` from its middle to a side at the foot.
	func post(at: Vector3, high: float, low_half: float, top_half: float, colour: Color, style := 0) -> void:
		for turn in 4:
			var basis := Basis(Vector3.UP, turn * PI * 0.5)
			quad(at + basis * Vector3(low_half, 0.0, low_half), at + basis * Vector3(low_half, 0.0, -low_half),
					at + basis * Vector3(top_half, high, -top_half), at + basis * Vector3(top_half, high, top_half), colour, style)

	# Another part's faces, moved. `fill` gives all of them the same UV.
	func add(other: Part, xform: Transform3D, fill: Variant = null) -> void:
		v.append_array(xform * other.v)
		n.append_array(Transform3D(xform.basis, Vector3.ZERO) * other.n)
		c.append_array(other.c)
		s.append_array(other.s)
		if fill == null:
			u.append_array(other.u)
		else:
			var same := PackedVector2Array()
			same.resize(other.u.size())
			same.fill(fill)
			u.append_array(same)

	# Another part stood at a place on the map, turned `yaw` about the upright.
	func place(other: Part, at: Vector3, yaw: float, fill: Variant = null) -> void:
		add(other, Transform3D(Basis(Vector3.UP, yaw), at - origin), fill)

	func mesh(material: Material) -> ArrayMesh:
		@warning_ignore("integer_division")
		var quads := v.size() / 4
		while _order.size() < quads * 6:
			@warning_ignore("integer_division")
			var base := _order.size() / 6 * 4
			_order.append_array(PackedInt32Array([base, base + 2, base + 1, base, base + 3, base + 2])) # front faces go clockwise
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = v
		arrays[Mesh.ARRAY_NORMAL] = n
		arrays[Mesh.ARRAY_COLOR] = c
		arrays[Mesh.ARRAY_TEX_UV] = u
		arrays[Mesh.ARRAY_TEX_UV2] = s
		arrays[Mesh.ARRAY_INDEX] = _order.slice(0, quads * 6)
		var built := ArrayMesh.new()
		built.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		built.surface_set_material(0, material)
		return built


# ---------------------------------------------------------------------------
# The kit: one of each thing, standing at the origin
# ---------------------------------------------------------------------------

# A lamp post: its arm reaches out along +x. A mast has an arm and a lamp each way.
static func _lamp(kind: int) -> Part:
	var part := Part.new()
	var tall: float = LAMP_HEADS[kind].y + 0.3
	var reach: float = LAMP_HEADS[kind].x + 0.05
	part.post(Vector3.ZERO, tall, 0.09, 0.055, IRON)
	for way: float in [1.0, -1.0] if kind == MAST else [1.0]:
		part.box(Vector3(minf(0.0, reach * way), tall - 0.14, -0.045), Vector3(maxf(0.0, reach * way), tall - 0.04, 0.045), IRON, PAINT, 0)
		var lo := Vector3(minf((reach - 0.45) * way, (reach + 0.35) * way), tall - 0.26, -0.16)
		var hi := Vector3(maxf((reach - 0.45) * way, (reach + 0.35) * way), tall - 0.12, 0.16)
		part.box(lo, hi, IRON, PAINT, 8)
		part.quad(Vector3(lo.x, lo.y, lo.z), Vector3(hi.x, lo.y, lo.z), Vector3(hi.x, lo.y, hi.z), Vector3(lo.x, lo.y, hi.z), GLOW, LAMP)
	return part


# A traffic light for one corner of a crossing: a post with a head for the avenue's traffic
# and one for the street's. Each head faces the way given.
static func _signal(avenue_faces: Vector3, street_faces: Vector3) -> Part:
	var part := Part.new()
	part.post(Vector3.ZERO, 3.7, 0.07, 0.06, IRON)
	for way in 2:
		var faces := avenue_faces if way == 0 else street_faces
		var right := Vector3.UP.cross(faces)
		var middle := faces * 0.2 + Vector3(0.0, 3.05, 0.0)
		var reach := (right * 0.17 + faces * 0.11).abs() + Vector3(0.0, 0.5, 0.0)
		part.box(middle - reach, middle + reach, Color(0.016, 0.016, 0.018), PAINT, 8)
		for lamp in 3:
			var at := middle + faces * 0.115 + Vector3(0.0, 0.31 - 0.31 * lamp, 0.0)
			var across := right * 0.125
			var up := Vector3(0.0, 0.125, 0.0)
			# Where a corner is on the lens goes in its colour: the UV carries the crossing's timing.
			part.raw(PackedVector3Array([at - across - up, at + across - up, at + across + up, at - across + up]),
					PackedVector3Array([faces, faces, faces, faces]),
					PackedColorArray([Color(0.0, 0.0, 0.0), Color(1.0, 0.0, 0.0), Color(1.0, 1.0, 0.0), Color(0.0, 1.0, 0.0)]),
					PackedVector2Array([Vector2.ZERO, Vector2.ZERO, Vector2.ZERO, Vector2.ZERO]), SIGNAL, lamp + way * 3)
	return part


# A bench, to be sat on from +z.
static func _bench() -> Part:
	var part := Part.new()
	part.box(Vector3(-0.9, 0.4, -0.05), Vector3(0.9, 0.46, 0.4), WOOD)
	part.box(Vector3(-0.9, 0.5, -0.12), Vector3(0.9, 0.95, -0.06), WOOD)
	for x: float in [-0.8, 0.74]:
		part.box(Vector3(x, 0.0, -0.1), Vector3(x + 0.06, 0.4, 0.36), IRON, PAINT, 4 | 8)
	return part


static func _bin() -> Part:
	var part := Part.new()
	part.box(Vector3(-0.25, 0.0, -0.25), Vector3(0.25, 0.8, 0.25), Color(0.03, 0.065, 0.04))
	part.box(Vector3(-0.28, 0.8, -0.28), Vector3(0.28, 0.88, 0.28), Color(0.02, 0.022, 0.024))
	return part


# A sign on a post, facing +z. A bend's arrows point along +x and show from both sides.
static func _sign(what: int) -> Part:
	var part := Part.new()
	match what:
		STOP:
			part.post(Vector3.ZERO, 2.2, 0.035, 0.035, ZINC)
			# An eight-sided plate in three pieces.
			var t := 0.4142
			for piece: Array in [[Vector2(-1, -t), Vector2(-t, -1), Vector2(-t, 1), Vector2(-1, t)], [Vector2(-t, -1), Vector2(t, -1), Vector2(t, 1), Vector2(-t, 1)],
					[Vector2(t, -1), Vector2(1, -t), Vector2(1, t), Vector2(t, 1)]]:
				var corners := PackedVector3Array()
				var back := PackedVector3Array()
				var uvs := PackedVector2Array()
				for index in 4:
					var corner: Vector2 = piece[index]
					var behind: Vector2 = piece[[1, 0, 3, 2][index]]
					corners.append(Vector3(corner.x * 0.38, 2.5 + corner.y * 0.38, 0.045))
					back.append(Vector3(behind.x * 0.38, 2.5 + behind.y * 0.38, 0.035))
					uvs.append(corner * 0.5 + Vector2(0.5, 0.5))
				part.quad(corners[0], corners[1], corners[2], corners[3], Color.WHITE, SIGN, STOP, uvs)
				part.quad(back[0], back[1], back[2], back[3], ZINC)
		PARKING:
			part.post(Vector3.ZERO, 2.1, 0.035, 0.035, ZINC)
			part.quad(Vector3(-0.3, 2.1, 0.045), Vector3(0.3, 2.1, 0.045), Vector3(0.3, 2.7, 0.045), Vector3(-0.3, 2.7, 0.045), Color.WHITE, SIGN, PARKING)
			part.quad(Vector3(0.3, 2.1, 0.035), Vector3(-0.3, 2.1, 0.035), Vector3(-0.3, 2.7, 0.035), Vector3(0.3, 2.7, 0.035), ZINC)
		BEND:
			part.post(Vector3.ZERO, 1.5, 0.035, 0.035, ZINC)
			part.quad(Vector3(-0.45, 1.5, 0.04), Vector3(0.45, 1.5, 0.04), Vector3(0.45, 2.1, 0.04), Vector3(-0.45, 2.1, 0.04), Color.WHITE, SIGN, BEND)
			part.quad(Vector3(0.45, 1.5, -0.04), Vector3(-0.45, 1.5, -0.04), Vector3(-0.45, 2.1, -0.04), Vector3(0.45, 2.1, -0.04), Color.WHITE, SIGN, BEND,
					PackedVector2Array([Vector2(1.0, 0.0), Vector2(0.0, 0.0), Vector2(0.0, 1.0), Vector2(1.0, 1.0)]))
		BOARD:
			# A direction board: green, 3.2 m wide, on two posts. Its words are a label put in front of it.
			for x: float in [-1.2, 1.2]:
				part.post(Vector3(x, 0.0, -0.06), 3.6, 0.05, 0.05, ZINC)
			part.box(Vector3(-1.6, 2.1, -0.02), Vector3(1.6, 3.7, 0.03), Color(0.015, 0.09, 0.045), PAINT, 0)
	return part


# A wooden pole with a crossarm (along x) for three wires.
static func _pole() -> Part:
	var part := Part.new()
	part.post(Vector3.ZERO, 9.7, 0.14, 0.1, Color(0.085, 0.06, 0.04))
	part.box(Vector3(-1.2, 8.86, -0.06), Vector3(1.2, 8.98, 0.06), Color(0.07, 0.05, 0.035), PAINT, 0)
	return part


# A parked car of one of the CARS, in one of the PAINTS: 41 faces.
static func _car(spec: Array, paint: Color) -> Part:
	var part := Part.new()
	var half: float = spec[0] * 0.5
	var w: float = spec[1] * 0.5
	var low: float = spec[2] + 0.04
	var inside := Vector3(0.0, 0.7, 0.0)
	var glass := Color(0.02, 0.028, 0.035)
	# The body from the side (z, y): up the nose, back over the bonnet and the boot, down the tail.
	var a := Vector2(-half, low)
	var b := Vector2(-half, spec[4])
	var c0 := Vector2(spec[5], spec[6])
	var d := Vector2(spec[7], spec[8])
	var e := Vector2(half, spec[9])
	var f := Vector2(half, low)
	for edge: Array in [[a, b], [b, c0], [c0, d], [d, e], [e, f], [f, a]]:
		var p: Vector2 = edge[0]
		var q: Vector2 = edge[1]
		part.face(Vector3(w, p.y, p.x), Vector3(-w, p.y, p.x), Vector3(-w, q.y, q.x), Vector3(w, q.y, q.x), inside, paint if p != f else Color(0.01, 0.01, 0.01), GLOSS if p != f else PAINT)
	for x: float in [w, -w]:
		part.face(Vector3(x, f.y, f.x), Vector3(x, a.y, a.x), Vector3(x, b.y, b.x), Vector3(x, e.y, e.x), inside, paint, GLOSS)
		part.face(Vector3(x, e.y, e.x), Vector3(x, b.y, b.x), Vector3(x, c0.y, c0.x), Vector3(x, d.y, d.x), inside, paint, GLOSS)
	# The cabin: glass all round under a painted roof, narrower at the top.
	var foot := w - 0.05
	var top := w - 0.24
	var r1 := Vector2(spec[10], spec[12])
	var r2 := Vector2(spec[11], spec[12])
	part.face(Vector3(foot, c0.y, c0.x), Vector3(-foot, c0.y, c0.x), Vector3(-top, r1.y, r1.x), Vector3(top, r1.y, r1.x), inside, glass, GLASS)
	part.face(Vector3(top, r1.y, r1.x), Vector3(-top, r1.y, r1.x), Vector3(-top, r2.y, r2.x), Vector3(top, r2.y, r2.x), inside, paint, GLOSS)
	part.face(Vector3(top, r2.y, r2.x), Vector3(-top, r2.y, r2.x), Vector3(-foot, d.y, d.x), Vector3(foot, d.y, d.x), inside, glass, GLASS)
	for side: float in [1.0, -1.0]:
		part.face(Vector3(foot * side, d.y, d.x), Vector3(foot * side, c0.y, c0.x), Vector3(top * side, r1.y, r1.x), Vector3(top * side, r2.y, r2.x), inside, glass, GLASS)
	# Lamps: a pale strip across the nose and a red one across the tail.
	part.face(Vector3(w - 0.12, b.y - 0.17, -half - 0.01), Vector3(0.12 - w, b.y - 0.17, -half - 0.01), Vector3(0.12 - w, b.y - 0.04, -half - 0.01),
			Vector3(w - 0.12, b.y - 0.04, -half - 0.01), inside, Color(0.4, 0.4, 0.36), GLASS)
	part.face(Vector3(w - 0.12, e.y - 0.22, half + 0.01), Vector3(0.12 - w, e.y - 0.22, half + 0.01), Vector3(0.12 - w, e.y - 0.07, half + 0.01),
			Vector3(w - 0.12, e.y - 0.07, half + 0.01), inside, Color(0.22, 0.01, 0.01), GLASS)
	# Wheels: an eight-sided disc, and the tread where it shows under the body.
	var radius: float = spec[3]
	var t := 0.4142
	var rim := [Vector2(-1, -t), Vector2(-t, -1), Vector2(t, -1), Vector2(1, -t), Vector2(1, t), Vector2(t, 1), Vector2(-t, 1), Vector2(-1, t)]
	for side: float in [1.0, -1.0]:
		for z: float in [-half + 0.85, half - 0.9]:
			var hub := Vector3(side * (w - 0.3), radius, z)
			var outer := side * (w + 0.012)
			var inner := side * (w - 0.2)
			for piece: Array in [[0, 1, 6, 7], [1, 2, 5, 6], [2, 3, 4, 5]]:
				var corners := PackedVector3Array()
				var uvs := PackedVector2Array()
				for index: int in piece:
					corners.append(Vector3(outer, radius + rim[index].y * radius, z + rim[index].x * radius))
					uvs.append(rim[index])
				part.face(corners[0], corners[1], corners[2], corners[3], hub, Color.BLACK, WHEEL, 0.0, uvs)
			for index in 3:
				var from: Vector2 = rim[index]
				var to: Vector2 = rim[index + 1]
				part.face(Vector3(outer, radius + from.y * radius, z + from.x * radius), Vector3(outer, radius + to.y * radius, z + to.x * radius),
						Vector3(inner, radius + to.y * radius, z + to.x * radius), Vector3(inner, radius + from.y * radius, z + from.x * radius), hub, Color(0.012, 0.012, 0.013))
	return part


# The same car from far away: a box of its colour.
static func _car_box(spec: Array, paint: Color) -> Part:
	var part := Part.new()
	part.box(Vector3(-spec[1] * 0.5, spec[2], -spec[0] * 0.5), Vector3(spec[1] * 0.5, spec[12] * 0.84, spec[0] * 0.5), paint.darkened(0.25))
	return part


func _make_kit() -> void:
	_kit.lamps = [_lamp(AVENUE_LAMP), _lamp(STREET_LAMP), _lamp(MAST)]
	_kit.signals = [_signal(Vector3.BACK, Vector3.RIGHT), _signal(Vector3.FORWARD, Vector3.RIGHT)] # for the north-east corner, and the north-west
	_kit.bench = _bench()
	_kit.bin = _bin()
	_kit.signs = [_sign(STOP), _sign(BEND), _sign(PARKING), _sign(BOARD)]
	_kit.pole = _pole()
	_kit.cars = []
	_kit.car_boxes = []
	for spec: Array in CARS:
		for paint: Color in PAINTS:
			_kit.cars.append(_car(spec, paint))
			_kit.car_boxes.append(_car_box(spec, paint))


# ---------------------------------------------------------------------------
# The plan: where everything stands, from the seed alone
# ---------------------------------------------------------------------------

# Lists of plain numbers, so that two computers can compare them:
#   lamps    x, z, the way the arm points (yaw), kind
#   signals  x, z, corner (1 east, 2 south), seconds ahead
#   benches  x, z, yaw          bins  x, z
#   cars     x, z, yaw, which of the kit's cars, block
#   signs    x, y, z, yaw, which face
#   poles    x, y, z, yaw       (a wire runs from each to the next)
#   rails    lines of points (x, y, z) a guardrail follows
#   fences   {kind, points}     boards  [place, yaw, words]
static func plan(seed_number: int, town: Dictionary, map_roads: Array[Dictionary], ground: Land) -> Dictionary:
	var out := {"lamps": PackedFloat32Array(), "signals": PackedFloat32Array(), "benches": PackedFloat32Array(), "bins": PackedFloat32Array(),
		"cars": PackedFloat32Array(), "signs": PackedFloat32Array(), "poles": PackedFloat32Array(), "rails": [], "fences": [], "boards": []}
	_plan_city(seed_number, town, out)
	_plan_roadsides(seed_number, map_roads, ground, out)
	return out


# The same plan gives the same number on every computer.
static func fingerprint(planned: Dictionary) -> String:
	var context := HashingContext.new()
	context.start(HashingContext.HASH_SHA256)
	context.update(var_to_bytes(planned))
	return context.finish().hex_encode().left(16)


static func _pick(random: RandomNumberGenerator, shares: Array) -> int:
	var roll := random.randf()
	for index in shares.size():
		roll -= shares[index]
		if roll < 0.0:
			return index
	return 0


static func _plan_city(seed_number: int, town: Dictionary, out: Dictionary) -> void:
	var grid: Rect2 = Layout.TOWN
	var step: Vector2 = Layout.TOWN_BLOCK
	var avenues := int(round(grid.size.x / step.x)) + 1
	var streets := int(round(grid.size.y / step.y)) + 1
	var avenue_half: float = Layout.AVENUE.half
	var street_half: float = Layout.STREET.half
	var lamps: PackedFloat32Array = out.lamps
	var signals: PackedFloat32Array = out.signals
	var benches: PackedFloat32Array = out.benches
	var bins: PackedFloat32Array = out.bins
	var cars: PackedFloat32Array = out.cars
	var signs: PackedFloat32Array = out.signs
	var kerb: float = Layout.CITY.level + Town.KERB
	for avenue in avenues:
		var x := grid.position.x + avenue * step.x
		for street in streets:
			var z := grid.position.y + street * step.y
			# A traffic light on each corner of the crossing, 0.7 m in from both kerbs.
			for corner in 4:
				signals.append_array(PackedFloat32Array([x + (avenue_half + 0.7) * (1.0 if corner & 1 else -1.0),
						z + (street_half + 0.7) * (1.0 if corner & 2 else -1.0), corner, (avenue * 7 + street * 3) % 40]))
			# Lamps 0.6 m in from the kerb: facing pairs along an avenue, from side to side along a
			# street. mega_paving.gdshader paints their light on the ground by the same rule.
			if street < streets - 1:
				for along: float in [25.0, 75.0]:
					lamps.append_array(PackedFloat32Array([x - avenue_half - 0.6, z + along, 0.0, AVENUE_LAMP, x + avenue_half + 0.6, z + along, PI, AVENUE_LAMP]))
			if avenue < avenues - 1:
				lamps.append_array(PackedFloat32Array([x + 50.0, z - street_half - 0.6, -PI * 0.5, STREET_LAMP, x + 150.0, z - street_half - 0.6, -PI * 0.5, STREET_LAMP,
						x + 100.0, z + street_half + 0.6, PI * 0.5, STREET_LAMP]))
	for index in town.blocks.size():
		var block: Dictionary = town.blocks[index]
		if block.kind != Town.BUILT and block.kind != Town.PARKING:
			continue # nothing is parked or put down round a landmark
		var rect: Rect2 = block.rect
		var random := RandomNumberGenerator.new()
		random.seed = seed_number * 613 + index * 7919 + 5
		# Cars along the kerbs of the two streets the block lies between, in the places painted
		# there (6 m long, starting at whole multiples of 6 m), more of them near the middle of town.
		var busy: float = 0.16 + 0.3 * (block.tall - 14.0) / 165.0
		for south in 2:
			var z := rect.end.y + 1.1 if south else rect.position.y - 1.1
			var gate := rect.position.x + (138.0 if south else 46.0)
			for place in range(ceili((rect.position.x + 5.2) / 6.0), floori((rect.end.x - 5.2) / 6.0)):
				if random.randf() >= busy or (block.kind == Town.PARKING and place * 6.0 + 6.0 > gate - 4.5 and place * 6.0 < gate + 4.5):
					continue
				var kind := _pick(random, CAR_SHARES)
				cars.append_array(PackedFloat32Array([place * 6.0 + 3.0 + random.randf_range(-0.3, 0.3), z + random.randf_range(-0.1, 0.05) * (1.0 if south else -1.0),
						(PI * 0.5 if south else -PI * 0.5) + random.randf_range(-0.03, 0.03), kind * PAINTS.size() + _pick(random, PAINT_SHARES), index]))
		if block.kind == Town.BUILT:
			# Benches with their backs to the buildings, a bin beside each, and a bin at two corners.
			for south in 2:
				for along: float in [67.0, 117.0]:
					if random.randf() < 0.7:
						benches.append_array(PackedFloat32Array([rect.position.x + along, rect.end.y - 2.4 if south else rect.position.y + 2.4, 0.0 if south else PI]))
						bins.append_array(PackedFloat32Array([rect.position.x + along + 1.5, rect.end.y - 2.5 if south else rect.position.y + 2.5]))
			bins.append_array(PackedFloat32Array([rect.position.x + 1.6, rect.position.y + 1.5, rect.end.x - 1.6, rect.end.y - 1.5]))
		else:
			# A parking lot: rows of places 2.5 m wide and 5 m deep as the paving shader paints them,
			# a lane left clear from each gate, six masts, and a sign at each gate.
			for row: float in [3.0, 14.0, 19.0, 30.0, 35.0, 46.0, 51.0, 62.0, 67.0, 78.0]:
				for bay in range(2, 71):
					var x := bay * 2.5
					if (x + 2.5 > 42.5 and x < 50.0) or (x + 2.5 > 132.5 and x < 142.5) or random.randf() >= 0.3:
						continue
					cars.append_array(PackedFloat32Array([rect.position.x + x + 1.25 + random.randf_range(-0.12, 0.12), rect.position.y + row + 2.5 + random.randf_range(-0.2, 0.2),
							(PI if random.randf() < 0.5 else 0.0) + random.randf_range(-0.03, 0.03), _pick(random, [0.42, 0.38, 0.2]) * PAINTS.size() + _pick(random, PAINT_SHARES), index]))
			for x: float in [30.0, 92.5, 155.0]:
				for z: float in [19.0, 67.0]:
					lamps.append_array(PackedFloat32Array([rect.position.x + x, rect.position.y + z, PI * 0.5, MAST]))
			signs.append_array(PackedFloat32Array([rect.position.x + 50.3, kerb, rect.position.y + 0.6, PI, PARKING,
					rect.position.x + 133.7, kerb, rect.end.y - 0.6, 0.0, PARKING]))
	# A stop sign where each of the three roads into town meets its first street.
	var links: Array = Layout.TOWN_LINKS
	var verge: float = Layout.CITY.level - 0.3
	signs.append_array(PackedFloat32Array([links[0].end.x - 6.0, verge, links[0].end.y + 0.8, -PI * 0.5, STOP,
			links[1].position.x - 0.8, verge, links[1].end.y - 6.0, PI, STOP, links[2].end.x + 0.8, verge, links[2].position.y + 6.0, 0.0, STOP]))


# Every road's points in squares of 16 m, to find out quickly how near a road a spot is.
static func _index_roads(map_roads: Array[Dictionary]) -> Dictionary:
	var grid := {}
	for road in map_roads:
		for point: Vector2 in road.points:
			var key := Vector2i(floori(point.x / 16.0), floori(point.y / 16.0))
			if not grid.has(key):
				grid[key] = PackedVector2Array()
			grid[key].append(point)
	return grid


# Whether a spot is at least `least` (up to 16 m) from the middle of every road.
static func _clear(grid: Dictionary, at: Vector2, least: float) -> bool:
	var key := Vector2i(floori(at.x / 16.0), floori(at.y / 16.0))
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			var points: Variant = grid.get(key + Vector2i(dx, dz))
			if points == null:
				continue
			for point: Vector2 in points:
				if point.distance_squared_to(at) < least * least:
					return false
	return true


static func _plan_roadsides(seed_number: int, map_roads: Array[Dictionary], ground: Land, out: Dictionary) -> void:
	var grid := _index_roads(map_roads)
	var signs: PackedFloat32Array = out.signs
	var by_name := {}
	for road in map_roads:
		by_name[road.name] = road
	for road in map_roads:
		var points: PackedVector2Array = road.points
		var heights: PackedFloat32Array = road.heights
		var count := points.size()
		var edge: float = road.spec.half + road.spec.shoulder
		# A stop sign where a road ends on another, on the right of whoever arrives there.
		var ends := []
		if road.name == "Airport":
			ends = [0, 1]
		elif road.kind == "dirt":
			if road.from != "":
				ends.append(0)
			if road.to != "":
				ends.append(1)
		for end: int in ends:
			var i := 7 if end == 0 else count - 8
			var onward := (points[i + 1] - points[i - 1]).normalized() * (1.0 if end == 1 else -1.0)
			var at := points[i] + Vector2(-onward.y, onward.x) * (edge + 0.8)
			signs.append_array(PackedFloat32Array([at.x, heights[i] - 0.5, at.y, atan2(-onward.x, -onward.y), STOP]))
		if road.kind != "paved" or road.name == "Perimeter":
			continue
		# How the road bends at each point: the radius, and which way (+ to the right).
		var radius := PackedFloat32Array()
		radius.resize(count)
		radius.fill(100000.0)
		for i in range(4, count - 4):
			var a := points[i - 4]
			var b := points[i]
			var c := points[i + 4]
			var area := (b - a).cross(c - b) * 0.5
			if absf(area) > 0.0001:
				radius[i] = a.distance_to(b) * b.distance_to(c) * c.distance_to(a) / (4.0 * area)
		# Guardrails 5 m from the middle: round the outside of a bend, and where the land falls away.
		for side: float in [-1.0, 1.0]:
			var wanted := PackedByteArray()
			wanted.resize(count)
			for i in range(14, count - 14, 2):
				var along := (points[i + 1] - points[i - 1]).normalized()
				var across := Vector2(-along.y, along.x) * side
				var beyond := points[i] + across * 12.0
				var bend := absf(radius[i]) < 80.0 and signf(radius[i]) == -side
				if bend or heights[i] - ground.height_at(beyond.x, beyond.y) > 2.4:
					for near in range(maxi(i - 6, 14), mini(i + 7, count - 14), 2):
						wanted[near] = 1
			var run := PackedVector3Array()
			for i in range(14, count - 12, 2):
				var along := (points[i + 1] - points[i - 1]).normalized()
				var at := points[i] + Vector2(-along.y, along.x) * side * (edge - 0.25)
				if wanted[i] and _clear(grid, at, edge - 0.7):
					run.append(Vector3(at.x, heights[i] - 0.07, at.y))
				else:
					if run.size() >= 8:
						out.rails.append(run)
					run = PackedVector3Array()
			if run.size() >= 8:
				out.rails.append(run)
		# Arrows round the outside of a tight bend, a metre behind where a rail would be.
		for i in range(16, count - 16, 8):
			if absf(radius[i]) < 45.0:
				var along := (points[i + 1] - points[i - 1]).normalized()
				var inward := Vector2(-along.y, along.x) * signf(radius[i])
				var at := points[i] - inward * (edge + 0.8)
				if _clear(grid, at, edge):
					signs.append_array(PackedFloat32Array([at.x, heights[i] - 0.45, at.y, atan2(-inward.y, inward.x), BEND]))
	# Direction boards: 60 m along a road from each end, for whoever has just turned onto it.
	for entry: Array in [["Airport", "CITY\nTEST AREA", "AIRPORT"], ["City", "CITY", "AIRPORT\nTEST AREA"], ["Test", "TEST AREA", "CITY\nAIRPORT"],
			["Pass", "CITY\nPASS ROAD", "TEST AREA\nPASS ROAD"], ["East", "AIRPORT", "CITY"], ["West", "AIRPORT", "TEST AREA"]]:
		var road: Dictionary = by_name[entry[0]]
		var points: PackedVector2Array = road.points
		var far := "\n%.1f km" % ((points.size() - 1) * Layout.STATION / 1000.0)
		for end in 2:
			var i := 30 if end == 0 else points.size() - 31
			var onward := (points[i + 1] - points[i - 1]).normalized() * (1.0 if end == 0 else -1.0)
			var at: Vector2 = points[i] + Vector2(-onward.y, onward.x) * (road.spec.half + road.spec.shoulder + 2.6)
			if _clear(grid, at, 7.0):
				out.boards.append([Vector3(at.x, ground.height_at(at.x, at.y) - 0.2, at.y), atan2(-onward.x, -onward.y), entry[1 + end] + far])
	# A power line from the airport to the city: a pole every 50 m, 10.5 m to the left of the
	# Airport road and then the City road, and on beside the road into town.
	var line := PackedVector2Array(by_name["Airport"].points)
	line.append_array(by_name["City"].points.slice(1))
	var into: Rect2 = Layout.TOWN_LINKS[0]
	for step in range(1, int(into.size.x * 0.5) - 5):
		line.append(Vector2(into.position.x + step * 2.0, into.get_center().y))
	var poles: PackedFloat32Array = out.poles
	for i in range(20, line.size() - 2, 25):
		for shift: int in [0, 4, -4, 8, -8]:
			var j := clampi(i + shift, 1, line.size() - 2)
			var along := (line[j + 1] - line[j - 1]).normalized()
			var across := Vector2(-along.y, along.x)
			var at := line[j] - across * 10.5
			if _clear(grid, at, 9.0):
				poles.append_array(PackedFloat32Array([at.x, ground.height_at(at.x, at.y) - 0.3, at.y, atan2(-across.y, across.x)]))
				break
	# A wire-mesh fence between the Perimeter road and the airfield, open along the apron.
	var fence_z: float = by_name["Perimeter"].points[0].y + Layout.PAVED.half + Layout.PAVED.shoulder + 3.0
	for stretch: Array in [[by_name["Perimeter"].points[0].x + 12.0, Layout.APRON.position.x - 1.5], [Layout.APRON.end.x + 1.5, by_name["Perimeter"].points[-1].x - 12.0]]:
		var posts := PackedVector3Array()
		var x: float = stretch[0]
		while x <= stretch[1]:
			posts.append(Vector3(x, ground.height_at(x + 0.37, fence_z) - 0.05, fence_z))
			x += 3.0
		out.fences.append({"kind": MESH_FENCE, "points": posts})
	# Wooden fences along stretches of the Farm track, where it runs through open land.
	var track: Dictionary = by_name["FarmTrack"]
	var random := RandomNumberGenerator.new()
	random.seed = seed_number * 419 + 77
	for side: float in [-1.0, 1.0]:
		var posts := PackedVector3Array()
		var fenced := false
		for i in range(20, track.points.size() - 20, 2):
			if i % 100 < 2:
				fenced = random.randf() < 0.55
			var along: Vector2 = (track.points[i + 1] - track.points[i - 1]).normalized()
			var at: Vector2 = track.points[i] + Vector2(-along.y, along.x) * side * 6.5
			var height := ground.height_at(at.x, at.y)
			var cover := ground.cover_at(at.x, at.y)
			if fenced and cover != Land.FOREST and cover != Land.PAVED and _clear(grid, at, 6.0) \
					and (posts.is_empty() or absf(height - posts[-1].y) < 1.2):
				posts.append(Vector3(at.x, height - 0.05, at.y))
			else:
				if posts.size() >= 6:
					out.fences.append({"kind": WOOD_FENCE, "points": posts})
				posts = PackedVector3Array()
		if posts.size() >= 6:
			out.fences.append({"kind": WOOD_FENCE, "points": posts})


# ---------------------------------------------------------------------------
# Building it
# ---------------------------------------------------------------------------

var _districts := {} # the city's districts: id -> Part
var _cells := {} # the countryside in squares: (x, 0 or 1 for wires, z) -> Part


func _ready() -> void:
	var started := Time.get_ticks_usec()
	_detail = ShaderMaterial.new()
	_detail.shader = DETAIL
	_wire = ShaderMaterial.new()
	_wire.shader = WIRE
	_make_kit()
	if made.is_empty():
		made = plan(map_seed, city.made, roads, land)
	_furnish_city()
	_line_roads()
	_build_station()
	_build_hangars()
	_light_airport()
	_show_parts()
	_make_lights()
	_set_night(0.0)
	counts.ms = (Time.get_ticks_usec() - started) / 1000.0


func _body(body_name: String, surface: int) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = body_name
	body.collision_layer = SOLID
	body.collision_mask = SOLID
	body.set_meta(&"surface", surface)
	add_child(body)
	return body


# A solid box, given to the physics engine without a node of its own. Boxes of one size share a shape.
func _solid(body: StaticBody3D, size: Vector3, at: Transform3D) -> void:
	if not _boxes.has(size):
		var box := BoxShape3D.new()
		box.size = size
		_boxes[size] = box
	PhysicsServer3D.body_add_shape(body.get_rid(), _boxes[size].get_rid(), at)
	counts.solids = counts.get("solids", 0) + 1


func _stood(at: Vector3, yaw := 0.0) -> Transform3D:
	return Transform3D(Basis(Vector3.UP, yaw), at)


func _show(part: Part, material: Material, shadows: bool) -> MeshInstance3D:
	var look := MeshInstance3D.new()
	look.mesh = part.mesh(material)
	look.position = part.origin
	look.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	look.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	add_child(look)
	@warning_ignore("integer_division")
	counts.triangles = counts.get("triangles", 0) + part.v.size() / 2
	return look


# A lamp as a point of light (mega_wire.gdshader keeps it at least a pixel across).
func _glint(part: Part, at: Vector3, colour: Color, size: float) -> void:
	part.raw(PackedVector3Array([at, at, at, at]), PackedVector3Array([Vector3.UP, Vector3.UP, Vector3.UP, Vector3.UP]),
			PackedColorArray([colour, colour, colour, colour]), PackedVector2Array([Vector2(-1.0, -1.0), Vector2(1.0, -1.0), Vector2(1.0, 1.0), Vector2(-1.0, 1.0)]), 2.0, size)


# A real light that is only on when it is dark.
func _night_light(at: Vector3, reach: float, energy: float) -> void:
	var light := OmniLight3D.new()
	light.position = at
	light.light_color = Color(1.0, 0.92, 0.78)
	light.omni_range = reach
	light.shadow_enabled = false
	light.distance_fade_enabled = true
	light.distance_fade_begin = 180.0
	light.distance_fade_length = 60.0
	light.set_meta(&"full", energy)
	light.light_energy = energy
	Photometry.calibrate_fixture(light, 2800.0, 3800.0)
	add_child(light)
	_by_night.append(light)


# The part that holds the street furniture of the district a spot is in.
func _district(at: Vector3) -> Part:
	var grid: Rect2 = Layout.TOWN
	var last := (grid.size / Layout.TOWN_BLOCK).round() - Vector2.ONE
	@warning_ignore("integer_division")
	var col := clampi(int((at.x - grid.position.x) / Layout.TOWN_BLOCK.x), 0, int(last.x)) / Town.DISTRICT.x
	@warning_ignore("integer_division")
	var row := clampi(int((at.z - grid.position.y) / Layout.TOWN_BLOCK.y), 0, int(last.y)) / Town.DISTRICT.y
	var id := row * 100 + col
	if not _districts.has(id):
		var part := Part.new()
		var size := Layout.TOWN_BLOCK * Vector2(Town.DISTRICT)
		part.origin = Vector3(grid.position.x + (col + 0.5) * size.x, Layout.CITY.level, grid.position.y + (row + 0.5) * size.y)
		_districts[id] = part
	return _districts[id]


# The part that holds what stands along the roads in the square a spot is in.
func _cell(at: Vector3, wires := false) -> Part:
	var key := Vector3i(floori(at.x / CELL), 1 if wires else 0, floori(at.z / CELL))
	if not _cells.has(key):
		var part := Part.new()
		part.origin = Vector3((key.x + 0.5) * CELL, 0.0, (key.z + 0.5) * CELL)
		_cells[key] = part
	return _cells[key]


func _furnish_city() -> void:
	var level: float = Layout.CITY.level
	var kerb := level + Town.KERB
	var middle := Layout.TOWN.get_center()
	var furniture := _body("CityFurniture", Surfaces.METAL)
	var parked := _body("CityCars", Surfaces.METAL)
	var glints := Part.new()
	glints.origin = Vector3(middle.x, level, middle.y)
	var lamps: PackedFloat32Array = made.lamps
	for i in range(0, lamps.size(), 4):
		var kind := int(lamps[i + 3])
		var tall: float = LAMP_HEADS[kind].y + 0.3
		var at := Vector3(lamps[i], level if kind == MAST else kerb, lamps[i + 1])
		_district(at).place(_kit.lamps[kind], at, lamps[i + 2])
		_solid(furniture, Vector3(0.2, tall, 0.2), _stood(at + Vector3.UP * tall * 0.5))
		for way: float in [1.0, -1.0] if kind == MAST else [1.0]:
			_glint(glints, at + Basis(Vector3.UP, lamps[i + 2]) * Vector3(LAMP_HEADS[kind].x * way, LAMP_HEADS[kind].y, 0.0), GLOW, 0.3)
		# Where its real light goes when the camera is near: under the lamp, or under a mast's two.
		_heads.append(at + Basis(Vector3.UP, lamps[i + 2]) * Vector3(0.0 if kind == MAST else LAMP_HEADS[kind].x, LAMP_HEADS[kind].y - 0.4, 0.0))
	var signals: PackedFloat32Array = made.signals
	for i in range(0, signals.size(), 4):
		var corner := int(signals[i + 2])
		var east := corner & 1
		var south := corner >> 1
		var at := Vector3(signals[i], kerb, signals[i + 1])
		_district(at).place(_kit.signals[0 if east != south else 1], at, PI if south else 0.0, Vector2(signals[i + 3], 0.0))
		_solid(furniture, Vector3(0.16, 3.7, 0.16), _stood(at + Vector3.UP * 1.85))
	var benches: PackedFloat32Array = made.benches
	for i in range(0, benches.size(), 3):
		var at := Vector3(benches[i], kerb, benches[i + 1])
		_district(at).place(_kit.bench, at, benches[i + 2])
		_solid(furniture, Vector3(1.8, 0.95, 0.52), _stood(at + Basis(Vector3.UP, benches[i + 2]) * Vector3(0.0, 0.475, 0.14), benches[i + 2]))
	var bins: PackedFloat32Array = made.bins
	for i in range(0, bins.size(), 2):
		var at := Vector3(bins[i], kerb, bins[i + 1])
		_district(at).place(_kit.bin, at, 0.0)
		_solid(furniture, Vector3(0.56, 0.88, 0.56), _stood(at + Vector3.UP * 0.44))
	# Parked cars: for each block one mesh of them in full and one of boxes for further away.
	var cars: PackedFloat32Array = made.cars
	var full := {}
	var plain := {}
	for i in range(0, cars.size(), 5):
		var block := int(cars[i + 4])
		if not full.has(block):
			var centre: Vector2 = city.made.blocks[block].rect.get_center()
			for parts: Dictionary in [full, plain]:
				var part := Part.new()
				part.origin = Vector3(centre.x, level, centre.y)
				parts[block] = part
		var which := int(cars[i + 3])
		@warning_ignore("integer_division")
		var spec: Array = CARS[which / PAINTS.size()]
		var at := Vector3(cars[i], level, cars[i + 1])
		full[block].place(_kit.cars[which], at, cars[i + 2])
		plain[block].place(_kit.car_boxes[which], at, cars[i + 2])
		_solid(parked, Vector3(spec[1], spec[12] - 0.25, spec[0]), _stood(at + Vector3.UP * (0.25 + (spec[12] - 0.25) * 0.5), cars[i + 2]))
	for block: int in full:
		var near := _show(full[block], _detail, true)
		near.visibility_range_end = CARS_NEAR
		near.visibility_range_end_margin = 12.0
		var far := _show(plain[block], _detail, false)
		far.custom_aabb = near.mesh.get_aabb() # so that both are measured from the same spot
		far.visibility_range_begin = CARS_NEAR
		far.visibility_range_begin_margin = 12.0
		far.visibility_range_end = CARS_SEEN
		far.visibility_range_end_margin = 60.0
	_by_night.append(_show(glints, _wire, false))
	@warning_ignore("integer_division")
	counts.merge({"lamps": lamps.size() / 4, "signals": signals.size() / 4, "benches": benches.size() / 3, "bins": bins.size() / 2, "cars": cars.size() / 5}, true)


# What stands along the roads: guardrails, signs, the power line, fences, direction boards.
func _line_roads() -> void:
	var roadside := _body("Roadside", Surfaces.METAL)
	var up := Vector3.UP
	var rail_metres := 0.0
	for run: PackedVector3Array in made.rails:
		for k in run.size():
			var here := run[k]
			var part := _cell(here)
			if k > 0 and k < run.size() - 1:
				part.post(here, 0.72, 0.05, 0.05, ZINC)
			if k == run.size() - 1:
				break
			# The beam between this post and the next. A run's two ends go down into the ground.
			var next := run[k + 1]
			var along := next - here
			var side := Vector3(-along.z, 0.0, along.x).normalized() * 0.05
			var a := Vector2(-0.06, 0.0) if k == 0 else Vector2(0.42, 0.74)
			var b := Vector2(-0.06, 0.0) if k == run.size() - 2 else Vector2(0.42, 0.74)
			var inside := (here + next) * 0.5 + up * ((a.x + a.y + b.x + b.y) * 0.25)
			for way: float in [1.0, -1.0]:
				part.face(here + side * way + up * a.x, next + side * way + up * b.x, next + side * way + up * b.y, here + side * way + up * a.y, inside, ZINC, GLOSS)
			part.face(here - side + up * a.y, here + side + up * a.y, next + side + up * b.y, next - side + up * b.y, inside, ZINC, GLOSS)
			_solid(roadside, Vector3(0.3, 0.78, snappedf(along.length() + 0.2, 0.25)), Transform3D(Basis.looking_at(along.normalized()), (here + next) * 0.5 + up * 0.39))
			rail_metres += along.length()
	var signs: PackedFloat32Array = made.signs
	for i in range(0, signs.size(), 5):
		var at := Vector3(signs[i], signs[i + 1], signs[i + 2])
		(_district(at) if Layout.CITY.rect.has_point(Vector2(at.x, at.z)) else _cell(at)).place(_kit.signs[int(signs[i + 4])], at, signs[i + 3])
		_solid(roadside, Vector3(0.1, 2.8, 0.1), _stood(at + up * 1.4))
	# Poles, and three wires from each to the next, hanging a little.
	var poles: PackedFloat32Array = made.poles
	var hung := [Vector3(-1.1, 9.03, 0.0), Vector3(0.0, 9.74, 0.0), Vector3(1.1, 9.03, 0.0)]
	var dark := Color(0.014, 0.014, 0.016)
	var before := Transform3D()
	for i in range(0, poles.size(), 4):
		var stands := _stood(Vector3(poles[i], poles[i + 1], poles[i + 2]), poles[i + 3])
		_cell(stands.origin).place(_kit.pole, stands.origin, poles[i + 3])
		_solid(roadside, Vector3(0.3, 9.7, 0.3), _stood(stands.origin + up * 4.85))
		if i > 0 and before.origin.distance_to(stands.origin) < 140.0:
			var wires := _cell((before.origin + stands.origin) * 0.5, true)
			for point: Vector3 in hung:
				var from := before * point
				var to := stands * point
				var sag := from.distance_to(to) * 0.022
				var last := from
				for piece in range(1, 9):
					var t := piece / 8.0
					var next := from.lerp(to, t) - up * sag * 4.0 * t * (1.0 - t)
					var runs := (next - last).normalized()
					wires.raw(PackedVector3Array([last, last, next, next]), PackedVector3Array([runs, runs, runs, runs]), PackedColorArray([dark, dark, dark, dark]),
							PackedVector2Array([Vector2(-1.0, 0.0), Vector2(1.0, 0.0), Vector2(1.0, 0.0), Vector2(-1.0, 0.0)]), 0.0, 0.014)
					last = next
		before = stands
	var fence_metres := 0.0
	for fence: Dictionary in made.fences:
		var posts: PackedVector3Array = fence.points
		var mesh_fence: bool = fence.kind == MESH_FENCE
		var tall := 2.4 if mesh_fence else 1.2
		for k in posts.size():
			var here := posts[k]
			var part := _cell(here)
			part.post(here, tall + 0.05, 0.035 if mesh_fence else 0.06, 0.035 if mesh_fence else 0.06, ZINC if mesh_fence else WOOD)
			if k == posts.size() - 1:
				break
			var next := posts[k + 1]
			var along := next - here
			var side := Vector3(-along.z, 0.0, along.x).normalized()
			if mesh_fence:
				# A rail along the top, and the mesh under it.
				for way: float in [1.0, -1.0]:
					part.face(here + side * 0.02 * way + up * (tall - 0.05), next + side * 0.02 * way + up * (tall - 0.05), next + side * 0.02 * way + up * tall,
							here + side * 0.02 * way + up * tall, (here + next) * 0.5 + up * (tall - 0.025), ZINC)
				_cell(here, true).raw(PackedVector3Array([here, next, next + up * tall, here + up * tall]), PackedVector3Array([side, side, side, side]),
						PackedColorArray([ZINC, ZINC, ZINC, ZINC]), PackedVector2Array([Vector2.ZERO, Vector2(along.length(), 0.0), Vector2(along.length(), tall), Vector2(0.0, tall)]), 1.0, 0.0)
			else:
				for height: float in [0.5, 0.95]:
					for way: float in [1.0, -1.0]:
						part.face(here + side * 0.03 * way + up * height, next + side * 0.03 * way + up * height, next + side * 0.03 * way + up * (height + 0.12),
								here + side * 0.03 * way + up * (height + 0.12), (here + next) * 0.5 + up * (height + 0.06), WOOD)
			_solid(roadside, Vector3(0.14, tall, snappedf(along.length() + 0.1, 0.25)), Transform3D(Basis.looking_at(along.normalized()), (here + next) * 0.5 + up * tall * 0.5))
			fence_metres += along.length()
	for board: Array in made.boards:
		var at: Vector3 = board[0]
		var turned := Basis(Vector3.UP, board[1])
		_cell(at).place(_kit.signs[BOARD], at, board[1])
		_solid(roadside, Vector3(3.2, 3.7, 0.2), Transform3D(turned, at + up * 1.85))
		var words := Label3D.new()
		words.text = board[2]
		words.font_size = 64
		words.pixel_size = 0.0062
		words.outline_size = 0
		words.shaded = true
		words.double_sided = false
		words.alpha_cut = Label3D.ALPHA_CUT_DISCARD
		words.modulate = Color(0.82, 0.82, 0.78)
		words.visibility_range_end = 260.0
		words.transform = Transform3D(turned, at + turned * Vector3(0.0, 2.9, 0.05))
		add_child(words)
	@warning_ignore("integer_division")
	counts.merge({"rails": made.rails.size(), "rail_metres": int(rail_metres), "signs": signs.size() / 5, "poles": poles.size() / 4,
			"fences": made.fences.size(), "fence_metres": int(fence_metres), "boards": made.boards.size()}, true)


# The gas station beside the road into town from the west: a forecourt, a canopy over two
# rows of pumps, a shop and a price sign.
func _build_station() -> void:
	var pad: Rect2 = Layout.FUEL
	var level: float = Layout.CITY.level
	var corner := Vector3(pad.position.x, level, pad.position.y)
	var body := _body("GasStation", Surfaces.CONCRETE)
	var centre := Vector3(pad.get_center().x, level, pad.get_center().y)
	_solid(body, Vector3(pad.size.x, 1.0, pad.size.y), _stood(centre + Vector3.DOWN * 0.5))
	var ground := Part.new()
	ground.origin = centre
	ground.quad(corner + Vector3(0.0, 0.0, pad.size.y), corner + Vector3(pad.size.x, 0.0, pad.size.y), corner + Vector3(pad.size.x, 0.0, 0.0), corner, Color.WHITE)
	var concrete := ShaderMaterial.new()
	concrete.shader = PAVING
	concrete.set_shader_parameter("kind", 4)
	_show(ground, concrete, false).visibility_range_end = 2500.0
	var part := Part.new()
	part.origin = centre
	var pale := Color(0.27, 0.27, 0.26)
	var red := Color(0.33, 0.025, 0.02)
	var x := 30.0 # the middle of the canopy, from the pad's west edge
	# The canopy: a red edge, pale above and below, light panels underneath.
	part.box(corner + Vector3(x - 13.0, 5.3, 11.0), corner + Vector3(x + 13.0, 5.95, 32.0), red, PAINT, 4 | 8)
	part.box(corner + Vector3(x - 13.0, 5.3, 11.0), corner + Vector3(x + 13.0, 5.95, 32.0), pale, PAINT, 1 | 2 | 16 | 32)
	_solid(body, Vector3(26.0, 0.65, 21.0), _stood(corner + Vector3(x, 5.62, 21.5)))
	for z: float in [17.0, 26.0]:
		part.box(corner + Vector3(x - 5.0, 0.0, z - 0.55), corner + Vector3(x + 5.0, 0.15, z + 0.55), Color(0.2, 0.2, 0.19))
		_solid(body, Vector3(10.0, 0.15, 1.1), _stood(corner + Vector3(x, 0.075, z)))
		for side: float in [-1.0, 1.0]:
			var column := corner + Vector3(x + side * 4.5, 0.0, z)
			part.box(column + Vector3(-0.2, 0.15, -0.2), column + Vector3(0.2, 5.3, 0.2), pale, PAINT, 4 | 8)
			_solid(body, Vector3(0.4, 5.3, 0.4), _stood(column + Vector3.UP * 2.65))
			var pump := corner + Vector3(x + side * 1.8, 0.15, z)
			part.box(pump + Vector3(-0.45, 0.0, -0.25), pump + Vector3(0.45, 1.6, 0.25), red, GLOSS)
			for way: float in [1.0, -1.0]:
				part.face(pump + Vector3(-0.32, 1.0, 0.255 * way), pump + Vector3(0.32, 1.0, 0.255 * way), pump + Vector3(0.32, 1.45, 0.255 * way),
						pump + Vector3(-0.32, 1.45, 0.255 * way), pump + Vector3.UP, Color(0.02, 0.03, 0.035), GLASS)
			_solid(body, Vector3(0.9, 1.6, 0.5), _stood(pump + Vector3.UP * 0.8))
			var bin := corner + Vector3(x + side * 3.2, 0.15, z)
			part.place(_kit.bin, bin, 0.0)
			_solid(body, Vector3(0.56, 0.88, 0.56), _stood(bin + Vector3.UP * 0.44))
			var lit := corner + Vector3(x + side * 6.0, 5.29, z)
			part.quad(lit + Vector3(-1.2, 0.0, -0.5), lit + Vector3(1.2, 0.0, -0.5), lit + Vector3(1.2, 0.0, 0.5), lit + Vector3(-1.2, 0.0, 0.5), Color(1.0, 0.95, 0.85), LAMP)
		_night_light(corner + Vector3(x, 4.6, z), 15.0, 2.2)
	# The price sign by the road: a tall board with glowing panels on both faces.
	var sign_foot := corner + Vector3(pad.size.x - 7.0, 0.0, 3.0)
	part.box(sign_foot + Vector3(-0.9, 0.0, -0.2), sign_foot + Vector3(0.9, 7.0, 0.2), Color(0.03, 0.03, 0.035))
	_solid(body, Vector3(1.8, 7.0, 0.4), _stood(sign_foot + Vector3.UP * 3.5))
	for way: float in [1.0, -1.0]:
		for panel: Array in [[5.2, 6.8, Color(1.0, 0.22, 0.08)], [4.3, 4.9, Color(0.85, 0.85, 0.75)], [3.5, 4.1, Color(0.85, 0.85, 0.75)], [2.7, 3.3, Color(0.85, 0.85, 0.75)]]:
			part.face(sign_foot + Vector3(-0.75, panel[0], 0.205 * way), sign_foot + Vector3(0.75, panel[0], 0.205 * way), sign_foot + Vector3(0.75, panel[1], 0.205 * way),
					sign_foot + Vector3(-0.75, panel[1], 0.205 * way), sign_foot + Vector3.UP * 4.0, panel[2], LAMP)
	# Two customers, a bench and bins.
	for parked: Array in [[Vector3(x - 1.5, 0.0, 14.6), -PI * 0.5, 2 * PAINTS.size() + 1], [Vector3(x + 21.0, 0.0, 31.5), PI, 4], [Vector3(x + 24.0, 0.0, 31.4), PI, 4 * PAINTS.size() + 5]]:
		var spec: Array = CARS[parked[2] / PAINTS.size()]
		part.place(_kit.cars[parked[2]], corner + parked[0], parked[1])
		_solid(body, Vector3(spec[1], spec[12] - 0.25, spec[0]), _stood(corner + parked[0] + Vector3.UP * (0.25 + (spec[12] - 0.25) * 0.5), parked[1]))
	part.place(_kit.bench, corner + Vector3(15.0, 0.0, 34.6), PI)
	_solid(body, Vector3(1.8, 0.95, 0.52), _stood(corner + Vector3(15.0, 0.475, 34.46)))
	part.place(_kit.bin, corner + Vector3(16.6, 0.0, 34.5), 0.0)
	_solid(body, Vector3(0.56, 0.88, 0.56), _stood(corner + Vector3(16.6, 0.44, 34.5)))
	_show(part, _detail, true).visibility_range_end = 1500.0
	# The shop, painted like the city's buildings.
	var shop := Rect2(pad.position + Vector2(18.0, 35.0), Vector2(26.0, 9.0))
	var batch := Town.Batch.new()
	batch.origin = Vector3(centre.x, 0.0, centre.z)
	Town._shape(batch, Town._box(shop, 0.0, 4.6, Town.MASONRY, Color(0.3, 0.27, 0.22), 0.37), true)
	_show_walls(batch, level).visibility_range_end = 2500.0
	_solid(body, Vector3(shop.size.x, 4.6, shop.size.y), _stood(Vector3(shop.get_center().x, level + 2.3, shop.get_center().y)))


# Walls painted by the city's shader.
func _show_walls(batch: Town.Batch, level: float) -> MeshInstance3D:
	var look := MeshInstance3D.new()
	look.mesh = batch.mesh(city.facade)
	look.position = Vector3(batch.origin.x, level, batch.origin.z)
	look.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	add_child(look)
	@warning_ignore("integer_division")
	counts.triangles = counts.get("triangles", 0) + batch.indices.size() / 3
	return look


# Two hangars at the west end of the apron, open towards it: ribbed walls under a low roof,
# big enough to park a plane in. Solid: the walls, the roof, and the wall over the door.
func _build_hangars() -> void:
	var level: float = Layout.AIRPORT.level
	var body := _body("Hangars", Surfaces.METAL)
	var eaves := 8.0
	var ridge := 10.4
	var door := Vector2(26.0, 7.2) # how wide and how high the way in is
	var lamps := Part.new()
	lamps.origin = Vector3(Layout.HANGARS[0].get_center().x, level, Layout.HANGARS[0].get_center().y)
	for index in Layout.HANGARS.size():
		var rect: Rect2 = Layout.HANGARS[index]
		var x0 := rect.position.x
		var x1 := rect.end.x
		var z0 := rect.position.y
		var z1 := rect.end.y
		var centre := rect.get_center()
		var jamb := (rect.size.y - door.x) * 0.5
		var middle := Vector3(centre.x, 4.0, centre.y)
		var colour: Color = [Color(0.27, 0.29, 0.31), Color(0.3, 0.27, 0.22)][index % 2]
		colour.a = 0.31 + 0.2 * index
		var dark := Color(0.06, 0.062, 0.066, colour.a)
		var batch := Town.Batch.new()
		batch.origin = Vector3(centre.x, 0.0, centre.y)
		# Each wall from the outside and from the inside: from x, z to x, z, and from what height to what.
		for wall: Array in [[x0, z0, x0, z1, 0.0, eaves], [x0, z0, x1, z0, 0.0, eaves], [x0, z1, x1, z1, 0.0, eaves],
				[x1, z0, x1, z0 + jamb, 0.0, eaves], [x1, z1 - jamb, x1, z1, 0.0, eaves], [x1, z0 + jamb, x1, z1 - jamb, door.y, eaves]]:
			var a := Vector3(wall[0], wall[4], wall[1])
			var b := Vector3(wall[2], wall[4], wall[3])
			var c := Vector3(wall[2], wall[5], wall[3])
			var d := Vector3(wall[0], wall[5], wall[1])
			batch.face(a, b, c, d, middle, Town.SHED, colour)
			batch.face(a, b, c, d, a + c - middle, Town.PLAIN, dark)
		for x: float in [x0, x1]: # the walls' pointed tops, front and back
			var a := Vector3(x, eaves, z0)
			var b := Vector3(x, eaves, z1)
			var top := Vector3(x, ridge, centre.y)
			batch.face(a, b, top, top, middle, Town.PLAIN, colour)
			batch.face(a, b, top, top, a + b - middle, Town.PLAIN, dark)
		for z: float in [z0, z1]: # the two slopes of the roof, from above and from below
			var a := Vector3(x0, eaves, z)
			var b := Vector3(x1, eaves, z)
			var c := Vector3(x1, ridge, centre.y)
			var d := Vector3(x0, ridge, centre.y)
			batch.face(a, b, c, d, middle, Town.ROOF, Color(0.1, 0.105, 0.11, colour.a), true)
			batch.face(a, b, c, d, middle + Vector3.UP * 30.0, Town.PLAIN, dark)
			var slope := atan2(ridge - eaves, rect.size.y * 0.5) * (-1.0 if z == z0 else 1.0)
			_solid(body, Vector3(rect.size.x, 0.3, Vector2(rect.size.y * 0.5, ridge - eaves).length()),
					Transform3D(Basis(Vector3.RIGHT, slope), Vector3(centre.x, level + (eaves + ridge) * 0.5 - 0.15, (z + centre.y) * 0.5)))
		var look := _show_walls(batch, level)
		look.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_DOUBLE_SIDED
		look.visibility_range_end = 5000.0
		_solid(body, Vector3(0.5, eaves, rect.size.y), _stood(Vector3(x0 + 0.25, level + eaves * 0.5, centre.y)))
		for z: float in [z0 + 0.25, z1 - 0.25]:
			_solid(body, Vector3(rect.size.x, eaves, 0.5), _stood(Vector3(centre.x, level + eaves * 0.5, z)))
		for z: float in [z0 + jamb * 0.5, z1 - jamb * 0.5]:
			_solid(body, Vector3(0.5, eaves, jamb), _stood(Vector3(x1 - 0.25, level + eaves * 0.5, z)))
		_solid(body, Vector3(0.5, 9.0 - door.y, door.x), _stood(Vector3(x1 - 0.25, level + (9.0 + door.y) * 0.5, centre.y)))
		# Two strips of light under the roof, a real light at night, and its number over the door.
		for z: float in [-6.0, 6.0]:
			lamps.box(Vector3(centre.x - 11.0, level + 7.6, centre.y + z - 0.2), Vector3(centre.x + 11.0, level + 7.7, centre.y + z + 0.2), GLOW, LAMP, 0)
		_night_light(Vector3(centre.x, level + 6.8, centre.y), 26.0, 2.4)
		var words := Label3D.new()
		words.text = "HANGAR %d" % (index + 1)
		words.font_size = 160
		words.pixel_size = 0.009
		words.outline_size = 0
		words.shaded = true
		words.double_sided = false
		words.alpha_cut = Label3D.ALPHA_CUT_DISCARD
		words.modulate = Color(0.75, 0.75, 0.72)
		words.visibility_range_end = 700.0
		words.transform = Transform3D(Basis(Vector3.UP, PI * 0.5), Vector3(x1 + 0.06, level + 8.75, centre.y))
		add_child(words)
	_show(lamps, _detail, false).visibility_range_end = 1500.0


# The airfield's lamps, as points of light: white along the runway's edges, green across its
# ends, blue along the taxiway.
func _light_airport() -> void:
	var runway: Rect2 = Layout.RUNWAY
	var taxiway: Rect2 = Layout.TAXIWAY
	var level: float = Layout.AIRPORT.level + 0.35
	var lights := Part.new()
	lights.origin = Vector3(runway.get_center().x, level, runway.get_center().y)
	var x := runway.position.x
	while x <= runway.end.x + 0.1:
		for z: float in [runway.position.y - 1.0, runway.end.y + 1.0]:
			_glint(lights, Vector3(x, level, z), Color(1.0, 0.94, 0.82), 0.22)
		x += 60.0
	for end: float in [runway.position.x - 1.0, runway.end.x + 1.0]:
		for step in 9:
			_glint(lights, Vector3(end, level, runway.position.y + runway.size.y * step / 8.0), Color(0.2, 1.0, 0.4), 0.22)
	x = taxiway.position.x
	while x <= taxiway.end.x + 0.1:
		if x < Layout.APRON.position.x or x > Layout.APRON.end.x: # the apron's side is open paving
			_glint(lights, Vector3(x, level, taxiway.position.y - 0.8), Color(0.25, 0.45, 1.0), 0.18)
		var at_link := false
		for link: float in Layout.LINKS:
			at_link = at_link or absf(x - link) < Layout.LINK_WIDTH * 0.5 + 1.5
		if not at_link:
			_glint(lights, Vector3(x, level, taxiway.end.y + 0.8), Color(0.25, 0.45, 1.0), 0.18)
		x += 40.0
	@warning_ignore("integer_division")
	counts.airport_lights = lights.v.size() / 4
	_by_night.append(_show(lights, _wire, false))


# A mesh for each district's furniture and each square of roadside.
func _show_parts() -> void:
	for id: int in _districts:
		var look := _show(_districts[id], _detail, true)
		# Shown while the district's buildings are drawn in full, and with them.
		var buildings := city.get_node_or_null("Far%d" % id)
		if buildings:
			look.visibility_parent = look.get_path_to(buildings)
		else:
			look.visibility_range_end = Town.NEAR
	for key: Vector3i in _cells:
		var look := _show(_cells[key], _wire if key.y == 1 else _detail, key.y == 0)
		look.visibility_range_end = ROADSIDE_SEEN
		look.visibility_range_end_margin = 50.0
	_districts.clear()
	_cells.clear()


# ---------------------------------------------------------------------------
# Night
# ---------------------------------------------------------------------------

func _make_lights() -> void:
	for index in LIGHTS:
		var light := OmniLight3D.new()
		light.light_color = GLOW
		light.omni_range = 17.0
		light.shadow_enabled = false
		light.light_specular = 0.3
		light.light_energy = 2.6
		Photometry.calibrate_fixture(light, 7500.0, 4000.0)
		light.light_cull_mask = 0xfffff & ~Town.GROUND_LAYER # the paving shader paints the lamps' light on the streets itself
		light.set_meta(&"shadow_receiver_mask", Town.GROUND_LAYER)
		light.distance_fade_enabled = true
		light.distance_fade_begin = LIGHT_REACH - 25.0
		light.distance_fade_length = 25.0
		light.visible = false
		add_child(light)
		_lights.append(light)


func _set_night(night: float) -> void:
	_night = night
	_detail.set_shader_parameter("night", night)
	_wire.set_shader_parameter("night", night)
	_wire.set_shader_parameter("wire_radiance", 1.0 - 0.92 * night)
	for node in _by_night:
		node.visible = night > 0.02
		if node is OmniLight3D:
			node.light_energy = node.get_meta(&"full") * night
	_lit_from = Vector3(INF, 0.0, 0.0)


# Twice a second: how dark it is, and at night the real lights to the lamps nearest the camera.
func _process(delta: float) -> void:
	_wait -= delta
	if _wait > 0.0:
		return
	_wait = 0.5
	if absf(city.night - _night) > 0.01:
		_set_night(city.night)
	if Photometry.physical_units():
		var sky = get_parent().get_node("Atmosphere")
		_wire.set_shader_parameter("wire_radiance", sky.environment.ambient_light_energy + Photometry.render_energy(sky.sun) * 0.28)
		_wire.set_shader_parameter("lamp_radiance", 0.006)
	var camera := get_viewport().get_camera_3d()
	if camera == null or (_night < 0.05 and not _lights[0].visible):
		return
	var from := camera.global_position
	if from.distance_squared_to(_lit_from) < 9.0 and not _street_handoff:
		return
	_lit_from = from
	var found := []
	if _night >= 0.05 and Vector2(from.x, from.z).distance_to(Layout.TOWN.get_center()) < 1300.0:
		for index in _heads.size():
			var away := _heads[index].distance_squared_to(from)
			if away < LIGHT_REACH * LIGHT_REACH:
				found.append([away, index])
		found.sort()
	var wanted := {}
	for index in mini(LIGHTS, found.size()):
		wanted[found[index][1]] = true
	var shadows := get_parent().get_node_or_null("PositionalShadows")
	_street_handoff = false
	for head in _street_slots.keys():
		var light := _street_slots[head]
		if wanted.has(head):
			light.set_meta(&"shadow_retiring", null)
			light.light_energy = 2.6 * _night
		elif shadows and shadows.is_transitioning(light):
			shadows.retire(light)
			_street_handoff = true
		else:
			light.hide()
			light.set_meta(&"shadow_retiring", null)
			_street_slots.erase(head)
	var free := _lights.filter(func(light: OmniLight3D) -> bool: return not light.visible)
	for head: int in wanted:
		if not _street_slots.has(head) and not free.is_empty():
			var light := free.pop_back() as OmniLight3D
			light.position = _heads[head]
			light.light_energy = 2.6 * _night
			light.show()
			_street_slots[head] = light
