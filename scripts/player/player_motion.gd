extends Node

const CLIPS := preload("res://assets/player_motion.res")
const STATIC_POSES := {
	&"pose_relaxed": "Relaxed",
	&"pose_folded": "Arms crossed",
	&"pose_hips": "Hands on hips",
	&"pose_pockets": "Hands in pockets",
	&"pose_at_ease": "At ease",
	&"pose_sitting": "Chair sit",
	&"pose_raised_hand": "Arm extended",
	&"pose_celebrate": "Celebration",
	&"pose_reach": "Reach",
	&"pose_guard": "Guard",
	&"pose_punch": "Punch",
	&"pose_crouch": "Crouch",
	&"pose_dance": "Dance step",
}
enum State { GROUND, TAKEOFF, AIR, LAND, FLY, SEATED, STRIKE }
const STATES := [&"ground", &"takeoff", &"air", &"land", &"fly", &"seated", &"strike"]
const DIRECTIONS := ["forward", "right", "back", "left"]
const POINTS := [Vector2.DOWN, Vector2.RIGHT, Vector2.UP, Vector2.LEFT]
const WALK_FORWARD_SPEED := 2.70
const WALK_BACK_SPEED := 1.65
const WALK_SIDE_SPEED := 1.80
const SETTLE_SPEED := 0.72
const SETTLE_TIME := 0.26

var phase := 0.0
var moving := 0.0
var contacts := Vector2.ZERO
var planted := Vector2i.ZERO
var stride_offset := Vector2.ZERO
var direction := Vector2.DOWN
var grounded := false
var forward_walk := 0.0
var steps := 0
var lean := Vector2.ZERO
var landing_drop := 0.0
var settling := false
var static_pose: StringName = &""
var chair := {}
var holding_weapon := false
var armed_sprint := 0.0

var _tree: AnimationTree
var _graph: AnimationNodeBlendTree
var _inputs := STATES + STATIC_POSES.keys()
var _profiles := {}
var _state := -1
var _velocity := Vector2.ZERO
var _crouch := 0.0
var _jog := 0.0
var _sprint := 0.0
var _armed_upper := 0.0
var _remote_phase := -1.0
var _settle_time := 0.0
var _settle_step := 0.0
var _settle_weight := 0.0
var _landing_in_stride := false
var _previous_state := -1
var _air_time := 0.0
var _landing_age := 1.0
var _landing_depth := 0.0


func setup(player: AnimationPlayer) -> void:
	_profiles = CLIPS.get_meta("profiles")
	player.stop()
	player.add_animation_library(&"motion", CLIPS)
	_graph = AnimationNodeBlendTree.new()
	_directional("walk")
	_directional("jog")
	_directional("crouch")
	_clip("sprint")
	_blend("speed", "walk", "jog")
	_blend("max_speed", "speed", "sprint")
	_graph.add_node(&"stride", AnimationNodeTimeSeek.new())
	_graph.connect_node(&"stride", 0, &"max_speed")
	_graph.add_node(&"crouch_stride", AnimationNodeTimeSeek.new())
	_graph.connect_node(&"crouch_stride", 0, &"crouch")

	_clip("idle")
	_clip("crouch_idle")
	_blend("standing", "idle", "stride")
	_blend("crouched", "crouch_idle", "crouch_stride")
	_blend("ground_gait", "standing", "crouched")
	var armed_idle := AnimationNodeAnimation.new()
	armed_idle.animation = &"motion/idle"
	_graph.add_node(&"armed_idle", armed_idle)
	_blend("ground", "ground_gait", "armed_idle")
	var upper := _graph.get_node(&"ground") as AnimationNodeBlend2
	upper.filter_enabled = true
	var idle := CLIPS.get_animation(&"idle")
	for track in idle.get_track_count():
		var path := idle.track_get_path(track)
		if path.get_subname_count() == 0:
			continue
		var bone := String(path.get_subname(0)).get_slice(".", 0)
		if bone in ["DEF-spine", "DEF-neck", "DEF-head", "DEF-shoulder", "DEF-upper_arm", "DEF-forearm", "DEF-hand"]:
			upper.set_filter_path(path, true)

	var transition := AnimationNodeTransition.new()
	transition.input_count = _inputs.size()
	transition.xfade_time = 0.15
	var blend_curve := Curve.new()
	blend_curve.add_point(Vector2.ZERO)
	blend_curve.add_point(Vector2.ONE)
	transition.xfade_curve = blend_curve
	for i in _inputs.size():
		transition.set("input_%d/name" % i, _inputs[i])
		transition.set_input_reset(i, i != State.GROUND)
		if i != State.GROUND:
			_clip(_inputs[i])
	_graph.add_node(&"state", transition)
	for i in _inputs.size():
		_graph.connect_node(&"state", i, _inputs[i])
	_graph.connect_node(&"output", 0, &"state")

	_tree = AnimationTree.new()
	_tree.tree_root = _graph
	_tree.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	add_child(_tree)
	_tree.anim_player = _tree.get_path_to(player)
	_tree.active = true
	update(State.GROUND, Vector2.ZERO, false, 0.0)


