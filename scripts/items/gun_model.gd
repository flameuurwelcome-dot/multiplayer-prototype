extends Node3D

## One gun in someone's hands: the model from assets/guns plus its moving parts.
## player.gd places it every frame (in front of the camera in first person, in the
## right hand for everyone else) and calls fire(), play_reload(), load_shell() and
## pump(). This script moves the slide, bolt, pump, trigger and magazine, draws the
## muzzle flash and throws out spent cases.

const Effects := preload("res://scripts/props/prop_effects.gd")
const POUCH := Vector3(-0.14, -0.24, -0.035)
const LOAD_CURLS := [Vector3(0.68, 0.77, 0.48), Vector3(0.85, 0.95, 0.64),
	Vector3(0.9, 1.0, 0.62), Vector3(0.95, 0.95, 0.65), Vector3(0.65, 0.52, 0.24)]
const Guns := preload("res://scripts/items/guns.gd")
const Sfx := preload("res://scripts/audio/sfx.gd")
const Viewmodel := preload("res://scripts/items/viewmodel.gd")

var id := ""
var spec: Dictionary
var model: Node3D
var kick := 0.0 # 1 right after a shot, eases back to 0 (the holder adds it to the pose)
var carrier_velocity := Vector3.ZERO # so cases fly out relative to a moving shooter
var first_person := false
var locked_open := false # slide/bolt held back after the last round

var _parts := {}
var _rest := {}
var _markers := {}
var _cycle := 1.0 # 0 at the shot, 1 when the action has closed again
var _trigger := 0.0
var _flash: Node3D
var _flash_left := 0.0
var _light: OmniLight3D
var _reload_length := 0.0
var _reload_time := -1.0
var _reload_empty := false
var _mag_dropped := false
var _pump_time := -1000.0 # waiting below 0, working 0..pump_time, idle at -1000
var _pump_ejects := false
var _shell_time := -1.0
var _shell: MeshInstance3D
var _dot: MeshInstance3D
var _left_offset := Vector3.ZERO # left hand away from its usual spot (reloading)
var _left_loading := 0.0
var _right_working := 0.0 # the right hand is off the grip, working the bolt
var _racked := false # this reload has already worked the bolt
var _mag_bottom := Vector3.ZERO # bottom of the magazine at rest, in the gun's space
var _glow: MeshInstance3D
var _screen: MeshInstance3D


func setup(gun_id: String, data: Dictionary, scene: Node3D, material: Material) -> void:
	id = gun_id
	spec = data
	model = scene
	add_child(model)
	for mesh: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
		mesh.material_override = material
	for node: Node3D in model.find_children("*", "Node3D", true, false):
		if node.name in ["Muzzle", "Sight", "Eject", "Support", "Dot", "Screen"]:
			_markers[String(node.name)] = node
		elif node.name == "Glow" and node is MeshInstance3D:
			_glow = node
		elif node.name in ["Slide", "Bolt", "Pump", "Magazine", "Trigger"]:
			_parts[String(node.name)] = node
			_rest[String(node.name)] = node.transform
	if _parts.has("Magazine") and _parts.Magazine is MeshInstance3D:
		var box: AABB = (_parts.Magazine as MeshInstance3D).get_aabb()
		_mag_bottom = _rest.Magazine * Vector3(box.get_center().x, box.position.y, box.get_center().z)
	var lens := model.find_child("Lens", true, false) as MeshInstance3D
	if lens:
		var glass := StandardMaterial3D.new()
		glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		glass.albedo_color = Color(0.35, 0.6, 0.7, 0.12)
		glass.metallic = 0.4
		glass.roughness = 0.04
		glass.metallic_specular = 1.0
		lens.material_override = glass
	for pane: MeshInstance3D in model.find_children("Glass*", "MeshInstance3D", true, false):
		pane.material_override = _scope_glass()
	if _markers.has("Screen"):
		_screen = MeshInstance3D.new()
		var face := QuadMesh.new()
		face.size = Vector2(0.045, 0.035)
		_screen.mesh = face
		_screen.transform = Transform3D(Basis(Vector3.RIGHT, -0.4845), Vector3.ZERO)
		_screen.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_markers.Screen.add_child(_screen)
	if _glow:
		set_mode(gun_id)
	if _markers.has("Dot"):
		_dot = MeshInstance3D.new()
		var sphere := SphereMesh.new()
		sphere.radius = 0.0007
		sphere.height = 0.0014
		sphere.radial_segments = 8
		sphere.rings = 4
		_dot.mesh = sphere
		var red := StandardMaterial3D.new()
		red.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		red.albedo_color = Color(1.0, 0.08, 0.05)
		red.render_priority = 2
		_dot.material_override = red
		_dot.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_markers.Dot.add_child(_dot)
	_build_flash()


