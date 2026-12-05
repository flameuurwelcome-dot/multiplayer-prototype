extends SceneTree

const World := preload("res://world.gd")
const Yard := preload("res://industrial_yard.gd")
const SIDE := 1024
const HALF := SIDE / 2
const MEADOW := 0
const EARTH := 1
const SLATE := 2
const SNOW := 3


func _initialize() -> void:
	_bake.call_deferred()


func _bake() -> void:
	var terrain := Terrain3D.new()
	terrain.region_size = 256
	terrain.collision_mode = Terrain3DCollision.DISABLED
	root.add_child(terrain)
	var range_layout := World.new()
	var relief := FastNoiseLite.new()
	relief.seed = World.SEED + 110
	relief.frequency = 0.025
	relief.fractal_octaves = 4
	var heights := Image.create_empty(SIDE, SIDE, false, Image.FORMAT_RF)
	var sample := PackedFloat32Array()
	sample.resize(SIDE * SIDE)
	for row in SIDE:
		for col in SIDE:
			var x := col - HALF
			var z := row - HALF
			var elevation := range_layout._bake_height(x, z)
			elevation += relief.get_noise_2d(x * 1.5, z * 1.5) * smoothstep(23.0, 100.0, elevation) * 1.5
			sample[row * SIDE + col] = elevation
	heights.set_data(SIDE, SIDE, false, Image.FORMAT_RF, sample.to_byte_array())
	var controls := PackedByteArray()
	controls.resize(SIDE * SIDE * 4)
	var tint := Image.create_empty(SIDE, SIDE, false, Image.FORMAT_RGBA8)
	for row in SIDE:
		for col in SIDE:
			var i := row * SIDE + col
			var point := Vector2(col - HALF, row - HALF)
			var h := sample[i]
			var dx := sample[row * SIDE + mini(col + 1, SIDE - 1)] - sample[row * SIDE + maxi(col - 1, 0)]
			var dz := sample[mini(row + 1, SIDE - 1) * SIDE + col] - sample[maxi(row - 1, 0) * SIDE + col]
			var slope := Vector2(dx, dz).length() * 0.5
			var patch := relief.get_noise_2d(point.x, point.y)
			var erosion := relief.get_noise_2d(point.x * 4.5 + 193.0, point.y * 4.5)
			var field := point.length()
			var rock := smoothstep(16.0, 63.0, h + patch * 10.0) 				+ smoothstep(0.34, 0.95, slope + erosion * 0.23)
			var snow_line := 81.0 + patch * 17.0
			var base := MEADOW
			var overlay := EARTH
			var blend := maxf(smoothstep(0.04, 0.42, patch + erosion * 0.23) * 0.42,
				1.0 - smoothstep(6.0, 14.0, field))
			blend = maxf(blend, _trail(point) * 0.86)
			if rock > 0.23:
				overlay = SLATE
				blend = smoothstep(0.23, 1.06, rock)
			if h > snow_line:
				base = SLATE
				overlay = SNOW
				blend = smoothstep(snow_line, snow_line + 29.0, h) * (1.0 - smoothstep(0.62, 1.20, slope))
			if range_layout.is_in_test_area(point.x, point.y) or Yard.YARD.grow(1.25).has_point(point) 					or Yard.ACCESS.grow(1.25).has_point(point):
				base = EARTH
				overlay = EARTH
				blend = 0.0
			var control := (base << 27) | (overlay << 22) | (roundi(blend * 255.0) << 14)
			controls.encode_u32(i * 4, control)
			var shade := 0.91 + patch * 0.14 + erosion * 0.06
			tint.set_pixel(col, row, Color(shade, shade, shade * 0.98, 0.5))
	var paint := Image.create_from_data(SIDE, SIDE, false, Image.FORMAT_RF, controls)
	terrain.data.import_images([heights, paint, tint], Vector3(-HALF, 0.0, -HALF))
	assert(terrain.data.get_region_count() == 16)
	assert(absf(terrain.data.get_height(Vector3.ZERO)) < 0.01)
	terrain.data.save_directory("res://assets/range/terrain")
	print("Saved ", terrain.data.get_region_count(), " Terrain3D regions")
	range_layout.free()
	quit()


func _trail(point: Vector2) -> float:
	if not Rect2(-27.0, -22.0, 109.0, 46.0).has_point(point):
		return 0.0
	var weight := 0.0
	for track: Vector4 in World.TRACKS:
		var start := Vector2(track.x, track.y)
		var heading := Vector2(track.z, track.w) - start
		var along := clampf((point - start).dot(heading) / heading.length_squared(), 0.0, 1.0)
		var bend := sin(along * TAU) * sin(along * PI) * 3.0
		var distance := point.distance_to(start + heading * along + heading.orthogonal().normalized() * bend)
		weight = maxf(weight, 1.0 - smoothstep(0.49, 2.8, distance))
	return weight
