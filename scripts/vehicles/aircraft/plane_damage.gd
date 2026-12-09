extends RefCounted

## What breaks on an aeroplane, for the Cessna (plane.gd) and the F-16 (jet.gd), and what a
## wreck looks like on every computer. An aeroplane that has not been hit flies exactly as it
## did before there was any of this: its collision shapes stay the model's own until a part
## comes off, and plane.gd and jet.gd only read what is here once their `hurt` is set.
##
## - Fast hits (ahead()). After each tick's flying the host sweeps every collision shape of
##   the aeroplane along the way it will move in the coming step. Where one is about to meet
##   something at more than 6 m/s, the collision is worked out here, before the physics
##   engine's: the hit is worth the energy it takes to stop the aeroplane at that point (half
##   the mass it has there, times the closing speed squared). A part that can come off (the
##   outer and the inner wing on each side, each half of the tailplane, the fin) and cannot
##   bear that is torn off before the collision: it becomes a prop of its own, and the
##   airframe is slowed only by what the part bore before it let go. So at speed a wing is
##   sliced off with hardly a jolt, and at a walking pace the aeroplane swings round what its
##   wing tip caught. Anything else stops the aeroplane at that point and rubs along it, and
##   the energy that took crushes the part that was hit.
## - Slow hits (knocked()), and whatever the sweep did not see coming, are the physics
##   engine's own contacts. They dent the part afterwards, by how much the collision changed
##   its speed where it touched (as car.gd does).
## - The fuselage (nose, cabin, rear) cannot come off. Each section soaks up so much and
##   passes the rest inwards. A crushed nose stops the engine and curls the propeller, a
##   section crushed past two thirds bursts the tanks in it, and a cabin that has soaked up
##   all it can is a destroyed aeroplane: every part comes off, the tanks burst and the fuel
##   burns.
## - The undercarriage: a leg loaded harder than it bears folds (plane.gd and jet.gd say
##   when, and push the aeroplane only as hard as the leg could bear), and a propeller that
##   reaches the ground is bent and stops its engine.
## - The pilot is knocked out when the cabin's speed changes, within about a tenth of a
##   second, by more than a strapped-in person is expected to survive (42 ft/s, the harder of
##   the two crash tests a light aeroplane's seat is certified with, 14 CFR 23.562), or when
##   the aeroplane is destroyed.
## - Fire. The fuel thrown out as mist burns as a fireball (props.gd makes it as wide and as
##   long as a fuel fire of that mass is): a quarter of what a burst tank held at a walking
##   pace, nearly all of it at 120 m/s. The rest burns where it was spilt, a centimetre deep,
##   at 0.055 kg/m2 a second for petrol and 0.039 for kerosene (Babrauskas), which is two to
##   three minutes, dying down as it goes.
## - A new aeroplane cannot break (arm()): it is spawned where its player aims, often a few
##   metres up, and drops.
##
## What each aeroplane's parts weigh and what it takes to break them is in plane.gd and
## jet.gd (`WRECK`), with where the numbers come from. The host decides all of it and sends
## the whole state (`pack`), at most ten times a second while it changes.

const PropEffects := preload("res://scripts/props/prop_effects.gd")
const WreckShader := preload("res://scripts/vehicles/aircraft/plane_wreck.gdshader")
const GlassShader := preload("res://scripts/vehicles/aircraft/plane_glass.gdshader")

const PARTS := 10 # the shaders' arrays are this long
const NOSE := 7 # the fuselage's sections come after the seven parts that can come off
const CABIN := 8
const REAR := 9
const SWEEP_SPEED := 6.0 # m/s: a hit slower than this is left to the physics engine's own contact
const RUBS := 0.5 # friction of metal dragged along what it hit
const RUSH_FADES := 0.97 # a tick: how long it still counts how fast it was going (a second or so)
const DENT_SPEED := 1.5 # m/s into the body that leaves a mark
const SOAKS := [0.7, 0.4] # of a hit's energy goes into the aeroplane: against something fixed, and something loose
const LIGHT := 0.06 # of the aeroplane's weight: anything lighter is knocked aside
const HARD_HIT := 4.0 # a hit on the outer wing worth this many times what the root bears takes the whole wing
const KNOCK_OUT := 12.8 # m/s (42 ft/s)
const FRESH := 3.0 # s after it is spawned in which nothing breaks, unless it has come to rest by then
const JOLT_FADES := 0.8 # of a change of speed still counts a tick later: about a tenth of a second in all
const MIST := [120.0, 0.25, 0.9] # of a burst tank's fuel is thrown out as mist: all of the range by this speed (m/s), at least, at most
const POOL_DEPTH := 0.01 # m of spilt fuel
const FIRES := 3
const SOOT_TIME := 30.0 # s of fire blacken it

static var _plans := {}
static var _query: PhysicsShapeQueryParameters3D
static var _near: SphereShape3D


# An aeroplane's parts, worked out once from its `WRECK` and its lifting strips.
class Plan extends RefCounted:
	var spec := {}
	var count := 0
	var loose := 0 # the first so many can come off
	var middle := PackedVector3Array()
	var area := PackedFloat32Array()
	var points: Array[PackedVector3Array] = []
	var hull: Array[ConvexPolygonShape3D] = [] # each about its own middle
	var stubs := {} # a collision shape's name -> the hull of what never comes off
	var parts := {} # a torn-off part's kind -> the pieces in it
	var cuts := {} # ... -> the meshes it is drawn from


