extends "res://map_geometry.gd"

## The concrete platform players start on (Range map): same footprint and height as the
## old white box (main.gd SPAWN_BOX_SIZE), with walkable stairs down both ends.

const SIZE := Vector3(10.0, 2.0, 4.0)
const STEPS := 8 # 0.25 m each, under the player's 0.28 m step height
const TREAD := 0.32
const STAIR_WIDTH := 2.4

var _concrete := _surface(preload("res://assets/textures/concrete_floor_worn_001_diff_1k.jpg"), 3.0,
		preload("res://assets/textures/concrete_floor_worn_001_nor_gl_512.png"))
var _steel := _color_material(Color("#3a4146"))
var _paint := _color_material(Color("#d9b23c"))


func _ready() -> void:
	_concrete.albedo_color = Color(1.6, 1.58, 1.5) # the texture is dark floor concrete; this is a pale cast slab
	_steel.metallic = 0.6
	_steel.roughness = 0.45
	_paint.roughness = 0.7
	_begin("SpawnBox", Vector3.ZERO)
	var top := SIZE.y
	_box(Vector3(0, (top - 0.14) / 2.0, 0), Vector3(SIZE.x, top - 0.14, SIZE.z), _concrete)
	_box(Vector3(0, top - 0.07, 0), Vector3(SIZE.x + 0.12, 0.14, SIZE.z + 0.12), _concrete) # cap
	_box(Vector3(0, 0.06, 0), Vector3(SIZE.x + 0.3, 0.12, SIZE.z + 0.3), _concrete) # footing
	for side: float in [-1.0, 1.0]:
		_box(Vector3(0, top + 0.004, side * (SIZE.z / 2.0 - 0.12)), Vector3(SIZE.x - 0.3, 0.01, 0.07), _paint, false)
		# Stairs down the ends, with a handrail on each side.
		var start := side * SIZE.x / 2.0
		for step in STEPS:
			var height := top - (step + 1) * (top / (STEPS + 1))
			var x := start + side * (step + 0.5) * TREAD
			_box(Vector3(x, height / 2.0, 0), Vector3(TREAD, height, STAIR_WIDTH), _concrete)
		var run := STEPS * TREAD
		var slope := atan2(top, run)
		var length := sqrt(run * run + top * top)
		for rail: float in [-1.0, 1.0]:
			var z := rail * (STAIR_WIDTH / 2.0 - 0.05)
			var middle := Vector3(start + side * run / 2.0, top / 2.0 + 0.9, z)
			_box(middle, Vector3(length, 0.05, 0.05), _steel, false, Basis(Vector3.BACK, -side * slope))
			for post in 3:
				var along := (post + 0.5) / 3.0
				var px := start + side * run * along
				var py := top * (1.0 - along)
				_box(Vector3(px, py + 0.45, z), Vector3(0.045, 0.9, 0.045), _steel, false)
	_finish()
