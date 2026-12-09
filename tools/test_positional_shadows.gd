extends SceneTree

const Shadows := preload("res://scripts/world/positional_shadows.gd")


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var lamps: Array[OmniLight3D] = []
	for index in 4:
		var lamp := OmniLight3D.new()
		lamp.position.x = 100.0 + index * 10.0
		lamp.shadow_opacity = 0.8
		world.add_child(lamp)
		lamps.append(lamp)
	var shadows := Shadows.new()
	world.add_child(shadows)
	shadows.configure(2, 20.0, 4096)
	shadows.select(Vector3.ZERO)
	shadows.advance(0.2)
	assert(shadows._desired.size() == 4)
	for lamp in lamps:
		assert(lamp.shadow_enabled and is_equal_approx(lamp.shadow_opacity, 0.8))

	var near := OmniLight3D.new()
	world.add_child(near)
	shadows.select(Vector3.ZERO)
	shadows.advance(0.04)
	assert(near.shadow_enabled and near.shadow_opacity < 1.0)
	var far := lamps.back() as OmniLight3D
	assert(shadows._opacity.size() == 5 and far.shadow_enabled)
	assert(far.shadow_opacity < 0.8)
	shadows.advance(0.3)
	assert(not far.shadow_enabled and near.shadow_opacity == 1.0)

	near.set_meta(&"shadow_policy", "off")
	far.set_meta(&"shadow_priority", 50.0)
	shadows.select(Vector3.ZERO)
	assert(shadows._desired.keys()[0] == far)
	assert(not shadows._desired.has(near))
	shadows.advance(0.3)
	assert(not near.shadow_enabled and far.shadow_enabled)
	far.free()
	assert(shadows._opacity.size() == 3)
	print("POSITIONAL SHADOWS: distant fixtures, priority, overlapping fades and removal passed.")
	quit()