class Wreck extends RefCounted:
	var plan: Plan
	var body: RigidBody3D
	var flight # plane.gd's or jet.gd's Flight; a torn-off part has none
	var only: Array = [] # a torn-off part: the pieces it is
	var skin: Node3D # ... and where its meshes hang
	var health := PackedFloat32Array() # 1 whole, 0 torn off or crushed flat
	var gone := PackedByteArray()
	var bent := PackedVector3Array() # each part's bend about its hinge: the axis times the angle
	var legs := PackedByteArray([0, 0, 0]) # 1: folded
	var prop := 0.0 # the propeller's blades bent back
	var glass := false # broken
	var engine := 1.0
	var dead := false # destroyed
	var soot := 0.0
	var fires := [] # each: [where in the body, how wide (m), how many seconds it burns, how many are left]
	var tanks := PackedFloat32Array() # kg in each
	var hurt := false
	var armed := false # nothing breaks while it is new (arm() says how long that is)
	var age := 0 # ticks it has been flown
	var dirty := false
	var told := 0
	var events := []
	var left_at := Vector3.ZERO # how fast the body should be going after this tick, if it hits nothing
	var left_spinning := Vector3.ZERO
	var left_known := false
	var jolt := 0.0 # m/s the cabin's speed has just changed by
	var pilot_out := false # the pilot has been told to leave: once is enough
	var kin: Array[RID] = [] # itself, what it never collides with and the parts torn off it: the sweep looks past them
	var passes := 1 # how many of those are for good
	var core: Array[CollisionShape3D] = [] # the fuselage's collision shapes
	var covers: Array[CollisionShape3D] = [] # the model's shapes for the wings and the tail, whole
	var split := false # ... which are swapped for a shape per part once a part has come off
	var rush := 0.0 # m/s: how fast it was going a moment ago
	var looks: Array[ShaderMaterial] = []
	var spun: Array[ShaderMaterial] = [] # the propeller's
	var shapes := {} # piece -> its own collision shape, once the model's shared ones are split up
	var flames := [] # one node per fire
	var sooted := -1.0


# ---------------------------------------------------------------------------
# Building
# ---------------------------------------------------------------------------

# The names of the props an aeroplane's parts become -> the pieces in each.
static func part_kinds(spec: Dictionary) -> Dictionary:
	var kinds := {}
	var pieces: Array = spec.pieces
	for index: int in spec.loose:
		var piece: Dictionary = pieces[index]
		var ending := "_%s" % spec.kind + ("_" + str(piece.side) if piece.side != "" else "")
		kinds[str(piece.part) + ending] = [index]
		if piece.has("whole"):
			var all := [index]
			for other: int in spec.loose:
				if int(pieces[other].on) == index:
					all.append(other)
			kinds[str(piece.whole) + ending] = all
	return kinds


# `from`, `to`, `chord`, `chord_way`, `normal`, `area`: the aeroplane's lifting strips.
static func plan_of(spec: Dictionary, from: PackedVector3Array, to: PackedVector3Array, chord: PackedFloat32Array,
		chord_way: PackedVector3Array, normal: PackedVector3Array, area: PackedFloat32Array) -> Plan:
	if _plans.has(spec.kind):
		return _plans[spec.kind]
	var plan := Plan.new()
	plan.spec = spec
	plan.count = spec.pieces.size()
	plan.loose = spec.loose
	plan.parts = part_kinds(spec)
	var thick: float = spec.thick
	# The outline of a run of strips: leading edge, quarter chord and trailing edge, above and below.
	var outline := func(first: int, last: int) -> Array:
		var points := PackedVector3Array()
		var middle := Vector3.ZERO
		var size := 0.0
		for i in range(first, last + 1):
			var half := normal[i] * (chord[i] * thick * 0.5)
			for end: Vector3 in [from[i], to[i]]:
				var lead := end - chord_way[i] * (chord[i] * 0.25)
				var trail := end + chord_way[i] * (chord[i] * 0.75)
				points.append_array([lead + half * 0.5, lead - half * 0.5, end + half, end - half, trail + half * 0.3, trail - half * 0.3])
			middle += ((from[i] + to[i]) * 0.5 + chord_way[i] * (chord[i] * 0.15)) * area[i]
			size += area[i]
		return [points, middle / maxf(size, 0.001), size]
	for index in plan.count:
		var piece: Dictionary = spec.pieces[index]
		if not piece.has("strips"):
			plan.points.append(PackedVector3Array())
			plan.middle.append(Vector3.ZERO)
			plan.area.append(0.0)
			plan.hull.append(null)
			continue
		var made: Array = outline.call(piece.strips[0], piece.strips[1])
		var points: PackedVector3Array = made[0]
		plan.points.append(points)
		plan.middle.append(made[1])
		plan.area.append(made[2])
		var about := PackedVector3Array()
		for point in points:
			about.append(point - (made[1] as Vector3))
		var hull := ConvexPolygonShape3D.new()
		hull.points = about
		plan.hull.append(hull)
	for cover: Array in spec.shapes:
		if (cover[2] as Array).is_empty():
			continue
		var stub := ConvexPolygonShape3D.new()
		stub.points = outline.call(cover[2][0], cover[2][1])[0]
		plan.stubs[cover[0]] = stub
	_plans[spec.kind] = plan
	return plan


static func build(body: RigidBody3D, flight, plan: Plan) -> Wreck:
	var w := _blank(body, plan)
	w.flight = flight
	# (The flight holds its wreck and the wreck its flight: unless one lets go when the
	# aeroplane is removed, neither is ever freed.)
	body.tree_exiting.connect(func() -> void: w.flight = null)
	for tank: Dictionary in plan.spec.tanks:
		w.tanks.append(tank.kg)
	var covers := []
	for cover: Array in plan.spec.shapes:
		covers.append(cover[0])
	for child in body.get_children():
		if child is CollisionShape3D:
			if str(child.name) in covers:
				w.covers.append(child)
			else:
				w.core.append(child)
	return w


static func _blank(body: RigidBody3D, plan: Plan) -> Wreck:
	var w := Wreck.new()
	w.plan = plan
	w.body = body
	w.health.resize(plan.count)
	w.health.fill(1.0)
	w.gone.resize(plan.count)
	w.bent.resize(plan.count)
	w.kin = [body.get_rid()]
	return w


# A part that has come off, as a prop of its own (`kind` is one of plan.parts). `where` is
# its middle. Its picture is the aeroplane's own meshes with everything else left out.
static func build_part(prop: Node3D, kind: String, where: Transform3D, simulate: bool, scene: PackedScene, plan: Plan) -> Array:
	var pieces: Array = plan.parts[kind]
	var spec := plan.spec
	var kg := 0.0
	var middle := Vector3.ZERO
	var size := 0.0
	for index: int in pieces:
		var weight: float = spec.pieces[index].kg
		kg += weight
		middle += plan.middle[index] * weight
		size += plan.area[index]
	middle /= kg
	var body := RigidBody3D.new()
	body.name = "part"
	body.mass = kg
	body.continuous_cd = true
	body.angular_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	body.angular_damp = 0.5 # a sheet of metal tumbling through the air
	var scrape := PhysicsMaterial.new()
	scrape.friction = 0.6
	scrape.bounce = 0.05
	body.physics_material_override = scrape
	if simulate:
		body.contact_monitor = true
		body.max_contacts_reported = 4
	else:
		body.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
		body.freeze = true
	for index: int in pieces:
		var holder := CollisionShape3D.new()
		holder.shape = plan.hull[index]
		holder.position = plan.middle[index] - middle
		body.add_child(holder)
	var w := _blank(body, plan)
	w.only = pieces
	w.hurt = true
	if DisplayServer.get_name() != "headless":
		var skin := Node3D.new()
		skin.name = "Skin"
		skin.position = -middle
		body.add_child(skin)
		for cut: ArrayMesh in _cut(plan, kind, scene):
			var drawn := MeshInstance3D.new()
			drawn.mesh = cut
			skin.add_child(drawn)
		w.skin = skin
	# The air on a plate that tumbles: on average six tenths of its area faces it.
	body.set_meta(&"drag", 0.5 * 1.225 * size * 0.6)
	prop.set_meta("wreck", w)
	body.transform = where
	prop.add_child(body)
	show(w)
	return [body]


