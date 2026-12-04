extends SceneTree

# Export the driver's actual bind pose or pack the baked tracks for that rig.
func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2:
		push_error("Expected rest or a baked motion JSON path, followed by an output path.")
		quit(1)
		return
	var mannequin := preload("res://assets/mannequin.glb").instantiate()
	var animator := mannequin.find_child("AnimationPlayer", true, false) as AnimationPlayer
	var skeleton := mannequin.find_child("Skeleton3D", true, false) as Skeleton3D
	if args[0] == "rest":
		var file := FileAccess.open(args[1], FileAccess.WRITE)
		assert(file)
		file.store_string(JSON.stringify(_rest_data(skeleton)))
		file.close()
		mannequin.free()
		quit()
		return
	var skeleton_path := String(animator.get_node(animator.root_node).get_path_to(skeleton))
	var baked: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(args[0]))
	var library := AnimationLibrary.new()
	var profiles: Dictionary = baked.profiles
	library.set_meta("profiles", profiles)
	for name: String in baked.clips:
		var clip: Dictionary = baked.clips[name]
		var animation := Animation.new()
		animation.resource_name = name
		animation.length = profiles[name].duration
		if profiles[name].distance > 0.0 or name in ["idle", "crouch_idle", "fly", "seated"]:
			animation.loop_mode = Animation.LOOP_LINEAR
		for bone: String in clip.rotations:
			assert(skeleton.find_bone(bone) >= 0)
			var track := animation.add_track(Animation.TYPE_ROTATION_3D)
			animation.track_set_path(track, NodePath(skeleton_path + ":" + bone))
			var frames: Array = clip.rotations[bone]
			for i in frames.size():
				var q: Array = frames[i]
				var time := animation.length * i / maxi(frames.size() - 1, 1)
				animation.rotation_track_insert_key(track, time, Quaternion(q[0], q[1], q[2], q[3]).normalized())
		var hips := animation.add_track(Animation.TYPE_POSITION_3D)
		animation.track_set_path(hips, NodePath(skeleton_path + ":DEF-hips"))
		var hip_frames: Array = clip.hips
		for i in hip_frames.size():
			var position: Array = hip_frames[i]
			var time := animation.length * i / maxi(hip_frames.size() - 1, 1)
			animation.position_track_insert_key(hips, time, Vector3(position[0], position[1], position[2]))
		library.add_animation(name, animation)
	mannequin.free()
	var error := ResourceSaver.save(library, args[1], ResourceSaver.FLAG_COMPRESS)
	print("AnimationLibrary with %d clips, tracks at %s" % [library.get_animation_list().size(), skeleton_path])
	quit(error)


func _rest_data(skeleton: Skeleton3D) -> Array[Dictionary]:
	var bones: Array[Dictionary] = []
	for i in skeleton.get_bone_count():
		var rest := skeleton.get_bone_rest(i)
		var q := rest.basis.get_rotation_quaternion()
		bones.append({"name": skeleton.get_bone_name(i), "parent": skeleton.get_bone_parent(i),
			"offset": [rest.origin.x, rest.origin.y, rest.origin.z], "rotation": [q.x, q.y, q.z, q.w]})
	return bones
