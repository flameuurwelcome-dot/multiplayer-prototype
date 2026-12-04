extends RefCounted

# GLB is shared as data. Import paths never resolve against anyone else's files.
const MAX_BYTES := 32 * 1024 * 1024
const MAX_PIXELS := 20 * 1024 * 1024
const DEFAULT_HEIGHT := 1.8
const FILE_ERROR := "Choose a self-contained GLB smaller than 32 MiB."
const RIG_ERROR := "This model needs a humanoid skeleton with a pelvis, head, hands and feet."

const VALVE_BONES := {
	"Pelvis": "DEF-spine", "Spine": "DEF-spine.001", "Spine1": "DEF-spine.002",
	"Spine2": "DEF-spine.003", "Spine4": "DEF-spine.003", "Neck1": "DEF-spine.004", "Head1": "DEF-head",
}
const VALVE_LIMBS := {
	"Clavicle": "shoulder", "UpperArm": "upper_arm", "Forearm": "forearm", "Hand": "hand",
	"Thigh": "thigh", "Calf": "shin", "Foot": "foot", "Toe0": "toe",
}
const HUMANOID_BONES := {
	"Hips": "DEF-spine", "Spine": "DEF-spine.001", "Chest": "DEF-spine.002", "UpperChest": "DEF-spine.003",
	"Neck": "DEF-spine.004", "Head": "DEF-head",
}
const HUMANOID_LIMBS := {
	"Shoulder": "shoulder", "UpperArm": "upper_arm", "LowerArm": "forearm", "Hand": "hand",
	"UpperLeg": "thigh", "LowerLeg": "shin", "Foot": "foot", "Toes": "toe",
}
const FINGER_NAMES := ["thumb", "index", "middle", "ring", "pinky"]


static func parse(data: PackedByteArray) -> Dictionary:
	if data.size() > MAX_BYTES or data.size() < 28:
		return {"error": FILE_ERROR}
	var checked := _embedded_json(data)
	if not checked:
		return {"error": "Add the model and its embedded textures as a single GLB."}
	var state := GLTFState.new()
	state.set_handle_binary_image(GLTFState.HANDLE_BINARY_IMAGE_MODE_EMBED_AS_UNCOMPRESSED)
	state.set_create_animations(false)
	var document := GLTFDocument.new()
	if document.append_from_buffer(data, "", state) != OK:
		return {"error": "The GLB could not be read."}
	var visual := document.generate_scene(state) as Node3D
	if not visual:
		return {"error": "The GLB contains no model."}
	var rigs := visual.find_children("*", "Skeleton3D", true, false)
	var meshes := visual.find_children("*", "MeshInstance3D", true, false)
	if rigs.size() != 1 or meshes.is_empty():
		visual.free()
		return {"error": RIG_ERROR}
	var rig := rigs[0] as Skeleton3D
	var mapped := {}
	for index in rig.get_bone_count():
		var bone_name := driver_bone(rig.get_bone_name(index))
		if not bone_name.is_empty():
			mapped[bone_name] = index
	for required in ["DEF-spine", "DEF-head", "DEF-upper_arm.L", "DEF-upper_arm.R", "DEF-hand.L", "DEF-hand.R",
			"DEF-thigh.L", "DEF-thigh.R", "DEF-foot.L", "DEF-foot.R"]:
		if not mapped.has(required):
			visual.free()
			return {"error": RIG_ERROR}
	var bounds := AABB()
	var skinned := false
	for mesh: MeshInstance3D in meshes:
		var world := _scene_transform(mesh)
		var box := world * mesh.get_aabb()
		bounds = bounds.merge(box) if bounds.has_volume() else box
		skinned = skinned or (mesh.skin != null and mesh.mesh != null)
	if not skinned or not bounds.is_finite() or bounds.size.y < 0.01 or bounds.size.length() / bounds.size.y > 8.0:
		visual.free()
		return {"error": "The model has no usable skinned mesh or its bounds are invalid."}
	var rig_frame := _scene_transform(rig)
	var right := rig_frame * rig.get_bone_global_rest(mapped["DEF-thigh.R"]).origin
	var left := rig_frame * rig.get_bone_global_rest(mapped["DEF-thigh.L"]).origin
	var axis := right - left
	if Vector2(axis.x, axis.z).length_squared() < 0.00001:
		visual.free()
		return {"error": RIG_ERROR}
	var copy := PackedScene.new()
	if copy.pack(visual) != OK:
		visual.free()
		return {"error": "The model could not be prepared for the game."}
	visual.free()
	return {"scene": copy, "bounds": bounds, "yaw": atan2(axis.z, axis.x), "bones": mapped}


static func instantiate(asset: Dictionary, height: float, turn: float = 0.0) -> Node3D:
	var mount := Node3D.new()
	var visual: Node3D = asset.scene.instantiate()
	var bounds: AABB = asset.bounds
	var scale_factor := height / bounds.size.y
	var yaw := Basis(Vector3.UP, asset.yaw + turn)
	var center := bounds.get_center()
	center.y = bounds.position.y
	mount.transform.basis = yaw.scaled(Vector3.ONE * scale_factor)
	mount.position = -(mount.transform.basis * center)
	mount.add_child(visual)
	return mount


