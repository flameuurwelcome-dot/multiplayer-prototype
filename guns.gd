extends RefCounted

## The guns: a 9 mm pistol, a 12-gauge pump shotgun and a 5.56 mm carbine.
## Models and baked textures come from tools/build_guns.py, sounds from
## tools/prepare_gun_audio.py. This file holds the numbers for each gun and the
## effects every computer draws (tracers, impacts, bullet holes, shell casings).
## combat.gd decides on the host what a shot hits; player.gd holds the gun and
## gun_model.gd moves its parts.

const Effects := preload("res://prop_effects.gd")
const GunModel := preload("res://gun_model.gd")
const Sfx := preload("res://sfx.gd")

const IDS := ["pistol", "shotgun", "rifle"]

# wait: ms between shots. spread: radians (hip, aiming). kick: view climb per shot
# (pitch, random yaw). push: how far the gun jumps back in your hands.
# hip: where the grip sits in front of the camera. ads_depth: eye to rear sight.
# third / carry: aimed and relaxed third-person positions, relative to the shoulders.
# Reload times are in seconds; mag_out/mag_in/rack are fractions of the reload.
# hands: [right, left], each [palm centre, finger direction, back of the hand] in the
# gun's space (forward is -Z); the left palm centre is relative to the Support marker.
# rack_at: where the left hand pulls the slide or hits the bolt release.
const DATA := {
	"pistol": {
		"name": "Pistol", "scene": preload("res://assets/guns/pistol.glb"),
		"auto": false, "wait": 125, "damage": 24, "pellets": 1, "choke": 0.0,
		"hip_spread": 0.014, "ads_spread": 0.0025, "move_spread": 0.02, "distance": 150.0, "force": 3.5,
		"capacity": 17, "reload": 1.45, "mag_out": 0.1, "mag_in": 0.42, "rack": 0.7,
		"kick": Vector2(0.026, 0.008), "push": 0.9, "lift": 1.0,
		"hip": Vector3(0.12, -0.14, -0.44), "ads_depth": 0.47, "zoom": 1.12,
		"action": "Slide", "travel": 0.022, "cycle": 0.075,
		"casing": "pistol", "flash": 0.09, "tracer": 0.45,
		"mag_drop": Vector3(0.0, -0.94, 0.34), "sound": "pistol_shot", "reload_sound": "pistol_reload",
		"third": Vector3(0.035, -0.045, -0.49), "carry": Vector3(0.075, -0.19, -0.34),
		"twist": 0.10, "rack_at": Vector3(-0.004, 0.09, 0.025),
		"hands": [[Vector3(0.013, 0.003, 0.018), Vector3(-0.24, -0.20, -1.0), Vector3(1.0, 0.32, 0.0), Vector3(-0.3, 0.17, -0.94)],
				[Vector3(-0.027, -0.005, -0.009), Vector3(0.5, -0.64, -0.65), Vector3(-1.0, -0.1, 0.0), Vector3(0.27, 0.07, -0.96)]],
		"left_curl": "wrap",
		"right_curl": "pistol",
	},
	"shotgun": {
		"name": "Shotgun", "scene": preload("res://assets/guns/shotgun.glb"),
		"auto": false, "wait": 880, "damage": 11, "pellets": 9, "choke": 0.042,
		"hip_spread": 0.02, "ads_spread": 0.006, "move_spread": 0.02, "distance": 70.0, "force": 2.6,
		"capacity": 6, "reload": 0.55, "pump_delay": 0.2, "pump_time": 0.42,
		"kick": Vector2(0.075, 0.018), "push": 1.6, "lift": 1.6,
		"hip": Vector3(0.15, -0.135, -0.36), "ads_depth": 0.4, "eye_lift": 0.045, "zoom": 1.1,
		"action": "Pump", "travel": 0.085, "cycle": 0.42,
		"casing": "shotgun", "flash": 0.17, "tracer": 0.22,
		"sound": "shotgun_shot", "reload_sound": "shotgun_shell",
		"third": Vector3(-0.051, -0.04, -0.09), "carry": Vector3(-0.035, -0.125, -0.15),
		"stock_contact": Vector3(0.0, -0.062, 0.260), "support_slide": 0.082, "twist": 0.24,
		"hands": [[Vector3(0.0, -0.024, 0.02), Vector3(0.0, -0.36, -0.93), Vector3(1.0, 0.05, 0.0), Vector3(-0.18, -0.3, -0.94)],
				[Vector3(-0.018, 0.002, 0.0), Vector3(0.8, -0.45, -0.3), Vector3(-0.5, -0.86, 0.0), Vector3(0.28, -0.3, -0.9)]],
		"left_curl": "under",
		"right_curl": "stock",
	},
	"rifle": {
		"name": "Rifle", "scene": preload("res://assets/guns/rifle.glb"),
		"auto": true, "wait": 86, "damage": 16, "pellets": 1, "choke": 0.0,
		"hip_spread": 0.02, "ads_spread": 0.0012, "move_spread": 0.025, "distance": 250.0, "force": 4.0,
		"capacity": 30, "reload": 1.6, "mag_out": 0.08, "mag_in": 0.5, "rack": 0.62,
		"kick": Vector2(0.012, 0.0055), "push": 0.45, "lift": 0.55,
		"hip": Vector3(0.17, -0.14, -0.38), "ads_depth": 0.19, "zoom": 1.35,
		"action": "Bolt", "travel": 0.03, "cycle": 0.06,
		"casing": "rifle", "flash": 0.12, "tracer": 0.6,
		"mag_drop": Vector3(0.0, -1.0, 0.0), "sound": "rifle_shot", "reload_sound": "rifle_reload",
		"third": Vector3(-0.055, -0.037, -0.09), "carry": Vector3(-0.04, -0.12, -0.15),
		"stock_contact": Vector3(0.0, 0.042, 0.289), "support_slide": 0.05, "twist": 0.26,
		"rack_at": Vector3(-0.03, 0.07, -0.085),
		"hands": [[Vector3(-0.006, 0.020, 0.028), Vector3(0.0, -0.36, -0.93), Vector3(1.0, 0.1, 0.0), Vector3(-0.22, -0.22, -0.95)],
				[Vector3(-0.016, 0.022, 0.0), Vector3(0.8, -0.45, -0.3), Vector3(-0.5, -0.86, 0.0), Vector3(0.28, -0.3, -0.9)]],
		"left_curl": "under",
	},
}