# The model's meshes that reach into a part, without the surfaces that do not.
static func _cut(plan: Plan, kind: String, scene: PackedScene) -> Array:
	if plan.cuts.has(kind):
		return plan.cuts[kind]
	var pieces: Array = plan.parts[kind]
	var reach := AABB(plan.points[pieces[0]][0], Vector3.ZERO)
	for index: int in pieces:
		for point in plan.points[index]:
			reach = reach.expand(point)
	reach = reach.grow(0.15)
	var cuts := []
	var model := scene.instantiate()
	for child in model.get_children():
		var from := child as MeshInstance3D
		if from == null or from.mesh == null:
			continue
		var cut := ArrayMesh.new()
		for surface in from.mesh.get_surface_count():
			var paint := from.mesh.surface_get_material(surface) as BaseMaterial3D
			if paint == null or paint.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
				continue
			var box: AABB = RenderingServer.mesh_get_surface(from.mesh.get_rid(), surface).get("aabb", reach)
			if not box.intersects(reach):
				continue
			cut.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, from.mesh.surface_get_arrays(surface))
			cut.surface_set_material(cut.get_surface_count() - 1, paint)
		if cut.get_surface_count() > 0:
			cuts.append(cut)
	model.free()
	plan.cuts[kind] = cuts
	return cuts


# Host, every tick: the air slows a torn-off part.
static func drift(body: RigidBody3D) -> void:
	if body.sleeping or body.freeze:
		return
	var moving := body.linear_velocity
	body.apply_central_force(-moving * (moving.length() * float(body.get_meta(&"drag", 0.0))))


# ---------------------------------------------------------------------------
# The host: what hits it
# ---------------------------------------------------------------------------

# Which part a point of the model is in.
static func piece_at(plan: Plan, at: Vector3) -> int:
	var pieces: Array = plan.spec.pieces
	for index in plan.count:
		var box: Array = pieces[index].box
		var low: Vector3 = box[0]
		var high: Vector3 = box[1]
		if at.x < low.x or at.y < low.y or at.z < low.z or at.x >= high.x or at.y >= high.y or at.z >= high.z:
			continue
		var slant: Vector4 = pieces[index].get("slant", Vector4(0.0, 0.0, 0.0, 1.0))
		if slant.x * at.x + slant.y * at.y + slant.z * at.z + slant.w >= 0.0:
			return index
	return CABIN


# An aeroplane is spawned where its player aims, often a few metres up, and drops. Nothing
# breaks until it has come to rest for the first time, or someone sits in it and it is
# three seconds old. From then on the engine's own guard against tunnelling is off and
# ahead() does that job. (The engine's takes all of a fast body's speed away just before
# it touches, and goes only by the way its middle moves: a jet that had struck nose first
# and was swinging round stopped dead in the air.)
static func arm(w: Wreck) -> void:
	if not w.armed:
		w.armed = true
		w.body.continuous_cd = false


# Asleep on its wheels: whatever moves it next has hit it.
static func resting(w: Wreck) -> void:
	arm(w)
	w.left_at = Vector3.ZERO
	w.left_spinning = Vector3.ZERO
	w.left_known = true


# Something other than a collision is about to change its speed (a blast, being put somewhere).
static func forget(w: Wreck) -> void:
	w.left_known = false


# Before the tick's flying: what the last physics step did to it that the flying did not.
# Whatever it touched dents it, by how much its speed changed there.
static func knocked(w: Wreck) -> void:
	var known := w.left_known
	w.left_known = false
	w.jolt *= JOLT_FADES
	if w.pilot_out and not w.flight.occupied:
		w.pilot_out = false
	w.age += 1
	if w.flight.occupied and w.age > FRESH * Engine.physics_ticks_per_second:
		arm(w)
	if not known or not w.armed:
		return
	var body := w.body
	var state := PhysicsServer3D.body_get_direct_state(body.get_rid())
	if state == null or state.get_contact_count() == 0:
		return
	# (The body's own record of its speed is from the end of that step: what has pushed it
	# since, a Gravity Gun's pull for one, is not in it.)
	var going := body.linear_velocity
	var turning := body.angular_velocity
	var changed := going - w.left_at
	var spun := turning - w.left_spinning
	if changed.length_squared() + spun.length_squared() < 1.0:
		return
	var basis := body.global_basis.orthonormalized()
	var center := state.transform.origin + basis * body.center_of_mass
	var plan := w.plan
	# The cabin, where the pilot is.
	var seat: Vector3 = plan.spec.seat
	w.jolt += (changed + spun.cross(basis * (seat - body.center_of_mass))).length()
	if w.jolt > KNOCK_OUT:
		_knock_out(w, going)
		w.jolt = 0.0

	var kicks := PackedFloat32Array()
	var worst := 0.0
	for i in state.get_contact_count():
		var kicked := (changed + spun.cross(state.get_contact_local_position(i) - center)).dot(state.get_contact_local_normal(i))
		kicks.append(kicked)
		worst = maxf(worst, kicked)
	if worst < DENT_SPEED:
		return
	var sharing := 0
	for kicked in kicks:
		if kicked > worst * 0.5:
			sharing += 1
	var spent := 0.0
	var where := Vector3.ZERO
	for i in kicks.size():
		var kicked := kicks[i]
		if kicked <= worst * 0.5:
			continue
		var normal := state.get_contact_local_normal(i) # from the other thing into the aeroplane
		var spot := state.get_contact_local_position(i)
		var arm := spot - center
		var gives := state.inverse_mass + normal.dot((state.inverse_inertia_tensor * arm.cross(normal)).cross(arm))
		var other := state.get_contact_collider_object(i) as RigidBody3D
		var loose := other != null and not other.freeze
		# (Something light hardly slows it, however fast it came.)
		var closing := kicked * (1.0 + 1.0 / (gives * other.mass)) if loose else kicked
		if closing < DENT_SPEED:
			continue
		# A wall gives nothing, so the aeroplane takes it all; something loose takes its own share.
		var energy := 0.5 * kicked * closing / gives * float(SOAKS[1 if loose else 0]) / sharing
		spent += energy
		where = spot
		var at := (spot - body.global_position) * basis
		_soak(w, piece_at(plan, at), energy, at, normal * basis, going, turning)
	if spent > 0.0:
		w.events.append(["crash", spent, where])


