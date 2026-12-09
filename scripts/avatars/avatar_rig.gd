extends Node3D

const AvatarModel := preload("res://scripts/avatars/avatar_model.gd")
const Stride := preload("res://scripts/player/player_stride.gd")
const ARM_CHAIN := ["DEF-upper_arm", "DEF-forearm", "DEF-hand", "DEF-f_middle.01"]
const GAIT_SAMPLES := 32
var skeleton: Skeleton3D
var meshes: Array[Node]
var arm_bones: PackedInt32Array
var stride: Stride
var _driver: Skeleton3D
var _pairs: Array
var _basis := Basis.IDENTITY
var _translation := Basis.IDENTITY
var _pelvis := -1
var _built := false


func fit(asset: Dictionary, height: float, turn: float, driver: Skeleton3D) -> bool:
	var body := AvatarModel.instantiate(asset, height)
	add_child(body)
	skeleton = body.find_child("Skeleton3D", true, false) as Skeleton3D
	if not skeleton:
		return false
	meshes = body.find_children("*", "MeshInstance3D", true, false)
	var bones: Dictionary = asset.bones
	_driver = driver
	_basis = skeleton.global_basis.orthonormalized().inverse() * driver.global_basis.orthonormalized()
	_translation = skeleton.global_basis.inverse() * driver.global_basis
	var alignment := _arm_alignment(bones)
	var back := _basis.transposed()
	var pairs := {}
	for name: String in bones:
		var incoming := driver.find_bone(name)
		if incoming >= 0:
			var index: int = bones[name]
			var rest := skeleton.get_bone_global_rest(index)
			rest.basis = back * alignment.get(name, Basis.IDENTITY) * rest.basis
			pairs[index] = [index, incoming, rest, driver.get_bone_global_rest(incoming).affine_inverse()]
	var order := pairs.keys()
	order.sort()
	for index: int in order:
		_pairs.append(pairs[index])
	_pelvis = bones["DEF-hips"]
	arm_bones = PackedInt32Array([bones.get("DEF-forearm.R", -1), bones["DEF-hand.R"],
			bones.get("DEF-forearm.L", -1), bones["DEF-hand.L"]])
	body.transform = Transform3D(Basis(Vector3.UP, turn), Vector3.ZERO) * body.transform
	_built = true
	driver.skeleton_updated.connect(copy_pose)
	copy_pose()
	return true


func _arm_alignment(bones: Dictionary) -> Dictionary:
	var alignment := {}
	for side in [".L", ".R"]:
		var correction := Basis.IDENTITY
		for i in ARM_CHAIN.size() - 1:
			var name: String = ARM_CHAIN[i] + side
			var tip: String = ARM_CHAIN[i + 1] + side
			var source := _driver.find_bone(name)
			var source_tip := _driver.find_bone(tip)
			if source >= 0 and source_tip >= 0 and bones.has(name) and bones.has(tip):
				var driver_aim := _driver.get_bone_global_rest(source_tip).origin - _driver.get_bone_global_rest(source).origin
				var avatar_aim := skeleton.get_bone_global_rest(bones[tip]).origin - skeleton.get_bone_global_rest(bones[name]).origin
				if not driver_aim.is_zero_approx() and not avatar_aim.is_zero_approx():
					# Remove the imported arm's rest angle before applying the animated bend.
					correction = Basis(Quaternion(avatar_aim.normalized(), _basis * driver_aim.normalized()))
			alignment[name] = correction
		for name: String in bones:
			if name.ends_with(side) and (name.begins_with("DEF-f_") or name.begins_with("DEF-thumb.")):
				alignment[name] = correction
	return alignment


func copy_pose() -> void:
	if not _built or not is_visible_in_tree():
		return
	_apply_pose(_driver, _pairs)