# The sandbox tools are held the same way: one device (tools/build_guns.py "toolgun")
# whose light strips take the tool's colour (items.gd). They never fire or aim.
const TOOL_SPEC := {
	"scene": preload("res://assets/guns/toolgun.glb"), "model": "toolgun",
	"hip": Vector3(0.12, -0.135, -0.42), "third": Vector3(0.07, -0.12, -0.43),
	"carry": Vector3(0.11, -0.205, -0.31), "twist": 0.08, "zoom": 1.0,
	"ads_depth": 0.3, "action": "", "cycle": 1.0, "travel": 0.0, "flash": 0.0, "reload": 1.0,
	"hands": [[Vector3(0.0, 0.008, 0.019), Vector3(-0.2, -0.2, -1.0), Vector3(1.0, 0.3, 0.0), Vector3(-0.27, -0.12, -0.95)],
			[Vector3(0.0, 0.0, 0.0), Vector3(0.2, -0.2, -1.0), Vector3(-1.0, 0.3, 0.0), Vector3(0.23, -0.5, -0.84)]],
	"left_curl": "fore", "right_curl": "pistol",
}
const TOOL_IDS := ["gravity", "launcher", "remover", "resizer", "welder"]

# Finger bends (radians at each of the three joints) for: index, middle, ring, pinky, thumb.
const HAND_CURLS := {
	"grip": [Vector3(0.35, 1.6, 1.3), Vector3(1.25, 1.85, 1.1), Vector3(1.3, 1.85, 1.1), Vector3(1.35, 1.8, 1.0), Vector3(0.2, 0.15, 0.1)],
	"pistol": [Vector3(0.3, 1.5, 1.2), Vector3(1.25, 1.5, 0.6), Vector3(1.3, 1.5, 0.6), Vector3(1.35, 1.45, 0.6), Vector3(0.2, 0.15, 0.1)],
	"stock": [Vector3(0.15, 0.4, 0.9), Vector3(1.3, 1.7, 1.0), Vector3(1.35, 1.7, 1.0), Vector3(1.4, 1.65, 0.95), Vector3(0.2, 0.15, 0.1)],
	"wrap": [Vector3(1.1, 1.2, 0.7), Vector3(1.15, 1.2, 0.7), Vector3(1.2, 1.25, 0.7), Vector3(1.25, 1.25, 0.7), Vector3(0.05, 0.05, 0.0)],
	"under": [Vector3(1.55, 1.4, 0.7), Vector3(1.6, 1.4, 0.7), Vector3(1.65, 1.4, 0.7), Vector3(1.7, 1.35, 0.7), Vector3(0.2, 0.15, 0.1)],
	"fore": [Vector3(1.3, 1.45, 0.9), Vector3(1.35, 1.5, 0.9), Vector3(1.4, 1.5, 0.9), Vector3(1.45, 1.5, 0.85), Vector3(0.5, 0.4, 0.25)],
}

