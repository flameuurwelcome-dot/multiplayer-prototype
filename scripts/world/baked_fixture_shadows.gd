extends "res://scripts/world/map_geometry.gd"

const STRUCTURE_LAYER := 1 << 18
const MOVING_LAYER := 1
const BAKED_SHADOW_STRENGTH := 0.62
const MAX_SHADOW_SPOT_ANGLE := 88.0


static func add_moving_shadow_pair(lamp: Light3D, strength: float, caster_mask := MOVING_LAYER,
		receiver_mask := STRUCTURE_LAYER | MOVING_LAYER) -> Array[Light3D]:
	# The positive light must also see movers as receivers so Godot invalidates its cached shadow map.
	var pair: Array[Light3D] = []
	for subtract: bool in [false, true]:
		var light := lamp.duplicate(0) as Light3D
		for child in light.get_children():
			child.free()
		light.set_meta(&"shadow_helper", true)
		light.transform = Transform3D.IDENTITY
		light.light_bake_mode = Light3D.BAKE_DISABLED
		light.light_cull_mask = receiver_mask
		light.shadow_caster_mask = caster_mask
		light.light_specular = 0.0
		light.light_volumetric_fog_energy = 0.0
		light.light_energy *= strength
		light.light_negative = subtract
		light.shadow_enabled = not subtract
		if light is SpotLight3D:
			light.spot_angle = minf(light.spot_angle, MAX_SHADOW_SPOT_ANGLE)
		pair.append(light)
	for light: Light3D in pair:
		lamp.add_child(light)
	return pair
