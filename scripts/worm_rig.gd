extends Node3D
## Eight-bone segmented worm. Bone transforms drive separate capsule meshes,
## keeping the silhouette visible and the rig lightweight for arena bots.

@export var body_color: Color = Color(0.22, 0.72, 0.27, 1.0)
@export var visual_layer: int = 1

const SEGMENTS := 8
const BONE_SPACING := 0.48
const BODY_LIFT := 0.58

var skeleton: Skeleton3D
var elapsed := 0.0
var motion_amount := 0.0
var body_material: StandardMaterial3D
var belly_material: StandardMaterial3D
var eye_material: StandardMaterial3D
var pupil_material: StandardMaterial3D
var head_mesh: MeshInstance3D
var body_meshes: Array[MeshInstance3D] = []
var tail_mesh: MeshInstance3D


func _ready() -> void:
	_build_materials()
	_build_skeleton()
	_update_visuals()


func set_motion(amount: float) -> void:
	motion_amount = clampf(amount, 0.0, 1.0)


func set_visual_layer(layer: int) -> void:
	visual_layer = clampi(layer, 1, 20)
	for child in find_children("*", "MeshInstance3D", true, false):
		(child as MeshInstance3D).layers = 1 << (visual_layer - 1)


func _process(delta: float) -> void:
	if skeleton == null:
		return

	elapsed += delta
	for i in range(SEGMENTS):
		var phase := elapsed * (5.8 + motion_amount * 5.0) - float(i) * 0.72
		var yaw := sin(phase) * (0.035 + motion_amount * 0.24)
		var roll := cos(phase * 0.72) * (0.02 + motion_amount * 0.08)
		skeleton.set_bone_pose_rotation(
			i,
			Quaternion(Vector3.UP, yaw) * Quaternion(Vector3.FORWARD, roll)
		)

	_update_visuals()


func _build_materials() -> void:
	body_material = StandardMaterial3D.new()
	body_material.albedo_color = body_color
	body_material.roughness = 0.82
	body_material.metallic = 0.0

	belly_material = StandardMaterial3D.new()
	belly_material.albedo_color = body_color.lightened(0.20)
	belly_material.roughness = 0.9

	eye_material = StandardMaterial3D.new()
	eye_material.albedo_color = Color(0.96, 0.97, 1.0)
	eye_material.roughness = 0.25

	pupil_material = StandardMaterial3D.new()
	pupil_material.albedo_color = Color(0.025, 0.03, 0.04)
	pupil_material.roughness = 0.18


func _build_skeleton() -> void:
	skeleton = Skeleton3D.new()
	skeleton.name = "WormSkeleton"
	add_child(skeleton)

	for i in range(SEGMENTS):
		var bone_index := skeleton.add_bone("body_%02d" % i)
		if i > 0:
			skeleton.set_bone_parent(bone_index, i - 1)
			skeleton.set_bone_rest(
				bone_index,
				Transform3D(Basis(), Vector3(0.0, 0.0, BONE_SPACING))
			)

	head_mesh = _create_head()
	for i in range(SEGMENTS):
		body_meshes.append(_create_body_segment(i))
	tail_mesh = _create_tail()


func _create_head() -> MeshInstance3D:
	var head := MeshInstance3D.new()
	head.name = "WormHead"
	var sphere := SphereMesh.new()
	sphere.radius = 0.43
	sphere.height = 0.86
	sphere.radial_segments = 20
	sphere.rings = 10
	head.mesh = sphere
	head.material_override = body_material
	head.layers = 1 << (visual_layer - 1)
	add_child(head)

	for side in [-1.0, 1.0]:
		var eye := MeshInstance3D.new()
		var eye_mesh := SphereMesh.new()
		eye_mesh.radius = 0.115
		eye_mesh.height = 0.23
		eye.mesh = eye_mesh
		eye.material_override = eye_material
		eye.position = Vector3(side * 0.19, 0.19, -0.36)
		eye.layers = 1 << (visual_layer - 1)
		head.add_child(eye)

		var pupil := MeshInstance3D.new()
		var pupil_mesh := SphereMesh.new()
		pupil_mesh.radius = 0.055
		pupil_mesh.height = 0.11
		pupil.mesh = pupil_mesh
		pupil.material_override = pupil_material
		pupil.position = Vector3(side * 0.19, 0.19, -0.455)
		pupil.layers = 1 << (visual_layer - 1)
		head.add_child(pupil)

	return head


func _create_body_segment(index: int) -> MeshInstance3D:
	var segment := MeshInstance3D.new()
	segment.name = "BodySegment_%02d" % index
	var capsule := CapsuleMesh.new()
	capsule.radius = maxf(0.20, 0.34 - float(index) * 0.017)
	capsule.height = 0.72
	capsule.radial_segments = 16
	capsule.rings = 6
	segment.mesh = capsule
	segment.material_override = body_material if index % 2 == 0 else belly_material
	segment.layers = 1 << (visual_layer - 1)
	add_child(segment)
	return segment


func _create_tail() -> MeshInstance3D:
	var tail := MeshInstance3D.new()
	tail.name = "WormTail"
	var mesh := SphereMesh.new()
	mesh.radius = 0.22
	mesh.height = 0.44
	mesh.radial_segments = 14
	mesh.rings = 7
	tail.mesh = mesh
	tail.material_override = belly_material
	tail.scale = Vector3(0.75, 0.8, 1.35)
	tail.layers = 1 << (visual_layer - 1)
	add_child(tail)
	return tail


func _update_visuals() -> void:
	if skeleton == null or head_mesh == null:
		return

	skeleton.force_update_all_bone_transforms()
	var head_pose := skeleton.get_bone_global_pose(0)
	head_mesh.transform = head_pose * Transform3D(
		Basis(),
		Vector3(0.0, BODY_LIFT, -0.12)
	)

	for i in range(SEGMENTS):
		var bone_pose := skeleton.get_bone_global_pose(i)
		var local_mesh_pose := Transform3D(
			Basis(Vector3.RIGHT, PI * 0.5),
			Vector3(0.0, BODY_LIFT, 0.18)
		)
		body_meshes[i].transform = bone_pose * local_mesh_pose

	var tail_pose := skeleton.get_bone_global_pose(SEGMENTS - 1)
	tail_mesh.transform = tail_pose * Transform3D(
		Basis(),
		Vector3(0.0, BODY_LIFT, 0.43)
	)
