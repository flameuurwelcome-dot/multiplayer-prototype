extends Node3D

## The Mega Map's forest: the Range's firs (forest.gd's meshes), planted wherever the land's
## cover says forest. Where each tree stands comes from the seed alone, so every computer
## has the same trees.
##
## The land is cut into blocks 256 m square. When the map loads, every block with forest in
## it works out its trees (on threads) and gets one batch of flat tree pictures, drawn from
## far away. Blocks near the camera are filled in: each of their 25 cells gets the full
## tree, a simpler one, a picture and a shadow, shown by distance as on the Range. Trunks
## are only solid near players. Nothing here runs per tree per frame.

const Forest := preload("res://scripts/world/forest.gd")
const Land := preload("res://scripts/world/mega/mega_terrain.gd")

const BLOCK := 256.0
const BLOCKS := 48 # each way
const CELLS := 5 # each way in a block
const CELL := BLOCK / CELLS
const ROWS := 5 # places for a tree each way in a cell
const KEEP := 0.8 # the share of those places that get one
const FAR_FROM := 340.0 # from a block's middle: nearer than this its cells are shown instead
const FAR_TO := 2600.0 # and past this nothing: the land is painted dark under trees
const DETAIL_IN := 420.0 # cells are made when the camera is this near a block's middle
const DETAIL_OUT := 520.0 # and dropped beyond this
const SOLID_REACH := 85.0 # trunks are solid this near a player
const TOO_FAST := 110.0 # m/s: a camera moving faster than this (a jet) gets pictures only

var land: Land
var map_seed := 0
var tree_count := 0

var _blocks := {} # Vector2i -> {trees: PackedFloat32Array (x, y, z, turn, size each), starts, far, variant}
var _detailed := {} # Vector2i -> Node3D holding that block's cells
var _queue: Array[Vector2i] = []
var _solid := {} # Vector3i (block x, block z, cell) -> StaticBody3D
var _trunk := CapsuleShape3D.new()
var prepared := {}
var _seen_from := Vector3.INF
var _filling_detail := false
var _camera_was := Vector3.INF
var _speed := 0.0
var _solid_wait := 0.0
var _drawn := DisplayServer.get_name() != "headless"


static func plan(ground: Land, seed_number: int) -> Dictionary:
	var wanted: Array[Vector2i] = []
	for region in Land.ACROSS * Land.ACROSS:
		var flags := ground.wooded[region]
		for k in 64:
			if flags[k] == 1:
				@warning_ignore("integer_division")
				wanted.append(Vector2i((region % Land.ACROSS) * 8 + k % 8, (region / Land.ACROSS) * 8 + k / 8))
	var planted: Array = []
	planted.resize(wanted.size())
	Land._spread(_plant.bind(wanted, planted, ground, seed_number, Mutex.new()), wanted.size())
	return {"positions": wanted, "blocks": planted}


func _ready() -> void:
	_trunk.radius = 0.16
	_trunk.height = 3.9
	if prepared.is_empty():
		prepared = plan(land, map_seed)
	var wanted: Array[Vector2i] = prepared.positions
	var planted: Array = prepared.blocks
	prepared = {}
	if _drawn:
		Forest._prepare_meshes()
	for i in wanted.size():
		var block: Dictionary = planted[i]
		@warning_ignore("integer_division")
		var count: int = block.trees.size() / 5
		if count == 0:
			continue
		tree_count += count
		block.variant = posmod(wanted[i].x * 7 + wanted[i].y * 11, Forest.PINES.size())
		block.far = null
		if _drawn:
			block.far = _far_batch(wanted[i], block)
			add_child(block.far)
		block.erase("picture")
		_blocks[wanted[i]] = block


# A whole number that depends only on its three inputs, the same on every computer.
static func _mix(x: int, z: int, salt: int) -> int:
	var h := (x * 374761393 + z * 668265263 + salt * 2246822519) & 0xffffffff
	h = ((h ^ (h >> 13)) * 1274126177) & 0xffffffff
	return h ^ (h >> 16)