# After the tick's flying, with its forces handed to the body; `falling` is gravity. Sweeps
# every part of the aeroplane along the way it will move in the coming step. Where one is
# about to meet something at speed, the collision is worked out here, before the physics
# engine's: the hit is worth the energy it takes to stop the aeroplane at that point. A part
# that can come off and cannot bear that is torn off, and slows the airframe only by what it
# bore. Otherwise the aeroplane is stopped at that point (and rubbed along it), and what
# stopped it dents it.
# (Left to the engine, a body this fast is handled by its guard against tunnelling, which
# takes away all of its speed, along the ground as well, without a contact to show for it.)
static func ahead(w: Wreck, falling: Vector3, dt: float) -> void:
	# What the body will be doing after the coming step if it hits nothing: the physics
	# server's own figures, which have everything pushed into it this tick.
	if not w.armed:
		return
	var body := w.body
	var rid := body.get_rid()
	w.left_at = PhysicsServer3D.body_get_state(rid, PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY) + falling * dt
	w.left_spinning = PhysicsServer3D.body_get_state(rid, PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY)
	w.left_known = true
	w.rush = maxf(w.rush * RUSH_FADES, w.left_at.length())
	if w.left_at.length_squared() + w.left_spinning.length_squared() * 16.0 < SWEEP_SPEED * SWEEP_SPEED:
		return
	var plan := w.plan
	var space := body.get_world_3d().direct_space_state
	if _query == null:
		_query = PhysicsShapeQueryParameters3D.new()
		_near = SphereShape3D.new()
	_query.collision_mask = body.collision_mask
	_query.exclude = w.kin
	# Is anything within reach at all? (In the air, nearly always not: one question, not ten.)
	_near.radius = float(plan.spec.reach) + w.left_at.length() * dt
	_query.shape = _near
	_query.transform = Transform3D(Basis.IDENTITY, body.global_position)
	_query.motion = Vector3.ZERO
	if space.intersect_shape(_query, 1).is_empty():
		return
	var pieces: Array = plan.spec.pieces
	var basis := body.global_basis.orthonormalized()
	var balance := body.center_of_mass
	var center := body.global_position + basis * balance
	var state := PhysicsServer3D.body_get_direct_state(rid)
	var inverse_mass := state.inverse_mass
	var inverse_inertia := state.inverse_inertia_tensor
	var seat := basis * ((plan.spec.seat as Vector3) - balance)
	# What is swept is what the engine collides: the model's own shapes while it is whole, and
	# a shape for each part once one has come off. (Were the engine's any bigger than what is
	# swept, it would meet a pole a tick before the sweep saw it.)
	var first := plan.loose if w.split else w.covers.size()
	for slot in first + w.core.size():
		var index: int = slot if w.split and slot < first else -1
		var at := Vector3.ZERO
		var turned := basis
		if index >= 0:
			if w.gone[index] == 1:
				continue
			_query.shape = plan.hull[index]
			at = plan.middle[index]
		else:
			var holder: CollisionShape3D = w.core[slot - first] if slot >= first else w.covers[slot]
			if holder.disabled:
				continue
			_query.shape = holder.shape
			at = holder.position
			turned = basis * holder.basis
		var arm := basis * (at - balance)
		var moving := w.left_at + w.left_spinning.cross(arm)
		if moving.length_squared() < SWEEP_SPEED * SWEEP_SPEED:
			continue
		_query.transform = Transform3D(turned, center + arm)
		_query.motion = moving * dt
		var reach := space.cast_motion(_query)
		# (What a part is already touching is not counted: that is the engine's contact by now.)
		if reach[1] >= 1.0:
			continue
		# (Where it touches: the part put 4 cm into what it meets.)
		_query.transform = Transform3D(turned, center + arm + _query.motion * reach[1] + moving.normalized() * 0.04)
		_query.motion = Vector3.ZERO
		var met := space.get_rest_info(_query)
		if met.is_empty():
			continue
		var other := instance_from_id(met.collider_id)
		if other is CharacterBody3D:
			continue
		var theirs := Vector3.ZERO
		var solid := other as RigidBody3D
		if solid and solid.freeze:
			solid = null
		if solid:
			if solid.mass < body.mass * LIGHT:
				continue
			theirs = met.linear_velocity
		var point: Vector3 = met.point
		var lever := point - center
		var passing := w.left_at + w.left_spinning.cross(lever) - theirs
		var normal: Vector3 = met.normal # made to point out of the other thing, against the way it is met
		if passing.dot(normal) > 0.0:
			normal = -normal
		var closing := -passing.dot(normal)
		if closing < SWEEP_SPEED:
			continue # sliding along it: the engine's own contact does for that
		var gives := inverse_mass + normal.dot((inverse_inertia * lever.cross(normal)).cross(lever))
		if solid:
			gives += 1.0 / solid.mass
		var energy := 0.5 * closing * closing / gives
		var before := w.left_at
		var before_spin := w.left_spinning
		var where := (point - body.global_position) * basis
		if not w.split and slot < first:
			index = piece_at(plan, where) # which part of the wing or the tail that is
			if index >= plan.loose:
				index = -1
		var impulse := Vector3.ZERO
		var bears: float = w.health[index] * float(pieces[index].bears) if index >= 0 else INF
		if energy > bears:
			# It gives way. A hard enough hit on the outer wing takes the whole wing off at the root.
			var piece := index
			var on: int = pieces[index].on
			if on >= 0 and w.gone[on] == 0 and energy > HARD_HIT * w.health[on] * float(pieces[on].bears):
				piece = on
				bears = w.health[on] * float(pieces[on].bears)
			# What the part bore before it let go slows the airframe; at speed that is hardly anything.
			impulse = normal * ((closing - sqrt(maxf(closing * closing - 2.0 * bears * gives, 0.0))) / gives)
			w.events.append(["crash", bears + 2000.0, point])
			_bend(w, index, where, normal * basis, 1.0)
			w.health[index] = 0.0
			tear(w, piece, before, before_spin)
		else:
			# It holds. The aeroplane keeps only the speed that brings this point up to what it
			# meets by the end of the step, and is rubbed along it; what is left of the hit the
			# engine's own contact takes on the next step.
			var left := closing * float(reach[0])
			var stops := (closing - left) / gives
			impulse = normal * stops
			var sliding := passing + normal * closing
			var slides := sliding.length()
			if slides > 0.5:
				var along := sliding / slides
				var gives_along := inverse_mass + along.dot((inverse_inertia * lever.cross(along)).cross(lever))
				impulse -= along * minf(RUBS * stops, slides / gives_along)
			energy = 0.5 * (closing * closing - left * left) / gives * float(SOAKS[1 if solid else 0])
			w.events.append(["crash", energy, point])
			_soak(w, index if index >= 0 else piece_at(plan, where), energy, where, normal * basis, before, before_spin)
		body.apply_impulse(impulse, point - body.global_position)
		if solid:
			solid.apply_impulse(-impulse, point - solid.global_position)
		var slowed := impulse * inverse_mass
		var swung := inverse_inertia * lever.cross(impulse)
		w.left_at += slowed
		w.left_spinning += swung
		w.jolt += (slowed + swung.cross(seat)).length()
		if w.split and first != plan.loose:
			break # its shapes have just been swapped: the rest is for the next tick
	if w.jolt > KNOCK_OUT:
		_knock_out(w, w.left_at)
		w.jolt = 0.0