# What a shot hit, sent with each impact.
enum Surface { GROUND, PROP, ACTOR }

const MAX_HOLES := 90
const MAX_CASINGS := 40

static var _materials := {}
static var _glows := {}
static var _bounds := {}
static var _hole_texture: Texture2D
static var _flash_material: StandardMaterial3D
static var _tracer_material: StandardMaterial3D
static var _tracer_mesh: CylinderMesh
static var _casing_meshes := {}
static var _holes: Array[Node3D] = []
static var _casings: Array[Node3D] = []


# The numbers for a gun or a held tool ({} for anything else, like Hands).
static func held(id: String) -> Dictionary:
	if DATA.has(id):
		return DATA[id]
	return TOOL_SPEC if id in TOOL_IDS else {}


static func model_for(id: String) -> GunModel:
	var spec := held(id)
	var gun := GunModel.new()
	gun.setup(id, spec, spec.scene.instantiate(), material_for(spec.get("model", id)))
	return gun


# The tool's light strips and emitter: glowing in its colour.
static func glow_material(color: Color) -> StandardMaterial3D:
	if not _glows.has(color):
		var glow := StandardMaterial3D.new()
		glow.albedo_color = color.darkened(0.3)
		glow.emission_enabled = true
		glow.emission = color
		glow.emission_energy_multiplier = 2.2
		glow.roughness = 0.3
		_glows[color] = glow
	return _glows[color]


static func material_for(id: String) -> Material:
	if not _materials.has(id):
		var material := ORMMaterial3D.new()
		material.albedo_texture = load("res://assets/guns/%s_albedo.png" % id)
		material.orm_texture = load("res://assets/guns/%s_orm.png" % id)
		material.normal_enabled = true
		material.normal_texture = load("res://assets/guns/%s_normal.png" % id)
		material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
		_materials[id] = material
	return _materials[id]


# The model's box (centre and size), measured once, for the pickup's collision shape.
static func bounds_of(id: String) -> AABB:
	if not _bounds.has(id):
		var model: Node3D = held(id).scene.instantiate()
		var box := AABB()
		var first := true
		for mesh: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
			var local := _transform_to(model, mesh) * mesh.get_aabb()
			box = local if first else box.merge(local)
			first = false
		model.free()
		_bounds[id] = box
	return _bounds[id]


static func _transform_to(root: Node3D, node: Node3D) -> Transform3D:
	var result := Transform3D.IDENTITY
	var current: Node = node
	while current and current != root:
		result = (current as Node3D).transform * result
		current = current.get_parent()
	return result


