extends Node3D

## What the air round the jet does that can be seen, on every computer, drawn from the
## numbers jet.gd works out each tick (how far below the dew point the air over each wing,
## in each tip vortex and round the fuselage has been cooled, and how hard the afterburner
## burns):
## - cloud lying over each wing while it pulls g, streaming back, and a rope of it in the
##   vortex off each strake at a high angle of attack;
## - a white line left in the air by each wing tip's vortex;
## - the cloud cone round the fuselage and a smaller one behind the canopy, near Mach 1;
## - the afterburner's flame and its light.

const MistShader := preload("res://scripts/vehicles/aircraft/jet_mist.gdshader")
const FlameShader := preload("res://scripts/vehicles/aircraft/jet_flame.gdshader")

const SHEETS := 3 # layers of cloud over each wing
const BEHIND := 0.55 # the cloud reaches this much of the chord behind the trailing edge
const SEEN_FLOW := 3.2 # lengths of the wing a second the streaks are drawn moving at, at most (the air is faster than the eye)
const TRAIL_LIFE := 2.2 # s a tip's line stays in the air
const TRAIL_STEP := 2.5 # m between its points
const FLAME := Vector2(0.5, 6.5) # the flame's radius at the nozzle and its length, m
const LIGHT := 3.5

var _wings: Array[ShaderMaterial] = [] # left sheets, right sheets
var _ropes: Array[ShaderMaterial] = []
var _cones: Array[ShaderMaterial] = []
var _wing_nodes: Array[Node3D] = [null, null]
var _rope_nodes: Array[Node3D] = [null, null]
var _cone_node: Node3D
var _flame: MeshInstance3D
var _flame_look: ShaderMaterial
var _light: OmniLight3D
var _tips: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
var _lines := [[], []] # each tip's line: [where, how thick, how old] from oldest to newest
var _line_mesh: ImmediateMesh
var _flowed := 0.0


func build(facts: Dictionary) -> void:
	# The wing's plan, from the strips jet.gd flies it with: quarter-chord points and chords.
	var right := []
	for surface: Dictionary in facts.surfaces:
		if surface.name == "wing":
			for strip: Dictionary in surface.strips:
				if float(strip.a[0]) > 0.9:
					right.append(strip)
	var first: Dictionary = right[0]
	var last: Dictionary = right[-1]
	var root := Vector3(first.a[0], first.a[1], first.a[2])
	var tip := Vector3(last.b[0], last.b[1], last.b[2])
	var first_mid := (float(first.a[0]) + float(first.b[0])) * 0.5
	var last_mid := (float(last.a[0]) + float(last.b[0])) * 0.5
	var taper := (float(last.chord) - float(first.chord)) / (last_mid - first_mid)
	var root_chord := float(first.chord) + taper * (root.x - first_mid)
	var tip_chord := float(first.chord) + taper * (tip.x - first_mid)
	for side in 2:
		var mirror := -1.0 if side == 0 else 1.0
		var wing := Node3D.new()
		add_child(wing)
		_wing_nodes[side] = wing
		for layer in SHEETS:
			var look := _look(0.0, float(layer + side * SHEETS))
			_wings.append(look)
			wing.add_child(_drawn(_sheet(root, tip, root_chord, tip_chord, mirror, layer), look))
		# The strake's vortex: from where the strake starts, back over the wing root, lifting.
		var rope := _look(2.0, float(side))
		_ropes.append(rope)
		var from := Vector3(mirror * 0.8, root.y + 0.35, root.z - root_chord * 0.25 - 1.6)
		var to := Vector3(mirror * 1.45, root.y + 1.05, root.z + root_chord * 0.75 + 0.4)
		var drawn := _drawn(_rope(from, to, 0.16, 0.75), rope)
		add_child(drawn)
		_rope_nodes[side] = drawn
		_tips[side] = Vector3(mirror * tip.x, tip.y, tip.z + tip_chord * 0.6)

	# The cone: a wide one from the wing roots back to the shock near the trailing edge, and a
	# small one behind the canopy.
	_cone_node = Node3D.new()
	add_child(_cone_node)
	var eye := Vector3(facts.eye[0], facts.eye[1], facts.eye[2])
	for cone: Array in [[root.z - 0.4, 0.9, root.z + root_chord * 0.75 + 0.2, 5.2], [eye.z + 0.4, 0.5, eye.z + 1.5, 2.0]]:
		var look := _look(1.0, 0.0)
		_cones.append(look)
		_cone_node.add_child(_drawn(_cone(cone[0], cone[1], cone[2], cone[3]), look))

	# The afterburner.
	var nozzle := Vector3(facts.nozzle.at[0], facts.nozzle.at[1], facts.nozzle.at[2])
	var tube := CylinderMesh.new()
	tube.top_radius = FLAME.x * 0.95
	tube.bottom_radius = FLAME.x * 0.22
	tube.height = 1.0
	tube.radial_segments = 20
	tube.rings = 12
	tube.cap_top = false
	tube.cap_bottom = false
	_flame_look = ShaderMaterial.new()
	_flame_look.shader = FlameShader
	_flame = _drawn(tube, _flame_look)
	# (A cylinder stands along y, its top at +y and UV.y 0: lay it along the exhaust.)
	_flame.transform = Transform3D(Basis(Vector3.RIGHT, Vector3.FORWARD, Vector3.UP), nozzle)
	add_child(_flame)
	_light = OmniLight3D.new()
	_light.light_color = Color(1.0, 0.62, 0.3)
	_light.omni_range = 22.0
	_light.shadow_enabled = false
	_light.position = nozzle + Vector3(0.0, 0.0, 1.5)
	add_child(_light)

	# The tips' lines hang in the air where they were left, not on the jet.
	_line_mesh = ImmediateMesh.new()
	var lines := MeshInstance3D.new()
	lines.mesh = _line_mesh
	lines.material_override = _look(3.0, 0.0)
	lines.top_level = true
	lines.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	lines.extra_cull_margin = 16000.0
	add_child(lines)
	fly(0.0, 0.0, Vector2.ZERO, Vector2.ZERO, 0.0, 0.0, 0.0, 0.0, 0.0)