# A part takes `energy` (J) at `at`, pushed along `into` (both in the model's space). What
# it cannot bear goes on into the part behind it.
static func _soak(w: Wreck, piece: int, energy: float, at: Vector3, into: Vector3, velocity: Vector3, turning: Vector3) -> void:
	if w.dead:
		return # there is nothing left to break
	var plan := w.plan
	if piece < plan.loose and w.gone[piece] == 1:
		piece = CABIN
	var spec: Dictionary = plan.spec.pieces[piece]
	var bears: float = spec.bears
	var before := w.health[piece]
	var taken := minf(energy, before * bears)
	w.health[piece] = before - taken / bears
	w.hurt = true
	w.dirty = true
	if piece < plan.loose:
		_bend(w, piece, at, into, taken / bears)
		if w.health[piece] <= 0.001:
			tear(w, piece, velocity, turning)
		else:
			_tell(w)
			show(w)
		return
	var left := w.health[piece]
	var holds: Array = spec.get("holds", [])
	if "engine" in holds:
		w.engine = minf(w.engine, smoothstep(0.1, 0.7, left))
	if "prop" in holds and left < 0.75 and w.prop < 1.0:
		w.prop = 1.0 # (its blades curled back against the ground: that stops the engine)
		w.engine = 0.0
	if "glass" in holds and left < 0.6 and not w.glass:
		w.glass = true
		w.events.append(["glass", w.body.to_global(plan.spec.seat)])
	# The tanks in a section that is caved in burst, and what bursts burns.
	var burst := 0.0
	var from := Vector3.ZERO
	for t in w.tanks.size():
		var tank: Dictionary = plan.spec.tanks[t]
		if int(tank.inside) == piece and w.tanks[t] > 0.0 and left < 0.3:
			burst += w.tanks[t]
			from += (tank.at as Vector3) * w.tanks[t]
			w.tanks[t] = 0.0
	if burst > 0.0:
		var mist := burst * _mist(w)
		_fireball(w, from / burst, mist)
		_ignite(w, from / burst, burst - mist)
	var over := energy - taken
	var next: int = spec.get("next", -1)
	if over > 0.0 and next >= 0:
		_soak(w, next, over, at, into, velocity, turning)
		return
	if piece == CABIN and left <= 0.001:
		destroy(w, velocity, turning)
		return
	_tell(w)
	show(w)


# How much of a burst tank's fuel is thrown out as mist and burns at once: the faster the
# aeroplane was going, the more.
static func _mist(w: Wreck) -> float:
	return clampf(maxf(w.rush, w.body.linear_velocity.length()) / float(MIST[0]), MIST[1], MIST[2])


# Bends a part about the line it would break along, the way it was pushed.
static func _bend(w: Wreck, piece: int, at: Vector3, into: Vector3, share: float) -> void:
	var hinge: Vector3 = w.plan.spec.pieces[piece].get("hinge", Vector3.ZERO)
	var axis := (at - hinge).cross(into)
	if axis.length_squared() < 0.0001:
		return
	w.bent[piece] = (w.bent[piece] + axis.normalized() * (share * 0.45)).limit_length(0.6)


# Host: a part comes off (and whatever hangs on it), and becomes a prop of its own.
static func tear(w: Wreck, piece: int, velocity: Vector3, turning: Vector3) -> void:
	if piece >= w.plan.loose or w.gone[piece] == 1:
		return
	var plan := w.plan
	var spec := plan.spec
	var pieces := [piece]
	for other in plan.loose:
		if other != piece and int(spec.pieces[other].on) == piece and w.gone[other] == 0:
			pieces.append(other)
	var kg := 0.0
	var middle := Vector3.ZERO
	for index: int in pieces:
		w.gone[index] = 1
		w.health[index] = 0.0
		kg += float(spec.pieces[index].kg)
		middle += plan.middle[index] * float(spec.pieces[index].kg)
	middle /= kg
	w.hurt = true
	w.dirty = true
	_shape_up(w)
	# A tank that goes with it bursts where the wing parted: some of the fuel burns at once,
	# some is left burning on the stub and the rest burns on the wing.
	var burning := 0.0
	for t in w.tanks.size():
		var tank: Dictionary = spec.tanks[t]
		if int(tank.inside) in pieces and w.tanks[t] > 0.0:
			if w.dead:
				burning += w.tanks[t] # (destroy() has made the fireball of all of it at once)
			else:
				var mist := w.tanks[t] * _mist(w)
				_fireball(w, tank.root, mist)
				_ignite(w, tank.root, (w.tanks[t] - mist) * 0.3)
				burning += (w.tanks[t] - mist) * 0.7
			w.tanks[t] = 0.0
	_tell(w)
	var body := w.body
	var basis := body.global_basis.orthonormalized()
	var kind := ""
	for name: String in plan.parts:
		if plan.parts[name] == pieces:
			kind = name
	w.events.append(["part", kind, Transform3D(basis, body.global_position + basis * middle),
			velocity + turning.cross(basis * (middle - body.center_of_mass)), turning, burning])
	show(w)


