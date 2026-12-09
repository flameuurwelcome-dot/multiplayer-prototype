extends TwoBoneIK3D

const Limits := preload("res://scripts/player/player_joint_limits.gd")
const MIN_ELBOW_FLEXION := deg_to_rad(18.0)
const MAX_ELBOW_FLEXION := deg_to_rad(145.0)

var hand: BoneAttachment3D
var active_aim := Basis.IDENTITY
var facing := Basis.IDENTITY
var _aim_targets: Array[Node3D] = []
var _reach_ranges: Array[Vector2] = []


func _ready() -> void:
	var skeleton := get_skeleton()
	setting_count = 2
	for i in setting_count:
		var suffix := ".R" if i == 0 else ".L"
		set_root_bone_name(i, "DEF-upper_arm" + suffix)
		set_middle_bone_name(i, "DEF-forearm" + suffix)
		set_end_bone_name(i, "DEF-hand" + suffix)
		var shoulder := skeleton.to_global(skeleton.get_bone_global_rest(get_root_bone(i)).origin)
		var elbow := skeleton.to_global(skeleton.get_bone_global_rest(get_middle_bone(i)).origin)
		var wrist := skeleton.to_global(skeleton.get_bone_global_rest(get_end_bone(i)).origin)
		var upper := shoulder.distance_to(elbow)
		var lower := elbow.distance_to(wrist)
		_reach_ranges.append(Vector2(Limits.hinge_reach(upper, lower, MAX_ELBOW_FLEXION),
			Limits.hinge_reach(upper, lower, MIN_ELBOW_FLEXION)))

		var target := Node3D.new()
		var pole := Node3D.new()
		skeleton.add_child.call_deferred(target)
		skeleton.add_child.call_deferred(pole)
		_aim_targets.append(target)
		_aim_targets.append(pole)
		_connect_targets.call_deferred(i, target, pole)

	hand = BoneAttachment3D.new()
	hand.bone_name = "DEF-hand.R"
	skeleton.add_child.call_deferred(hand)
	influence = 0.0


func _connect_targets(index: int, target: Node3D, pole: Node3D) -> void:
	set_target_node(index, get_path_to(target))
	set_pole_node(index, get_path_to(pole))


func update_pose(aim: Basis, holding: bool, delta: float) -> void:
	var forward_in_body := facing.transposed() * -aim.z
	var yaw := clampf(atan2(-forward_in_body.x, -forward_in_body.z), -1.66, 1.66)
	var pitch := clampf(asin(clampf(forward_in_body.y, -1.0, 1.0)), -1.20, 1.27)
	var reach_aim := facing * Basis.from_euler(Vector3(pitch, yaw, 0.0))
	active_aim = reach_aim if influence <= 0.0 else active_aim.slerp(reach_aim, 1.0 - exp(-20.0 * delta))
	influence = move_toward(influence, 1.0 if holding else 0.0, delta * 9.0)
	if influence <= 0.0:
		return

	var skeleton := get_skeleton()
	var level_aim := 1.0 - smoothstep(0.35, 0.92, absf(active_aim.z.y))
	var right := active_aim.x.slide(Vector3.UP).normalized()
	var forward := Vector3.UP.cross(right).normalized()
	for i in setting_count:
		var side := 1.0 if i == 0 else -1.0
		var shoulder := skeleton.to_global(skeleton.get_bone_global_pose(get_root_bone(i)).origin)
		var hand_offset := Vector3(side * (0.03 + 0.07 * level_aim), -0.10 if i == 0 else -0.16 - 0.05 * level_aim, -0.49 if i == 0 else -0.40)
		var reach_range := _reach_ranges[i]
		var length := clampf(hand_offset.length(), reach_range.x, reach_range.y)
		_aim_targets[i * 2].global_position = shoulder + active_aim * (hand_offset.normalized() * length)
		# Keep the elbow bend below and outside the shoulder even at steep look angles.
		_aim_targets[i * 2 + 1].global_position = shoulder + right * side * 0.38 + forward * 0.12 - Vector3.UP * 0.46