func _apply_pose(driver: Skeleton3D, pairs: Array) -> void:
	for pair in pairs:
		var index: int = pair[0]
		var from := driver.get_bone_global_pose(pair[1])
		var rest: Transform3D = pair[2]
		var undo: Transform3D = pair[3]
		var rotation := (from.basis * undo.basis).orthonormalized()
		var pose := skeleton.get_bone_global_pose(index)
		pose.basis = _basis * rotation * rest.basis
		if index == _pelvis:
			pose.origin = rest.origin + _translation * (from.origin - undo.affine_inverse().origin)
		skeleton.set_bone_global_pose(index, pose)


func measure_gaits(clips: AnimationLibrary, turn: float) -> Dictionary:
	var feet := {}
	for leg in stride._legs:
		for bone: int in [leg.z, leg.w]:
			while bone >= 0 and not feet.has(bone):
				feet[bone] = true
				bone = skeleton.get_bone_parent(bone)
	var pairs := _pairs.filter(func(pair: Array) -> bool: return feet.has(pair[0]))
	var sample := Skeleton3D.new()
	for bone in _driver.get_bone_count():
		sample.add_bone(_driver.get_bone_name(bone))
		sample.set_bone_parent(bone, _driver.get_bone_parent(bone))
		sample.set_bone_rest(bone, _driver.get_bone_rest(bone))
	add_child(sample)
	sample.reset_bone_poses()
	var sources := {}
	for pair in pairs:
		var bone: int = pair[1]
		while bone >= 0 and not sources.has(bone):
			sources[bone] = true
			bone = sample.get_bone_parent(bone)

	var profile: Dictionary = clips.get_meta("profiles").duplicate(true)
	var frame := stride.body_frame.global_transform.affine_inverse() * skeleton.global_transform
	frame = Transform3D(Basis(Vector3.UP, -turn), Vector3.ZERO) * frame
	for name: String in profile:
		var gait: Dictionary = profile[name]
		if gait.distance <= 0.0:
			continue
		var clip := clips.get_animation(name)
		var tracks: Array[Vector2i] = []
		for i in clip.get_track_count():
			var bone := sample.find_bone(clip.track_get_path(i).get_subname(0))
			if sources.has(bone):
				tracks.append(Vector2i(i, bone))

		var movement := Vector3.FORWARD
		if name.ends_with("_back"):
			movement = Vector3.BACK
		elif name.ends_with("_left"):
			movement = Vector3.LEFT
		elif name.ends_with("_right"):
			movement = Vector3.RIGHT
		var path: Array[PackedFloat32Array] = [PackedFloat32Array(), PackedFloat32Array()]
		for i in GAIT_SAMPLES:
			var time := clip.length * i / GAIT_SAMPLES
			for track in tracks:
				if clip.track_get_type(track.x) == Animation.TYPE_POSITION_3D:
					sample.set_bone_pose_position(track.y, clip.position_track_interpolate(track.x, time))
				else:
					sample.set_bone_pose_rotation(track.y, clip.rotation_track_interpolate(track.x, time))
			_apply_pose(sample, pairs)
			for foot in 2:
				path[foot].append(stride.foot_contact(foot, frame).dot(movement))

		# The model is in place. Its support foot moves opposite the body at the authored pace.
		var distance := 0.0
		for foot in 2:
			var start := roundi(gait.stance[foot] * GAIT_SAMPLES * 0.22)
			var end := roundi(gait.stance[foot] * GAIT_SAMPLES * 0.78)
			var offset := foot * (GAIT_SAMPLES >> 1)
			var first := path[foot][(offset + start) % GAIT_SAMPLES]
			var last := path[foot][(offset + end) % GAIT_SAMPLES]
			distance += (first - last) * GAIT_SAMPLES / maxi(end - start, 1)
		distance *= 0.5
		if is_finite(distance) and distance > 0.12:
			gait.distance = distance

	sample.free()
	skeleton.reset_bone_poses()
	copy_pose()
	return profile


func world_grip(forward: Vector3) -> Vector3:
	copy_pose()
	return skeleton.to_global(skeleton.get_bone_global_pose(arm_bones[1]).origin) + forward * 0.065