# The Multi-Tool changed mode: its lights take the new colour and the screen shows the menu.
func set_mode(mode: String) -> void:
	id = mode
	var modes: Dictionary = load("res://scripts/items/items.gd").MODES # loaded here: items.gd preloads guns.gd
	if not modes.has(mode):
		return
	var glow: Material = Guns.glow_material(modes[mode].color)
	var screen: Material = Guns.screen_material(mode)
	if _glow:
		_glow.material_override = Viewmodel.material(glow) if first_person else glow
	if _screen:
		_screen.material_override = Viewmodel.material(screen) if first_person else screen


static func _scope_glass() -> StandardMaterial3D:
	var glass := StandardMaterial3D.new()
	glass.albedo_color = Color(0.012, 0.018, 0.03)
	glass.roughness = 0.04
	glass.metallic_specular = 1.0
	return glass


# Palm contact in gun space. The rig supplies its own wrist and finger offsets.
func palm_frame(hand: int, support_slide := 0.0) -> Transform3D:
	var held: Array = spec.hands[hand]
	var point: Vector3 = held[0]
	var fingers := (held[1] as Vector3).normalized()
	var back := (held[2] as Vector3).slide(fingers).normalized()
	var palm := Basis(back, fingers, back.cross(fingers))
	if hand == 0 and _right_working > 0.001 and _parts.has("Bolt"):
		# Off the grip and onto the bolt knob, wherever the bolt is in its stroke.
		var reach := (Vector3(0.75, 0.6, 0.25)).normalized()
		var over := Vector3(-0.35, 0.3, -0.89).slide(reach).normalized()
		var knob: Vector3 = (_parts.Bolt as Node3D).transform * (spec.bolt_knob as Vector3)
		point = point.lerp(knob + reach * 0.014, _right_working)
		palm = palm.slerp(Basis(reach, over, reach.cross(over)), _right_working)
	if hand == 1:
		point += marker("Support") + _left_offset
		point.z += support_slide * (1.0 - _left_loading)
		if spec.action == "Pump" and _parts.has("Pump"):
			point += (_parts.Pump.position - _rest.Pump.origin) * (1.0 - _left_loading)
		var loading := Basis(Vector3.DOWN, Vector3.FORWARD, Vector3.RIGHT)
		if spec.action != "Pump":
			var forward := Vector3(0.14, 0.62, -0.77).normalized()
			var outer := Vector3(-1.0, -0.15, -0.15).slide(forward).normalized()
			loading = Basis(outer, forward, outer.cross(forward))
		palm = palm.slerp(loading, _left_loading)
	return Transform3D(palm, point)


# Where the thumb points, in gun space, or zero to leave it to the curls. Its length is how much it applies.
func thumb_aim(hand: int) -> Vector3:
	var held: Array = spec.hands[hand]
	if held.size() < 4:
		return Vector3.ZERO
	return (held[3] as Vector3).normalized() * (1.0 - _left_loading if hand == 1 else 1.0)


func curls(hand: int) -> Array:
	var held: Array = Guns.HAND_CURLS[spec.get("right_curl", "grip") if hand == 0 else spec.left_curl]
	if hand == 0 and _trigger > 0.0:
		var firing := held.duplicate()
		firing[0] = (held[0] as Vector3) + Vector3(0.1, 0.22, 0.12) * _trigger # squeeze the trigger
		return firing
	if hand == 1 and _left_loading > 0.0:
		var loading := held.duplicate()
		for i in loading.size():
			loading[i] = (held[i] as Vector3).lerp(LOAD_CURLS[i], _left_loading)
		return loading
	return held


func marker(name: String) -> Vector3:
	return (_markers[name] as Node3D).position if _markers.has(name) else Vector3.ZERO


func marker_global(name: String) -> Vector3:
	return (_markers[name] as Node3D).global_position if _markers.has(name) else global_position