# ---------------------------------------------------------------------------
# Shots: tracer streaks, impact puffs, bullet holes
# ---------------------------------------------------------------------------

static func tracer(parent: Node, from: Vector3, to: Vector3, strength: float) -> void:
	var travel := to - from
	var length := travel.length()
	if length < 4.0 or randf() > strength:
		return
	if not _tracer_mesh:
		_tracer_mesh = CylinderMesh.new()
		_tracer_mesh.top_radius = 0.004
		_tracer_mesh.bottom_radius = 0.0025
		_tracer_mesh.height = 1.0
		_tracer_mesh.radial_segments = 5
		_tracer_mesh.rings = 0
		_tracer_material = StandardMaterial3D.new()
		_tracer_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_tracer_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_tracer_material.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		_tracer_material.albedo_color = Color(1.0, 0.82, 0.55, 0.8)
		_tracer_material.disable_receive_shadows = true
	var axis := travel / length
	var side := axis.cross(Vector3.UP if absf(axis.y) < 0.99 else Vector3.RIGHT).normalized()
	var streak := minf(length * 0.25, 3.2)
	var trace := MeshInstance3D.new()
	trace.mesh = _tracer_mesh
	trace.material_override = _tracer_material
	trace.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.get_tree().root.add_child(trace)
	var basis := Basis(side, axis * streak, side.cross(axis))
	trace.global_transform = Transform3D(basis, from + axis * streak * 0.5)
	var speed := 420.0
	var tween := trace.create_tween()
	tween.tween_property(trace, "global_position", to - axis * streak * 0.5, maxf((length - streak) / speed, 0.01))
	tween.tween_callback(trace.queue_free)


# A thin wisp of smoke drifting up from the muzzle.
static func muzzle_smoke(parent: Node, where: Vector3, size: float) -> void:
	if parent.get_tree().get_node_count_in_group(&"minor_prop_effect") >= 28:
		return
	var effect := Effects._effect_at(parent, where)
	effect.add_to_group(&"minor_prop_effect")
	var smoke: Array[Color] = [Color(0.85, 0.85, 0.83, 0.1), Color(0.8, 0.8, 0.8, 0.06), Color(0.75, 0.75, 0.75, 0.0)]
	Effects._emit(effect, 3, 0.7, 40.0, Vector2(0.1, 0.35), Vector3.UP * 0.3, Vector2(size * 0.2, size * 0.45), smoke, 1.5, 0.005)
	effect.create_tween().tween_interval(1.0).finished.connect(effect.queue_free)


static func impact(parent: Node, where: Vector3, normal: Vector3, surface: int, first_of_volley: bool) -> void:
	var camera := parent.get_viewport().get_camera_3d()
	if camera and camera.global_position.distance_squared_to(where) > 140.0 * 140.0:
		return
	match surface:
		Surface.GROUND:
			Effects.burst(parent, where + normal * 0.03, 7, [Color(0.62, 0.56, 0.47, 0.75), Color(0.5, 0.45, 0.38, 0.45), Color(0.45, 0.42, 0.36, 0.0)], true)
			_hole(parent, where, normal)
		Surface.PROP:
			Effects.burst(parent, where + normal * 0.02, 6, [Color(1.0, 0.85, 0.5), Color(1.0, 0.55, 0.2), Color(1.0, 0.4, 0.1, 0.0)])
			Effects.burst(parent, where + normal * 0.03, 4, [Color(0.7, 0.7, 0.7, 0.5), Color(0.6, 0.6, 0.6, 0.3), Color(0.6, 0.6, 0.6, 0.0)], true)
		Surface.ACTOR:
			Effects.burst(parent, where, 5, [Color(0.95, 0.95, 0.95, 0.8), Color(0.75, 0.2, 0.15, 0.5), Color(0.6, 0.1, 0.1, 0.0)], true)
	if first_of_volley:
		Sfx.play(parent, "ricochet" if surface == Surface.PROP else "bullet_hit", where, 0.7)


