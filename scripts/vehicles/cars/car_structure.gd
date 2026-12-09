extends RefCounted

## A car's body as a soft structure: a grid of points through the whole car (6 across, 4 up,
## 10 along) that each remember how far they have been pushed out of place for good
## (`plastic`) and how far they are swinging about that right now (`elastic`).
##
## - The picture: car_body.gdshader and car_glass.gdshader bend every vertex by the grid
##   points around it, so the body, the glass, the cabin and the lamps crumple together. Every
##   car's grid is one row of a small texture all cars share.
## - The collision: the two hulls the physics uses are bent by the same grid, so a crushed
##   nose really is shorter.
## - The crash itself (host): each tick the points on the body's surface ("probes") look
##   along the way they are moving. Where one is about to meet something solid, the body
##   pushes back only as hard as that part of the structure can bear: a force that starts at
##   `first` and rises with every metre crushed, the way crash reconstruction describes a
##   car's stiffness (the CRASH3 model: force per width = A + B * crush). Whatever speed is
##   left over crushes the structure, so a car takes a few hundredths of a second and some
##   of its length to stop against a wall instead of stopping dead. Past `room` the soft
##   part is used up and what is behind it (the engine, the cabin's cage) gives too, but
##   several times as hard, for `more` metres; after that the ordinary rigid collision takes
##   over. When the structure has stopped the car it springs back a little, so a car comes
##   off a wall at about a tenth of the speed it went in with.
## - Things the probes do not see coming (a crate thrown at the car, a pole between two
##   probes, a blast) dent it afterwards, by the energy of the hit (`strike`).
##
## car.gd reads the grid back for everything that hangs off the body: where the wheels are
## and which way they point, what the engine and the radiator have suffered, the glass.

const NX := 6
const NY := 4
const NZ := 10
const NODES := NX * NY * NZ
const ROWS := 48 # cars that can be bent at once; any more share the last row
const CORNERS: Array[int] = [0, 1, NX, NX + 1, NX * NY, NX * NY + 1, NX * NY + NX, NX * NY + NX + 1]
const HEAVY := 150.0 # kg: anything lighter is shoved aside, and dents the car afterwards if at all
const MIN_SPEED := 2.2 # m/s into something before the structure gives
const STEPS := 4 # a crash is worked out this many times per physics tick
const SKIN := 0.02 # m kept between a crushed part and what crushed it
const REACH := 0.3 # m behind a probe that its look-ahead starts
# How strong the body is against a push from each side, for a 1400 kg car: [N before it
# gives at all, N more for every metre it has been crushed, m it can be crushed before the
# soft part is used up, m more that the hard part behind it gives]. It goes by which way
# the push comes, not by where on the body: the sill gives easily to a pole from the side
# and hardly at all to the ground under it.
enum { FRONT, REAR, SIDE, ROOF, FLOOR }
const SIDES := [
	[110000.0, 1050000.0, 0.78, 0.32],
	[85000.0, 950000.0, 0.62, 0.28],
	[110000.0, 1500000.0, 0.36, 0.1],
	[36000.0, 380000.0, 0.36, 0.08],
	[240000.0, 3200000.0, 0.12, 0.0],
]
const HARD := 5.0 # times as stiff, once the soft part is used up
const SHARE := 4.6 # a thing that meets one probe meets the structure behind its neighbours as well
const SPRING_BACK := 0.12 # of the speed of a 54 km/h hit comes back; more of a gentler one's, less of a harder one's
const SWING_STIFF := 1900.0 # the body's own springiness: about 7 Hz
const SWING_DAMP := 15.0
const WAKE := 5.0 # m/s2 of a jolt that sets the body swinging

static var atlas := PackedFloat32Array()
static var image: Image
static var texture: ImageTexture
static var taken: Array[int] = [] # row -> the instance ID of the car drawn from it
static var stale := false