# Reuse the mannequin's skinned arm triangles so first-person hands match the world model.
func build_view_arms(sources: Array, camera: Camera3D, rig: Skeleton3D = null,
		joints := PackedInt32Array()) -> Skeleton3D:
	var skeleton := get_skeleton() if rig == null else rig
	var view_skeleton := Skeleton3D.new()
	camera.add_child(view_skeleton)
	for bone in skeleton.get_bone_count():
		view_skeleton.add_bone(skeleton.get_bone_name(bone))
	for bone in skeleton.get_bone_count():
		view_skeleton.set_bone_parent(bone, skeleton.get_bone_parent(bone))
		view_skeleton.set_bone_rest(bone, skeleton.get_bone_rest(bone))
	view_skeleton.reset_bone_poses()
	view_skeleton.hide()

	var elbows := [skeleton.find_bone("DEF-forearm.R"), skeleton.find_bone("DEF-forearm.L")] if joints.is_empty() else [joints[0], joints[2]]
	var hands := [get_end_bone(0), get_end_bone(1)] if joints.is_empty() else [joints[1], joints[3]]
	if -1 in elbows or -1 in hands:
		return view_skeleton
	# Start at the shoulders, so the whole arm shows when the gun puts an elbow on screen.
	var starts := []
	for i in elbows.size():
		var upper := skeleton.get_bone_parent(elbows[i])
		starts.append(upper if upper >= 0 else elbows[i])
	var start_positions := PackedVector3Array()
	var arm_directions := PackedVector3Array()
	for i in elbows.size():
		var start := skeleton.get_bone_global_rest(starts[i]).origin
		var toward: int = elbows[i] if starts[i] != elbows[i] else hands[i]
		start_positions.append(start)
		arm_directions.append((skeleton.get_bone_global_rest(toward).origin - start).normalized())
	for source: MeshInstance3D in sources:
		if not source.mesh or not source.skin:
			continue
		var source_to_skeleton := skeleton.global_transform.affine_inverse() * source.global_transform
		var arm_binds := PackedByteArray()
		arm_binds.resize(source.skin.get_bind_count())
		for bind_index in arm_binds.size():
			var bone := source.skin.get_bind_bone(bind_index)
			if bone < 0:
				bone = skeleton.find_bone(source.skin.get_bind_name(bind_index))
			while bone >= 0:
				var side := starts.find(bone)
				if side != -1:
					arm_binds[bind_index] = side + 1
					break
				bone = skeleton.get_bone_parent(bone)

		var arms := ArrayMesh.new()
		var materials: Array[Material] = []
		for surface in source.mesh.get_surface_count():
			var arrays := source.mesh.surface_get_arrays(surface)
			var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
			var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
			var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
			if indices.is_empty() or bones.is_empty():
				continue
			var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var influences := bones.size() / vertices.size()
			var material := source.get_active_material(surface)
			var base := material as BaseMaterial3D
			var source_colors: Variant = arrays[Mesh.ARRAY_COLOR]
			var use_colors: bool = base != null and base.vertex_color_use_as_albedo and source_colors != null
			var arm_vertices := PackedByteArray()
			arm_vertices.resize(vertices.size())
			var colors := PackedColorArray()
			colors.resize(vertices.size())
			for vertex in vertices.size():
				var weight := Vector2.ZERO
				for i in influences:
					var offset := vertex * influences + i
					var side := arm_binds[bones[offset]]
					if side > 0:
						weight[side - 1] += weights[offset]
				arm_vertices[vertex] = int(weight.x + weight.y > 0.5)
				var side := 0 if weight.x > weight.y else 1
				var arm_position := source_to_skeleton * vertices[vertex] - start_positions[side]
				var fade := smoothstep(0.015, 0.12, arm_position.dot(arm_directions[side]))
				var color: Color = source_colors[vertex] if use_colors else Color.WHITE
				color.a *= fade
				colors[vertex] = color
			var triangles := PackedInt32Array()
			for i in range(0, indices.size(), 3):
				if arm_vertices[indices[i]] + arm_vertices[indices[i + 1]] + arm_vertices[indices[i + 2]] == 3:
					triangles.append(indices[i])
					triangles.append(indices[i + 1])
					triangles.append(indices[i + 2])
			if triangles.is_empty():
				continue
			arrays[Mesh.ARRAY_INDEX] = triangles
			arrays[Mesh.ARRAY_COLOR] = colors
			var flags := Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS if influences == 8 else 0
			arms.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, flags)
			var view_material := base.duplicate() as BaseMaterial3D if base else StandardMaterial3D.new()
			view_material.set_meta(&"from", material)
			view_material.vertex_color_use_as_albedo = true
			view_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_DEPTH_PRE_PASS
			materials.append(view_material)

		if arms.get_surface_count() > 0:
			var view := MeshInstance3D.new()
			view.mesh = arms
			view.skin = source.skin
			view.transform = source_to_skeleton
			view.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			view_skeleton.add_child(view)
			view.skeleton = view.get_path_to(view_skeleton)
			for surface in materials.size():
				view.set_surface_override_material(surface, materials[surface])
	return view_skeleton