func _directional(gait: StringName) -> void:
	var space := AnimationNodeBlendSpace2D.new()
	space.set_use_sync(true)
	for i in DIRECTIONS.size():
		var animation := AnimationNodeAnimation.new()
		animation.animation = "motion/%s_%s" % [gait, DIRECTIONS[i]]
		space.add_blend_point(animation, POINTS[i], -1, DIRECTIONS[i])
	_graph.add_node(gait, space)


func _clip(name: StringName) -> void:
	var animation := AnimationNodeAnimation.new()
	animation.animation = "motion/" + String(name)
	_graph.add_node(name, animation)


func _blend(name: StringName, a: StringName, b: StringName) -> void:
	var blend := AnimationNodeBlend2.new()
	blend.set_use_sync(true)
	_graph.add_node(name, blend)
	_graph.connect_node(name, 0, a)
	_graph.connect_node(name, 1, b)


func sync_phase(value: float) -> void:
	if is_finite(value):
		_remote_phase = fposmod(value, 1.0)


func set_model_profiles(profile: Dictionary) -> void:
	_profiles = profile if not profile.is_empty() else CLIPS.get_meta("profiles")


func reset() -> void:
	phase = 0.0
	moving = 0.0
	_velocity = Vector2.ZERO
	stride_offset = Vector2.ZERO
	_jog = 0.0
	_sprint = 0.0
	_armed_upper = 0.0
	armed_sprint = 0.0
	_remote_phase = -1.0
	_settle_time = 0.0
	settling = false
	lean = Vector2.ZERO
	_air_time = 0.0
	_landing_age = 1.0
	_landing_depth = 0.0
	landing_drop = 0.0
	_landing_in_stride = false
	_previous_state = -1
	_state = -1
	static_pose = &""
	steps = 0


static func walk_speed(travel: Vector2) -> float:
	var straight := WALK_FORWARD_SPEED if travel.y >= 0.0 else WALK_BACK_SPEED
	var lateral := absf(travel.x) / maxf(absf(travel.x) + absf(travel.y), 0.001)
	return lerpf(straight, WALK_SIDE_SPEED, lateral)


func update(state: int, travel: Vector2, low: bool, delta: float, seat := {}) -> void:
	if not _tree:
		return
	chair = seat
	var previous_velocity := _velocity
	_velocity = _velocity.lerp(travel, 1.0 - exp(-18.0 * delta))
	var speed := _velocity.length()
	var settling_advance := _update_grounding(state, previous_velocity, delta)
	var previous := phase
	_crouch = move_toward(_crouch, float(low), delta * 6.5)
	if speed > 0.1:
		direction = _velocity / (absf(_velocity.x) + absf(_velocity.y))
	# A full walking input stays in the walk cycle. Blend up with actual momentum.
	var walk_pace := walk_speed(direction)
	var jog := smoothstep(walk_pace + 0.12, lerpf(3.65, 4.25, maxf(direction.y, 0.0)), speed)
	var sprint := smoothstep(4.3, 7.7, speed) * smoothstep(0.26, 0.79, direction.y)
	_jog = move_toward(_jog, jog, delta * 6.0)
	_sprint = move_toward(_sprint, sprint, delta * 5.0)
	var gait := _profile("walk").lerp(_profile("jog"), _jog)
	var fast: Dictionary = _profiles["sprint"]
	gait = gait.lerp(Vector3(fast.distance, fast.stance[0], fast.stance[1]), _sprint)
	gait = gait.lerp(_profile("crouch"), _crouch)
	forward_walk = maxf(direction.y, 0.0) * (1.0 - _jog) * (1.0 - _crouch) if grounded else 0.0
	# Use the extra travel per cycle to lengthen each step at the walking cadence.
	var standing_cadence := lerpf(1.6, 2.6, _jog) - 0.3 * forward_walk
	var cadence := minf(speed / gait.x, lerpf(standing_cadence, 2.1, _crouch))
	if grounded and (settling or moving > 0.02):
		var stride_advance := settling_advance if settling else delta * cadence
		phase = fposmod(phase + stride_advance, 1.0)
	var advance := fposmod(phase - previous, 1.0)
	if _remote_phase >= 0.0:
		phase = fposmod(phase + wrapf(_remote_phase - phase, -0.5, 0.5) * (1.0 - exp(-9.0 * delta)), 1.0)
		_remote_phase = -1.0
	steps = 0
	var extra_stride := maxf(0.0, speed / maxf(cadence, 0.01) - gait.x)
	var warp_limit := lerpf(0.17, 0.30, forward_walk)
	for foot in 2:
		var since := fposmod(phase - float(foot) * 0.5, 1.0)
		var stance: float = gait[foot + 1]
		planted[foot] = int(grounded and since < stance)
		var engage := minf(0.055, stance * 0.25)
		var release := minf(0.11, stance * 0.34)
		var support := smoothstep(0.0, engage, since) * (1.0 - smoothstep(stance - release, stance, since))
		contacts[foot] = lerpf(1.0, support, moving) if grounded else 0.0
		var reach := 0.5 - since / stance if since < stance else smoothstep(stance, 1.0, since) - 0.5
		stride_offset[foot] = clampf(reach * extra_stride * stance, -warp_limit, warp_limit) * moving
		var hit := fposmod(float(foot) * 0.5 - previous, 1.0)
		if state == State.GROUND and moving > 0.6 and hit > 0.0 and hit <= advance:
			steps |= 1 << foot

	_tree.set("parameters/walk/blend_position", direction)
	_tree.set("parameters/jog/blend_position", direction)
	_tree.set("parameters/crouch/blend_position", direction)
	_tree.set("parameters/speed/blend_amount", _jog)
	_tree.set("parameters/max_speed/blend_amount", _sprint)
	_tree.set("parameters/stride/seek_request", phase)
	_tree.set("parameters/crouch_stride/seek_request", phase)
	_tree.set("parameters/standing/blend_amount", moving)
	_tree.set("parameters/crouched/blend_amount", moving)
	_armed_upper = move_toward(_armed_upper, float(holding_weapon), delta * 8.0)
	armed_sprint = _armed_upper * _sprint * (1.0 - _crouch) if grounded else 0.0
	_tree.set("parameters/ground_gait/blend_amount", _crouch)
	_tree.set("parameters/ground/blend_amount", _armed_upper)
	var locomotion := State.GROUND if state == State.LAND and _landing_in_stride else state
	var pose := _inputs.find(static_pose) if static_pose != &"" else locomotion
	if not chair.is_empty():
		pose = _inputs.find(&"pose_sitting")
	if pose != _state:
		_state = pose
		_tree.set("parameters/state/transition_request", _inputs[pose])
	_tree.advance(delta)


