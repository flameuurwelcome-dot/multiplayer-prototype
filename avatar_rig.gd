extends Node3D

const AvatarModel := preload("res://avatar_model.gd")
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
	var body := AvatarModel.instantiate(asset, height, turn)
	add_child(body)
	skeleton = body.find_child("Skeleton3D", true, false) as Skeleton3D
	if not skeleton:
		return false
	meshes = body.find_children("*", "MeshInstance3D", true, false)
	var bones: Dictionary = asset.bones
	var mapped := {}
	for name: String in bones:
		var incoming := driver.find_bone(name)
		if incoming >= 0:
			mapped[int(bones[name])] = incoming
	var order := mapped.keys()
	order.sort()
	for index: int in order:
		var source := int(mapped[index])
		_pairs.append([index, source, skeleton.get_bone_global_rest(index), driver.get_bone_global_rest(source).affine_inverse()])
	_pelvis = bones["DEF-spine"]
	arm_bones = PackedInt32Array([bones.get("DEF-forearm.R", -1), bones["DEF-hand.R"],
			bones.get("DEF-forearm.L", -1), bones["DEF-hand.L"]])
	_driver = driver
	_basis = skeleton.global_basis.orthonormalized().inverse() * driver.global_basis.orthonormalized()
	_translation = skeleton.global_basis.inverse() * driver.global_basis
	_built = true
	driver.skeleton_updated.connect(copy_pose)
	copy_pose()
	return true


func copy_pose() -> void:
	if not _built or not is_visible_in_tree():
		return
	var back := _basis.transposed()
	for pair in _pairs:
		var index: int = pair[0]
		var from := _driver.get_bone_global_pose(pair[1])
		var rest: Transform3D = pair[2]
		var undo: Transform3D = pair[3]
		var rotation := (from.basis * undo.basis).orthonormalized()
		var pose := skeleton.get_bone_global_pose(index)
		pose.basis = _basis * rotation * back * rest.basis
		if index == _pelvis:
			pose.origin = rest.origin + _translation * (from.origin - undo.affine_inverse().origin)
		skeleton.set_bone_global_pose(index, pose)


func world_grip(forward: Vector3) -> Vector3:
	copy_pose()
	return skeleton.to_global(skeleton.get_bone_global_pose(arm_bones[1]).origin) + forward * 0.065
