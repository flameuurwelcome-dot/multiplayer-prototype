extends SceneTree

## Builds scenes/maps/basketball_court.tscn: the floor, painted lines, two hoops (a
## backboard and ring the ball bounces off, a net, a score) and the spots where the host
## puts a ball. Run from the project folder:
##   godot --headless --script res://tools/build_court.gd
## The result is an ordinary scene: move or restyle things in the editor afterwards.
## props.gd finds the rings by the "hoop" group and the ball spots by "ball_spawn".

const OUTPUT := "res://scenes/maps/basketball_court.tscn"
const LENGTH := 28.0
const WIDTH := 15.0
const APRON := 1.6 # floor outside the lines
const LINE := 0.05
const LINE_Y := 0.043
const KEY := Vector2(4.9, 5.8)
const RIM_HEIGHT := 3.05
const RIM_RADIUS := 0.225
const HOOP_IN := 1.575 # middle of the ring from the baseline
const THREE_POINT := 6.75

var _root: Node3D


func _init() -> void:
	_root = Node3D.new()
	_root.name = "BasketballCourt"
	_floor()
	_lines()
	_hoop("HoopNorth", -1.0)
	_hoop("HoopSouth", 1.0)
	for i in 2:
		var spot := Marker3D.new()
		spot.name = "BallSpawn%d" % (i + 1)
		spot.position = Vector3(-1.2 + 2.4 * i, 0.3, 0.0)
		_add(_root, spot)
		spot.add_to_group(&"ball_spawn", true)
	var scene := PackedScene.new()
	scene.pack(_root)
	print("COURT ", error_string(ResourceSaver.save(scene, OUTPUT)))
	_root.free()
	quit()


func _add(parent: Node, child: Node) -> void:
	parent.add_child(child)
	child.owner = _root


func _paint(color: Color, roughness := 0.8, metallic := 0.0) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = roughness
	material.metallic = metallic
	return material


func _block(parent: Node, block_name: String, size: Vector3, at: Vector3, material: Material, solid := false) -> MeshInstance3D:
	var visual := MeshInstance3D.new()
	visual.name = block_name
	var box := BoxMesh.new()
	box.size = size
	visual.mesh = box
	visual.material_override = material
	visual.position = at
	_add(parent, visual)
	if solid:
		var collision := CollisionShape3D.new()
		collision.name = block_name + "Collision"
		var shape := BoxShape3D.new()
		shape.size = size
		collision.shape = shape
		collision.position = at
		_add(parent, collision)
	return visual


func _floor() -> void:
	var body := StaticBody3D.new()
	body.name = "Floor"
	_add(_root, body)
	_block(body, "Slab", Vector3(WIDTH + APRON * 2.0, 0.04, LENGTH + APRON * 2.0), Vector3(0.0, 0.02, 0.0),
			_paint(Color(0.13, 0.33, 0.5), 0.72), true)
	for side: float in [-1.0, 1.0]:
		_block(_root, "KeyNorth" if side < 0.0 else "KeySouth", Vector3(KEY.x, 0.002, KEY.y),
				Vector3(0.0, 0.041, side * (LENGTH * 0.5 - KEY.y * 0.5)), _paint(Color(0.72, 0.24, 0.13), 0.72))


# One painted line from a to b (x, z on the floor).
func _stroke(paint: SurfaceTool, a: Vector2, b: Vector2) -> void:
	var along := (b - a).normalized() * LINE * 0.5
	var across := along.orthogonal()
	var corners := [a - along - across, a - along + across, b + along + across, b + along - across]
	for i: int in [0, 1, 2, 0, 2, 3]:
		paint.set_normal(Vector3.UP)
		paint.add_vertex(Vector3(corners[i].x, LINE_Y, corners[i].y))


func _arc(paint: SurfaceTool, middle: Vector2, radius: float, from: float, to: float, toward: float) -> void:
	var steps := maxi(int(absf(to - from) / 0.09), 6)
	var last := Vector2.ZERO
	for i in steps + 1:
		var angle := lerpf(from, to, float(i) / steps)
		var point := middle + Vector2(sin(angle), toward * cos(angle)) * radius
		if i > 0:
			_stroke(paint, last, point)
		last = point


func _lines() -> void:
	var paint := SurfaceTool.new()
	paint.begin(Mesh.PRIMITIVE_TRIANGLES)
	var half := Vector2(WIDTH, LENGTH) * 0.5
	_stroke(paint, Vector2(-half.x, -half.y), Vector2(half.x, -half.y))
	_stroke(paint, Vector2(-half.x, half.y), Vector2(half.x, half.y))
	_stroke(paint, Vector2(-half.x, -half.y), Vector2(-half.x, half.y))
	_stroke(paint, Vector2(half.x, -half.y), Vector2(half.x, half.y))
	_stroke(paint, Vector2(-half.x, 0.0), Vector2(half.x, 0.0))
	_arc(paint, Vector2.ZERO, 1.8, 0.0, TAU, 1.0)
	for side: float in [-1.0, 1.0]:
		var baseline := side * half.y
		var toward := -side # into the court
		var key_end := baseline + toward * KEY.y
		_stroke(paint, Vector2(-KEY.x * 0.5, baseline), Vector2(-KEY.x * 0.5, key_end))
		_stroke(paint, Vector2(KEY.x * 0.5, baseline), Vector2(KEY.x * 0.5, key_end))
		_stroke(paint, Vector2(-KEY.x * 0.5, key_end), Vector2(KEY.x * 0.5, key_end))
		_arc(paint, Vector2(0.0, key_end), 1.8, -PI * 0.5, PI * 0.5, toward)
		var ring := Vector2(0.0, baseline + toward * HOOP_IN)
		_arc(paint, ring, 1.25, -PI * 0.5, PI * 0.5, toward)
		# Three-point line: straight beside the sidelines, an arc around the ring.
		var corner := 6.6
		var sweep := asin(corner / THREE_POINT)
		var meets := ring.y + toward * THREE_POINT * cos(sweep)
		_stroke(paint, Vector2(-corner, baseline), Vector2(-corner, meets))
		_stroke(paint, Vector2(corner, baseline), Vector2(corner, meets))
		_arc(paint, ring, THREE_POINT, -sweep, sweep, toward)
	var lines := MeshInstance3D.new()
	lines.name = "Lines"
	lines.mesh = paint.commit()
	var white := _paint(Color(0.94, 0.94, 0.92), 0.7)
	white.cull_mode = BaseMaterial3D.CULL_DISABLED
	lines.material_override = white
	lines.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_add(_root, lines)