# One block's trees (on a thread): each cell has ROWS x ROWS places, each a little off its
# grid point, and a tree stands on those that fall in forest.
static func _plant(index: int, wanted: Array[Vector2i], planted: Array, land: Land, map_seed: int, lock: Mutex) -> void:
	var block := wanted[index]
	@warning_ignore("integer_division")
	var region := (block.y / 8) * Land.ACROSS + block.x / 8
	var cover: PackedByteArray = land.covers[region]
	var heights: PackedFloat32Array = land.heights[region]
	var side := Land.REGION
	@warning_ignore("integer_division")
	var region_x := -Land.HALF + (block.x / 8) * side * Land.SPACING
	@warning_ignore("integer_division")
	var region_z := -Land.HALF + (block.y / 8) * side * Land.SPACING
	var pitch := CELL / ROWS
	var trees := PackedFloat32Array()
	var picture := PackedFloat32Array() # the same trees as a MultiMesh buffer: 12 numbers of placing, 4 of colour
	var starts := PackedInt32Array()
	starts.resize(CELLS * CELLS + 1)
	var count := 0
	var low := INF
	var high := -INF
	for cell in CELLS * CELLS:
		starts[cell] = count
		@warning_ignore("integer_division")
		var first_x := (block.x * CELLS + cell % CELLS) * ROWS
		@warning_ignore("integer_division")
		var first_z := (block.y * CELLS + cell / CELLS) * ROWS
		for k in ROWS * ROWS:
			var grid_x := first_x + k % ROWS
			@warning_ignore("integer_division")
			var grid_z := first_z + k / ROWS
			var roll := _mix(grid_x, grid_z, map_seed)
			if (roll & 0xffff) > int(KEEP * 65535.0):
				continue
			var x := -Land.HALF + (grid_x + 0.15 + 0.7 * ((roll >> 16) & 0xff) / 255.0) * pitch
			var z := -Land.HALF + (grid_z + 0.15 + 0.7 * ((roll >> 24) & 0xff) / 255.0) * pitch
			var fx := (x - region_x) / Land.SPACING
			var fz := (z - region_z) / Land.SPACING
			if cover[mini(int(fz + 0.5), side - 1) * side + mini(int(fx + 0.5), side - 1)] != Land.FOREST:
				continue
			var col := mini(int(fx), side - 2)
			var row := mini(int(fz), side - 2)
			var tx := minf(fx - col, 1.0)
			var tz := minf(fz - row, 1.0)
			var at := row * side + col
			var y := lerpf(lerpf(heights[at], heights[at + 1], tx), lerpf(heights[at + side], heights[at + side + 1], tx), tz) - 0.15
			var more := _mix(grid_x + 7919, grid_z - 104729, map_seed)
			var turn := (more & 0xffff) / 65535.0 * TAU
			var size := lerpf(0.8, 1.45, ((more >> 16) & 0xffff) / 65535.0)
			trees.append(x)
			trees.append(y)
			trees.append(z)
			trees.append(turn)
			trees.append(size)
			var c := cos(turn) * size
			var s := sin(turn) * size
			var pale := fposmod(x * 0.631 + z * 0.273, 1.0) # forest.gd's tint, from grey-green to white
			picture.append_array(PackedFloat32Array([c, 0.0, s, x, 0.0, size, 0.0, y, -s, 0.0, c, z,
					lerpf(0.757, 1.0, pale), lerpf(0.773, 1.0, pale), lerpf(0.718, 1.0, pale), 1.0]))
			low = minf(low, y)
			high = maxf(high, y)
			count += 1
	starts[CELLS * CELLS] = count
	lock.lock()
	planted[index] = {"trees": trees, "starts": starts, "picture": picture, "low": low, "high": high}
	lock.unlock()


func _far_batch(at: Vector2i, block: Dictionary) -> MultiMeshInstance3D:
	var batch := MultiMesh.new()
	batch.transform_format = MultiMesh.TRANSFORM_3D
	batch.use_colors = true
	batch.mesh = Forest._impostor_meshes[block.variant]
	@warning_ignore("integer_division")
	batch.instance_count = block.trees.size() / 5
	batch.buffer = block.picture
	var far := MultiMeshInstance3D.new()
	far.multimesh = batch
	far.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	far.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	far.custom_aabb = AABB(Vector3(-Land.HALF + at.x * BLOCK, block.low, -Land.HALF + at.y * BLOCK),
			Vector3(BLOCK, block.high - block.low + 20.0, BLOCK))
	far.visibility_range_end = FAR_TO
	far.visibility_range_end_margin = 100.0
	return far


func _process(delta: float) -> void:
	_solid_wait -= delta
	if _solid_wait <= 0.0:
		_solid_wait = 0.2
		_refresh_solid()
	var camera := get_viewport().get_camera_3d()
	if camera == null or not _drawn:
		return
	var at := camera.global_position
	if _camera_was != Vector3.INF and delta > 0.0:
		_speed = lerpf(_speed, at.distance_to(_camera_was) / delta, 0.2)
	_camera_was = at
	if at.distance_squared_to(_seen_from) > 20.0 * 20.0:
		_seen_from = at
		_choose_detail(at)
	if not _filling_detail and not _queue.is_empty() and _speed < TOO_FAST:
		_fill_in(_queue.pop_front())


# Which blocks are near enough to be drawn tree by tree.
func _choose_detail(at: Vector3) -> void:
	for block: Vector2i in _detailed.keys():
		if _middle(block).distance_to(Vector2(at.x, at.z)) > DETAIL_OUT:
			_blocks[block].far.visibility_range_begin = 0.0
			_detailed[block].queue_free()
			_detailed.erase(block)
	_queue.clear()
	var here := Vector2i(floori((at.x + Land.HALF) / BLOCK), floori((at.z + Land.HALF) / BLOCK))
	for dz in range(-2, 3):
		for dx in range(-2, 3):
			var block := here + Vector2i(dx, dz)
			if _blocks.has(block) and not _detailed.has(block) and _middle(block).distance_to(Vector2(at.x, at.z)) < DETAIL_IN:
				_queue.append(block)
	_queue.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return _middle(a).distance_squared_to(Vector2(at.x, at.z)) < _middle(b).distance_squared_to(Vector2(at.x, at.z)))