class Frame extends RefCounted:
	var row := -1
	var from := Vector3.ZERO # the grid's first corner, in the car body's space
	var cell := Vector3.ONE # metres between grid points
	var per := Vector3.ONE # grid points per metre
	var plastic := PackedVector3Array()
	var elastic := PackedVector3Array()
	var swing := PackedVector3Array() # how fast `elastic` is changing
	var strain := PackedFloat32Array() # 0..1: how creased the metal around each point is
	var give := PackedFloat32Array() # how much each point sways under a jolt
	var limit := PackedFloat32Array() # the furthest each point can be pushed (m)
	var hard := PackedFloat32Array() # and the furthest in a really fast crash
	var stretch := PackedFloat32Array() # how much further than its neighbour a point may go, per metre between them
	var probes := PackedVector3Array() # points on the surface, as built
	var probe_node := PackedInt32Array() # the grid cell each is in (its first corner)
	var probe_weight := PackedFloat32Array() # eight per probe: its share of each corner
	var probe_out := PackedVector3Array() # which way is outwards there
	var sides: Array[Vector4] = [] # per side (FRONT...): one probe's [N, N/m, m, m] against a push from there
	var blow := 0.0 # m/s: how fast the crash it is in the middle of began
	var blow_at := 0 # when it last crumpled (ms)
	var now := PackedVector3Array() # the probes where they are after the damage
	var depth := PackedFloat32Array() # how far each has been pushed in
	var hulls := [] # [shape, first probe, how many, where the shape sits in the body]
	var shells: Array[GeometryInstance3D] = []
	var awake := 0.0 # seconds the body keeps swinging
	var version := 0 # goes up whenever the lasting shape changes
	var soften := 0.3 # how much of a sudden change of shape is eased in (guests: most of it)