static func _hole(parent: Node, where: Vector3, normal: Vector3) -> void:
	if not _hole_texture:
		_hole_texture = _make_hole_texture()
	var decal := Decal.new()
	decal.texture_albedo = _hole_texture
	decal.size = Vector3(0.07, 0.06, 0.07) * randf_range(0.8, 1.15)
	decal.cull_mask = 1 # world geometry only, not the guns in your hands
	decal.upper_fade = 0.3
	decal.lower_fade = 0.3
	decal.distance_fade_enabled = true
	decal.distance_fade_begin = 35.0
	decal.distance_fade_length = 10.0
	parent.get_tree().root.add_child(decal)
	var up := normal.normalized()
	var side := up.cross(Vector3.FORWARD if absf(up.z) < 0.9 else Vector3.RIGHT).normalized()
	decal.global_transform = Transform3D(Basis(side, up, side.cross(up)).rotated(up, randf() * TAU), where)
	_holes.append(decal)
	while _holes.size() > MAX_HOLES:
		var old: Node3D = _holes.pop_front()
		if is_instance_valid(old):
			old.queue_free()
	var fade := decal.create_tween()
	fade.tween_interval(40.0)
	fade.tween_property(decal, "modulate:a", 0.0, 4.0)
	fade.tween_callback(decal.queue_free)


static func _make_hole_texture() -> Texture2D:
	var size := 64
	var image := Image.create(size, size, false, Image.FORMAT_RGBA8)
	var noise := FastNoiseLite.new()
	noise.frequency = 0.18
	for y in size:
		for x in size:
			var p := (Vector2(x, y) + Vector2(0.5, 0.5)) / size * 2.0 - Vector2.ONE
			var r := p.length() * (1.0 + noise.get_noise_2d(x, y) * 0.25)
			var core := 1.0 - smoothstep(0.14, 0.2, r)
			var burn := (1.0 - smoothstep(0.2, 0.95, r)) * 0.75
			var shade := lerpf(0.16, 0.02, core)
			image.set_pixel(x, y, Color(shade, shade * 0.95, shade * 0.9, maxf(core, burn * (0.6 + 0.4 * noise.get_noise_2d(x * 3, y * 3)))))
	image.generate_mipmaps()
	return ImageTexture.create_from_image(image)


# ---------------------------------------------------------------------------
# Muzzle flash and casings (used by gun_model.gd)
# ---------------------------------------------------------------------------

static func flash_material() -> StandardMaterial3D:
	if not _flash_material:
		var size := 128
		var image := Image.create(size, size, false, Image.FORMAT_RGBA8)
		var rng := RandomNumberGenerator.new()
		rng.seed = 7
		var spikes := PackedFloat32Array()
		for i in 9:
			spikes.append(rng.randf_range(0.45, 1.0))
		for y in size:
			for x in size:
				var p := (Vector2(x, y) + Vector2(0.5, 0.5)) / size * 2.0 - Vector2.ONE
				var r := p.length()
				var angle := fposmod(p.angle() / TAU * 9.0, 9.0)
				var spike := lerpf(spikes[int(angle) % 9], spikes[(int(angle) + 1) % 9], angle - floorf(angle))
				var petals := pow(absf(cos(angle * PI)), 3.0)
				var glow := exp(-r * r * 22.0) + exp(-r / maxf(spike * 0.55 * (0.35 + 0.65 * petals), 0.05)) * 0.55
				glow = clampf(glow * (1.0 - smoothstep(0.85, 1.0, r)), 0.0, 1.0)
				var color := Color(1.0, 0.93, 0.75).lerp(Color(1.0, 0.5, 0.15), clampf(r * 1.6, 0.0, 1.0))
				image.set_pixel(x, y, Color(color, glow))
		image.generate_mipmaps()
		_flash_material = StandardMaterial3D.new()
		_flash_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_flash_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_flash_material.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		_flash_material.cull_mode = BaseMaterial3D.CULL_DISABLED
		_flash_material.albedo_texture = ImageTexture.create_from_image(image)
		_flash_material.albedo_color = Color(1.6, 1.4, 1.1)
		_flash_material.disable_receive_shadows = true
	return _flash_material