# Every frame, with what jet.gd found: the engine's power and afterburner (0 to 1), the cloud
# over the left and right wing, in each tip's vortex and round the fuselage (0 to 1), the
# airspeed (m/s), the Mach number and the angle of attack (radians).
func fly(_power: float, burn: float, mist: Vector2, trail: Vector2, cone: float, airspeed: float, _mach: float, alpha: float, delta: float) -> void:
	_flowed = fposmod(_flowed + minf(airspeed / 5.0, SEEN_FLOW) * delta, 64.0)
	var steep := smoothstep(deg_to_rad(9.0), deg_to_rad(19.0), alpha)
	for side in 2:
		_wing_nodes[side].visible = mist[side] > 0.01
		_rope_nodes[side].visible = mist[side] * steep > 0.01
		if _wing_nodes[side].visible:
			for layer in SHEETS:
				var look := _wings[side * SHEETS + layer]
				look.set_shader_parameter(&"amount", mist[side])
				look.set_shader_parameter(&"flow", _flowed)
		if _rope_nodes[side].visible:
			_ropes[side].set_shader_parameter(&"amount", mist[side] * steep)
			_ropes[side].set_shader_parameter(&"flow", _flowed)
	_cone_node.visible = cone > 0.01
	if _cone_node.visible:
		for look in _cones:
			look.set_shader_parameter(&"amount", cone)
			look.set_shader_parameter(&"flow", _flowed)
	_flame.visible = burn > 0.01
	_light.visible = _flame.visible
	if _flame.visible:
		# (The cylinder is 1 long about its middle: stretched, and moved back half its length.)
		var long := FLAME.y * (0.35 + 0.65 * burn)
		var basis := Basis(Vector3.RIGHT, Vector3.FORWARD * long, Vector3.UP)
		_flame.transform = Transform3D(basis, _light.position - Vector3(0.0, 0.0, 1.5) + Vector3(0.0, 0.0, long * 0.5))
		_flame_look.set_shader_parameter(&"burn", burn)
		_light.light_energy = LIGHT * burn
	_draw_lines(trail, delta)


# A point is left behind each tip every few metres while its vortex is making cloud. Each
# grows wider and fainter as the vortex spreads, and is drawn as a band turned to the camera.
func _draw_lines(trail: Vector2, delta: float) -> void:
	if not is_inside_tree():
		return
	var any := false
	for side in 2:
		var line: Array = _lines[side]
		for point: Array in line:
			point[2] += delta
		while not line.is_empty() and line[0][2] > TRAIL_LIFE:
			line.pop_front()
		var at := global_transform * _tips[side]
		var making := trail[side] > 0.02
		if line.is_empty() or line[-1][0].distance_to(at) > TRAIL_STEP:
			if making or (not line.is_empty() and line[-1][1] > 0.0):
				line.append([at, trail[side] if making else 0.0, 0.0])
		any = any or line.size() > 1
	_line_mesh.clear_surfaces()
	var camera := get_viewport().get_camera_3d()
	if not any or camera == null:
		return
	var eye := camera.global_position
	_line_mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLE_STRIP)
	var started := false
	for side in 2:
		var line: Array = _lines[side]
		if line.size() < 2:
			continue
		for i in line.size():
			var here: Vector3 = line[i][0]
			var along: Vector3 = (line[mini(i + 1, line.size() - 1)][0] - line[maxi(i - 1, 0)][0]).normalized()
			var across := along.cross(eye - here).normalized() * (0.06 + 0.2 * float(line[i][2]))
			var faded := 1.0 - float(line[i][2]) / TRAIL_LIFE
			var colour := Color(1.0, 1.0, 1.0, float(line[i][1]) * faded * sqrt(faded) * 0.8)
			if i == 0 and started:
				# (Two bands in one strip: a corner repeated at the join draws nothing.)
				_line_mesh.surface_set_color(Color(1.0, 1.0, 1.0, 0.0))
				_line_mesh.surface_set_normal(Vector3.UP)
				_line_mesh.surface_set_uv(Vector2.ZERO)
				_line_mesh.surface_add_vertex(here - across)
				_line_mesh.surface_add_vertex(here - across)
			_line_mesh.surface_set_color(colour)
			_line_mesh.surface_set_normal(Vector3.UP)
			_line_mesh.surface_set_uv(Vector2.ZERO)
			_line_mesh.surface_add_vertex(here - across)
			_line_mesh.surface_set_uv(Vector2.RIGHT)
			_line_mesh.surface_add_vertex(here + across)
			if i == line.size() - 1:
				_line_mesh.surface_add_vertex(here + across)
		started = true
	_line_mesh.surface_end()