# Builds the structure of a car: `hulls` are its two collision shapes (their corners become
# probes), `cabin` is [front, rear] of the stiff middle part along the car (z), `weight` is
# how heavy the car is next to a 1400 kg one.
static func build(car: Node3D, shapes: Array, shells: Array, cabin: Vector2, weight: float, host: bool) -> Frame:
	var frame := Frame.new()
	frame.soften = 0.3 if host else 0.85
	var low := Vector3.ONE * INF
	var high := Vector3.ONE * -INF
	for holder: CollisionShape3D in shapes:
		# Each car bends its own copy; the scene's shape is shared by every car of its kind.
		var shape := (holder.shape as ConvexPolygonShape3D).duplicate() as ConvexPolygonShape3D
		holder.shape = shape
		var first := frame.probes.size()
		for point in shape.points:
			var at := holder.position + point
			frame.probes.append(at)
			low = low.min(at)
			high = high.max(at)
		frame.hulls.append([shape, first, shape.points.size(), holder.position])
	# Parts of the model stick out past the hulls (mirrors, the splitter): the grid covers them too.
	for shell: MeshInstance3D in shells:
		var box := shell.mesh.get_aabb()
		low = low.min(shell.position + box.position)
		high = high.max(shell.position + box.end)
		frame.shells.append(shell)
		shell.extra_cull_margin = 0.6 # a bent body reaches past the box the model was built in
	frame.from = low - Vector3.ONE * 0.01
	frame.cell = (high - low + Vector3.ONE * 0.02) / Vector3(NX - 1, NY - 1, NZ - 1)
	frame.per = Vector3.ONE / frame.cell

	# More probes between the corners of the hulls, so that a narrow thing is less likely
	# to slip in between two of them.
	var corners := frame.probes.size()
	for a in corners:
		var nearest := [-1, -1]
		var gaps := [INF, INF]
		for b in corners:
			var gap := frame.probes[a].distance_squared_to(frame.probes[b])
			if b == a or gap < 0.02:
				continue
			if gap < gaps[0]:
				nearest = [b, nearest[0]]
				gaps = [gap, gaps[0]]
			elif gap < gaps[1]:
				nearest[1] = b
				gaps[1] = gap
		for b: int in nearest:
			if b > a and frame.probes[a].distance_to(frame.probes[b]) > 0.3:
				frame.probes.append((frame.probes[a] + frame.probes[b]) * 0.5)

	# Which way is out, and how strong the body is there.
	var middle := (low + high) * 0.5
	var spine_from := Vector3(0.0, middle.y, low.z + 0.9)
	var spine_to := Vector3(0.0, middle.y, high.z - 0.9)
	var count := [0.0, 0.0, 0.0, 0.0, 0.0] # probes facing each way
	for at in frame.probes:
		var out := (at - Geometry3D.get_closest_point_to_segment(at, spine_from, spine_to)).normalized()
		frame.probe_out.append(out)
		if absf(out.z) >= absf(out.x) and absf(out.z) >= absf(out.y):
			count[FRONT if out.z < 0.0 else REAR] += 1.0
		elif absf(out.y) > absf(out.x):
			count[ROOF if out.y > 0.0 else FLOOR] += 1.0
		else:
			count[SIDE] += 0.5 # the two sides are counted together
	for side in SIDES.size():
		var strength: Array = SIDES[side]
		var share: float = SHARE / maxf(count[side], 1.0)
		frame.sides.append(Vector4(float(strength[0]) * weight * share, float(strength[1]) * weight * share, strength[2], strength[3]))
	for index in frame.probes.size():
		var grid := _cell_of(frame, frame.probes[index])
		frame.probe_node.append(grid[0])
		for corner in 8:
			frame.probe_weight.append(grid[1 + corner])
	frame.now = frame.probes.duplicate()
	frame.depth.resize(frame.probes.size())

	# The grid: soft, far-travelling ends around a stiff cabin.
	frame.plastic.resize(NODES)
	frame.elastic.resize(NODES)
	frame.swing.resize(NODES)
	frame.strain.resize(NODES)
	for k in NZ:
		var z := frame.from.z + frame.cell.z * k
		var ahead := clampf((cabin.x - z) / maxf(cabin.x - low.z, 0.1), 0.0, 1.0) # 1 at the nose
		var behind := clampf((z - cabin.y) / maxf(high.z - cabin.y, 0.1), 0.0, 1.0) # 1 at the tail
		for j in NY:
			for i in NX:
				var outer := i == 0 or i == NX - 1
				var most := maxf(lerpf(0.14, 0.95, ahead), lerpf(0.14, 0.75, behind))
				var more := 0.3 if ahead > 0.0 else (0.25 if behind > 0.0 else 0.22)
				if ahead <= 0.0 and behind <= 0.0:
					# (The roof can come down as far as the points under it leave room for.)
					most = 0.4 if j == NY - 1 else (0.4 if outer else 0.14)
					more = 0.04 if j == NY - 1 else (0.1 if outer else 0.22)
				if j == 0:
					most *= 0.6 # the floor and the sills
					more *= 0.6
				frame.limit.append(most)
				frame.hard.append(most + more)
				frame.stretch.append(lerpf(0.3, 0.6, maxf(ahead, behind)))
				frame.give.append(0.3 + 0.7 * maxf(ahead, behind) + (0.35 if j == NY - 1 else 0.0))

	frame.row = _take_row(car)
	for shell in frame.shells:
		var corner := frame.from - shell.position
		shell.set_instance_shader_parameter(&"lattice", Vector4(corner.x, corner.y, corner.z, frame.row))
		shell.set_instance_shader_parameter(&"lattice_scale", frame.per)
		for surface in (shell as MeshInstance3D).mesh.get_surface_count():
			var material := (shell as MeshInstance3D).mesh.surface_get_material(surface) as ShaderMaterial
			if material and material.get_shader_parameter(&"lattices") != texture:
				material.set_shader_parameter(&"lattices", texture)
	car.tree_exiting.connect(func() -> void: _free_row(frame))
	_draw(frame)
	return frame


static func _take_row(car: Node) -> int:
	if texture == null:
		atlas.resize(NODES * ROWS * 4)
		image = Image.create_from_data(NODES, ROWS, false, Image.FORMAT_RGBAF, atlas.to_byte_array())
		texture = ImageTexture.create_from_image(image)
		taken.resize(ROWS)
	for row in ROWS:
		if taken[row] == 0 or not is_instance_id_valid(taken[row]):
			taken[row] = car.get_instance_id()
			return row
	return ROWS - 1


