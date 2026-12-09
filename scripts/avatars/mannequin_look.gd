extends RefCounted

## The mannequin's two materials, shared by players, sparring bots and ragdolls: a satin
## moulded shell with a fine grain that catches the light at its edges, and dark metal joints.

const GRAIN := preload("res://assets/mannequin_grain.tres")


static func shell(color: Color) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = 0.48
	material.normal_enabled = true
	material.normal_texture = GRAIN
	material.normal_scale = 0.3
	material.uv1_scale = Vector3(6.0, 6.0, 1.0)
	material.rim_enabled = true
	material.rim = 0.22
	material.rim_tint = 0.6
	return material


static func joints() -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = Color(0.11, 0.115, 0.13)
	material.metallic = 0.6
	material.roughness = 0.42
	return material
