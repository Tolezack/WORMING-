extends Node3D
## One continuous tapered body, skinned to an eight-bone spine.

@export var body_color: Color = Color(0.31, 0.76, 0.24, 1.0)
@export_range(1, 20) var visual_layer: int = 1

const SEGMENTS := 8
const BONE_SPACING := 0.52
const BODY_START_Z := -0.48
const BODY_END_Z := 4.05
const RING_COUNT := 64
const RADIAL_COUNT := 24

var skeleton: Skeleton3D
var body_mesh_instance: MeshInstance3D
var body_material: StandardMaterial3D


func _ready() -> void:
	_build_spine()
	_build_continuous_body()
	_build_face()


func set_motion(amount: float) -> void:
	var intensity := clampf(amount, 0.0, 1.0)
	var time_value := float(Time.get_ticks_msec()) * 0.006
	for i in range(SEGMENTS):
		var phase := time_value - float(i) * 0.58
		var yaw := sin(phase) * (0.015 + intensity * 0.17)
		var roll := cos(phase * 0.72) * (0.008 + intensity * 0.035)
		skeleton.set_bone_pose_rotation(
			i,
			Quaternion(Vector3.UP, yaw) * Quaternion(Vector3.FORWARD, roll)
		)


func set_visual_layer(layer: int) -> void:
	visual_layer = clampi(layer, 1, 20)
	if body_mesh_instance != null:
		body_mesh_instance.layers = 1 << (visual_layer - 1)
	for mesh_node in find_children("*", "MeshInstance3D", true, false):
		(mesh_node as MeshInstance3D).layers = 1 << (visual_layer - 1)


func _build_spine() -> void:
	skeleton = Skeleton3D.new()
	skeleton.name = "WormSpine"
	add_child(skeleton)

	for i in range(SEGMENTS):
		var bone_index := skeleton.add_bone("spine_%02d" % i)
		if i > 0:
			skeleton.set_bone_parent(bone_index, i - 1)
			skeleton.set_bone_rest(
				bone_index,
				Transform3D(Basis.IDENTITY, Vector3(0.0, 0.0, BONE_SPACING))
			)