static func _free_row(frame: Frame) -> void:
	if frame.row >= 0 and frame.row < taken.size():
		taken[frame.row] = 0
		for node in NODES * 4:
			atlas[frame.row * NODES * 4 + node] = 0.0
		stale = true


# Once a tick, after every car has moved: hand the grids to the shaders.
static func flush() -> void:
	if stale and texture:
		stale = false
		image.set_data(NODES, ROWS, false, Image.FORMAT_RGBAF, atlas.to_byte_array())
		texture.update(image)


# [first corner of the grid cell a point is in, its share of each of the cell's 8 corners]
static func _cell_of(frame: Frame, at: Vector3) -> Array:
	var grid := ((at - frame.from) * frame.per).clamp(Vector3.ZERO, Vector3(NX - 1.001, NY - 1.001, NZ - 1.001))
	var whole := grid.floor()
	var part := grid - whole
	var rest := Vector3.ONE - part
	return [int(whole.x) + NX * (int(whole.y) + NY * int(whole.z)),
			rest.x * rest.y * rest.z, part.x * rest.y * rest.z, rest.x * part.y * rest.z, part.x * part.y * rest.z,
			rest.x * rest.y * part.z, part.x * rest.y * part.z, rest.x * part.y * part.z, part.x * part.y * part.z]


# How far the damage has moved a point of the body (given and returned in the body's space).
static func moved(frame: Frame, at: Vector3) -> Vector3:
	var grid := _cell_of(frame, at)
	var total := Vector3.ZERO
	for corner in 8:
		total += frame.plastic[int(grid[0]) + CORNERS[corner]] * float(grid[1 + corner])
	return total


# How the damage has turned what is fastened to the body at a point: radians about the
# body's x, y and z (half the curl of the bending).
static func turned(frame: Frame, at: Vector3) -> Vector3:
	var reach := 0.22
	var along_x := (moved(frame, at + Vector3(reach, 0, 0)) - moved(frame, at - Vector3(reach, 0, 0))) / (2.0 * reach)
	var along_y := (moved(frame, at + Vector3(0, reach, 0)) - moved(frame, at - Vector3(0, reach, 0))) / (2.0 * reach)
	var along_z := (moved(frame, at + Vector3(0, 0, reach)) - moved(frame, at - Vector3(0, 0, reach))) / (2.0 * reach)
	return Vector3(along_y.z - along_z.y, along_z.x - along_x.z, along_x.y - along_y.x) * 0.5


static func is_bent(frame: Frame) -> bool:
	return frame.version > 0


# Pushes the structure at a grid cell by `delta` (m, in the body's space): each corner of
# the cell goes by its share. Returns how far the point itself went.
static func _push(frame: Frame, node: int, weights: PackedFloat32Array, first: int, delta: Vector3, severity := 0.0) -> Vector3:
	var total := 0.0
	for corner in 8:
		total += weights[first + corner] * weights[first + corner]
	var went := Vector3.ZERO
	for corner in 8:
		var share := weights[first + corner]
		if share < 0.02:
			continue
		var index := node + CORNERS[corner]
		var before := frame.plastic[index]
		var after := (before + delta * (share / total)).limit_length(maxf(lerpf(frame.limit[index], frame.hard[index], severity), before.length()))
		frame.plastic[index] = after
		frame.elastic[index] -= (after - before) * frame.soften
		went += (after - before) * share
	return went


# After a push: the structure around what was pushed follows it (metal can only stretch so
# far between two points), then everything that hangs off the grid is brought up to date.
static func settle(frame: Frame, severity := 0.0) -> void:
	var limit := frame.limit
	if severity > 0.0:
		limit = frame.limit.duplicate()
		for index in NODES:
			limit[index] = lerpf(frame.limit[index], frame.hard[index], severity)
	for sweep in 2:
		for k in NZ:
			for j in NY:
				for i in NX:
					var index := i + NX * (j + NY * k)
					if i < NX - 1:
						_follow(frame, limit, index, index + 1, frame.cell.x)
					if j < NY - 1:
						_follow(frame, limit, index, index + NX, frame.cell.y)
					if k < NZ - 1:
						_follow(frame, limit, index, index + NX * NY, frame.cell.z)
	refresh(frame)