func _look(shape: float, layer: float) -> ShaderMaterial:
	var look := ShaderMaterial.new()
	look.shader = MistShader
	look.set_shader_parameter(&"shape", shape)
	look.set_shader_parameter(&"layer", layer)
	return look


func _drawn(mesh: Mesh, look: Material) -> MeshInstance3D:
	var drawn := MeshInstance3D.new()
	drawn.mesh = mesh
	drawn.material_override = look
	drawn.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return drawn


# One layer of cloud over a wing: from the leading edge to behind the trailing edge, lifting
# off the surface as it goes back, each layer higher than the one below.
func _sheet(root: Vector3, tip: Vector3, root_chord: float, tip_chord: float, mirror: float, layer: int) -> ArrayMesh:
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	var across := 10
	var along := 8
	for i in across + 1:
		var out := float(i) / across
		var quarter := root.lerp(tip, out)
		var chord := lerpf(root_chord, tip_chord, out)
		for j in along + 1:
			var back := float(j) / along
			var lift := (0.05 + 0.09 * layer) * chord * (0.25 + 0.75 * sqrt(back)) + 0.03
			tool.set_normal(Vector3.UP)
			tool.set_uv(Vector2(out, back))
			tool.add_vertex(Vector3(mirror * quarter.x, quarter.y + lift, quarter.z + chord * (-0.25 + back * (1.0 + BEHIND))))
	for i in across:
		for j in along:
			var corner := i * (along + 1) + j
			for index: int in [corner, corner + along + 1, corner + 1, corner + 1, corner + along + 1, corner + along + 2]:
				tool.add_index(index)
	return tool.commit()


# A vortex's core as two bands crossed along it, so it shows from every side.
func _rope(from: Vector3, to: Vector3, thin: float, wide: float) -> ArrayMesh:
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	var along := (to - from).normalized()
	var count := 0
	for across: Vector3 in [along.cross(Vector3.UP).normalized(), along.cross(Vector3.RIGHT).normalized()]:
		for j in 9:
			var back := float(j) / 8.0
			var half := lerpf(thin, wide, back) * 0.5
			for edge: float in [-1.0, 1.0]:
				tool.set_normal(Vector3.UP)
				tool.set_uv(Vector2(edge * 0.5 + 0.5, back))
				tool.add_vertex(from.lerp(to, back) + across * (edge * half))
		for j in 8:
			var corner := count + j * 2
			for index: int in [corner, corner + 1, corner + 2, corner + 2, corner + 1, corner + 3]:
				tool.add_index(index)
		count += 18
	return tool.commit()


# The cloud cone: a skin that opens backwards from `narrow` at `front` to `wide` at `back`,
# and the flat face at the back where the shock ends it.
func _cone(front: float, narrow: float, back: float, wide: float) -> ArrayMesh:
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	var round := 40
	var rings := 6
	for part in 2:
		for j in rings + 1:
			var along := float(j) / rings
			# The skin runs front to back; the face runs from the fuselage out to the rim.
			var radius := lerpf(narrow, wide, along) if part == 0 else lerpf(wide * 0.12, wide, along)
			var z := lerpf(front, back, along) if part == 0 else back
			for i in round + 1:
				var turn := TAU * float(i) / round
				tool.set_normal(Vector3(cos(turn), sin(turn), -0.7).normalized() if part == 0 else Vector3.BACK)
				tool.set_uv(Vector2(float(i) / round, along if part == 0 else 0.25 + 0.67 * along))
				tool.add_vertex(Vector3(cos(turn) * radius, sin(turn) * radius, z))
		var first := part * (rings + 1) * (round + 1)
		for j in rings:
			for i in round:
				var corner := first + j * (round + 1) + i
				for index: int in [corner, corner + round + 1, corner + 1, corner + 1, corner + round + 1, corner + round + 2]:
					tool.add_index(index)
	return tool.commit()