func set_first_person(on: bool) -> void:
	first_person = on
	for mesh: MeshInstance3D in find_children("*", "MeshInstance3D", true, false):
		mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF if on else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	Viewmodel.apply(self, on)
	if _dot:
		_dot.visible = on


# A marker as it appears on screen: in first person the gun is drawn with its own field
# of view, so effects that live in the world start where the drawn gun is.
func effect_point(name: String) -> Vector3:
	var point := marker_global(name)
	var camera := get_viewport().get_camera_3d() if is_inside_tree() else null
	return Viewmodel.apparent(camera, point) if first_person and camera else point


func reloading() -> bool:
	return _reload_time >= 0.0 or _shell_time >= 0.0


# `spray` is one tick of a gun that fires several rounds per tick: it flashes every
# time but only now and then throws a case or a wisp of smoke.
func fire(empty_now: bool, spray := false) -> void:
	kick = 1.0
	_cycle = 0.0
	_trigger = 1.0
	locked_open = empty_now and not Guns.manual(spec)
	_flash_left = 0.045
	_flash.visible = true
	_flash.rotation.z = randf() * TAU
	_flash.scale = Vector3.ONE * randf_range(0.8, 1.25)
	_light.visible = true
	if Guns.manual(spec):
		_pump_time = -float(spec.pump_delay)
		_pump_ejects = true
	elif not spray or randf() < 0.3:
		_eject_case()
	if randf() < (0.06 if spray else 0.35 if spec.auto else 1.0):
		Guns.muzzle_smoke(self, effect_point("Muzzle") - global_basis.z * 0.03, float(spec.flash))


# Work the pump or bolt (after a shot, or to chamber a round after loading an empty gun).
func pump(eject := false) -> void:
	_pump_time = 0.0
	_pump_ejects = eject
	Sfx.play(self, spec.get("pump_sound", "shotgun_pump"), global_position, 0.8)


func play_reload(length: float, empty: bool) -> void:
	_reload_length = length
	_reload_time = 0.0
	_reload_empty = empty
	_mag_dropped = false
	_racked = false
	Sfx.play(self, spec.reload_sound, global_position, 0.8)


func cancel_reload() -> void:
	_reload_time = -1.0
	_shell_time = -1.0
	if _shell:
		_shell.visible = false
	if _parts.has("Magazine"):
		_parts.Magazine.visible = true
		_parts.Magazine.transform = _rest.Magazine


# Push one shell into the shotgun's loading port.
func load_shell() -> void:
	_shell_time = 0.0
	if not _shell:
		_shell = MeshInstance3D.new()
		_shell.mesh = Guns.casing_mesh("shotgun")[0]
		model.add_child(_shell)
		Viewmodel.apply(_shell, first_person)
	_shell.visible = true
	Sfx.play(self, "shotgun_shell", global_position, 0.7)