func _build_continuous_body() -> void:
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var colors := PackedColorArray()
	var bone_indices := PackedInt32Array()
	var bone_weights := PackedFloat32Array()
	var indices := PackedInt32Array()

	for ring in range(RING_COUNT):
		var t := float(ring) / float(RING_COUNT - 1)
		var z := lerpf(BODY_START_Z, BODY_END_Z, t)
		var radius := _body_radius(t)

		for side in range(RADIAL_COUNT):
			var angle := TAU * float(side) / float(RADIAL_COUNT)
			var radial := Vector3(cos(angle), sin(angle), 0.0)
			vertices.append(Vector3(radial.x * radius, radial.y * radius, z))
			normals.append(radial)
			uvs.append(Vector2(float(side) / float(RADIAL_COUNT), t))

			var color := body_color
			if radial.y < -0.48:
				color = body_color.lightened(0.22)
			elif radial.y > 0.75:
				color = body_color.darkened(0.07)
			colors.append(color)

			# Bone rests are at z = 0, 0.52, 1.04...; use that same
			# coordinate for skin weights (not the body's negative head offset).
			var bone_position := clampf(z / BONE_SPACING, 0.0, float(SEGMENTS - 1))
			var lower_bone: int = floori(bone_position)
			var upper_bone: int = mini(lower_bone + 1, SEGMENTS - 1)
			var blend := bone_position - float(lower_bone)
			if lower_bone == upper_bone:
				blend = 0.0
			bone_indices.append_array(PackedInt32Array([lower_bone, upper_bone, 0, 0]))
			bone_weights.append_array(PackedFloat32Array([1.0 - blend, blend, 0.0, 0.0]))

	for ring in range(RING_COUNT - 1):
		for side in range(RADIAL_COUNT):
			var next_side := (side + 1) % RADIAL_COUNT
			var a := ring * RADIAL_COUNT + side
			var b := ring * RADIAL_COUNT + next_side
			var c := (ring + 1) * RADIAL_COUNT + side
			var d := (ring + 1) * RADIAL_COUNT + next_side
			# Consistent outward winding around the tube.
			indices.append_array(PackedInt32Array([a, b, c, b, d, c]))

	# Close both tube ends so the skin has no open, paper-thin rims.
	var start_center := vertices.size()
	vertices.append(Vector3(0.0, 0.0, BODY_START_Z))
	normals.append(Vector3.FORWARD)
	uvs.append(Vector2(0.5, 0.0))
	colors.append(body_color)
	bone_indices.append_array(PackedInt32Array([0, 0, 0, 0]))
	bone_weights.append_array(PackedFloat32Array([1.0, 0.0, 0.0, 0.0]))

	var end_center := vertices.size()
	vertices.append(Vector3(0.0, 0.0, BODY_END_Z))
	normals.append(Vector3.BACK)
	uvs.append(Vector2(0.5, 1.0))
	colors.append(body_color)
	bone_indices.append_array(PackedInt32Array([SEGMENTS - 1, SEGMENTS - 1, 0, 0]))
	bone_weights.append_array(PackedFloat32Array([1.0, 0.0, 0.0, 0.0]))

	for side in range(RADIAL_COUNT):
		var next_side := (side + 1) % RADIAL_COUNT
		indices.append_array(PackedInt32Array([
			start_center, next_side, side,
			end_center,
			(RING_COUNT - 1) * RADIAL_COUNT + side,
			(RING_COUNT - 1) * RADIAL_COUNT + next_side
		]))

	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_BONES] = bone_indices
	arrays[Mesh.ARRAY_WEIGHTS] = bone_weights
	arrays[Mesh.ARRAY_INDEX] = indices

	var body_mesh := ArrayMesh.new()
	body_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)

	body_material = StandardMaterial3D.new()
	body_material.albedo_color = Color.WHITE
	body_material.vertex_color_use_as_albedo = true
	body_material.roughness = 0.82
	body_material.cull_mode = BaseMaterial3D.CULL_BACK
	body_mesh.surface_set_material(0, body_material)

	var skin: Skin = skeleton.create_skin_from_rest_transforms()
	body_mesh_instance = MeshInstance3D.new()
	body_mesh_instance.name = "ContinuousWormBody"
	body_mesh_instance.mesh = body_mesh
	body_mesh_instance.skin = skin
	body_mesh_instance.skeleton = NodePath("../WormSpine")
	body_mesh_instance.layers = 1 << (visual_layer - 1)
	body_mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	add_child(body_mesh_instance)


func _body_radius(t: float) -> float:
	var head_bulge := 0.10 * exp(-pow(t / 0.16, 2.0))
	var tail_taper := 1.0
	if t > 0.70:
		tail_taper = lerpf(1.0, 0.025, pow((t - 0.70) / 0.30, 1.25))
	return (0.34 + head_bulge) * tail_taper


func _build_face() -> void:
	var attachment := BoneAttachment3D.new()
	attachment.name = "HeadDetails"
	attachment.bone_name = "spine_00"
	skeleton.add_child(attachment)

	var white := _face_material(Color(0.98, 0.97, 0.88), 0.3)
	var black := _face_material(Color(0.02, 0.025, 0.03), 0.22)
	var glint_material := _face_material(Color.WHITE, 0.18)

	for side in [-1.0, 1.0]:
		var eye := _sphere(0.145, white)
		eye.position = Vector3(side * 0.205, 0.205, -0.305)
		attachment.add_child(eye)

		var pupil := _sphere(0.071, black)
		pupil.position = Vector3(side * 0.205, 0.215, -0.432)
		attachment.add_child(pupil)

		var glint := _sphere(0.024, glint_material)
		glint.position = Vector3(side * 0.225 - 0.025, 0.245, -0.488)
		attachment.add_child(glint)

	var mouth := _sphere(0.12, black)
	mouth.scale = Vector3(1.25, 0.36, 0.6)
	mouth.position = Vector3(0.0, -0.245, -0.405)
	attachment.add_child(mouth)


func _face_material(color: Color, roughness_value: float) -> StandardMaterial3D:
	var result := StandardMaterial3D.new()
	result.albedo_color = color
	result.roughness = roughness_value
	return result


func _sphere(radius: float, material: Material) -> MeshInstance3D:
	var result := MeshInstance3D.new()
	var mesh := SphereMesh.new()
	mesh.radius = radius
	mesh.height = radius * 2.0
	mesh.radial_segments = 20
	mesh.rings = 10
	result.mesh = mesh
	result.material_override = material
	result.layers = 1 << (visual_layer - 1)
	result.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return result