# Host: the cabin has given way. Everything comes off, the tanks burst and the fuel burns.
static func destroy(w: Wreck, velocity: Vector3, turning: Vector3) -> void:
	if w.dead:
		return
	var plan := w.plan
	var spec := plan.spec
	var fuel := 0.0
	var in_wings := 0
	for t in w.tanks.size():
		fuel += w.tanks[t]
		if w.tanks[t] > 0.0 and int(spec.tanks[t].inside) < plan.loose:
			in_wings += 1
	var mist := fuel * _mist(w)
	var spilt := fuel - mist
	# (What is left in a wing's tank burns on that wing; the rest under the wreck.)
	for t in w.tanks.size():
		if w.tanks[t] > 0.0:
			w.tanks[t] = spilt * 0.35 if int(spec.tanks[t].inside) < plan.loose else 0.0
	w.dead = true
	w.engine = 0.0
	w.prop = 1.0
	w.legs = PackedByteArray([1, 1, 1])
	if not w.glass:
		w.glass = true
		w.events.append(["glass", w.body.to_global(spec.seat)])
	for index in range(plan.loose, plan.count):
		w.health[index] = minf(w.health[index], 0.12)
	for index in plan.loose:
		if int(spec.pieces[index].on) < 0:
			tear(w, index, velocity, turning)
	for index in plan.loose:
		tear(w, index, velocity, turning)
	if mist > 0.0:
		_fireball(w, spec.fire, mist)
	_ignite(w, spec.fire, spilt * (1.0 - 0.35 * in_wings))
	w.hurt = true
	w.dirty = true
	_knock_out(w, velocity)
	_tell(w)
	show(w)


# Host: whoever is in the cabin does not get through that awake.
static func _knock_out(w: Wreck, velocity: Vector3) -> void:
	if w.pilot_out or not w.flight.occupied:
		return
	w.pilot_out = true
	w.events.append(["out", velocity])


# Host: a leg has been loaded harder than it bears.
static func fold(w: Wreck, leg: int, at: Vector3) -> void:
	if w.legs[leg] == 1 or not w.armed:
		return
	w.legs[leg] = 1
	w.hurt = true
	w.dirty = true
	w.events.append(["crash", 9000.0, at])
	_tell(w)
	show(w)


# Host: the propeller has reached the ground. Its blades curl back and the engine stops.
static func strike(w: Wreck, at: Vector3) -> void:
	if w.prop >= 1.0 or not w.armed:
		return
	w.prop = 1.0
	w.engine = 0.0
	w.hurt = true
	w.dirty = true
	w.events.append(["crash", 6000.0, at])
	_tell(w)
	show(w)


static func _fireball(w: Wreck, at: Vector3, kg: float) -> void:
	if kg > 0.2:
		w.events.append(["fireball", w.body.to_global(at), kg])


# `kg` of fuel burns at `at` (in the model's space) until it is gone.
static func _ignite(w: Wreck, at: Vector3, kg: float) -> void:
	if kg < 0.3:
		return
	var spec := w.plan.spec
	var wide := sqrt(4.0 * kg / (float(spec.density) * POOL_DEPTH) / PI)
	var seconds := POOL_DEPTH * float(spec.density) / float(spec.burns) * clampf(kg / 5.0, 0.2, 1.0)
	if w.fires.size() >= FIRES:
		var first: Array = w.fires[0]
		first[1] = sqrt(float(first[1]) * float(first[1]) + wide * wide)
		first[3] = maxf(first[3], seconds)
		first[2] = maxf(first[2], first[3])
	else:
		w.fires.append([at, wide, seconds, seconds])
	w.hurt = true
	w.dirty = true


# Host: a part that came off with fuel in it burns.
static func light(w: Wreck, kg: float) -> void:
	_ignite(w, Vector3.ZERO, kg)


# The parts torn off this aeroplane are not in the way of its own sweep.
static func add_kin(w: Wreck, part: RigidBody3D) -> void:
	w.kin.append(part.get_rid())
	if w.kin.size() > w.passes + 12:
		w.kin.remove_at(w.passes)


# Nor is anything the body has been told never to collide with (the map's invisible edge).
static func ignore(w: Wreck, other: PhysicsBody3D) -> void:
	w.kin.insert(w.passes, other.get_rid())
	w.passes += 1


# ---------------------------------------------------------------------------
# What follows from the damage
# ---------------------------------------------------------------------------

# Hands plane.gd or jet.gd what it flies with: the strips that are gone or crumpled, the
# controls that are stuck, the weight that has left, the legs, the engine.
static func _tell(w: Wreck) -> void:
	var flight = w.flight
	if flight == null:
		return
	var plan := w.plan
	var spec := plan.spec
	var lost: PackedByteArray = flight.lost
	var keeps: PackedFloat32Array = flight.keeps
	var rough: PackedFloat32Array = flight.rough
	var jam: PackedFloat32Array = flight.jam
	var dropped := []
	for index in plan.loose:
		var piece: Dictionary = spec.pieces[index]
		var left := w.health[index]
		for i in range(int(piece.strips[0]), int(piece.strips[1]) + 1):
			lost[i] = w.gone[index]
			keeps[i] = 1.0 if left > 0.8 else lerpf(0.45, 1.0, left / 0.8)
			rough[i] = 0.0 if left > 0.8 else (0.8 - left) * 0.12
		if w.gone[index] == 1:
			dropped.append([float(piece.kg), plan.middle[index]])
		elif left < 0.5 or w.dead:
			for control: int in piece.controls:
				if is_nan(jam[control]):
					jam[control] = INF # (stuck where it is: the flying fills in the angle)
	var fuel: PackedFloat32Array = flight.fuel
	for t in w.tanks.size():
		fuel[t] = w.tanks[t] / float(spec.tanks[t].kg)
	flight.lost = lost
	flight.keeps = keeps
	flight.rough = rough
	flight.jam = jam
	flight.fuel = fuel
	flight.dropped = dropped
	flight.folded = w.legs
	flight.engine_left = w.engine
	flight.prop_bent = w.prop
	flight.hurt = true
	flight.reload = true
	flight.redraw = true