# Built facing +Z (into the court) from the middle of a baseline.
func _hoop(hoop_name: String, side: float) -> void:
	var hoop := StaticBody3D.new()
	hoop.name = hoop_name
	hoop.position = Vector3(0.0, 0.0, side * LENGTH * 0.5)
	if side > 0.0:
		hoop.rotation.y = PI
	_add(_root, hoop)
	var steel := _paint(Color(0.16, 0.17, 0.19), 0.45, 0.7)
	var board_z := HOOP_IN - RIM_RADIUS - 0.15 # the face the ball hits
	_block(hoop, "Pole", Vector3(0.18, 3.5, 0.18), Vector3(0.0, 1.75, -1.0), steel, true)
	_block(hoop, "Pad", Vector3(0.34, 1.7, 0.34), Vector3(0.0, 0.85, -1.0), _paint(Color(0.1, 0.25, 0.62), 0.9))
	_block(hoop, "Arm", Vector3(0.12, 0.12, board_z + 1.0), Vector3(0.0, 3.38, (board_z - 1.0) * 0.5), steel, true)
	_block(hoop, "Backboard", Vector3(1.8, 1.05, 0.04), Vector3(0.0, 3.425, board_z - 0.02), _paint(Color(0.95, 0.95, 0.96), 0.25), true)
	var mark := _paint(Color(0.85, 0.22, 0.1), 0.6)
	var target := Vector3(0.0, RIM_HEIGHT + 0.25, board_z + 0.003)
	_block(hoop, "TargetTop", Vector3(0.59, 0.05, 0.004), target + Vector3(0.0, 0.2, 0.0), mark)
	_block(hoop, "TargetBottom", Vector3(0.59, 0.05, 0.004), target - Vector3(0.0, 0.2, 0.0), mark)
	_block(hoop, "TargetLeft", Vector3(0.05, 0.45, 0.004), target - Vector3(0.27, 0.0, 0.0), mark)
	_block(hoop, "TargetRight", Vector3(0.05, 0.45, 0.004), target + Vector3(0.27, 0.0, 0.0), mark)

	var middle := Vector3(0.0, RIM_HEIGHT, HOOP_IN)
	var orange := _paint(Color(0.9, 0.3, 0.06), 0.4, 0.5)
	_block(hoop, "Bracket", Vector3(0.12, 0.02, 0.17), Vector3(0.0, RIM_HEIGHT - 0.01, board_z + 0.08), orange)
	var ring := MeshInstance3D.new()
	ring.name = "Ring"
	var torus := TorusMesh.new()
	torus.inner_radius = RIM_RADIUS - 0.01
	torus.outer_radius = RIM_RADIUS + 0.012
	torus.rings = 40
	torus.ring_segments = 10
	ring.mesh = torus
	ring.material_override = orange
	ring.position = middle
	_add(hoop, ring)
	for i in 12:
		var angle := TAU * i / 12.0
		var piece := CollisionShape3D.new()
		piece.name = "Ring%02d" % i
		var shape := BoxShape3D.new()
		shape.size = Vector3(0.125, 0.024, 0.024)
		piece.shape = shape
		piece.position = middle + Vector3(cos(angle), 0.0, sin(angle)) * RIM_RADIUS
		piece.rotation.y = PI * 0.5 - angle
		_add(hoop, piece)
	var net := MeshInstance3D.new()
	net.name = "Net"
	var cone := CylinderMesh.new()
	cone.top_radius = RIM_RADIUS
	cone.bottom_radius = 0.15
	cone.height = 0.42
	cone.radial_segments = 24
	cone.rings = 1
	cone.cap_top = false
	cone.cap_bottom = false
	net.mesh = cone
	var string := ShaderMaterial.new()
	string.shader = load("res://scripts/world/range/hoop_net.gdshader")
	net.material_override = string
	net.position = middle - Vector3(0.0, 0.21, 0.0)
	net.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_add(hoop, net)
	var rim := Marker3D.new()
	rim.name = "Rim"
	rim.position = middle
	_add(hoop, rim)
	rim.add_to_group(&"hoop", true)
	var score := Label3D.new()
	score.name = "Score"
	score.text = "0"
	score.font_size = 160
	score.outline_size = 24
	score.pixel_size = 0.005
	score.modulate = Color(1.0, 0.82, 0.35)
	score.position = Vector3(0.0, 4.4, board_z - 0.02)
	_add(hoop, score)