func _process(delta: float) -> void:
	kick = move_toward(kick, 0.0, delta * 7.0)
	_trigger = move_toward(_trigger, 0.0, delta * 9.0)
	if _flash_left > 0.0:
		_flash_left -= delta
		if _flash_left <= 0.0:
			_flash.visible = false
			_light.visible = false
		else:
			_light.light_energy = 6.0 * _flash_left / 0.045
	_cycle = minf(_cycle + delta / float(spec.cycle), 1.0)

	var travel := 0.0 # how far the slide/bolt/pump is back, 0..1
	var lift := 0.0 # a bolt handle turned up out of its notch, 0..1
	var working := false
	if Guns.manual(spec):
		if _pump_time > -100.0:
			var before := _pump_time
			_pump_time += delta
			if before < 0.0 and _pump_time >= 0.0:
				Sfx.play(self, spec.get("pump_sound", "shotgun_pump"), global_position, 0.8)
			working = _pump_time > -float(spec.pump_delay) * 0.85 and _pump_time < float(spec.pump_time) * 0.94
			if _pump_time >= 0.0:
				var t := clampf(_pump_time / float(spec.pump_time), 0.0, 1.0)
				if spec.has("bolt_lift"): # up, back, forward, down
					lift = smoothstep(0.0, 0.2, t) * (1.0 - smoothstep(0.8, 1.0, t))
					travel = smoothstep(0.18, 0.44, t) * (1.0 - smoothstep(0.52, 0.8, t))
				else:
					travel = sin(t * PI)
				if _pump_ejects and t >= 0.45:
					_pump_ejects = false
					_eject_case()
			if _pump_time > float(spec.pump_time):
				_pump_time = -1000.0
	else:
		# Fast back, slightly slower forward.
		travel = smoothstep(0.0, 0.35, _cycle) * (1.0 - smoothstep(0.35, 1.0, _cycle)) if _cycle < 1.0 else 0.0
		if locked_open and _cycle >= 0.35:
			travel = 1.0

	var left_goal := Vector3.ZERO
	var loading := 0.0
	var support := marker("Support") + (spec.hands[1][0] as Vector3)
	if _reload_time >= 0.0:
		_reload_time += delta
		var t := _reload_time / _reload_length
		var mag := _animate_magazine(t)
		left_goal = _reload_hand(t, mag) - support
		loading = smoothstep(0.0, 0.20, t) * (1.0 - smoothstep(0.75, 1.0, t))
		if Guns.manual(spec):
			if t >= float(spec.rack) and not _racked: # magazine is in: chamber a round
				_racked = true
				pump(false)
		elif t >= float(spec.rack) and t < float(spec.rack) + 0.16:
			locked_open = false
			var r := (t - float(spec.rack)) / 0.16
			travel = maxf(travel, sin(r * PI) if r < 0.5 else 1.0 - smoothstep(0.5, 1.0, r))
		if t >= 1.0:
			_reload_time = -1.0
			_parts.Magazine.transform = _rest.Magazine
			_parts.Magazine.visible = true
	if _shell_time >= 0.0:
		_shell_time += delta
		var t := _shell_time / float(spec.reload)
		var port := Vector3(0.0, -0.012, -0.17)
		var below := port + Vector3(-0.025, -0.055, 0.035)
		var spot := POUCH.lerp(below, smoothstep(0.0, 0.3, t)).lerp(port, smoothstep(0.3, 0.55, t)) + Vector3(0.0, 0.0, -0.06 * smoothstep(0.55, 0.85, t))
		_shell.transform = Transform3D(Basis(Vector3.RIGHT, PI / 2.0), spot)
		_shell.visible = t < 0.85
		var hand := spot + Vector3(-0.015, -0.023, 0.04)
		loading = smoothstep(0.0, 0.22, t) * (1.0 - smoothstep(0.82, 1.0, t))
		left_goal = (hand - support) * loading
		if t >= 1.0:
			_shell_time = -1.0
	if _reload_time >= 0.0 or _shell_time >= 0.0:
		_left_offset = left_goal
	else:
		_left_offset = _left_offset.lerp(Vector3.ZERO, 1.0 - exp(-10.0 * delta))
	_left_loading = lerpf(_left_loading, loading, 1.0 - exp(-28.0 * delta))
	_right_working = lerpf(_right_working, 1.0 if working and spec.has("bolt_knob") else 0.0, 1.0 - exp(-16.0 * delta))

	var action: String = spec.action
	if _parts.has(action):
		var part: Node3D = _parts[action]
		part.transform = _rest[action].translated_local(Vector3(0.0, 0.0, float(spec.travel) * travel))
		if lift > 0.0:
			part.transform = part.transform.rotated_local(Vector3.BACK, float(spec.bolt_lift) * lift)
	if _parts.has("Trigger"):
		_parts.Trigger.transform = _rest.Trigger.rotated_local(Vector3.RIGHT, -0.28 * _trigger)


# The old magazine slides out and falls, the left hand brings a new one up from the
# pouch and seats it. Returns how far the magazine is from its seat (gun space).
func _animate_magazine(t: float) -> Vector3:
	if not _parts.has("Magazine"):
		return Vector3.ZERO
	var mag: Node3D = _parts.Magazine
	var drop: Vector3 = (spec.mag_drop as Vector3).normalized()
	var mag_out: float = spec.mag_out
	var mag_in: float = spec.mag_in
	var carry := mag_in - 0.2
	var shift := Vector3.ZERO
	if t < mag_out:
		shift = drop * 0.03 * smoothstep(0.0, mag_out, t)
	elif t < carry:
		if not _mag_dropped:
			_mag_dropped = true
			_drop_magazine()
		shift = drop * 0.3
	elif t < mag_in:
		var near := drop * 0.035
		shift = (POUCH - _mag_bottom).lerp(near, smoothstep(carry, mag_in - 0.06, t)).lerp(Vector3.ZERO, smoothstep(mag_in - 0.06, mag_in, t))
	mag.visible = t < mag_out or t >= carry
	mag.transform = Transform3D(_rest.Magazine.basis, _rest.Magazine.origin + shift)
	return shift


