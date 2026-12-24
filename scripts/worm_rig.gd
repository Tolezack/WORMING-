extends Node3D
## Procedural segmented worm rig. The bone chain is animated locally so each
## player/bot has a lightweight, independently moving body.

@export var body_color: Color = Color(0.22, 0.72, 0.27, 1.0)
@export var visual_layer: int = 1

const SEGMENTS := 8
const BONE_SPACING := 0.48

var skeleton: Skeleton3D
var elapsed := 0.0
var motion_amount := 0.0
var body_material: StandardMaterial3D
var belly_material: StandardMaterial3D
var eye_material: StandardMaterial3D
var pupil_material: StandardMaterial3D


func _ready() -> void:
	_build_materials()
	_build_skeleton()


func set_motion(amount: float) -> void:
	motion_amount = clampf(amount, 0.0, 1.0)


func set_visual_layer(layer: int) -> void:
	visual_layer = layer
	for child in find_children("*", "MeshInstance3D", true, false):
		(child as MeshInstance3D).layers = 1 << (layer - 1)


func _process(delta: float) -> void:
	if skeleton == null:
		return
	elapsed += delta
	for i in range(SEGMENTS):
		var phase := elapsed * (7.0 + motion_amount * 4.0) - float(i) * 0.72
		var yaw := sin(phase) * (0.07 + motion_amount * 0.20)
		var roll := cos(phase * 0.7) * (0.025 + motion_amount * 0.07)
		skeleton.set_bone_pose_rotation(i, Quaternion(Vector3.UP, yaw) * Quaternion(Vector3.FORWARD, roll))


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
		var bone_name := "body_%02d" % i
		var bone_index := skeleton.add_bone(bone_name)
		if i > 0:
			skeleton.set_bone_parent(bone_index, i - 1)
			skeleton.set_bone_rest(bone_index, Transform3D(Basis(), Vector3(0.0, 0.0, BONE_SPACING)))

		var attachment := BoneAttachment3D.new()
		attachment.name = "Attach_%02d" % i
		attachment.bone_name = bone_name
		skeleton.add_child(attachment)

		if i == 0:
			_add_head(attachment)
		_add_body_segment(attachment, i)

		if i == SEGMENTS - 1:
			_add_tail(attachment)


func _add_head(parent: Node3D) -> void:
	var head := MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = 0.43
	sphere.height = 0.86
	sphere.radial_segments = 16
	sphere.rings = 8
	head.mesh = sphere
	head.material_override = body_material
	head.position = Vector3(0.0, 0.025, -0.12)
	head.layers = 1 << (visual_layer - 1)
	parent.add_child(head)

	for side in [-1.0, 1.0]:
		var eye := MeshInstance3D.new()
		var eye_mesh := SphereMesh.new()
		eye_mesh.radius = 0.115
		eye_mesh.height = 0.23
		eye.mesh = eye_mesh
		eye.material_override = eye_material
		eye.position = Vector3(side * 0.19, 0.19, -0.43)
		eye.layers = 1 << (visual_layer - 1)
		parent.add_child(eye)

		var pupil := MeshInstance3D.new()
		var pupil_mesh := SphereMesh.new()
		pupil_mesh.radius = 0.055
		pupil_mesh.height = 0.11
		pupil.mesh = pupil_mesh
		pupil.material_override = pupil_material
		pupil.position = Vector3(side * 0.19, 0.19, -0.52)
		pupil.layers = 1 << (visual_layer - 1)
		parent.add_child(pupil)


func _add_body_segment(parent: Node3D, index: int) -> void:
	var segment := MeshInstance3D.new()
	var capsule := CapsuleMesh.new()
	capsule.radius = maxf(0.20, 0.34 - float(index) * 0.017)
	capsule.height = 0.72
	capsule.radial_segments = 12
	capsule.rings = 5
	segment.mesh = capsule
	segment.material_override = body_material if index % 2 == 0 else belly_material
	segment.rotation.x = PI * 0.5
	segment.position = Vector3(0.0, -0.015, 0.18)
	segment.layers = 1 << (visual_layer - 1)
	parent.add_child(segment)


func _add_tail(parent: Node3D) -> void:
	var tail := MeshInstance3D.new()
	var mesh := SphereMesh.new()
	mesh.radius = 0.22
	mesh.height = 0.44
	mesh.radial_segments = 12
	mesh.rings = 6
	tail.mesh = mesh
	tail.material_override = belly_material
	tail.position = Vector3(0.0, 0.0, 0.37)
	tail.scale = Vector3(0.75, 0.8, 1.35)
	tail.layers = 1 << (visual_layer - 1)
	parent.add_child(tail)
