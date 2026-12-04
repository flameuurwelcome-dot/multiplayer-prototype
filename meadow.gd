extends Node3D

const PLANT := preload("res://meadow_particles.gdshader")
const LEAF := preload("res://meadow.gdshader")
const BLADE := preload("res://assets/range/surfaces/blade.png")
const NEAR_REACH := [10.0, 12.0, 15.0, 17.0]
const MID_REACH := [26.0, 34.0, 43.0, 50.0]
const TIER_CELL := [6.0, 14.0]
const TIER_GRID := [5, 7]
const TIER_ROWS := [27, 29]

var terrain: Node3D
var _detail := 2
var _emitters: Array[GPUParticles3D] = []
var _snapped := [Vector2.INF, Vector2.INF]
var _leaf: ShaderMaterial
var _ground: Object


func _ready() -> void:
	add_to_group("meadow")
	_leaf = ShaderMaterial.new()
	_leaf.shader = LEAF
	_leaf.set_shader_parameter("blade_texture", BLADE)
	_ground = terrain.get("data")
	var map_size: int = terrain.get("region_size")
	for tier in 2:
		var material := ShaderMaterial.new()
		material.shader = PLANT
		material.set_shader_parameter("region_size", map_size)
		material.set_shader_parameter("region_map", _ground.get_region_map())
		material.set_shader_parameter("vertex_spacing", terrain.get("vertex_spacing"))
		var rid := material.get_rid()
		RenderingServer.material_set_param(rid, "height_maps", _ground.get_height_maps_rid())
		RenderingServer.material_set_param(rid, "control_maps", _ground.get_control_maps_rid())
		material.set_shader_parameter("rows", TIER_ROWS[tier])
		material.set_shader_parameter("spacing", TIER_CELL[tier] / float(TIER_ROWS[tier]))
		material.set_shader_parameter("mid_tier", tier == 1)
		var blades := _tuft_mesh(tier == 0)
		for i in TIER_GRID[tier] * TIER_GRID[tier]:
			var tuft := GPUParticles3D.new()
			tuft.amount = TIER_ROWS[tier] * TIER_ROWS[tier]
			tuft.lifetime = 600.0
			tuft.explosiveness = 1.0
			tuft.fixed_fps = 12
			tuft.preprocess = 1.0 / 12.0
			tuft.process_material = material
			tuft.draw_pass_1 = blades
			tuft.material_override = _leaf
			tuft.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			tuft.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
			tuft.emitting = false
			add_child(tuft)
			_emitters.append(tuft)
	_apply_ranges()


func set_detail(detail: int) -> void:
	if detail != _detail:
		_detail = detail
		_apply_ranges()


func _apply_ranges() -> void:
	_leaf.set_shader_parameter("reach", Vector2(NEAR_REACH[_detail], MID_REACH[_detail]))


func _process(_delta: float) -> void:
	var camera := get_viewport().get_camera_3d()
	if not camera:
		return
	var cam := camera.global_position
	var offset := 0
	for tier in 2:
		var cell: float = TIER_CELL[tier]
		var grid: int = TIER_GRID[tier]
		var snapped := (Vector2(cam.x, cam.z) / cell).round() * cell
		if snapped != _snapped[tier]:
			_snapped[tier] = snapped
			for i in grid * grid:
				var shift := Vector2(i % grid - (grid >> 1), (i / grid) - (grid >> 1)) * cell
				var center := snapped + shift
				var emitter := _emitters[offset + i]
				var position := Vector3(center.x, 0.0, center.y)
				var height: float = _ground.get_height(position)
				emitter.visible = is_finite(height) and height < 57.0
				if not emitter.visible:
					continue
				var extent := cell * 0.5 + 0.63
				var margin := extent * 0.92
				emitter.visibility_aabb = AABB(Vector3(-extent, height - margin, -extent),
					Vector3(extent * 2.0, margin * 2.0 + 0.6, extent * 2.0))
				emitter.global_position = position
				emitter.reset_physics_interpolation()
				emitter.restart(true)
		offset += grid * grid


func _tuft_mesh(close: bool) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = 67191
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var levels := PackedFloat32Array([0.0, 0.40, 0.76, 1.0] if close else [0.0, 0.67, 1.0])
	var columns := 3 if close else 2
	var index := 0
	for blade in (6 if close else 4):
		var yaw := blade * 2.39996 + rng.randf_range(-0.45, 0.45)
		var outward := Vector3(cos(yaw), 0.0, sin(yaw))
		var side := outward.cross(Vector3.UP)
		var root := outward * rng.randf_range(0.007, 0.105)
		var height := rng.randf_range(0.17, 0.37)
		var lean := rng.randf_range(0.025, 0.19) * (1.0 if close else 1.28)
		var width := rng.randf_range(0.009, 0.019) * (1.0 if close else 1.52)
		var twist := rng.randf_range(-0.70, 0.70)
		var blade_tone := rng.randf()
		for row in levels.size() - 1:
			var t := levels[row]
			var section := root + outward * (lean * t * t * (0.84 + 0.16 * t)) \
				+ Vector3.UP * (height * t * (1.0 - 0.18 * t * t))
			var across := side.rotated(Vector3.UP, twist * t)
			var half_width := width * (0.55 + sin(t * PI) * 0.61) * (1.0 - t * t)
			var normal := (-outward * height * (1.0 - 0.54 * t * t) + Vector3.UP * lean * t * (1.68 + 0.48 * t)).normalized()
			for column in columns:
				var u := float(column) / (columns - 1)
				var ridge := 1.0 - absf(u * 2.0 - 1.0)
				surface.set_uv(Vector2(u, t))
				surface.set_uv2(Vector2(blade_tone, 0.0))
				surface.set_normal((normal + across * (u - 0.5) * 0.72).normalized())
				surface.add_vertex(section + across * ((u * 2.0 - 1.0) * half_width) + normal * (ridge * half_width * 0.52))
		var tip := index + (levels.size() - 1) * columns
		surface.set_uv(Vector2(0.5, 1.0))
		surface.set_uv2(Vector2(blade_tone, 0.0))
		surface.set_normal((-outward * height * 0.46 + Vector3.UP * lean * 2.16).normalized())
		surface.add_vertex(root + outward * lean + Vector3.UP * (height * 0.82))
		for row in levels.size() - 1:
			for column in columns - 1:
				var a := index + row * columns + column
				if row == levels.size() - 2:
					for vertex in [a, tip, a + 1]:
						surface.add_index(vertex)
				else:
					for vertex in [a, a + columns, a + 1, a + 1, a + columns, a + columns + 1]:
						surface.add_index(vertex)
		index = tip + 1
	return surface.commit()