static func driver_bone(bone: String) -> String:
	if bone.begins_with("DEF-"):
		return bone
	var name := bone.replace("ValveBiped_", "ValveBiped.").trim_prefix("ValveBiped.").trim_prefix("Bip01_")
	if bone.begins_with("ValveBiped") or bone.begins_with("Bip01_"):
		if VALVE_BONES.has(name):
			return VALVE_BONES[name]
		if name.begins_with("L_") or name.begins_with("R_"):
			var side := name.left(1)
			var limb := name.substr(2)
			if VALVE_LIMBS.has(limb):
				return "DEF-%s.%s" % [VALVE_LIMBS[limb], side]
			if limb.begins_with("Finger"):
				var digits := limb.trim_prefix("Finger")
				if digits.length() in [1, 2] and digits.is_valid_int():
					var finger := int(digits.left(1))
					var joint := 1 if digits.length() == 1 else int(digits.right(1)) + 1
					if finger < FINGER_NAMES.size() and joint <= 3:
						return "DEF-%s.%02d.%s" % [FINGER_NAMES[finger] if finger == 0 else "f_" + FINGER_NAMES[finger], joint, side]
	name = bone.trim_prefix("mixamorig:").trim_prefix("mixamorig_")
	if HUMANOID_BONES.has(name):
		return HUMANOID_BONES[name]
	for side in ["Left", "Right"]:
		if name.begins_with(side):
			var limb := name.trim_prefix(side)
			if HUMANOID_LIMBS.has(limb):
				return "DEF-%s.%s" % [HUMANOID_LIMBS[limb], side.left(1)]
	return ""


static func _scene_transform(node: Node3D) -> Transform3D:
	var world := node.transform
	var parent := node.get_parent() as Node3D
	while parent:
		world = parent.transform * world
		parent = parent.get_parent() as Node3D
	return world


static func _embedded_json(data: PackedByteArray) -> bool:
	if data.decode_u32(0) != 0x46546c67 or data.decode_u32(4) != 2 or data.decode_u32(8) != data.size():
		return false
	var json_bytes := data.decode_u32(12)
	if json_bytes < 2 or json_bytes > mini(data.size() - 28, 2 * 1024 * 1024) or data.decode_u32(16) != 0x4e4f534a:
		return false
	var document = JSON.parse_string(data.slice(20, 20 + json_bytes).get_string_from_utf8())
	var binary := 20 + json_bytes
	if not document is Dictionary or data.decode_u32(binary + 4) != 0x004e4942:
		return false
	var binary_size := data.decode_u32(binary)
	binary += 8
	if binary_size != data.size() - binary:
		return false
	for key in ["buffers", "bufferViews", "images", "accessors", "nodes", "meshes", "skins"]:
		if not document.get(key, []) is Array:
			return false
	if document.get("buffers", []).size() != 1 or not document.buffers[0] is Dictionary or document.buffers[0].has("uri"):
		return false
	if document.get("nodes", []).size() > 480 or document.get("meshes", []).size() > 96 or document.get("skins", []).size() > 12:
		return false
	var views: Array = document.get("bufferViews", [])
	var points := 0
	for accessor in document.get("accessors", []):
		if not accessor is Dictionary or not _whole_number(accessor.get("count", null), 750000):
			return false
		points += int(accessor.count)
		if points > 3000000:
			return false
	var pixels := 0
	for image in document.get("images", []):
		if not image is Dictionary or image.has("uri") or not image.get("mimeType") is String:
			return false
		if not _whole_number(image.get("bufferView", null), views.size() - 1):
			return false
		var view = views[int(image.bufferView)]
		if not view is Dictionary or not _whole_number(view.get("byteOffset", 0), binary_size) or not _whole_number(view.get("byteLength"), binary_size):
			return false
		var start := int(view.get("byteOffset", 0))
		var length := int(view.byteLength)
		if length < 24 or start + length > binary_size:
			return false
		var size := _image_size(data, binary + start, length, image.get("mimeType", ""))
		if size.x <= 0 or size.y <= 0 or size.x > 4096 or size.y > 4096:
			return false
		pixels += size.x * size.y
		if pixels > MAX_PIXELS:
			return false
	return true


static func _whole_number(value: Variant, upper: int) -> bool:
	return (value is int or value is float) and is_finite(value) and value >= 0 and value <= upper and floor(value) == value


static func _be16(data: PackedByteArray, offset: int) -> int:
	return (data[offset] << 8) | data[offset + 1]


static func _image_size(data: PackedByteArray, start: int, length: int, kind: String) -> Vector2i:
	if kind == "image/png" and data.decode_u32(start) == 0x474e5089 and data.decode_u32(start + 12) == 0x52444849:
		var width := (_be16(data, start + 16) << 16) | _be16(data, start + 18)
		var height := (_be16(data, start + 20) << 16) | _be16(data, start + 22)
		return Vector2i(width, height)
	if kind != "image/jpeg" or _be16(data, start) != 0xffd8:
		return Vector2i.ZERO
	var index := start + 2
	while index + 8 < start + length:
		if data[index] != 0xff:
			return Vector2i.ZERO
		var marker := data[index + 1]
		if marker == 0xff:
			index += 1
			continue
		if marker in [0xc0, 0xc1, 0xc2, 0xc3, 0xc5, 0xc6, 0xc7, 0xc9, 0xca, 0xcb, 0xcd, 0xce, 0xcf]:
			return Vector2i(_be16(data, index + 7), _be16(data, index + 5))
		if marker in [0xda, 0xd9]:
			break
		var skip := _be16(data, index + 2)
		if skip < 2:
			break
		index += skip + 2
	return Vector2i.ZERO