static func casing_mesh(kind: String) -> Array:
	# [mesh, length] for a spent case: brass for the pistol and rifle, a red hull for the shotgun.
	if not _casing_meshes.has(kind):
		var brass := StandardMaterial3D.new()
		brass.albedo_color = Color(0.78, 0.58, 0.28)
		brass.metallic = 1.0
		brass.roughness = 0.28
		var mesh := CylinderMesh.new()
		mesh.radial_segments = 10
		mesh.rings = 0
		match kind:
			"pistol":
				mesh.top_radius = 0.0048
				mesh.bottom_radius = 0.0049
				mesh.height = 0.019
				mesh.material = brass
			"rifle":
				mesh.top_radius = 0.0033
				mesh.bottom_radius = 0.0048
				mesh.height = 0.045
				mesh.material = brass
			_:
				mesh.top_radius = 0.0103
				mesh.bottom_radius = 0.0105
				mesh.height = 0.065
				var hull := StandardMaterial3D.new()
				hull.albedo_color = Color(0.55, 0.06, 0.04)
				hull.roughness = 0.5
				mesh.material = hull
		_casing_meshes[kind] = mesh
	return [_casing_meshes[kind]]


# Something small that falls, bounces and settles without being a networked prop:
# spent cases, dropped magazines. Each computer makes its own.
class Debris extends MeshInstance3D:
	var velocity := Vector3.ZERO
	var spin := Vector3.ZERO
	var life := 6.0
	var bounce_sound := ""
	var _age := 0.0
	var _bounces := 0
	var _resting := false

	func _physics_process(delta: float) -> void:
		_age += delta
		if _age > life:
			queue_free()
			return
		if _age > life - 0.5:
			scale = Vector3.ONE * maxf((life - _age) / 0.5, 0.01)
		if _resting:
			return
		velocity += Vector3.DOWN * 9.8 * delta
		var step := velocity * delta
		var query := PhysicsRayQueryParameters3D.create(global_position, global_position + step + step.normalized() * 0.01)
		query.collision_mask = 1
		var hit := get_world_3d().direct_space_state.intersect_ray(query)
		if hit.is_empty():
			global_position += step
			if not spin.is_zero_approx():
				global_basis = Basis(spin.normalized(), spin.length() * delta) * global_basis
			return
		global_position = hit.position + hit.normal * 0.006
		velocity = velocity.bounce(hit.normal) * 0.3
		velocity += Vector3(randf_range(-0.3, 0.3), 0.0, randf_range(-0.3, 0.3))
		spin *= 0.4
		if _bounces < 2 and not bounce_sound.is_empty() and velocity.length() > 0.4:
			Sfx.play(self, bounce_sound, global_position, 0.6 if _bounces == 0 else 0.3)
		_bounces += 1
		if velocity.length() < 0.35 or _bounces > 4:
			_resting = true
			# Lie flat along the surface.
			var up := (hit.normal as Vector3).normalized()
			var along := global_basis.y.slide(up).normalized()
			if along.is_zero_approx():
				along = up.cross(Vector3.RIGHT).normalized()
			global_basis = Basis(along.cross(up), along, up).orthonormalized()


static func throw_debris(parent: Node, mesh: Mesh, material: Material, where: Transform3D, velocity: Vector3,
		spin: Vector3, life: float, sound: String) -> Node3D:
	var debris := Debris.new()
	debris.mesh = mesh
	if material:
		debris.material_override = material
	debris.velocity = velocity
	debris.spin = spin
	debris.life = life
	debris.bounce_sound = sound
	debris.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.get_tree().root.add_child(debris)
	debris.global_transform = where
	_casings.append(debris)
	while _casings.size() > MAX_CASINGS:
		var old: Node3D = _casings.pop_front()
		if is_instance_valid(old):
			old.queue_free()
	return debris