func _middle(block: Vector2i) -> Vector2:
	return Vector2(-Land.HALF + (block.x + 0.5) * BLOCK, -Land.HALF + (block.y + 0.5) * BLOCK)


func _spot(block: Dictionary, tree: int) -> Transform3D:
	var trees: PackedFloat32Array = block.trees
	var o := tree * 5
	return Transform3D(Basis(Vector3.UP, trees[o + 3]).scaled(Vector3.ONE * trees[o + 4]), Vector3(trees[o], trees[o + 1], trees[o + 2]))


# A block's cells: the full tree near, the simpler one further off, the picture beyond
# and a shadow, as forest.gd does it on the Range. They show only while the block's own
# far batch is hidden (it is their visibility parent).
func _fill_in(at: Vector2i) -> void:
	if _detailed.has(at) or not _blocks.has(at):
		return
	_filling_detail = true
	var block: Dictionary = _blocks[at]
	var holder := Node3D.new()
	add_child(holder)
	_detailed[at] = holder
	var far: MultiMeshInstance3D = block.far
	var starts: PackedInt32Array = block.starts
	var variant: int = block.variant
	var tree_bounds := Forest._pine_meshes[variant].get_aabb()
	var deadline := Time.get_ticks_usec() + 1600
	for cell in CELLS * CELLS:
		if starts[cell + 1] == starts[cell]:
			continue
		if Time.get_ticks_usec() >= deadline:
			await get_tree().process_frame
			if not is_instance_valid(holder) or holder.is_queued_for_deletion():
				_filling_detail = false
				return
			deadline = Time.get_ticks_usec() + 1600
		var spots: Array[Transform3D] = []
		for tree in range(starts[cell], starts[cell + 1]):
			spots.append(_spot(block, tree))
		var bounds := spots[0] * tree_bounds
		for spot in spots:
			bounds = bounds.merge(spot * tree_bounds)
		bounds = bounds.grow(2.0)
		var near := Forest._add_batch(holder, Forest._pine_meshes[variant], spots, Forest.NEAR_END)
		var middle := Forest._add_batch(holder, Forest._middle_meshes[variant], spots, Forest.MIDDLE_END)
		middle.visibility_range_begin = Forest.NEAR_END
		middle.visibility_range_begin_margin = 5.0
		var proxy := Forest._add_batch(holder, Forest._impostor_meshes[variant], spots, 0.0)
		proxy.visibility_range_begin = Forest.MIDDLE_END
		proxy.visibility_range_begin_margin = 5.0
		proxy.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var shadow := Forest._add_batch(holder, Forest._middle_meshes[variant], spots, Forest.SHADOW_END)
		shadow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
		for batch: MultiMeshInstance3D in [near, middle, proxy, shadow]:
			batch.custom_aabb = bounds
			batch.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
			batch.visibility_parent = batch.get_path_to(far)
	far.visibility_range_begin = FAR_FROM
	_filling_detail = false


# Trunks are solid in the cells around every player (and the camera): a few hundred
# capsules at most, however big the forest is.
func _refresh_solid() -> void:
	var walkers: Array[Vector3] = []
	var players := get_node_or_null("/root/Main/Players")
	if players:
		for player: Node3D in players.get_children():
			walkers.append(player.global_position)
	var camera := get_viewport().get_camera_3d()
	if camera:
		walkers.append(camera.global_position)
	var wanted := {}
	for walker in walkers:
		var low_x := floori((walker.x - SOLID_REACH + Land.HALF) / CELL)
		var high_x := floori((walker.x + SOLID_REACH + Land.HALF) / CELL)
		var low_z := floori((walker.z - SOLID_REACH + Land.HALF) / CELL)
		var high_z := floori((walker.z + SOLID_REACH + Land.HALF) / CELL)
		for cell_z in range(low_z, high_z + 1):
			for cell_x in range(low_x, high_x + 1):
				@warning_ignore("integer_division")
				var key := Vector3i(floori(float(cell_x) / CELLS), floori(float(cell_z) / CELLS), posmod(cell_z, CELLS) * CELLS + posmod(cell_x, CELLS))
				if _blocks.has(Vector2i(key.x, key.y)):
					wanted[key] = true
	for key: Vector3i in _solid.keys():
		if not wanted.has(key):
			_solid[key].queue_free()
			_solid.erase(key)
	for key: Vector3i in wanted:
		if _solid.has(key):
			continue
		var block: Dictionary = _blocks[Vector2i(key.x, key.y)]
		var starts: PackedInt32Array = block.starts
		var trunks := StaticBody3D.new()
		trunks.name = "TreeTrunks"
		for tree in range(starts[key.z], starts[key.z + 1]):
			var collision := CollisionShape3D.new()
			collision.shape = _trunk
			collision.position = _spot(block, tree).origin + Vector3.UP * 1.9
			trunks.add_child(collision)
		add_child(trunks)
		_solid[key] = trunks
