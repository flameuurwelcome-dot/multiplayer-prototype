extends Node3D

## Runtime terrain and vegetation for the authored Range scene.
##
## The shared Range terrain is stored in editable Terrain3D regions. Tree placement
## is seeded so the same trees and collisions appear on every peer.
##
## Layout (meters, seen from above, +X = east, -Z = north):
##   - Spawn: the white box at (0, 0, 0) on a flat clearing.
##   - Test grid: a 150 x 150 m grey grid slab centered at (150, 0, 0), with ramps,
##     stairs and blocks of known sizes to try physics on.
##   - Industrial yard: warehouses, workshop and site office northwest of spawn.
##   - Mountains rise from about 250 m out and fill the edge of the map.

const Meadow := preload("res://scripts/world/meadow.gd")
const Winter := preload("res://scripts/world/range/winter.gd")
const YARD := Rect2(-153.0, -94.0, 120.0, 94.0)
const YARD_ACCESS := Rect2(-33.0, -19.0, 21.0, 10.0)
const INDUSTRIAL_LOTS := [YARD, YARD_ACCESS]

const WINTER := true # Christmas on the Range: snow, a light snowfall and decorations (winter.gd)
const SEED := 20261203
const PLAY_HALF_SIZE := 330.0

const SPAWN_CLEAR_RADIUS := 28.0 # flat clearing around the spawn box
const GRID_CENTER := Vector2(150.0, 0.0) # x, z
const GRID_HALF_SIZE := 75.0
const GRID_SLAB_TOP := 0.05 # tiny lip, walkable
const BOWL_CENTER := Vector2(280.0, 0.0)
const BOWL_RADIUS := 52.0
const BOWL_APRON := 59.0
const BOWL_DEPTH := 16.5

const MOUNTAIN_START := 245.0
const MOUNTAIN_FULL := 390.0

const TRACKS := [Vector4(-5.0, -2.0, -21.0, -14.0), Vector4(7.0, 8.0, 76.0, 17.0)]

var _noise := FastNoiseLite.new()
var _peaks := FastNoiseLite.new()
var _ravines := FastNoiseLite.new()
var _terrain: Node3D
var _ground_data: Object


func _init() -> void:
	_noise.seed = SEED
	_noise.frequency = 0.012
	_noise.fractal_octaves = 3
	_peaks.seed = SEED + 1
	_peaks.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_peaks.frequency = 0.004
	_peaks.fractal_octaves = 3
	_peaks.fractal_gain = 0.32
	_ravines.seed = SEED + 27
	_ravines.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_ravines.frequency = 0.015
	_ravines.fractal_octaves = 2


func _ready() -> void:
	_terrain = $Ground
	_ground_data = _terrain.get("data")
	if DisplayServer.get_name() == "headless":
		set_process(false)
	else:
		var meadow := Meadow.new()
		meadow.name = "Meadow"
		meadow.terrain = _terrain
		add_child(meadow)
		if WINTER:
			meadow.frost()
	if WINTER:
		var winter := Winter.new()
		winter.name = "Winter"
		add_child(winter)


func _process(_delta: float) -> void:
	var camera := get_viewport().get_camera_3d()
	if camera and camera != _terrain.call("get_camera"):
		_terrain.call("set_camera", camera)


func height_at(x: float, z: float) -> float:
	return _ground_data.get_surface_height(Vector3(x, 0.0, z))


# Source elevations used by tools/bake_range.gd.
func _bake_height(x: float, z: float) -> float:
	var hills := _noise.get_noise_2d(x, z) * 3.5

	# Flatten the spawn clearing and the area around the test grid.
	var spawn_distance := Vector2(x, z).length()
	var flat := smoothstep(SPAWN_CLEAR_RADIUS + 25.0, SPAWN_CLEAR_RADIUS, spawn_distance)
	var grid_distance := _distance_outside_grid(x, z)
	flat = maxf(flat, smoothstep(30.0, 0.0, grid_distance))
	var point := Vector2(x, z)
	for lot: Rect2 in INDUSTRIAL_LOTS:
		var distance := point.distance_to(point.clamp(lot.position, lot.end))
		flat = maxf(flat, 1.0 - smoothstep(3.0, 15.0, distance))
	var height := hills * (1.0 - flat)

	# Broad peaks set the skyline, with shallower cuts above the shoulders.
	var edge := pow(pow(absf(x), 4.0) + pow(absf(z), 4.0), 0.25)
	var mountain := smoothstep(MOUNTAIN_START, MOUNTAIN_FULL, edge)
	var foothill := smoothstep(145.0, 320.0, edge)
	height += foothill * (7.0 + _noise.get_noise_2d(x * 0.43 - 89.0, z * 0.43) * 18.0) * (1.0 - flat)
	if mountain > 0.0:
		var warped := point + 34.0 * Vector2(_noise.get_noise_2d(x * 0.29 + 193.0, z * 0.29),
			_noise.get_noise_2d(x * 0.29, z * 0.29 - 161.0))
		var crest := smoothstep(-0.76, 0.76, _peaks.get_noise_2dv(warped))
		var rear_slope := 1.0 - 0.47 * smoothstep(413.0, 578.0, edge)
		var ravine := absf(_ravines.get_noise_2dv(warped))
		var channels := (1.0 - smoothstep(0.05, 0.34, ravine)) * lerpf(21.0, 5.0, mountain)
		height += mountain * mountain * ((63.0 + crest * 100.0) * rear_slope - channels)

	# Sink the ground a little under the grid slab, so the slab sits flush.
	if grid_distance <= 0.0:
		return -0.5
	var bowl_distance := point.distance_to(BOWL_CENTER)
	if bowl_distance < BOWL_APRON + 24.0:
		var blend := smoothstep(BOWL_APRON + 4.0, BOWL_APRON + 24.0, bowl_distance)
		height = lerpf(_bowl_height(bowl_distance) - 0.85, height, blend)
	return height


func _distance_outside_grid(x: float, z: float) -> float:
	var dx := absf(x - GRID_CENTER.x) - GRID_HALF_SIZE
	var dz := absf(z - GRID_CENTER.y) - GRID_HALF_SIZE
	return maxf(dx, dz)


func is_in_test_area(x: float, z: float) -> bool:
	return _distance_outside_grid(x, z) < 8.0 or Vector2(x, z).distance_to(BOWL_CENTER) < BOWL_APRON + 7.0



func _bowl_height(radius: float) -> float:
	return GRID_SLAB_TOP - 0.01 - BOWL_DEPTH * (1.0 - smoothstep(10.0, BOWL_RADIUS, radius))