# The model's collision shapes for the wings and the tail span parts that can come off. When
# the first part does, each is swapped for a shape per part and one for what never comes
# off. (Not before: the shapes are not quite the model's, and an aeroplane that has lost
# nothing must stand and scrape on the ground exactly as it always did.)
static func _split(w: Wreck) -> void:
	var plan := w.plan
	w.split = true
	for cover: Array in plan.spec.shapes:
		var whole := w.body.get_node_or_null(NodePath(str(cover[0]))) as CollisionShape3D
		if whole == null:
			continue
		whole.disabled = true
		for index: int in cover[1]:
			var holder := CollisionShape3D.new()
			holder.shape = plan.hull[index]
			holder.position = plan.middle[index]
			w.body.add_child(holder)
			w.shapes[index] = holder
		if plan.stubs.has(cover[0]):
			var stub := CollisionShape3D.new()
			stub.shape = plan.stubs[cover[0]]
			w.body.add_child(stub)
			w.core.append(stub)


# A part that is gone is no longer there to hit.
static func _shape_up(w: Wreck) -> void:
	if not w.split and w.gone.has(1):
		_split(w)
	for index in w.plan.loose:
		if w.gone[index] == 1 and w.shapes.has(index):
			(w.shapes[index] as CollisionShape3D).disabled = true
			(w.shapes[index] as Node).queue_free()
			w.shapes.erase(index)


# The picture. The first time, the model's own materials are swapped for the wreck's.
static func show(w: Wreck) -> void:
	if not w.hurt or DisplayServer.get_name() == "headless":
		return
	var plan := w.plan
	if w.looks.is_empty():
		_dress(w)
	var shown := PackedFloat32Array()
	var crush := PackedFloat32Array()
	var bent := PackedVector4Array()
	shown.resize(PARTS)
	crush.resize(PARTS)
	bent.resize(PARTS)
	for index in plan.count:
		if w.flight == null:
			shown[index] = 1.0 if index in w.only else 0.0
			crush[index] = 0.5
			continue
		shown[index] = 1.0 - w.gone[index]
		crush[index] = clampf(1.0 - w.health[index], 0.0, 1.0)
		var bend := w.bent[index]
		var angle := bend.length()
		bent[index] = Vector4(bend.x / angle, bend.y / angle, bend.z / angle, angle) if angle > 0.001 else Vector4.ZERO
	for look in w.looks:
		look.set_shader_parameter(&"shown", shown)
		look.set_shader_parameter(&"crush", crush)
		look.set_shader_parameter(&"bent", bent)
		look.set_shader_parameter(&"soot", w.soot)
	for look in w.spun:
		look.set_shader_parameter(&"curl", w.prop)
	w.sooted = w.soot
	var glass := w.body.get_node_or_null(^"Glass") as Node3D
	if glass:
		glass.visible = not w.glass


static func _dress(w: Wreck) -> void:
	var plan := w.plan
	var pieces: Array = plan.spec.pieces
	var low := PackedVector3Array()
	var high := PackedVector3Array()
	var slant := PackedVector4Array()
	var hinge := PackedVector3Array()
	var squash := PackedVector4Array()
	var hangs := PackedInt32Array()
	for index in PARTS:
		var piece: Dictionary = pieces[index] if index < plan.count else {}
		var box: Array = piece.get("box", [Vector3.ZERO, Vector3.ZERO])
		low.append(box[0])
		high.append(box[1])
		slant.append(piece.get("slant", Vector4(0.0, 0.0, 0.0, 1.0)))
		hinge.append(piece.get("hinge", Vector3.ZERO))
		squash.append(piece.get("squash", Vector4.ZERO))
		hangs.append(piece.get("on", -1))
	var propeller: String = plan.spec.get("propeller", "")
	var made := {}
	var holder: Node = w.skin if w.skin else w.body
	for child in holder.get_children():
		var mesh := child as MeshInstance3D
		if mesh == null or mesh.mesh == null:
			continue
		for surface in mesh.mesh.get_surface_count():
			var paint := mesh.mesh.surface_get_material(surface) as BaseMaterial3D
			if paint == null:
				continue
			var clear := paint.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED
			if clear and mesh.name != &"Glass":
				continue
			var key := [paint, mesh.name == propeller]
			if not made.has(key):
				var look := ShaderMaterial.new()
				look.shader = GlassShader if clear else WreckShader
				look.set_shader_parameter(&"albedo", paint.albedo_color)
				look.set_shader_parameter(&"roughness", paint.roughness)
				look.set_shader_parameter(&"metallic", paint.metallic)
				look.set_shader_parameter(&"low", low)
				look.set_shader_parameter(&"high", high)
				look.set_shader_parameter(&"slant", slant)
				if not clear:
					look.set_shader_parameter(&"textured", paint.albedo_texture != null)
					look.set_shader_parameter(&"albedo_texture", paint.albedo_texture)
					look.set_shader_parameter(&"sheet", paint.cull_mode == BaseMaterial3D.CULL_DISABLED)
					look.set_shader_parameter(&"hinge", hinge)
					look.set_shader_parameter(&"squash", squash)
					look.set_shader_parameter(&"hangs", hangs)
				made[key] = look
				w.looks.append(look)
				if key[1]:
					w.spun.append(look)
			mesh.set_surface_override_material(surface, made[key])


# Every computer, every tick: the fires burn down, and blacken what they burn.
static func animate(w: Wreck, delta: float) -> void:
	if w.fires.is_empty():
		return
	var burning := false
	var drawn := DisplayServer.get_name() != "headless"
	for i in w.fires.size():
		var fire: Array = w.fires[i]
		fire[3] = maxf(float(fire[3]) - delta, 0.0)
		var strength := sqrt(float(fire[3]) / maxf(fire[2], 1.0))
		burning = burning or strength > 0.0
		if not drawn:
			continue
		while w.flames.size() <= i:
			w.flames.append(null)
		if w.flames[i] == null and strength > 0.0:
			w.flames[i] = PropEffects.fire(w.body, fire[0], fire[1], i == 0)
		if w.flames[i] != null:
			PropEffects.fan(w.flames[i], strength)
	if burning:
		w.soot = minf(w.soot + delta / SOOT_TIME, 1.0)
		if w.soot - w.sooted > 0.04:
			show(w)
		return
	for flame in w.flames:
		if flame != null:
			PropEffects.put_out(flame)
	w.flames.clear()
	w.fires.clear()
	show(w)


