extends Node3D

const AvatarModel := preload("res://avatar_model.gd")
const ARM_CHAIN := ["DEF-upper_arm", "DEF-forearm", "DEF-hand", "DEF-f_middle.01"]
var skeleton: Skeleton3D
var meshes: Array[Node]
var arm_bones: PackedInt32Array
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
	for pair in _pairs:
		var index: int = pair[0]
		var from := _driver.get_bone_global_pose(pair[1])
		var rest: Transform3D = pair[2]
		var undo: Transform3D = pair[3]
		var rotation := (from.basis * undo.basis).orthonormalized()
		var pose := skeleton.get_bone_global_pose(index)
		pose.basis = _basis * rotation * rest.basis
		if index == _pelvis:
			pose.origin = rest.origin + _translation * (from.origin - undo.affine_inverse().origin)
		skeleton.set_bone_global_pose(index, pose)


func world_grip(forward: Vector3) -> Vector3:
	copy_pose()
	return skeleton.to_global(skeleton.get_bone_global_pose(arm_bones[1]).origin) + forward * 0.065