func _update_grounding(state: int, previous_velocity: Vector2, delta: float) -> float:
	grounded = state == State.GROUND or state == State.LAND
	var speed := _velocity.length()
	var previous_speed := previous_velocity.length()
	var acceleration := (_velocity - previous_velocity) / maxf(delta, 0.001)
	var lean_target := (acceleration / 38.0).limit_length() * 0.095 if grounded else Vector2.ZERO
	lean = lean.lerp(lean_target, 1.0 - exp(-13.0 * delta))

	if state == State.TAKEOFF or state == State.AIR:
		_air_time += delta
	elif not grounded:
		_air_time = 0.0
	if grounded and _air_time > 0.0:
		_landing_in_stride = speed > 1.1
		_landing_age = 0.0
		_landing_depth = minf(0.055, 0.025 + _air_time * 0.042) if _landing_in_stride else 0.0
		_air_time = 0.0
	if state == State.LAND and _previous_state != State.LAND:
		_landing_in_stride = speed > 1.1
	_previous_state = state
	_landing_age += delta
	var impact := smoothstep(0.0, 0.045, _landing_age) * (1.0 - smoothstep(0.045, 0.22, _landing_age))
	landing_drop = _landing_depth * impact if grounded else 0.0

	var advance := 0.0
	if not grounded or speed >= SETTLE_SPEED:
		_settle_time = 0.0
	elif previous_speed >= SETTLE_SPEED and moving > 0.12:
		# Finish the swinging leg before the gait fades to the idle stance.
		var since_plant := fposmod(phase, 0.5)
		_settle_step = (0.545 - since_plant) if since_plant > 0.11 else maxf(0.0, 0.045 - since_plant)
		_settle_weight = moving
		_settle_time = SETTLE_TIME

	settling = _settle_time > 0.0
	if settling:
		var before := 1.0 - _settle_time / SETTLE_TIME
		_settle_time = maxf(0.0, _settle_time - delta)
		var after := 1.0 - _settle_time / SETTLE_TIME
		advance = _settle_step * (smoothstep(0.0, 1.0, after) - smoothstep(0.0, 1.0, before))
		moving = _settle_weight * (1.0 - smoothstep(0.08, 1.0, after))
	else:
		var weight := smoothstep(0.14, 1.40, speed)
		moving = lerpf(moving, weight, 1.0 - exp(-15.0 * delta))
	return advance


func _profile(gait: String) -> Vector3:
	var x: Dictionary = _profiles[gait + ("_right" if direction.x > 0.0 else "_left")]
	var y: Dictionary = _profiles[gait + ("_forward" if direction.y > 0.0 else "_back")]
	var horizontal := Vector3(x.distance, x.stance[0], x.stance[1])
	var vertical := Vector3(y.distance, y.stance[0], y.stance[1])
	return vertical.lerp(horizontal, absf(direction.x))