static func _follow(frame: Frame, limit: PackedFloat32Array, a: int, b: int, between: float) -> void:
	var from := frame.plastic[a]
	var to := frame.plastic[b]
	var apart := to - from
	var far := apart.length_squared()
	var free := minf(frame.stretch[a], frame.stretch[b]) * between
	if far <= free * free:
		return
	far = sqrt(far)
	var pull := apart * ((far - free) / far)
	if from.length_squared() < to.length_squared():
		var after := (from + pull).limit_length(maxf(limit[a], from.length()))
		frame.elastic[a] -= (after - from) * frame.soften
		frame.plastic[a] = after
	else:
		var after := (to - pull).limit_length(maxf(limit[b], to.length()))
		frame.elastic[b] -= (after - to) * frame.soften
		frame.plastic[b] = after


# The lasting shape changed: move the probes and the collision hulls, work out where the
# metal is creased, redraw.
static func refresh(frame: Frame) -> void:
	for index in frame.probes.size():
		var node := frame.probe_node[index]
		var shift := Vector3.ZERO
		for corner in 8:
			shift += frame.plastic[node + CORNERS[corner]] * frame.probe_weight[index * 8 + corner]
		frame.now[index] = frame.probes[index] + shift
		frame.depth[index] = shift.length()
	for hull: Array in frame.hulls:
		var points := PackedVector3Array()
		var first: int = hull[1]
		for index in int(hull[2]):
			points.append(frame.now[first + index] - (hull[3] as Vector3))
		(hull[0] as ConvexPolygonShape3D).points = points
	for k in NZ:
		for j in NY:
			for i in NX:
				var index := i + NX * (j + NY * k)
				var here := frame.plastic[index]
				var most := 0.0
				if i < NX - 1:
					most = maxf(most, here.distance_to(frame.plastic[index + 1]) * frame.per.x)
				if i > 0:
					most = maxf(most, here.distance_to(frame.plastic[index - 1]) * frame.per.x)
				if j < NY - 1:
					most = maxf(most, here.distance_to(frame.plastic[index + NX]) * frame.per.y)
				if j > 0:
					most = maxf(most, here.distance_to(frame.plastic[index - NX]) * frame.per.y)
				if k < NZ - 1:
					most = maxf(most, here.distance_to(frame.plastic[index + NX * NY]) * frame.per.z)
				if k > 0:
					most = maxf(most, here.distance_to(frame.plastic[index - NX * NY]) * frame.per.z)
				frame.strain[index] = clampf(most * 1.6, 0.0, 1.0)
	frame.version += 1
	frame.awake = maxf(frame.awake, 0.9)
	_draw(frame)


static func _draw(frame: Frame) -> void:
	var base := frame.row * NODES * 4
	for index in NODES:
		var shift := frame.plastic[index] + frame.elastic[index]
		atlas[base] = shift.x
		atlas[base + 1] = shift.y
		atlas[base + 2] = shift.z
		atlas[base + 3] = frame.strain[index]
		base += 4
	stale = true


# Every computer, every tick: a jolt (m/s2, in the body's space) sets the body swinging on
# its own springiness, and a sudden change of shape is eased in.
static func sway(frame: Frame, jolt: Vector3, wake: float, delta: float) -> void:
	if jolt.length() > wake:
		frame.awake = maxf(frame.awake, 0.8)
	if frame.awake <= 0.0:
		return
	frame.awake -= delta
	jolt = jolt.limit_length(70.0)
	if frame.awake <= 0.0:
		for index in NODES:
			frame.elastic[index] = Vector3.ZERO
			frame.swing[index] = Vector3.ZERO
	else:
		for index in NODES:
			var bent := frame.elastic[index]
			var rate := frame.swing[index]
			rate += (-jolt * frame.give[index] - bent * SWING_STIFF - rate * SWING_DAMP) * delta
			bent = (bent + rate * delta).limit_length(0.6)
			frame.swing[index] = rate
			frame.elastic[index] = bent
	_draw(frame)