# ---------------------------------------------------------------------------
# For props.gd: what happened, and what to send
# ---------------------------------------------------------------------------

# Host: what has happened since this was last asked:
# ["crash", J, where], ["glass", where], ["out", how fast the cabin is going],
# ["fireball", where, kg of fuel in it],
# ["part", its kind, where, how fast it moves, how fast it turns, kg of fuel burning on it].
static func take_events(w: Wreck) -> Array:
	if w.events.is_empty():
		return w.events
	var events := w.events
	w.events = []
	return events


static func to_send(w: Wreck, now: int) -> bool:
	if not w.dirty or now - w.told < 100:
		return false
	w.dirty = false
	w.told = now
	return true


static func is_damaged(w: Wreck) -> bool:
	return w.hurt and (w.flight != null or not w.fires.is_empty() or w.soot > 0.0)


# In plain words, for the tests.
static func describe(w: Wreck) -> String:
	var said := PackedStringArray()
	var pieces: Array = w.plan.spec.pieces
	for index in w.plan.count:
		var name := str(pieces[index].part) + ("_" + str(pieces[index].side) if pieces[index].get("side", "") != "" else "")
		if w.gone[index] == 1:
			said.append(name + " off")
		elif w.health[index] < 0.995:
			said.append("%s %d%%" % [name, roundi(w.health[index] * 100.0)])
	for leg in 3:
		if w.legs[leg] == 1:
			said.append(["nose", "left", "right"][leg] + " leg folded")
	if w.prop > 0.0 and w.plan.spec.has("propeller"):
		said.append("propeller bent")
	if w.glass:
		said.append("glass broken")
	if w.engine < 1.0:
		said.append("engine %d%%" % roundi(w.engine * 100.0))
	for fire: Array in w.fires:
		said.append("fire %.1f m for %d s" % [fire[1], roundi(fire[2])])
	if w.dead:
		said.append("DESTROYED")
	return ", ".join(said) if not said.is_empty() else "nothing"


# All of it as bytes: what is gone, how whole each part is and how it is bent, the legs,
# the propeller, the glass, the engine, the soot and the fires.
static func pack(w: Wreck) -> PackedByteArray:
	var bytes := PackedByteArray()
	bytes.resize(8 + PARTS * 4)
	bytes[0] = 3
	bytes[1] = int(w.dead) | (int(w.glass) << 1) | (w.legs[0] << 2) | (w.legs[1] << 3) | (w.legs[2] << 4)
	bytes[2] = roundi(clampf(w.engine, 0.0, 1.0) * 255.0)
	bytes[3] = roundi(clampf(w.prop, 0.0, 1.0) * 255.0)
	bytes[4] = roundi(clampf(w.soot, 0.0, 1.0) * 255.0)
	var mask := 0
	for index in w.plan.count:
		mask |= w.gone[index] << index
		bytes[8 + index * 4] = roundi(clampf(w.health[index], 0.0, 1.0) * 255.0)
		var bend := w.bent[index]
		bytes.encode_s8(9 + index * 4, clampi(roundi(bend.x * 200.0), -127, 127))
		bytes.encode_s8(10 + index * 4, clampi(roundi(bend.y * 200.0), -127, 127))
		bytes.encode_s8(11 + index * 4, clampi(roundi(bend.z * 200.0), -127, 127))
	bytes.encode_u16(5, mask)
	bytes[7] = w.fires.size()
	for fire: Array in w.fires:
		var at: Vector3 = fire[0]
		var one := PackedByteArray()
		one.resize(11)
		one.encode_s16(0, clampi(roundi(at.x * 100.0), -32000, 32000))
		one.encode_s16(2, clampi(roundi(at.y * 100.0), -32000, 32000))
		one.encode_s16(4, clampi(roundi(at.z * 100.0), -32000, 32000))
		one[6] = clampi(roundi(float(fire[1]) * 10.0), 1, 255)
		one.encode_u16(7, clampi(roundi(fire[2]), 1, 65000))
		one.encode_u16(9, clampi(roundi(fire[3]), 0, 65000))
		bytes.append_array(one)
	return bytes


# Guest: take the host's word for it.
static func unpack(w: Wreck, bytes: PackedByteArray) -> void:
	if bytes.size() < 8 + PARTS * 4 or bytes[0] != 3 or bytes[7] > FIRES or bytes.size() != 8 + PARTS * 4 + int(bytes[7]) * 11:
		return
	var fires := []
	for i in bytes[7]:
		var from := 8 + PARTS * 4 + i * 11
		fires.append([Vector3(bytes.decode_s16(from), bytes.decode_s16(from + 2), bytes.decode_s16(from + 4)) / 100.0,
				bytes[from + 6] / 10.0, float(bytes.decode_u16(from + 7)), float(bytes.decode_u16(from + 9))])
	# (A fire that is already burning here keeps its own count of the seconds.)
	for i in mini(fires.size(), w.fires.size()):
		if absf(float(fires[i][3]) - float(w.fires[i][3])) < 3.0:
			fires[i][3] = w.fires[i][3]
	w.fires = fires
	w.soot = maxf(w.soot, bytes[4] / 255.0)
	w.hurt = true
	if w.flight != null:
		w.dead = bytes[1] & 1 != 0
		w.glass = bytes[1] & 2 != 0
		w.legs = PackedByteArray([(bytes[1] >> 2) & 1, (bytes[1] >> 3) & 1, (bytes[1] >> 4) & 1])
		w.engine = bytes[2] / 255.0
		w.prop = bytes[3] / 255.0
		var mask := bytes.decode_u16(5)
		for index in w.plan.count:
			w.gone[index] = (mask >> index) & 1
			w.health[index] = bytes[8 + index * 4] / 255.0
			w.bent[index] = Vector3(bytes.decode_s8(9 + index * 4), bytes.decode_s8(10 + index * 4), bytes.decode_s8(11 + index * 4)) / 200.0
		_shape_up(w)
		_tell(w)
	show(w)