# Where the left hand's palm is during a magazine reload (gun space).
func _reload_hand(t: float, mag_shift: Vector3) -> Vector3:
	var support := marker("Support") + (spec.hands[1][0] as Vector3)
	var mag_in: float = spec.mag_in
	var carry := mag_in - 0.2
	var holding := _mag_bottom + mag_shift + Vector3(0.0, -0.012, 0.0)
	if t < carry:
		var k := smoothstep(0.0, carry - 0.05, t)
		return support.lerp(POUCH, k) + Vector3(-0.04, 0.0, 0.0) * sin(k * PI)
	if t < mag_in + 0.05:
		return holding
	var done := support
	if _reload_empty and spec.has("rack_at"):
		var rack: float = spec.rack
		var at: Vector3 = spec.rack_at
		if t < rack + 0.14:
			return holding.lerp(at, smoothstep(mag_in + 0.05, rack - 0.02, t)) + Vector3(0.0, 0.0, float(spec.travel) * smoothstep(rack, rack + 0.07, t))
		return (at + Vector3(0.0, 0.0, float(spec.travel))).lerp(done, smoothstep(rack + 0.14, 1.0, t))
	return holding.lerp(done, smoothstep(mag_in + 0.05, minf(mag_in + 0.35, 1.0), t))


func _drop_magazine() -> void:
	var mag: MeshInstance3D = _parts.Magazine as MeshInstance3D
	if not mag or not is_inside_tree():
		return
	var velocity := carrier_velocity + global_basis * (spec.mag_drop as Vector3).normalized() * 1.2
	var where := mag.global_transform
	if first_person:
		var camera := get_viewport().get_camera_3d()
		if camera:
			where.origin = Viewmodel.apparent(camera, where.origin)
	Guns.throw_debris(self, mag.mesh, Guns.material_for(id), where, velocity,
			Vector3(randf_range(-3, 3), randf_range(-2, 2), randf_range(-3, 3)), 9.0, "casing_2")


func _eject_case() -> void:
	if not is_inside_tree():
		return
	var mesh: Mesh = Guns.casing_mesh(spec.casing)[0]
	var where := effect_point("Eject")
	var b := global_basis.orthonormalized()
	var velocity := carrier_velocity + b.x * randf_range(1.8, 2.6) + b.y * randf_range(1.0, 1.8) + b.z * randf_range(0.1, 0.6)
	var facing := Basis(b.x, b.z, -b.y) # case lies across the gun, like it sat in the chamber
	Guns.throw_debris(self, mesh, null, Transform3D(facing, where), velocity,
			Vector3(randf_range(-30, 30), randf_range(-8, 8), randf_range(-30, 30)), 5.0,
			"casing_%d" % randi_range(1, 3))


func _build_flash() -> void:
	_flash = Node3D.new()
	var size: float = spec.flash
	var material := Guns.flash_material()
	# A star facing forward plus two long cones along the barrel, so it reads from any side.
	for i in 3:
		var quad := MeshInstance3D.new()
		var mesh := QuadMesh.new()
		mesh.size = Vector2(size, size) if i == 0 else Vector2(size * 0.75, size * 2.2)
		quad.mesh = mesh
		quad.material_override = material
		quad.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		if i == 1:
			quad.transform = Transform3D(Basis(Vector3.RIGHT, -PI / 2.0), Vector3(0, 0, -size * 1.0))
		elif i == 2:
			quad.transform = Transform3D(Basis(Vector3.FORWARD, PI / 2.0) * Basis(Vector3.RIGHT, -PI / 2.0), Vector3(0, 0, -size * 1.0))
		_flash.add_child(quad)
	_flash.visible = false
	var muzzle: Node3D = _markers.get("Muzzle", self)
	muzzle.add_child(_flash)
	_light = OmniLight3D.new()
	_light.light_color = Color(1.0, 0.72, 0.42)
	_light.omni_range = 7.0
	_light.shadow_enabled = false
	_light.visible = false
	_light.position = Vector3(0, 0, -0.08)
	muzzle.add_child(_light)