# Host, every tick the car is moving: lets the body crumple against what it is about to
# hit. `velocity` and `spin` are the body's after this tick's driving. Returns [the energy
# (J) that went into bending metal, where (in the world), what it hit], or [] if nothing gave.
static func crumple(frame: Frame, car: RigidBody3D, velocity: Vector3, spin: Vector3, inverse_inertia: Basis, delta: float) -> Array:
	var basis := car.global_basis.orthonormalized()
	var local_velocity := velocity * basis
	var local_spin := spin * basis
	if local_velocity.length() + local_spin.length() * 2.6 < MIN_SPEED:
		return []
	var mass_center := car.center_of_mass
	var center := car.global_position + basis * mass_center
	var space := car.get_world_3d().direct_space_state
	var query := PhysicsRayQueryParameters3D.create(Vector3.ZERO, Vector3.ZERO, car.collision_mask, [car.get_rid()])
	# Each: [probe, arm from the centre of mass, where it will hit, the surface's normal,
	# the moving body it hits or null, gap to the surface, give per impulse, (spare),
	# impulse so far, the most force what it hits can bear,
	# how strong the structure is against a push from there, how far it is crushed there]
	var hits := []
	for index in frame.probes.size():
		var at := frame.now[index] - mass_center
		if (local_velocity + local_spin.cross(at)).dot(frame.probe_out[index]) < MIN_SPEED:
			continue
		var arm := basis * at
		var moving := velocity + spin.cross(arm)
		var heading := moving.normalized()
		var point := center + arm
		query.from = point - heading * REACH
		query.to = point + moving * delta + heading * (SKIN + 0.03)
		var hit := space.intersect_ray(query)
		if hit.is_empty() or hit.collider is CharacterBody3D:
			continue
		var other := hit.collider as RigidBody3D
		if other and not other.freeze and other.mass < HEAVY:
			continue
		var normal: Vector3 = hit.normal
		var strength := _strength(frame, normal * basis)
		if frame.depth[index] >= strength.z + strength.w:
			continue # nothing left to give there

		var theirs := INF
		var gives := 1.0 / car.mass + normal.dot((inverse_inertia * arm.cross(normal)).cross(arm))
		if other and not other.freeze:
			var state := PhysicsServer3D.body_get_direct_state(other.get_rid())
			var reach: Vector3 = hit.position - (other.global_position + other.global_basis * other.center_of_mass)
			gives += state.inverse_mass + normal.dot((state.inverse_inertia_tensor * reach.cross(normal)).cross(reach))
			if other.has_meta(&"frame"):
				theirs = strength_at(other.get_meta(&"frame"), other.to_local(hit.position), -normal * other.global_basis.orthonormalized())
		else:
			other = null # frozen in place: as good as a wall
		hits.append([index, arm, hit.position, normal, other, (point - hit.position).dot(normal), gives, 0.0, 0.0, theirs, strength, frame.depth[index]])
	if hits.is_empty():
		return []
	var now := Time.get_ticks_msec()
	if now - frame.blow_at > 400:
		frame.blow = 0.0

	# Push back at every one of them together, each no harder than it can bear, and let
	# what that cannot stop crush the structure. In a few short steps: the structure
	# stiffens as it is crushed, and at speed one tick is a long way.
	var others := {} # moving body -> [velocity, spin, inverse mass, inverse inertia, centre]
	for hit: Array in hits:
		var other: RigidBody3D = hit[4]
		if other and not others.has(other):
			var state := PhysicsServer3D.body_get_direct_state(other.get_rid())
			others[other] = [other.linear_velocity, other.angular_velocity, state.inverse_mass, state.inverse_inertia_tensor,
					other.global_position + other.global_basis * other.center_of_mass]
	var inverse_mass := 1.0 / car.mass
	var h := delta / STEPS
	var energy := 0.0
	var worst := 0.0
	var where := Vector3.ZERO
	var what: Object = null
	var severity := 0.0
	var dented := {} # other cars' structures that gave
	var kicks := PackedFloat32Array()
	kicks.resize(hits.size())
	for step in STEPS:
		kicks.fill(0.0)
		for pass_ in 3:
			for at in hits.size():
				var hit: Array = hits[at]
				var arm: Vector3 = hit[1]
				var normal: Vector3 = hit[3]
				var closing := -(velocity + spin.cross(arm)).dot(normal)
				var other: RigidBody3D = hit[4]
				if other:
					var theirs: Array = others[other]
					closing += ((theirs[0] as Vector3) + (theirs[1] as Vector3).cross((hit[2] as Vector3) - (theirs[4] as Vector3))).dot(normal)
				if step == 0 and pass_ == 0:
					frame.blow = maxf(frame.blow, closing)
				var wanted := closing - maxf(hit[5], 0.0) / h
				if wanted > 0.0:
					# What it can stop, it also throws back a little.
					wanted += frame.blow * SPRING_BACK * sqrt(15.0 / maxf(frame.blow, 3.0))
				var before := kicks[at]
				var after := clampf(before + wanted / float(hit[6]), 0.0, minf(_bears(hit[10], hit[11]), hit[9]) * h)
				var kick := after - before
				if kick == 0.0:
					continue
				kicks[at] = after
				velocity += normal * (kick * inverse_mass)
				spin += inverse_inertia * arm.cross(normal) * kick
				if other:
					var theirs: Array = others[other]
					var reach: Vector3 = (hit[2] as Vector3) - (theirs[4] as Vector3)
					theirs[0] = (theirs[0] as Vector3) - normal * (kick * float(theirs[2]))
					theirs[1] = (theirs[1] as Vector3) - (theirs[3] as Basis) * reach.cross(normal) * kick
		# (How far into the cabin a crash reaches goes by how fast it began.)
		severity = severity_of(frame.blow)
		for at in hits.size():
			var hit: Array = hits[at]
			var impulse := kicks[at]
			hit[8] = float(hit[8]) + impulse
			var arm: Vector3 = hit[1]
			var normal: Vector3 = hit[3]
			var other: RigidBody3D = hit[4]
			var closing := -(velocity + spin.cross(arm)).dot(normal)
			if other:
				var theirs: Array = others[other]
				closing += ((theirs[0] as Vector3) + (theirs[1] as Vector3).cross((hit[2] as Vector3) - (theirs[4] as Vector3))).dot(normal)
			var overlap := closing * h - float(hit[5]) + SKIN
			if overlap <= 0.0 or impulse < minf(_bears(hit[10], hit[11]), hit[9]) * h * 0.999:
				hit[5] = float(hit[5]) - closing * h # it held, or is not there yet
				continue
			var index: int = hit[0]
			# Another car gives too, the weaker of the two more.
			var mine := 1.0
			var their_frame: Frame = other.get_meta(&"frame") if other and other.has_meta(&"frame") else null
			if their_frame:
				var spot := other.to_local(hit[2])
				var into := other.global_basis.orthonormalized().inverse() * -normal
				var their := strength_at(their_frame, spot, into)
				mine = clampf(their / (their + _bears(hit[10], hit[11])), 0.15, 0.85)
				dent(their_frame, spot, into * overlap * (1.0 - mine), severity)
				dented[their_frame] = true
			var went := _push(frame, frame.probe_node[index], frame.probe_weight, index * 8, (normal * (overlap * mine)) * basis, severity).length()
			hit[11] = float(hit[11]) + went
			hit[5] = SKIN - (overlap * mine - went)
			var work := impulse / h * went
			energy += work
			if work > worst:
				worst = work
				where = hit[2]
				what = other

	var push := Vector3.ZERO
	var twist := Vector3.ZERO
	for hit: Array in hits:
		var impulse: float = hit[8]
		if impulse <= 0.0:
			continue
		var normal: Vector3 = hit[3]
		push += normal * impulse
		twist += (hit[1] as Vector3).cross(normal) * impulse
		if hit[4]:
			(hit[4] as RigidBody3D).apply_impulse(-normal * impulse, (hit[2] as Vector3) - (hit[4] as RigidBody3D).global_position)
	if push != Vector3.ZERO:
		car.apply_central_impulse(push)
		car.apply_torque_impulse(twist)
	if energy <= 0.0:
		return []
	frame.blow_at = now
	for their_frame: Frame in dented:
		settle(their_frame, severity)
	settle(frame, severity)
	return [energy, where, what]


