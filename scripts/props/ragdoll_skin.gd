extends Node3D

## Shows a ragdoll as the jointed mannequin. props.gd builds the eleven physics bodies
## (_build_ragdoll); every frame this moves the skeleton's bones onto them.

const MANNEQUIN := preload("res://assets/mannequin.glb")
const MannequinLook := preload("res://scripts/avatars/mannequin_look.gd")
# The bone each body drives, in the bodies' order. Parents come before their children.
const BONES := ["DEF-hips", "DEF-spine.001", "DEF-head", "DEF-upper_arm.L", "DEF-forearm.L", "DEF-thigh.L", "DEF-shin.L",
		"DEF-upper_arm.R", "DEF-forearm.R", "DEF-thigh.R", "DEF-shin.R"]
const FACING := Basis(Vector3.UP, PI) # the model faces +Z; players, bots and ragdolls face -Z

var _bodies: Array
var _skeleton: Skeleton3D
var _bones := PackedInt32Array()
var _offsets: Array[Transform3D] = [] # where each bone sits on its body
var _shown: Array[Transform3D] = []
var _to_skeleton: Transform3D


# A bone's pose when the model stands at the origin facing -Z with its arms hanging down (the
# pose the bodies are built in). The model rests with its arms straight out, so they are
# swung down around the shoulders. `rig` is the skeleton's place in the model.
static func _standing(skeleton: Skeleton3D, rig: Transform3D, bone: int) -> Transform3D:
	var pose := Transform3D(FACING) * rig * skeleton.get_bone_global_rest(bone)
	var bone_name := skeleton.get_bone_name(bone)
	if not bone_name.contains("arm"):
		return pose
	var upper := skeleton.find_bone("DEF-upper_arm." + bone_name.right(1))
	var shoulder := FACING * (rig * skeleton.get_bone_global_rest(upper)).origin
	var swing := Basis(Vector3.BACK, -signf(shoulder.x) * PI / 2.0)
	return Transform3D(swing, shoulder - swing * shoulder) * pose


## Where a posed mannequin skeleton's driven bones are in the world, for start_from.
static func capture(skeleton: Skeleton3D) -> Array[Transform3D]:
	var poses: Array[Transform3D] = []
	for bone_name: String in BONES:
		poses.append(skeleton.global_transform * skeleton.get_bone_global_pose(skeleton.find_bone(bone_name)))
	return poses


## Moves the bodies so the ragdoll starts in a captured pose instead of standing upright.
func start_from(poses: Array[Transform3D]) -> void:
	for i in _bodies.size():
		var body: RigidBody3D = _bodies[i]
		body.global_transform = (poses[i] * _offsets[i].affine_inverse()).orthonormalized()
		body.reset_physics_interpolation()


## `bodies` are standing in the build pose at `where`.
func setup(bodies: Array, where: Transform3D, shell: Color) -> void:
	_bodies = bodies
	top_level = true
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	global_transform = Transform3D.IDENTITY
	var model: Node3D = MANNEQUIN.instantiate()
	add_child(model)
	model.find_child("AnimationPlayer", true, false).free()
	var body_material := MannequinLook.shell(shell)
	var joint_material := MannequinLook.joints()
	for mesh: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
		mesh.set_surface_override_material(0, body_material)
		if mesh.get_surface_override_material_count() > 1:
			mesh.set_surface_override_material(1, joint_material)
	_skeleton = model.find_child("Skeleton3D", true, false) as Skeleton3D
	var rig := _skeleton.global_transform
	_to_skeleton = rig.affine_inverse()
	for i in BONES.size():
		var bone := _skeleton.find_bone(BONES[i])
		_bones.append(bone)
		var body: Node3D = bodies[i]
		_offsets.append((where.affine_inverse() * body.global_transform).affine_inverse() * _standing(_skeleton, rig, bone))
		_shown.append(Transform3D(Basis.FLIP_X, Vector3.ZERO)) # never a real pose, so the first frame draws
	_process(0.0)


func _process(_delta: float) -> void:
	var moved := false
	for i in _bodies.size():
		var at: Transform3D = _bodies[i].get_global_transform_interpolated()
		if at != _shown[i]:
			_shown[i] = at
			moved = true
	if not moved:
		return # asleep or frozen
	for i in _bodies.size():
		_skeleton.set_bone_global_pose(_bones[i], _to_skeleton * _shown[i] * _offsets[i])