# 0 for an ordinary crash, 1 for one at motorway speed (m/s it began at).
static func severity_of(closing: float) -> float:
	return smoothstep(15.0, 27.0, closing)


# How hard (N) the structure pushes back at a point of the body right now, against a push
# along `into` (both in the body's space).
static func strength_at(frame: Frame, at: Vector3, into: Vector3) -> float:
	return _bears(_strength(frame, into), frame.depth[_nearest_probe(frame, at)])


# One probe's [N before it gives, N per metre crushed, m of soft part, m of hard part]
# against a push along `into` (a direction in the body's space).
static func _strength(frame: Frame, into: Vector3) -> Vector4:
	return frame.sides[FRONT if into.z > 0.0 else REAR] * (into.z * into.z) + frame.sides[SIDE] * (into.x * into.x) \
			+ frame.sides[FLOOR if into.y > 0.0 else ROOF] * (into.y * into.y)


static func _bears(strength: Vector4, depth: float) -> float:
	return strength.x + strength.y * (minf(depth, strength.z) + maxf(depth - strength.z, 0.0) * HARD)


static func _nearest_probe(frame: Frame, at: Vector3) -> int:
	var nearest := 0
	var gap := INF
	for index in frame.now.size():
		var far := frame.now[index].distance_squared_to(at)
		if far < gap:
			gap = far
			nearest = index
	return nearest


# Pushes the structure in at a point (both in the body's space). Call settle() afterwards.
static func dent(frame: Frame, at: Vector3, delta: Vector3, severity := 0.0) -> Vector3:
	var grid := _cell_of(frame, at - moved(frame, at))
	var weights := PackedFloat32Array()
	for corner in 8:
		weights.append(grid[1 + corner])
	return _push(frame, grid[0], weights, 0, delta, severity)


# Something hit the body that it did not see coming: `energy` (J) goes into a dent at `at`,
# pushed along `into` (both in the body's space). Returns how deep the dent is (m).
static func strike(frame: Frame, at: Vector3, into: Vector3, energy: float, severity := 0.0) -> float:
	var nearest := _nearest_probe(frame, at)
	var strength := _strength(frame, into.normalized())
	var room := strength.z - frame.depth[nearest]
	if room <= 0.005 or energy <= 0.0:
		return 0.0
	var first := strength.x + strength.y * frame.depth[nearest]
	var rate := strength.y
	var deep := minf((-first + sqrt(first * first + 2.0 * rate * energy)) / rate, room)
	if deep < 0.004:
		return 0.0
	var went := dent(frame, at, into.normalized() * deep, severity)
	settle(frame, severity)
	return went.length()


# The lasting shape as bytes, for the other players: each point's shift in centimetres.
static func pack(frame: Frame) -> PackedByteArray:
	var bytes := PackedByteArray()
	bytes.resize(NODES * 3)
	for index in NODES:
		var shift := frame.plastic[index]
		bytes.encode_s8(index * 3, clampi(roundi(shift.x * 100.0), -127, 127))
		bytes.encode_s8(index * 3 + 1, clampi(roundi(shift.y * 100.0), -127, 127))
		bytes.encode_s8(index * 3 + 2, clampi(roundi(shift.z * 100.0), -127, 127))
	return bytes.compress(FileAccess.COMPRESSION_DEFLATE)


static func unpack(frame: Frame, packed: PackedByteArray) -> void:
	var bytes := packed.decompress(NODES * 3, FileAccess.COMPRESSION_DEFLATE)
	if bytes.size() != NODES * 3:
		return
	for index in NODES:
		var after := (Vector3(bytes.decode_s8(index * 3), bytes.decode_s8(index * 3 + 1), bytes.decode_s8(index * 3 + 2)) * 0.01).limit_length(frame.hard[index])
		frame.elastic[index] -= (after - frame.plastic[index]) * frame.soften
		frame.plastic[index] = after
	refresh(frame)
